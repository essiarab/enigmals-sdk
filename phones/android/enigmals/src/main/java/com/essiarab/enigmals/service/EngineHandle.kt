package com.essiarab.enigmals.service

import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import com.essiarab.enigmals.core.CallEngine
import com.essiarab.enigmals.core.CallEngineApi
import com.essiarab.enigmals.core.CallState
import com.essiarab.enigmals.core.EndReason
import com.essiarab.enigmals.core.EngineEvent
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.Peer
import com.essiarab.enigmals.core.Phase
import com.essiarab.enigmals.core.Route
import com.essiarab.enigmals.ui.CallVideo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.webrtc.RendererCommon
import org.webrtc.SurfaceViewRenderer
import org.webrtc.VideoTrack

/**
 * What the call screen holds (CallService.engine): the engine's interface from the moment the ring
 * shows, before the session and the socket are there (the push's name, "incoming"; an Answer tapped
 * meanwhile is kept and done once the engine runs), then the running CallEngine's. Commands from the
 * screen's thread go to the engine's; the pictures are bound for the screen (calls/ui CallVideo).
 */
class EngineHandle(ringing: Peer?, media: Media) : CallEngineApi, CallVideo {
    private val stateFlow = MutableStateFlow(
        if (ringing != null) CallState(phase = Phase.INCOMING_RINGING, peer = ringing, media = media) else CallState(phase = Phase.OUTGOING_OPENING, media = media),
    )
    private val eventFlow = MutableSharedFlow<EngineEvent>(extraBufferCapacity = 64)
    override val state: StateFlow<CallState> = stateFlow.asStateFlow()
    override val events: SharedFlow<EngineEvent> = eventFlow.asSharedFlow()

    private var engine: CallEngine? = null
    private var media: CallMedia? = null
    private var handler: Handler? = null
    private var scope: CoroutineScope? = null
    @Volatile
    private var answerWhenReady = false

    /**
     * No call in the engine yet: none runs, or its socket is not there (it is told the ring, and places
     * its call, once it is), which can last as long as the network is away. Decline and Hang up are
     * [onEarly]'s until then: the engine knows no call it could end.
     */
    val early: Boolean get() = beforeCall(engine)

    /** While [early]: Answer (true) is kept; Decline or Hang up (false) ends the ring by its ticket, or the call before it was placed. */
    var onEarly: ((answered: Boolean) -> Unit)? = null

    /** An outgoing call's person, once its session named them. */
    fun preview(peer: Peer, media: Media) {
        if (engine == null) stateFlow.value = stateFlow.value.copy(peer = peer, media = media)
    }

