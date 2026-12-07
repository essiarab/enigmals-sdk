package com.essiarab.enigmals.callscreen

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import com.essiarab.enigmals.core.CallEngineApi
import com.essiarab.enigmals.core.CallState
import com.essiarab.enigmals.core.CaptionLine
import com.essiarab.enigmals.core.Captions
import com.essiarab.enigmals.core.EndReason
import com.essiarab.enigmals.core.EngineEvent
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.Meeting
import com.essiarab.enigmals.core.MeetingPerson
import com.essiarab.enigmals.core.Notice
import com.essiarab.enigmals.core.Peer
import com.essiarab.enigmals.core.PeerMedia
import com.essiarab.enigmals.core.Phase
import com.essiarab.enigmals.core.PointerState
import com.essiarab.enigmals.core.Route
import com.essiarab.enigmals.core.StandingNotices
import com.essiarab.enigmals.media.CameraLoopback
import com.essiarab.enigmals.ui.CallVideo
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The engine's interface (CallEngineApi) with a script of state changes and no call behind it: the
 * call screen is built, tried and photographed on it before the real engine runs (call-protocol.md
 * section 6, "A fake engine for the screens"). Reached only from a debug build
 * (`adb shell am start -n <the app's package>/com.essiarab.enigmals.callscreen.CallActivity --es fake <scenario>`); a release
 * never names it. Every person and line here is made up. The commands answer as an engine would, so
 * the buttons can be tried: Answer connects, the switches switch, Hang up ends.
 *
 * Scenario `blur` shows the phone's own front camera through the background blur (calls/media) in
 * both places, to see the blur run on a phone or an emulator.
 */
class FakeCallEngine private constructor(private val context: Context, start: CallState, private val camera: Boolean) : CallEngineApi, CallVideo {
    private val flow = MutableStateFlow(start)
    private val main = Handler(Looper.getMainLooper())
    private var loopback: CameraLoopback? = null
    override val state: StateFlow<CallState> = flow
    override val events: SharedFlow<EngineEvent> = MutableSharedFlow()

    private fun update(change: (CallState) -> CallState) {
        flow.value = change(flow.value)
    }

    private fun later(ms: Long, change: (CallState) -> CallState) {
        main.postDelayed({ update(change) }, ms)
    }

    fun stop() {
        main.removeCallbacksAndMessages(null)
        loopback?.release()
        loopback = null
    }

