package com.essiarab.enigmals.callscreen

import com.essiarab.enigmals.callscreen.R
// The kit core's words (a ring's, shared with its notifications)
import com.essiarab.enigmals.R as KitR
import com.essiarab.enigmals.core.CallSecurity
import com.essiarab.enigmals.core.CallState
import com.essiarab.enigmals.core.CaptionLine
import com.essiarab.enigmals.core.EndReason
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.Notice
import com.essiarab.enigmals.core.Phase
import com.essiarab.enigmals.core.Route
import com.essiarab.enigmals.core.StandingNotices

/*
 * What the native call screen shows for an engine state, worked out apart from the views so the JVM
 * tests pin it: the words (as resource ids with their arguments, resolved by CallActivity in the
 * phone's language), which pictures and buttons show, and the notices the contract says a call screen
 * MUST show while they hold (call-protocol.md section 6: captions on, the host's standing notices,
 * the relay's limit, the inactivity prompt, the other side away or on hold).
 */

/**
 * A text of the screen: a string or a plural resource and its arguments (a count is passed as
 * `count`), or a host's own text (a standing notice's), shown as plain text.
 */
sealed interface ScreenText {
    data class Res(val id: Int, val args: List<Any> = emptyList()) : ScreenText
    data class Plural(val id: Int, val count: Int) : ScreenText
    data class Plain(val text: String) : ScreenText
}

/** The pointer's button on the other side's shared screen. */
enum class PointerUi { HIDDEN, ASK, WAITING, POINTING }

/**
 * The call's path, as the badge beside the other person's name shows it (a turtle for a relay, a
 * bolt for a direct path), with its label for a screen reader and its explanation sheet.
 */
enum class PathUi(val icon: Int, val label: Int, val title: Int, val body: Int) {
    RELAY(R.drawable.enigmals_ic_path_relay, R.string.enigmals_callPathRelayLabel, R.string.enigmals_callPathRelayTitle, R.string.enigmals_callPathRelayBody),
    DIRECT(R.drawable.enigmals_ic_path_direct, R.string.enigmals_callPathDirectLabel, R.string.enigmals_callPathDirectTitle, R.string.enigmals_callPathDirectBody),
}

/** The call grew into a meeting: waiting for the app (state C of app-shell-calls.md 9.6), or joining in the page (B). */
enum class GroupUi { WAITING, JOINING }

data class CallScreenSpec(
    val title: String,
    /** The line under the name; null while the clock shows instead. */
    val status: ScreenText?,
    /** The clock's start (ms since 1970) while the call runs. */
    val clockSince: Long?,
    val avatar: Boolean,
    val remoteVideo: Boolean,
    val localVideo: Boolean,
    val ringing: Boolean,
    val controls: Boolean,
    val notices: List<ScreenText>,
    val inactivitySeconds: Int?,
    val captions: List<String>,
    val captionNote: ScreenText?,
    /** The badge beside the other person's name: the call's path, none while it connects or is not known yet. */
    val path: PathUi?,
    /** The path's explanation says that the call is encrypted and its connection checked: only while it is (docs/design/e2ee.md 4.1.2). */
    val safe: Boolean,
    val pointer: PointerUi,
    val group: GroupUi?,
    /** Set once the call ended: said, then the screen closes. */
    val ended: ScreenText?,
    val video: Boolean,
    /**
     * The camera's button shows on: this side's camera sends its picture. In voice only it shows off
     * (no picture goes) and a tap turns the video back on for both sides (CallEngine.setCamera).
     */
    val cameraSends: Boolean,
    val canFlip: Boolean,
    val canBlur: Boolean,
    val canAddSomeone: Boolean,
    val routeChooser: Boolean,
    /**
     * The main row's third button: Flip camera while this side's camera sends, else the sound
     * output (a voice call, or the camera off); the other then sits in the More sheet.
     */
    val routeInMainRow: Boolean,
    /** A tap on the small picture swaps the two (both pictures show and nobody points). */
    val canSwap: Boolean,
    /** The other person's microphone is off: a small mark beside their name. */
    val peerMuted: Boolean,
    /**
     * The name, the clock and the buttons may go after a while without a touch (ControlsAutoHide):
     * the call runs with the other side's picture on the screen, and neither "Are you still there?"
     * nor this side's pointing (its taps go to the other side) is showing.
     */
    val controlsMayHide: Boolean,
    /**
     * AI on the phone (on-device-ai.md 6): the other side's transcript question, shown inline with
     * Allow and Don't allow, never in the way of the call's buttons and without a time limit; null
     * while nobody asks.
     */
    val transcriptQuestion: ScreenText?,
    /**
     * The More sheet offers "Keep a transcript": the app has AI on the phone and it is a two-person
     * call, or this person keeps one (its stop stays, also once the call grew into a meeting).
     */
    val aiControls: Boolean,
    /** The More sheet offers "Don't caption my voice" (every app: the owner's answer 6). */
    val refuseControl: Boolean,
    /**
     * The More sheet offers "Allow my words in their transcript": the other side keeps one and this
     * person answered, so the answer can be changed or taken back (the question is shown before that).
     */
    val answerControl: Boolean,
    /** This person's answer stands as a yes (the answer control shows on). */
    val allowingTheirs: Boolean,
    /** This person keeps a transcript (the sheet's button shows on). */
    val keepingTranscript: Boolean,
    /** This person refused captions of their voice (the sheet's button shows on). */
    val refusingCaptions: Boolean,
)

