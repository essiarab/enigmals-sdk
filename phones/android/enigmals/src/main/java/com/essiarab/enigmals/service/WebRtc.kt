package com.essiarab.enigmals.service

import android.content.Context
import android.content.Intent
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.CaptionFeed
import com.essiarab.enigmals.media.BlurProcessor
import com.essiarab.enigmals.media.ScreenShare
import com.essiarab.enigmals.core.Candidate
import com.essiarab.enigmals.core.IceServer
import com.essiarab.enigmals.core.LinkState
import com.essiarab.enigmals.core.OpusSdp
import com.essiarab.enigmals.core.PeerFactory
import com.essiarab.enigmals.core.PeerListener
import com.essiarab.enigmals.core.PeerPort
import com.essiarab.enigmals.core.Sdp
import com.essiarab.enigmals.core.SendPriority
import com.essiarab.enigmals.core.Stats
import com.essiarab.enigmals.core.VideoCap
import com.essiarab.enigmals.core.VideoSource
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.webrtc.AudioTrack
import org.webrtc.Camera2Enumerator
import org.webrtc.CameraVideoCapturer
import org.webrtc.DataChannel
import org.webrtc.DefaultVideoDecoderFactory
import org.webrtc.DefaultVideoEncoderFactory
import org.webrtc.EglBase
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStreamTrack
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.Priority
import org.webrtc.RtpParameters
import org.webrtc.RtpReceiver
import org.webrtc.RtpTransceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoTrack
import org.webrtc.audio.JavaAudioDeviceModule
import java.nio.ByteBuffer

/**
 * What the call screen (calls/ui) draws and the blur (calls/media) hooks into: the GL context to
 * render with, this side's picture and the other side's. [CallMedia] keeps them current.
 * [mirrorLocal]: this side's picture is the front camera's, shown mirrored as a mirror would; the
 * back camera's and a shared screen are shown the right way round (the other side always gets them so).
 */
data class CallVideo(val egl: EglBase.Context, val local: VideoTrack?, val remote: VideoTrack?, val mirrorLocal: Boolean = false)

/**
 * The call's media on WebRTC (io.github.webrtc-sdk:android): one factory for the call, the
 * microphone (its recorded samples also feed the captions, CaptionFeed: the call's own audio path,
 * never a second capture), the camera (front first, flip), the shared screen (MediaProjection's
 * consent, then WebRTC's ScreenCapturerAndroid), the other side's picture, and the peer connections.
 * Everything it tells the engine goes through [post] (the engine's thread).
 */