    override fun bindVideo(remote: ViewGroup?, local: ViewGroup?) {
        remote?.removeAllViews()
        local?.removeAllViews()
        if (remote == null || local == null) return
        if (camera) {
            loopback = CameraLoopback(context, remote, local).also { it.setBlur(flow.value.blur) }
            return
        }
        // A made-up picture of the other side: a soft gradient where their camera would be
        remote.addView(View(context).apply {
            background = GradientDrawable(GradientDrawable.Orientation.TL_BR, intArrayOf(0xff3b4a6b.toInt(), 0xff1b2233.toInt(), 0xff6b4a3b.toInt()))
        })
        local.addView(View(context).apply {
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(0xff5a6b4a.toInt(), 0xff2b3322.toInt()))
        })
    }

    override fun start(peer: Peer, media: Media) = update { it.copy(phase = Phase.OUTGOING_RINGING, peer = peer, media = media) }

    override fun answer() {
        update { it.copy(phase = Phase.CONNECTING, camera = it.media == Media.VIDEO) }
        later(800) { it.copy(phase = Phase.IN_CALL, since = System.currentTimeMillis(), peerMedia = it.peerMedia.copy(camera = it.media == Media.VIDEO)) }
    }

    override fun decline() = update { it.copy(phase = Phase.ENDED, endReason = EndReason.DECLINED) }
    override fun hangUp() = update { it.copy(phase = Phase.ENDED, endReason = EndReason.HANG_UP) }
    override fun setMic(on: Boolean) = update { it.copy(mic = on) }
    // As the engine: the camera turned on in voice only brings the pictures back
    override fun setCamera(on: Boolean) = update { it.copy(camera = on, blur = it.blur && on, audioOnly = it.audioOnly && !on, audioOnlyAuto = it.audioOnlyAuto && !on) }
    override fun flipCamera() = Unit
    override fun setBlur(on: Boolean) {
        loopback?.setBlur(on)
        update { it.copy(blur = on) }
    }

    override fun startScreenShare() = update { it.copy(screen = true, camera = false) }
    override fun stopScreenShare() = update { it.copy(screen = false) }
    override fun setCaptions(on: Boolean) = update {
        it.copy(captions = it.captions.copy(shown = on), notices = if (on) (it.notices - Notice.CaptionsOn) + Notice.CaptionsOn else it.notices - Notice.CaptionsOn)
    }

    override fun setTranslation(on: Boolean) = update { it.copy(captions = it.captions.copy(translation = on)) }
    override fun setAudioOnly(on: Boolean) = update { it.copy(audioOnly = on) }
    override fun keepCall() = update { s -> s.copy(notices = s.notices.filterNot { it is Notice.Inactivity }) }
    override fun askPointer() {
        update { it.copy(pointer = PointerState(asked = true)) }
        later(1500) { it.copy(pointer = PointerState(asked = true, allowed = true)) }
    }

    override fun answerPointer(allow: Boolean) = Unit
    override fun stopPointer() = update { it.copy(pointer = PointerState()) }
    override fun point(x: Double, y: Double, tap: Boolean) = Unit
    override fun setRoute(route: com.essiarab.enigmals.core.Route) = update { it.copy(route = route) }
    override fun addSomeone() = hangUp()
    override fun open() = update { it.copy(phase = Phase.ENDED, endReason = EndReason.MOVED) }

    companion object {
        const val EXTRA = "fake"

        private val PEER = Peer("sarah-example", "Sarah Example")
        private val LINES = listOf(
            CaptionLine(mine = false, from = PEER.id, name = "Sarah", text = "Could you tell me about your last project?", translation = null),
            CaptionLine(mine = true, from = null, name = "You", text = "Of course. I led a team of four on a booking app."),
            CaptionLine(mine = false, from = PEER.id, name = "Sarah", text = "How did you share the work between you?"),
        )

        /** The scenarios by name; an unknown name is a ringing video call. */
        fun scenario(context: Context, name: String): FakeCallEngine {
            val now = System.currentTimeMillis()
            val talking = CallState(
                phase = Phase.IN_CALL, callId = "fake-call", peer = PEER, media = Media.VOICE, since = now - 83_000,
                route = Route.EARPIECE, routes = listOf(Route.EARPIECE, Route.SPEAKER), relayed = false,
            )
            val video = talking.copy(media = Media.VIDEO, camera = true, peerMedia = PeerMedia(camera = true), route = Route.SPEAKER)
            val state = when (name) {
                "incoming-voice" -> CallState(phase = Phase.INCOMING_RINGING, peer = PEER, media = Media.VOICE)
                "outgoing" -> CallState(phase = Phase.OUTGOING_RINGING, peer = PEER, media = Media.VOICE, route = Route.EARPIECE, routes = talking.routes)
                "voice" -> talking.copy(
                    relayed = true,
                    captions = Captions(shown = true, lines = LINES),
                    notices = listOf(Notice.CaptionsOn, Notice.Standing(PEER.id, StandingNotices.ASSISTANT, null)),
                )
                "video" -> video
                "share" -> video.copy(peerMedia = PeerMedia(camera = false, screen = true))
                "group" -> talking.copy(meeting = Meeting("fake-call", listOf(MeetingPerson(PEER.id, PEER.name, "joined"), MeetingPerson("tom-example", "Tom Example", "invited")), waitingForPage = true, addedBy = PEER.id))
                "inactive" -> talking.copy(notices = listOf(Notice.Inactivity(42)))
                "hold" -> talking.copy(peerMedia = PeerMedia(mic = false, hold = true), notices = listOf(Notice.PeerOnHold))
                "bluetooth" -> talking.copy(route = Route.BLUETOOTH, routes = listOf(Route.EARPIECE, Route.SPEAKER, Route.BLUETOOTH))
                "ended" -> CallState(phase = Phase.OUTGOING_RINGING, peer = PEER, media = Media.VOICE)
                "blur" -> video.copy(blur = true)
                else -> CallState(phase = Phase.INCOMING_RINGING, peer = PEER, media = Media.VIDEO)
            }
            return FakeCallEngine(context.applicationContext, state, camera = name == "blur").also {
                if (name == "ended") it.later(2_500) { s -> s.copy(phase = Phase.ENDED, endReason = EndReason.NO_ANSWER) }
            }
        }
    }
}