object CallScreenModel {
    /** Caption lines kept on screen of each side (app-shell-calls.md 9.1). */
    const val LINES_PER_SIDE = 2

    /** The phases in which the two people talk (the buttons of a running call show). */
    private val LIVE = setOf(Phase.IN_CALL, Phase.RECONNECTING)
    private val ACTIVE = setOf(Phase.OUTGOING_OPENING, Phase.OUTGOING_RINGING, Phase.CONNECTING, Phase.IN_CALL, Phase.RECONNECTING)

    /**
     * [incoming]: this screen opened on a ring (a decline of one's own ring then closes silently,
     * where a caller is told "Your call was declined").
     */
    fun spec(state: CallState, incoming: Boolean, fallbackName: String, appName: String): CallScreenSpec {
        val name = state.peer?.name?.takeIf { it.isNotBlank() } ?: fallbackName
        val live = state.phase in LIVE
        val video = state.media == Media.VIDEO || state.camera || state.peerMedia.camera || state.peerMedia.screen
        val remoteVideo = live && !state.audioOnly && !state.peerMedia.hold && (state.peerMedia.camera || state.peerMedia.screen)
        val localVideo = state.phase in ACTIVE && (state.screen || (state.camera && !state.audioOnly))
        val inactivity = state.notices.filterIsInstance<Notice.Inactivity>().firstOrNull()
        return CallScreenSpec(
            title = name,
            status = status(state, name, appName),
            clockSince = if (live && state.phase == Phase.IN_CALL) state.since else null,
            avatar = !remoteVideo,
            remoteVideo = remoteVideo,
            localVideo = localVideo,
            ringing = state.phase == Phase.INCOMING_RINGING,
            controls = state.phase in ACTIVE,
            notices = if (live) notices(state, name, appName) else emptyList(),
            inactivitySeconds = inactivity?.secondsLeft?.takeIf { live },
            captions = if (live && state.captions.shown) captionLines(state.captions.lines, state.captions.translation) else emptyList(),
            captionNote = if (live && state.captions.shown) captionNote(state, name) else null,
            path = if (state.phase == Phase.IN_CALL) state.relayed?.let { if (it) PathUi.RELAY else PathUi.DIRECT } else null,
            safe = live && state.meeting == null && state.security == CallSecurity.VERIFIED,
            pointer = pointer(state),
            group = state.meeting?.let { if (it.waitingForPage) GroupUi.WAITING else GroupUi.JOINING },
            ended = if (state.phase == Phase.ENDED) ended(state, incoming, name) else null,
            video = video,
            cameraSends = state.camera && !state.audioOnly,
            canFlip = state.camera && !state.screen,
            canBlur = state.camera && !state.screen,
            canAddSomeone = live && state.peer?.guest != true && state.meeting == null,
            routeChooser = state.routes.any { it == Route.BLUETOOTH || it == Route.WIRED },
            routeInMainRow = !(state.camera && !state.screen),
            canSwap = remoteVideo && localVideo && pointer(state) != PointerUi.POINTING,
            peerMuted = live && !state.peerMedia.mic && !state.peerMedia.hold,
            controlsMayHide = state.phase == Phase.IN_CALL && remoteVideo && inactivity == null && pointer(state) != PointerUi.POINTING,
            transcriptQuestion = if (live && state.ai.asked) ScreenText.Res(R.string.enigmals_callTranscriptAsk, listOf(name, appName)) else null,
            aiControls = live && ((state.ai.available && state.meeting == null) || ME in state.ai.keptBy),
            refuseControl = live && state.ai.consent,
            answerControl = live && state.ai.keptBy.any { it != ME } && state.ai.myAnswer != null,
            allowingTheirs = state.ai.myAnswer == true,
            keepingTranscript = ME in state.ai.keptBy,
            refusingCaptions = state.ai.refusing,
        )
    }

