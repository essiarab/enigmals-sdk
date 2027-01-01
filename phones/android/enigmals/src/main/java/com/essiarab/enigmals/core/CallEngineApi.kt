package com.essiarab.enigmals.core

import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow

/*
 * The engine's interface of call protocol 2 (docs/design/call-protocol.md, section 6), in Kotlin:
 * what the Android call screens (calls/ui) read and command. The engine (CallEngine, run by
 * calls/service/CallService) is its implementation; a screen built apart runs on a fake of it. Pure
 * Kotlin, no Android: the names follow the contract, the wire values are the web's
 * (states/calls.js).
 */

/** The phases of a call (`CALL_PHASES`). */
enum class Phase(val wire: String) {
    IDLE("idle"),
    INCOMING_RINGING("incomingRinging"),
    OUTGOING_OPENING("outgoingOpening"),
    OUTGOING_RINGING("outgoingRinging"),
    CONNECTING("connecting"),
    IN_CALL("inCall"),
    RECONNECTING("reconnecting"),
    ENDED("ended"),
}

/** Why a call ended (`END_REASONS`), and the shell's own `answered-elsewhere`. */
enum class EndReason(val wire: String) {
    HANG_UP("hang-up"),
    INACTIVE("inactive"),
    RELAY_LIMIT("relay-limit"),
    CONNECTION_LOST("connection-lost"),
    MEDIA_FAILED("media-failed"),
    CONNECT_FAILED("connect-failed"),
    NO_PATH("no-path"),
    HUNG_UP("hung-up"),
    DECLINED("declined"),
    NO_ANSWER("no-answer"),
    BUSY("busy"),
    REFUSED("refused"),
    MOVED("moved"),
    NO_MEDIA("no-media"),
    CANCELLED("cancelled"),
    LEFT("left"),
    ANSWERED_ELSEWHERE("answered-elsewhere");

    companion object {
        /** The reason a wire value names, or null. */
        fun of(wire: String?): EndReason? = entries.firstOrNull { it.wire == wire }
    }
}

/** Voice or video, as rung (`media`: the wire's `audio` is voice). */
enum class Media(val wire: String) {
    VOICE("audio"),
    VIDEO("video");

    companion object {
        fun of(wire: String?): Media = if (wire == "video") VIDEO else VOICE
    }
}

/** Where the call's sound goes (native only; Core-Telecom's endpoints). */
enum class Route { EARPIECE, SPEAKER, BLUETOOTH, WIRED }

/** The other side: an account (an opaque id) or a call link's guest (told by the events' `guest`, never by its id). */
data class Peer(val id: String, val name: String, val image: String? = null, val guest: Boolean = false)

/** The other side's microphone, camera and screen, from `call-media`. */
data class PeerMedia(
    val mic: Boolean = true,
    val camera: Boolean = false,
    val screen: Boolean = false,
    val away: Boolean = false,
    val hold: Boolean = false,
)

/**
 * One caption line: one's own (`mine`) or the other side's, with its translation when one came.
 * `from`: who spoke it (the line's `from`, the server's word); null for one's own.
 */
data class CaptionLine(
    val mine: Boolean,
    val from: String?,
    val name: String,
    val text: String,
    val translation: String? = null,
    /** The line's id where it has one (a line made on a phone, on-device-ai.md 5.3), to place its translation. */
    val id: String? = null,
    /** The language it was spoken in (a BCP 47 tag), where it is known. */
    val lang: String? = null,
)

/** The captions of the call (`useLiveTranscript`). `peerStatus`: null, `unsupported` or `stopped`. */
data class Captions(
    val shown: Boolean = false,
    val othersShowing: Boolean = false,
    val translation: Boolean = false,
    val lines: List<CaptionLine> = emptyList(),
    val peerStatus: String? = null,
)

/** A notice the call screen MUST show while it holds (call-protocol.md, section 6). */
sealed interface Notice {
    /** This side or the other reads captions. */
    data object CaptionsOn : Notice

    /**
     * A standing notice of the host's about the other side (`call-notice`, `call-state`'s `notices`):
     * the code `assistant` is worded by the kit ("uses an AI assistant in this call"), any other code
     * by the host's [text], shown as plain text.
     */
    data class Standing(val from: String, val code: String, val text: String?) : Notice

    /** The call's relayed time reached its limit's `warnS`: `minutesLeft` to its `limitS`. */
    data class RelayWarning(val minutesLeft: Int) : Notice

    /** "Are you still there?": the call ends in `secondsLeft` unless `keepCall()`. */
    data class Inactivity(val secondsLeft: Int) : Notice

    /** The other side's app went to the background (a phone's web). */
    data object PeerAway : Notice

    /** The other side's phone holds the call (a GSM call). */
    data object PeerOnHold : Notice
}

/** A place on the shared picture, 0…1 both ways. */
data class Point(val x: Double, val y: Double)