    /** The engine runs (on the service's thread, whose Looper this is). */
    fun attach(running: CallEngine, callMedia: CallMedia) {
        engine = running
        media = callMedia
        handler = Handler(Looper.myLooper() ?: Looper.getMainLooper())
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).also { s ->
            s.launch { running.state.collect { if (it.phase != Phase.IDLE || it.endReason != null) stateFlow.value = it } }
            s.launch { running.events.collect { eventFlow.emit(it) } }
        }
        // The pictures, for a screen that showed before the media existed
        Handler(Looper.getMainLooper()).post { places?.let { (remote, local) -> if (renderers == null) bindVideo(remote, local) } }
        // A ring arrives a moment after the socket: an Answer tapped before it is done then
        scope?.launch {
            running.state.collect {
                if (answerWhenReady && it.phase == Phase.INCOMING_RINGING) {
                    answerWhenReady = false
                    handler?.post { running.answer() }
                }
            }
        }
    }

    /** The call is over (or never ran): the screen sees why, the pictures go. */
    fun detach(reason: EndReason?) {
        val last = stateFlow.value
        if (last.phase != Phase.ENDED && last.phase != Phase.IDLE) {
            stateFlow.value = last.copy(phase = Phase.ENDED, endReason = reason ?: EndReason.CANCELLED)
        }
        scope?.cancel()
        scope = null
        engine = null
    }

    private fun run(action: (CallEngine) -> Unit) {
        val running = engine ?: return
        val on = handler ?: return
        on.post { action(running) }
    }

    override fun start(peer: Peer, media: Media) = run { it.start(peer, media) }

    override fun answer() {
        if (engine == null) {
            answerWhenReady = true
            return
        }
        run { if (it.state.value.phase == Phase.INCOMING_RINGING) it.answer() else answerWhenReady = true }
    }

    override fun decline() {
        if (early) return onEarly?.invoke(false) ?: Unit
        run { it.decline() }
    }

    override fun hangUp() {
        if (early) return onEarly?.invoke(false) ?: Unit
        run { it.hangUp() }
    }

    override fun setMic(on: Boolean) = run { it.setMic(on) }
    override fun setCamera(on: Boolean) = run { it.setCamera(on) }
    override fun flipCamera() = run { it.flipCamera() }
    override fun setBlur(on: Boolean) = run { it.setBlur(on) }
    override fun startScreenShare() = run { it.startScreenShare() }
    override fun stopScreenShare() = run { it.stopScreenShare() }
    override fun setCaptions(on: Boolean) = run { it.setCaptions(on) }
    override fun setTranslation(on: Boolean) = run { it.setTranslation(on) }
    override fun setTranscript(on: Boolean) = run { it.setTranscript(on) }
    override fun answerTranscript(allow: Boolean) = run { it.answerTranscript(allow) }
    override fun refuseCaptions(refuse: Boolean) = run { it.refuseCaptions(refuse) }
    override fun setAudioOnly(on: Boolean) = run { it.setAudioOnly(on) }
    override fun keepCall() = run { it.keepCall() }
    override fun activity() = run { it.activity() }
    override fun askPointer() = run { it.askPointer() }
    override fun answerPointer(allow: Boolean) = run { it.answerPointer(allow) }
    override fun point(x: Double, y: Double, tap: Boolean) = run { it.point(x, y, tap) }
    override fun stopPointer() = run { it.stopPointer() }
    override fun setRoute(route: Route) = run { it.setRoute(route) }
    override fun addSomeone() = run { it.addSomeone() }
    override fun open() = run { it.open() }

    /** The phone's network changed (the service watches it). */
    fun networkChanged() = run { it.networkChanged() }

    // ---- the pictures (calls/ui CallVideo) ----

    private var renderers: Pair<SurfaceViewRenderer, SurfaceViewRenderer>? = null
    private var places: Pair<ViewGroup, ViewGroup>? = null
    /** The tracks each renderer draws: (the big one's, the small one's). */
    private var shownTracks: Pair<VideoTrack?, VideoTrack?> = null to null
    /** The media's latest pictures (calls/service CallVideo, not the screen's interface of that name). */
    private var pictures: com.essiarab.enigmals.service.CallVideo? = null
    private var swapped = false
    private var videoScope: CoroutineScope? = null

    override fun bindVideo(remote: ViewGroup?, local: ViewGroup?) {
        unbind()
        // The screen may come before the engine's media (a ring shows at once, its session a moment
        // later): its places are kept and filled when the media come (attach)
        places = if (remote != null && local != null) remote to local else null
        // A screen that goes takes its swap with it: the next one starts with the other side big
        if (places == null) swapped = false
        val callMedia = media ?: return
        if (remote == null || local == null) return
        val egl = callMedia.video.value.egl
        val far = SurfaceViewRenderer(remote.context).apply {
            init(egl, null)
            // A shared screen is shown whole, never cropped (9.3)
            setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FIT)
        }
        val near = SurfaceViewRenderer(local.context).apply {
            init(egl, null)
            setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FILL)
            setZOrderMediaOverlay(true)
        }
        remote.addView(far, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        local.addView(near, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        renderers = far to near
        videoScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).also { s ->
            s.launch {
                callMedia.video.collect { pictures ->
                    this@EngineHandle.pictures = pictures
                    feed()
                }
            }
        }
    }

    override fun swapVideo(swapped: Boolean) {
        if (this.swapped == swapped) return
        this.swapped = swapped
        feed()
    }

    /**
     * Each renderer draws its picture: the other side's big and this side's small, or swapped. A
     * track moved from one renderer to the other is added to the new one before it leaves the old.
     */
    private fun feed() {
        val (far, near) = renderers ?: return
        val now = pictures ?: return
        val big = if (swapped) now.local else now.remote
        val small = if (swapped) now.remote else now.local
        val (onFar, onNear) = shownTracks
        if (onFar !== big) {
            big?.addSink(far)
            runCatching { onFar?.removeSink(far) }
        }
        if (onNear !== small) {
            small?.addSink(near)
            runCatching { onNear?.removeSink(near) }
        }
        shownTracks = big to small
        // This side's picture is mirrored only for the front camera, wherever it is drawn; its own
        // picture big fills the screen as the small one did, the other side's stays whole
        far.setMirror(swapped && now.mirrorLocal)
        near.setMirror(!swapped && now.mirrorLocal)
        far.setScalingType(if (swapped) RendererCommon.ScalingType.SCALE_ASPECT_FILL else RendererCommon.ScalingType.SCALE_ASPECT_FIT)
        near.setScalingType(if (swapped) RendererCommon.ScalingType.SCALE_ASPECT_FIT else RendererCommon.ScalingType.SCALE_ASPECT_FILL)
    }

    private fun unbind() {
        videoScope?.cancel()
        videoScope = null
        val (far, near) = renderers ?: return
        val (remote, local) = shownTracks
        runCatching { remote?.removeSink(far) }
        runCatching { local?.removeSink(near) }
        shownTracks = null to null
        (far.parent as? ViewGroup)?.removeView(far)
        (near.parent as? ViewGroup)?.removeView(near)
        far.release()
        near.release()
        renderers = null
    }

    companion object {
        /** Whether this engine (null: none runs yet) knows no call yet: it was told no ring and placed none. */
        fun beforeCall(engine: CallEngineApi?): Boolean = engine?.state?.value?.let { it.phase == Phase.IDLE && it.endReason == null } ?: true
    }
}