    /** This person in the call's AI state (CallEngine.ME). */
    private const val ME = "me"

    private fun status(state: CallState, name: String, appName: String): ScreenText? = when (state.phase) {
        Phase.INCOMING_RINGING -> when {
            state.peer?.guest == true && state.media == Media.VIDEO -> ScreenText.Res(KitR.string.enigmals_callGuestVideo)
            state.peer?.guest == true -> ScreenText.Res(KitR.string.enigmals_callGuestAudio)
            // "<app> video call", "<app> voice call"
            state.media == Media.VIDEO -> ScreenText.Res(R.string.enigmals_callVideoLabel, listOf(appName))
            else -> ScreenText.Res(R.string.enigmals_callVoiceLabel, listOf(appName))
        }
        Phase.OUTGOING_OPENING -> ScreenText.Res(R.string.enigmals_callCalling)
        Phase.OUTGOING_RINGING -> ScreenText.Res(R.string.enigmals_callRingingTo, listOf(name))
        Phase.CONNECTING -> ScreenText.Res(R.string.enigmals_callConnectingTo, listOf(name))
        Phase.RECONNECTING -> ScreenText.Res(R.string.enigmals_callReconnectingTo, listOf(name))
        Phase.IN_CALL -> when {
            state.meeting != null -> ScreenText.Res(R.string.enigmals_callGroupTitle)
            state.since == null -> ScreenText.Res(R.string.enigmals_callConnectingTo, listOf(name))
            else -> null
        }
        Phase.IDLE, Phase.ENDED -> null
    }

    /** The notices, the contract's first (they MUST show), then what the screen adds. */
    private fun notices(state: CallState, name: String, appName: String): List<ScreenText> {
        val out = mutableListOf<ScreenText>()
        val ai = state.ai
        for (notice in state.notices) {
            when (notice) {
                // With AI on the phone the notice says where captions are made (6.1): here, or on the other side's device
                Notice.CaptionsOn -> out += when {
                    !ai.available -> ScreenText.Res(R.string.enigmals_callCaptionsOn)
                    state.captions.shown -> ScreenText.Res(R.string.enigmals_callCaptionsOnDevice)
                    ai.peerOnDevice -> ScreenText.Res(R.string.enigmals_callCaptionsReadBy, listOf(name))
                    else -> ScreenText.Res(R.string.enigmals_callCaptionsOn)
                }
                // The one code the kit words itself; any other in its host's text, as text
                is Notice.Standing -> out += if (notice.code == StandingNotices.ASSISTANT) {
                    ScreenText.Res(R.string.enigmals_callAssistantDetail, listOf(name))
                } else {
                    ScreenText.Plain(notice.text.orEmpty())
                }
                is Notice.RelayWarning -> out += ScreenText.Plural(R.plurals.enigmals_callRelayLimit, notice.minutesLeft)
                Notice.PeerAway -> out += ScreenText.Res(R.string.enigmals_callPeerAway, listOf(name))
                Notice.PeerOnHold -> out += ScreenText.Res(R.string.enigmals_callPeerOnHold, listOf(name))
                is Notice.Inactivity -> Unit // its own prompt, with "I am still here"
            }
        }
        // A kept transcript is a standing mark on every screen while it lasts (6.2)
        if (ME in ai.keptBy) out += ScreenText.Res(R.string.enigmals_callTranscriptKeptByMe)
        if (ai.keptBy.any { it != ME }) out += ScreenText.Res(R.string.enigmals_callTranscriptKeptBy, listOf(name))
        if (ai.refusing) out += ScreenText.Res(R.string.enigmals_callCaptionsRefusing)
        if (ai.transcriptError != null) out += ScreenText.Res(R.string.enigmals_callTranscriptFailed)
        if (state.held) out += ScreenText.Res(R.string.enigmals_callOnHold, listOf(appName))
        if (state.screen) out += ScreenText.Res(R.string.enigmals_callSharing, listOf(name))
        if (state.audioOnlyAuto) out += ScreenText.Res(R.string.enigmals_callAudioOnlyAuto)
        else if (state.audioOnly) out += ScreenText.Res(R.string.enigmals_callAudioOnlyOn)
        if (!state.peerMedia.mic && !state.peerMedia.hold) out += ScreenText.Res(R.string.enigmals_callPeerMuted, listOf(name))
        return out
    }