class CallMedia(
    private val context: Context,
    private val feed: CaptionFeed,
    private val onPiece: (ByteArray) -> Unit,
    private val post: (Runnable) -> Unit,
) {
    val egl: EglBase = EglBase.create()
    private val adm: JavaAudioDeviceModule
    private val factory: PeerConnectionFactory

    init {
        PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context.applicationContext).createInitializationOptions())
        adm = JavaAudioDeviceModule.builder(context)
            .setUseHardwareAcousticEchoCanceler(true)
            .setUseHardwareNoiseSuppressor(true)
            .setSamplesReadyCallback { samples ->
                // The audio thread: only whole pieces go on to the engine
                feed.push(samples.data, samples.sampleRate, samples.channelCount)?.let { piece -> post(Runnable { onPiece(piece) }) }
            }
            .createAudioDeviceModule() as JavaAudioDeviceModule
        factory = PeerConnectionFactory.builder()
            .setAudioDeviceModule(adm)
            .setVideoEncoderFactory(DefaultVideoEncoderFactory(egl.eglBaseContext, true, true))
            .setVideoDecoderFactory(DefaultVideoDecoderFactory(egl.eglBaseContext))
            .createPeerConnectionFactory()
    }

    // WebRTC's own noise suppression and echo cancellation, always on (9: no switch)
    val audioTrack: AudioTrack = factory.createAudioTrack("mic", factory.createAudioSource(MediaConstraints()))
    private var camera: CameraVideoCapturer? = null
    private var cameraTrack: VideoTrack? = null
    private var cameraRunning = false
    private var front = true
    private var screen: ScreenShare? = null
    private var screenTrack: VideoTrack? = null
    private val helperCamera by lazy { SurfaceTextureHelper.create("enigmals-camera", egl.eglBaseContext) }
    private val helperScreen by lazy { SurfaceTextureHelper.create("enigmals-screen", egl.eglBaseContext) }
    private val videoState = MutableStateFlow(CallVideo(egl.eglBaseContext, null, null))

    /** The pictures, for the call screen. */
    val video: StateFlow<CallVideo> = videoState.asStateFlow()

    /** The background blur between the camera and the call (calls/media), made at its first use. */
    private var blur: BlurProcessor? = null
    private var cameraSourceRef: org.webrtc.VideoSource? = null

    /** Blur on or off; `onWholeFrame` is told once when the phone can only blur the whole picture. */
    fun setBlur(on: Boolean, onWholeFrame: () -> Unit) {
        val processor = blur ?: if (!on) return else BlurProcessor(context).also {
            it.onWholeFrame = { post(Runnable(onWholeFrame)) }
            blur = it
            cameraSourceRef?.setVideoProcessor(it)
        }
        processor.enabled = on
    }

    /** The camera's picture, started while the call sends it. */
    fun cameraTrack(on: Boolean): VideoTrack? {
        if (!on) {
            if (cameraRunning) runCatching { camera?.stopCapture() }
            cameraRunning = false
            return null
        }
        val track = cameraTrack ?: run {
            val enumerator = Camera2Enumerator(context)
            val name = enumerator.deviceNames.firstOrNull { enumerator.isFrontFacing(it) } ?: enumerator.deviceNames.firstOrNull() ?: return null
            front = enumerator.isFrontFacing(name)
            val capturer = enumerator.createCapturer(name, null) ?: return null
            val source = factory.createVideoSource(false)
            source.setVideoProcessor(blur)
            capturer.initialize(helperCamera, context, source.capturerObserver)
            camera = capturer
            cameraSourceRef = source
            factory.createVideoTrack("camera", source).also { cameraTrack = it }
        }
        if (!cameraRunning) {
            runCatching { camera?.startCapture(CAMERA_W, CAMERA_H, CAMERA_FPS) }
            cameraRunning = true
        }
        return track
    }

    /**
     * The other camera. Which one it became is the capturer's word (a switch that fails, or one asked
     * while the camera is stopped, leaves it): the mirror follows it.
     */
    fun flipCamera() {
        camera?.switchCamera(object : CameraVideoCapturer.CameraSwitchHandler {
            override fun onCameraSwitchDone(isFrontCamera: Boolean) = post(Runnable {
                front = isFrontCamera
                videoState.value = videoState.value.let { it.copy(mirrorLocal = mirrored(it.local === cameraTrack && it.local != null, front)) }
            })

            override fun onCameraSwitchError(error: String?) = Unit
        })
    }

    /** The screen's picture, from MediaProjection's consent (the service took its type first; calls/media's ScreenShare). */
    fun startScreen(consent: Intent, onStopped: () -> Unit): Boolean {
        stopScreen()
        val share = ScreenShare(consent) { post(Runnable(onStopped)) }
        val source = factory.createVideoSource(true)
        val metrics = context.resources.displayMetrics
        return runCatching {
            share.start(context, helperScreen, source.capturerObserver, metrics.widthPixels, metrics.heightPixels)
            screen = share
            screenTrack = factory.createVideoTrack("screen", source)
            true
        }.getOrElse {
            source.dispose()
            false
        }
    }

    fun stopScreen() {
        screen?.let { runCatching { it.stop() } }
        screen = null
        screenTrack?.dispose()
        screenTrack = null
    }

    /** What the video sender carries now. */
    fun videoTrack(source: VideoSource): VideoTrack? = when (source) {
        VideoSource.SCREEN -> {
            cameraTrack(false)
            screenTrack
        }
        VideoSource.CAMERA -> {
            stopScreen()
            cameraTrack(true)
        }
        VideoSource.NONE -> {
            stopScreen()
            cameraTrack(false)
            null
        }
    }.also { track -> videoState.value = videoState.value.copy(local = track, mirrorLocal = mirrored(source == VideoSource.CAMERA && track != null, front)) }

    fun remoteVideo(track: VideoTrack?) {
        videoState.value = videoState.value.copy(remote = track)
    }

    /** The video codecs this phone receives, for a transceiver's preferences. */
    fun receiverCodecs() = factory.getRtpReceiverCapabilities(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO).codecs

    /** The peer connections of the call, with the session's ICE servers. */
    fun peers(ice: List<IceServer>): PeerFactory {
        val pointer = Enigmals.config(context).service.names.pointer
        return PeerFactory { listener -> WebRtcPeer(this, factory, ice, listener, post, pointer) }
    }

    fun release() {
        stopScreen()
        cameraTrack(false)
        camera?.dispose()
        blur?.release()
        cameraTrack?.dispose()
        audioTrack.dispose()
        factory.dispose()
        adm.release()
        egl.release()
    }

    companion object {
        /** This side's picture is shown mirrored only while it is the front camera's. */
        fun mirrored(camera: Boolean, front: Boolean): Boolean = camera && front

        const val CAMERA_W = 1280
        const val CAMERA_H = 720
        const val CAMERA_FPS = 30
    }
}