/** The pointer on a shared screen: asked (by this side), allowed (by the sharer), theirs. */
data class PointerState(val asked: Boolean = false, val allowed: Boolean = false, val theirs: Point? = null)

/** One person of the meeting a call grew into. */
data class MeetingPerson(val userId: String, val name: String, val state: String)

/**
 * The call grew into a meeting (3.6): `callId` is the meeting's own id; `waitingForPage`: state C of
 * app-shell-calls.md 9.6; `addedBy`: who added someone (`meeting-upgraded`'s `from`).
 */
data class Meeting(val callId: String, val people: List<MeetingPerson>, val waitingForPage: Boolean, val addedBy: String? = null)

/** The engine's state, read and observed by the call screens. */
data class CallState(
    val phase: Phase = Phase.IDLE,
    val endReason: EndReason? = null,
    val callId: String? = null,
    val peer: Peer? = null,
    val media: Media = Media.VOICE,
    /** When the call was answered (ms since 1970), for the clock. */
    val since: Long? = null,
    val mic: Boolean = true,
    val camera: Boolean = false,
    val screen: Boolean = false,
    val blur: Boolean = false,
    /** The system holds the call (a GSM call): no sound either way. */
    val held: Boolean = false,
    val peerMedia: PeerMedia = PeerMedia(),
    val audioOnly: Boolean = false,
    val audioOnlyAuto: Boolean = false,
    /** The path goes through a relay (true) or not (false); null until the connection's first reading. */
    val relayed: Boolean? = null,
    /** The call's relay limit, the host's numbers (call-protocol.md 4), or null: none. */
    val relayLimit: RelayLimit? = null,
    val captions: Captions = Captions(),
    val notices: List<Notice> = emptyList(),
    val pointer: PointerState = PointerState(),
    val route: Route? = null,
    val routes: List<Route> = emptyList(),
    val meeting: Meeting? = null,
    /**
     * Whether the connection leads to the other person's own device (docs/design/e2ee.md 4.1.2): VERIFIED while each
     * description it took was signed by one; UNCHECKED: not signed, or not checked (a screen then says nothing of it);
     * REFUSED: one was signed by nobody of theirs, and the call was ended for it (CONNECT_FAILED), which a screen says;
     * null: nothing taken yet, or an app whose person has no keys.
     */
    val security: CallSecurity? = null,
    /** AI on the phone in this call (captions made here, the transcript's question and marks): CallAi.kt. */
    val ai: AiCallState = AiCallState(),
)

/** What happens besides the state's changes. */
sealed interface EngineEvent {
    data class Ringing(val peer: Peer, val media: Media) : EngineEvent

    data class Ended(val reason: EndReason) : EngineEvent

    /** The ring here is over because another device took it (`answered`) or declined it. */
    data class RingOverElsewhere(val answered: Boolean) : EngineEvent

    data class NoticeShown(val notice: Notice) : EngineEvent

    data class CaptionLineArrived(val line: CaptionLine) : EngineEvent

    /** The viewer of this side's shared screen asks to point. */
    data object PointerAsked : EngineEvent
}

/**
 * The engine's commands (call-protocol.md, section 6). Every command is safe at any phase: one that
 * does not apply does nothing.
 */
interface CallEngineApi {
    val state: StateFlow<CallState>
    val events: SharedFlow<EngineEvent>

    fun start(peer: Peer, media: Media)
    fun answer()
    fun decline()
    fun hangUp()
    fun setMic(on: Boolean)
    fun setCamera(on: Boolean)
    fun flipCamera()
    fun setBlur(on: Boolean)

    /** Android: the screen asks the person (MediaProjection) first and hands the consent to the service. */
    fun startScreenShare()
    fun stopScreenShare()
    fun setCaptions(on: Boolean)
    fun setTranslation(on: Boolean)

    /** Keeps a transcript of this call on this phone, or stops (on-device-ai.md 6.2): everyone else is asked. */
    fun setTranscript(on: Boolean) = Unit

    /** This person's answer to the other side's transcript; no answer is no. */
    fun answerTranscript(allow: Boolean) = Unit

    /** This person refuses captions of their own speech, or takes it back (the owner's answer 6). */
    fun refuseCaptions(refuse: Boolean) = Unit
    fun setAudioOnly(on: Boolean)
    fun keepCall()

    /** The person touched the call screen: someone is there (the rule of five silent minutes). */
    fun activity() = Unit
    fun askPointer()
    fun answerPointer(allow: Boolean)
    fun point(x: Double, y: Double, tap: Boolean)

    /** Stops pointing on the other side's screen (`{ t: "stop" }`). */
    fun stopPointer()
    fun setRoute(route: Route)

    /** Hands the call to the page with Add someone open (app-shell-calls.md 9.6 A). */
    fun addSomeone()

    /**
     * Asks the app to open the call's target (`open(target)`): the meeting it grew into, else its
     * conversation by the host's locator, else the call by its peer. The kit makes no path.
     */
    fun open()
}