    /** The last lines of each side, in the order they were said; a translation in place of its line when asked. */
    fun captionLines(lines: List<CaptionLine>, translated: Boolean): List<String> {
        val keep = HashSet<Int>()
        for (mine in listOf(true, false)) {
            lines.indices.filter { lines[it].mine == mine }.takeLast(LINES_PER_SIDE).forEach { keep += it }
        }
        return lines.indices.filter { it in keep }.map {
            val line = lines[it]
            val text = if (translated) line.translation ?: line.text else line.text
            "${line.name}: $text"
        }
    }

    private fun captionNote(state: CallState, name: String): ScreenText? = when {
        state.ai.available && state.ai.stopped == "thermal" -> ScreenText.Res(R.string.enigmals_callCaptionsStoppedHeat)
        state.ai.available && state.ai.peerRefused -> ScreenText.Res(R.string.enigmals_callCaptionsRefusedBy, listOf(name))
        state.ai.available && state.captions.peerStatus != null -> state.ai.peerLanguage
            ?.let { ScreenText.Res(R.string.enigmals_callCaptionsOffLanguage, listOf(languageName(it))) }
            ?: ScreenText.Res(R.string.enigmals_callCaptionsOffDevice)
        state.captions.peerStatus != null -> ScreenText.Res(R.string.enigmals_callPeerCaptionsOff, listOf(name))
        state.ai.available && state.captions.translation && state.ai.translationOff -> ScreenText.Res(R.string.enigmals_callTranslationOff)
        state.captions.lines.isEmpty() -> ScreenText.Res(R.string.enigmals_callCaptionsEmpty)
        else -> null
    }

    /** A language's name in the phone's language (`fi` → "Finnish", "finnois", "suomi"). */
    fun languageName(tag: String, locale: java.util.Locale = java.util.Locale.getDefault()): String =
        java.util.Locale.forLanguageTag(tag).getDisplayLanguage(locale).ifEmpty { tag }

    private fun pointer(state: CallState): PointerUi = when {
        state.phase != Phase.IN_CALL || !state.peerMedia.screen -> PointerUi.HIDDEN
        state.pointer.allowed -> PointerUi.POINTING
        state.pointer.asked -> PointerUi.WAITING
        else -> PointerUi.ASK
    }

    /** A call that was stopped because its connection led to nobody of the other person's says that; any other, its reason. */
    private fun ended(state: CallState, incoming: Boolean, name: String): ScreenText? =
        if (state.security == CallSecurity.REFUSED && state.endReason == EndReason.CONNECT_FAILED) ScreenText.Res(R.string.enigmals_callEndedUnsafe) else endText(state.endReason, incoming, name)

    /** What an ended call says; null closes the screen at once (one's own decline, an empty end). */
    fun endText(reason: EndReason?, incoming: Boolean, name: String): ScreenText? = when (reason) {
        null, EndReason.HANG_UP, EndReason.HUNG_UP, EndReason.LEFT, EndReason.CANCELLED -> ScreenText.Res(R.string.enigmals_callEndedPlain)
        EndReason.DECLINED -> if (incoming) null else ScreenText.Res(R.string.enigmals_callDeclinedByPeer)
        EndReason.NO_ANSWER -> ScreenText.Res(R.string.enigmals_callNoAnswer)
        EndReason.BUSY -> ScreenText.Res(R.string.enigmals_callBusy)
        EndReason.REFUSED -> ScreenText.Res(R.string.enigmals_callRefused)
        EndReason.MOVED -> ScreenText.Res(R.string.enigmals_callMoved)
        EndReason.ANSWERED_ELSEWHERE -> ScreenText.Res(R.string.enigmals_callAnsweredElsewhere)
        EndReason.INACTIVE -> ScreenText.Res(R.string.enigmals_callEndedInactive)
        EndReason.RELAY_LIMIT -> ScreenText.Res(R.string.enigmals_callEndedRelayLimit)
        EndReason.CONNECTION_LOST -> ScreenText.Res(R.string.enigmals_callConnectionLost)
        EndReason.NO_PATH -> ScreenText.Res(R.string.enigmals_callNoPath)
        EndReason.CONNECT_FAILED -> ScreenText.Res(R.string.enigmals_callEndedConnectFailed, listOf(name))
        EndReason.MEDIA_FAILED -> ScreenText.Res(R.string.enigmals_callEndedMediaFailed, listOf(name))
        EndReason.NO_MEDIA -> ScreenText.Res(R.string.enigmals_callAcceptFailed)
    }
}