/**
 * One peer connection of the call on WebRTC (call-protocol.md 5): an audio and a video transceiver
 * both `sendrecv` (found by kind, never by place), the pointer's negotiated channel (its tenant's
 * `<tenant>-pointer`, [com.essiarab.enigmals.TenantNames]) with id 7, the senders empty until the
 * engine says, the codec of the call put first.
 */
class WebRtcPeer(
    private val media: CallMedia,
    factory: PeerConnectionFactory,
    ice: List<IceServer>,
    private val listener: PeerListener,
    private val post: (Runnable) -> Unit,
    pointerLabel: String,
) : PeerPort {
    private val pc: PeerConnection
    private val config: PeerConnection.RTCConfiguration
    private val pointer: DataChannel
    private var codec: String? = null
    private var audioOn = false
    private var video = VideoSource.NONE
    private var closed = false

    // The picture's cap follows both (VideoCap): the path through a relay, the other side's lower step
    private var relayed = false
    private var lowered = false

    init {
        config = PeerConnection.RTCConfiguration(
            ice.map { server ->
                PeerConnection.IceServer.builder(server.urls).apply {
                    server.username?.let { setUsername(it) }
                    server.credential?.let { setPassword(it) }
                }.createIceServer()
            },
        ).apply {
            sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
            continualGatheringPolicy = PeerConnection.ContinualGatheringPolicy.GATHER_CONTINUALLY
        }
        pc = factory.createPeerConnection(config, object : PeerConnection.Observer {
            override fun onIceCandidate(candidate: IceCandidate) = post(Runnable { listener.onCandidate(Candidate(candidate.sdp, candidate.sdpMid, candidate.sdpMLineIndex)) })
            override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) = post(Runnable { listener.onLink(linkOf(state)) })
            override fun onTrack(transceiver: RtpTransceiver) {
                val track = transceiver.receiver.track()
                if (track is VideoTrack) post(Runnable { if (!closed) media.remoteVideo(track) })
            }
            override fun onSignalingChange(state: PeerConnection.SignalingState) = Unit
            override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit
            override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) = Unit
            override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) = Unit
            override fun onAddStream(stream: org.webrtc.MediaStream) = Unit
            override fun onRemoveStream(stream: org.webrtc.MediaStream) = Unit
            override fun onDataChannel(channel: DataChannel) = Unit
            override fun onRenegotiationNeeded() = Unit
            override fun onAddTrack(receiver: RtpReceiver, streams: Array<out org.webrtc.MediaStream>) = Unit
        }) ?: error("no peer connection")
        pointer = pc.createDataChannel(pointerLabel, DataChannel.Init().apply {
            negotiated = true
            id = POINTER_ID
        })
        pointer.registerObserver(object : DataChannel.Observer {
            override fun onMessage(buffer: DataChannel.Buffer) {
                if (buffer.binary || buffer.data.remaining() > POINTER_MAX_BYTES) return
                val bytes = ByteArray(buffer.data.remaining()).also { buffer.data.get(it) }
                val text = String(bytes, Charsets.UTF_8)
                post(Runnable { listener.onPointer(text) })
            }
            override fun onBufferedAmountChange(previous: Long) = Unit
            override fun onStateChange() = Unit
        })
    }

    private fun transceiver(kind: MediaStreamTrack.MediaType): RtpTransceiver? = pc.transceivers.firstOrNull { it.mediaType == kind }

    /** Both sections sendrecv, made if missing (the side that offers), the codec first. */
    private fun prepare() {
        for (kind in listOf(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO, MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO)) {
            val made = transceiver(kind) ?: pc.addTransceiver(kind, RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.SEND_RECV))
            if (made.direction != RtpTransceiver.RtpTransceiverDirection.SEND_RECV) made.setDirection(RtpTransceiver.RtpTransceiverDirection.SEND_RECV)
        }
        applyTracks()
        val chosen = codec ?: return
        val video = transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO) ?: return
        val caps = media.receiverCodecs()
        val first = caps.filter { it.name.equals(chosen, ignoreCase = true) }
        if (first.isNotEmpty()) runCatching { video.setCodecPreferences(first + (caps - first.toSet())) }
    }

    private fun applyTracks() {
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO)?.sender?.setTrack(if (audioOn) media.audioTrack else null, false)
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO)?.sender?.setTrack(media.videoTrack(video), false)
    }

    /** A description made here: Opus as this side wants it (OpusSdp.tuneOwn), set and sent so. */
    private fun sdpDone(done: (Sdp?) -> Unit) = object : SdpObserver {
        override fun onCreateSuccess(description: SessionDescription) =
            post(Runnable { done(Sdp(description.type.canonicalForm(), OpusSdp.tuneOwn(description.description))) })
        override fun onCreateFailure(error: String?) = post(Runnable { done(null) })
        override fun onSetSuccess() = Unit
        override fun onSetFailure(error: String?) = Unit
    }

    private fun setDone(done: (Boolean) -> Unit) = object : SdpObserver {
        override fun onSetSuccess() = post(Runnable { done(true) })
        override fun onSetFailure(error: String?) = post(Runnable { done(false) })
        override fun onCreateSuccess(description: SessionDescription) = Unit
        override fun onCreateFailure(error: String?) = Unit
    }

    override fun createOffer(iceRestart: Boolean, done: (Sdp?) -> Unit) {
        prepare()
        val constraints = MediaConstraints().apply { if (iceRestart) mandatory.add(MediaConstraints.KeyValuePair("IceRestart", "true")) }
        pc.createOffer(sdpDone(done), constraints)
    }

    override fun createAnswer(done: (Sdp?) -> Unit) {
        prepare()
        pc.createAnswer(sdpDone(done), MediaConstraints())
    }

    /** Each negotiation set: the senders' limits and priorities again (none is left to a renegotiation). */
    override fun setLocal(sdp: Sdp, done: (Boolean) -> Unit) = pc.setLocalDescription(
        setDone { ok ->
            if (ok && !closed) tuneSenders()
            done(ok)
        },
        SessionDescription(SessionDescription.Type.fromCanonicalForm(sdp.type), sdp.sdp),
    )

    /** The other side's description, without the silence suppression an older page asked for (OpusSdp.withoutDtx). */
    override fun setRemote(sdp: Sdp, done: (Boolean) -> Unit) =
        pc.setRemoteDescription(setDone(done), SessionDescription(SessionDescription.Type.fromCanonicalForm(sdp.type), OpusSdp.withoutDtx(sdp.sdp)))

    override fun addCandidate(candidate: Candidate) {
        pc.addIceCandidate(IceCandidate(candidate.sdpMid ?: "", candidate.sdpMLineIndex ?: 0, candidate.candidate))
    }

    override fun sendAudio(on: Boolean) {
        audioOn = on
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO)?.sender?.setTrack(if (on) media.audioTrack else null, false)
    }

    override fun sendVideo(source: VideoSource) {
        video = source
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO)?.sender?.setTrack(media.videoTrack(source), false)
    }

    override fun playAudio(on: Boolean) {
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO)?.receiver?.track()?.setEnabled(on)
    }

    override fun preferVideoCodec(codec: String) {
        this.codec = codec
    }

    /** `lower` caps the picture's rate, `raise` lifts it; a key frame has no public call here, so it is left (served where the library allows). */
    override fun videoStep(step: String) {
        lowered = when (step) {
            "lower" -> true
            "raise" -> false
            else -> return
        }
        tuneSenders()
    }

    override fun relayCap(relayed: Boolean) {
        this.relayed = relayed
        tuneSenders()
    }

    /** Relay candidates only, or every path: the connection's next gathering follows (its first, or an ICE restart). */
    override fun setRelayOnly(on: Boolean) {
        if (closed) return
        config.iceTransportsType = if (on) PeerConnection.IceTransportsType.RELAY else PeerConnection.IceTransportsType.ALL
        pc.setConfiguration(config)
    }

    /**
     * The senders' limits (call-protocol.md addendum of 2026-12-02, the web's tuneSenders): the voice
     * high priority and the picture low, so a weak line lowers the picture first; the picture
     * degrades balanced (resolution and frame rate together; libwebrtc's own default for a camera
     * is to keep the frame rate); no minimum bitrate anywhere, a maximum only as a cap (VideoCap).
     */
    private fun tuneSenders() {
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO)?.sender?.let { sender ->
            val parameters = sender.parameters
            parameters.encodings.forEach { prioritise(it, SendPriority.AUDIO) }
            sender.parameters = parameters
        }
        transceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_VIDEO)?.sender?.let { sender ->
            val parameters = sender.parameters
            val cap = VideoCap.bps(relayed, lowered)
            parameters.degradationPreference = RtpParameters.DegradationPreference.BALANCED
            parameters.encodings.forEach {
                prioritise(it, SendPriority.VIDEO)
                it.maxBitrateBps = cap
            }
            sender.parameters = parameters
        }
    }

    private fun prioritise(encoding: RtpParameters.Encoding, priority: SendPriority) {
        encoding.bitratePriority = priority.bitrate
        encoding.networkPriority = if (priority == SendPriority.HIGH) Priority.HIGH else Priority.LOW
        encoding.minBitrateBps = null
    }

    override fun sendPointer(message: String) {
        if (pointer.state() == DataChannel.State.OPEN) pointer.send(DataChannel.Buffer(ByteBuffer.wrap(message.toByteArray(Charsets.UTF_8)), false))
    }

    override fun stats(done: (Stats) -> Unit) {
        pc.getStats { report ->
            val all = report.statsMap.values
            val transport = all.firstOrNull { it.type == "transport" }
            val pairId = transport?.members?.get("selectedCandidatePairId") as? String
            val pair = all.firstOrNull { it.id == pairId } ?: all.firstOrNull { it.type == "candidate-pair" && it.members["nominated"] == true && it.members["state"] == "succeeded" }
            val local = pair?.members?.get("localCandidateId")?.let { id -> report.statsMap[id] }
            val remote = pair?.members?.get("remoteCandidateId")?.let { id -> report.statsMap[id] }
            val relayed = local?.members?.get("candidateType") == "relay" || remote?.members?.get("candidateType") == "relay"
            val energy = all.filter { (it.type == "media-source" || it.type == "inbound-rtp") && it.members["kind"] == "audio" }
                .sumOf { (it.members["totalAudioEnergy"] as? Number)?.toDouble() ?: 0.0 }
            post(Runnable { done(Stats(relayed, energy)) })
        }
    }

    override fun close() {
        if (closed) return
        closed = true
        pointer.unregisterObserver()
        pointer.close()
        pc.close()
        pointer.dispose()
        pc.dispose()
    }

    companion object {
        // The pointer's channel id on the wire (the web and the iPhone negotiate the same channel)
        const val POINTER_ID = 7
        const val POINTER_MAX_BYTES = 100

        fun linkOf(state: PeerConnection.IceConnectionState): LinkState = when (state) {
            PeerConnection.IceConnectionState.NEW -> LinkState.NEW
            PeerConnection.IceConnectionState.CHECKING -> LinkState.CHECKING
            PeerConnection.IceConnectionState.CONNECTED, PeerConnection.IceConnectionState.COMPLETED -> LinkState.CONNECTED
            PeerConnection.IceConnectionState.DISCONNECTED -> LinkState.DISCONNECTED
            PeerConnection.IceConnectionState.FAILED -> LinkState.FAILED
            PeerConnection.IceConnectionState.CLOSED -> LinkState.CLOSED
        }
    }
}
