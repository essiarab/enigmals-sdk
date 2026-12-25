package com.essiarab.enigmals.core

import org.json.JSONObject

/*
 * What the engine (CallEngine) needs from the phone, as interfaces: the signalling socket, the
 * peer connection, the clock, the speech route and the app around it. calls/service gives the
 * real ones (OkHttp Socket.IO, WebRTC, Android's Handler, OkHttp); the JVM tests give fakes and
 * replay the protocol's fixtures through them. Every call into the engine, and every callback
 * below, runs on the engine's one thread (calls/service posts WebRTC's and OkHttp's onto it).
 */

/** The signalling socket (Socket.IO, the site's main namespace). */
interface Signal {
    /** The socket's id while it is connected (the lock's `sid` names it), else null. */
    val sid: String?

    /** Sends an event; `ack` gets the server's acknowledgement (null when it answers none). */
    fun emit(event: String, data: JSONObject, ack: ((JSONObject?) -> Unit)? = null)
}

/** A session description (`{ type, sdp }`). */
data class Sdp(val type: String, val sdp: String) {
    fun toJson(): JSONObject = JSONObject().put("type", type).put("sdp", sdp)

    companion object {
        /** A description of the wire's shape, or null. */
        fun of(json: JSONObject?): Sdp? {
            val type = json?.optString("type").orEmpty()
            if (type !in setOf("offer", "answer", "pranswer", "rollback")) return null
            return Sdp(type, json?.optString("sdp").orEmpty())
        }
    }
}

/** An ICE candidate (`{ candidate, sdpMid, sdpMLineIndex }`). */
data class Candidate(val candidate: String, val sdpMid: String?, val sdpMLineIndex: Int?) {
    fun toJson(): JSONObject = JSONObject().put("candidate", candidate)
        .put("sdpMid", sdpMid ?: JSONObject.NULL).put("sdpMLineIndex", sdpMLineIndex ?: JSONObject.NULL)

    companion object {
        fun of(json: JSONObject?): Candidate? {
            val text = json?.optString("candidate") ?: return null
            if (text.isEmpty() || text.length > 5000) return null
            val mid = if (json.isNull("sdpMid")) null else json.optString("sdpMid")
            val index = if (json.has("sdpMLineIndex") && !json.isNull("sdpMLineIndex")) json.optInt("sdpMLineIndex") else null
            return Candidate(text, mid, index)
        }
    }
}

/** What the video sender carries: nothing, the camera (front or back) or the shared screen. */
enum class VideoSource { NONE, CAMERA, SCREEN }

/** A reading of the connection's stats (the call rules, the relay meter). */
data class Stats(
    /** The selected path goes through a TURN relay. */
    val relayed: Boolean,
    /** The microphone sent and the voices received, as measured ([Voices]). */
    val voices: List<VoiceStat> = emptyList(),
)

/** The connection's ICE state, as the fixtures' `link` says it. */
enum class LinkState { NEW, CHECKING, CONNECTED, DISCONNECTED, FAILED, CLOSED }

/** What a peer connection tells the engine. */
interface PeerListener {
    fun onCandidate(candidate: Candidate)
    fun onLink(state: LinkState)

    /** A message on the pointer's data channel (`<tenant>-pointer`, id 7). */
    fun onPointer(message: String)

    /** A message on the call's data channel (`<tenant>-data`, id 8: AI's lines, on-device-ai.md 5.3). */
    fun onData(message: String) = Unit

    /** The call's data channel opened. */
    fun onDataOpen() = Unit
}

/**
 * One peer connection of the call: an audio and a video transceiver both `sendrecv`, the pointer's
 * negotiated data channel (id 7), the senders holding no track until told (call-protocol.md 5).
 * Each async step answers through its callback, on the engine's thread.
 */
interface PeerPort {
    fun createOffer(iceRestart: Boolean, done: (Sdp?) -> Unit)
    fun createAnswer(done: (Sdp?) -> Unit)
    fun setLocal(sdp: Sdp, done: (Boolean) -> Unit)
    fun setRemote(sdp: Sdp, done: (Boolean) -> Unit)
    fun addCandidate(candidate: Candidate)

    /** The microphone on (or off) the audio sender. */
    fun sendAudio(on: Boolean)

    /** What the video sender carries (a `replaceTrack`, never a renegotiation). */
    fun sendVideo(source: VideoSource)

    /** Plays the other side's sound or not (hold). */
    fun playAudio(on: Boolean)

    /** The codec the call's video prefers (`vp9` or `h264`), put first before an offer or answer. */
    fun preferVideoCodec(codec: String)

    /** A `call-video` step of the other side's watchdog: `keyframe`, `lower`, `raise`. */
    fun videoStep(step: String)

    /** The path goes through a relay (TURN) or not: the picture capped as the web caps it ([VideoCap]). */
    fun relayCap(relayed: Boolean)

    /**
     * Relay candidates only (relay first, the start rule), or every path again: takes effect at the
     * connection's next gathering (its first, or an ICE restart).
     */
    fun setRelayOnly(on: Boolean)

    /** Other STUN and relay servers, from the connection's next gathering on (an ICE restart). */
    fun setServers(servers: List<IceServer>) = Unit
    fun sendPointer(message: String)

    /** A message on the call's data channel (`<tenant>-data`, id 8), dropped while it is not open. */
    fun sendData(message: String) = Unit
    fun stats(done: (Stats) -> Unit)
    fun close()
}

/** Makes the call's peer connections, with the call's ICE servers. */
fun interface PeerFactory {
    fun create(listener: PeerListener): PeerPort
}

/** A pending timer; cancelling one that ran does nothing. */
fun interface Cancellable {
    fun cancel()
}

/** The engine's clock and timers (a Handler on the phone, a fake clock in the tests). */
interface Clock {
    fun now(): Long
    fun schedule(delayMs: Long, task: () -> Unit): Cancellable
}

/** The server's speech route (`POST /api/calls/speech/:peerId?lang=`). */
fun interface SpeechPort {
    /** Sends one piece of 16 kHz 16-bit mono PCM; `done` gets the text, or the failure's HTTP status. */
    fun recognise(peerId: String, pcm: ByteArray, done: (SpeechResult) -> Unit)
}

/** The answer of the speech route. */
sealed interface SpeechResult {
    data class Text(val text: String) : SpeechResult

    data class Failed(val status: Int) : SpeechResult
}

/** The app around the engine: the page, the screen share's consent, the phone's foreground. */
interface Host {
    /** The app is on screen (the camera may run; Android 14 refuses it in the background). */
    val foreground: Boolean

    /** A display name for an account the engine has none for. */
    fun nameOf(peerId: String): String?

    /** Opens a target in the app (a conversation by the host's locator, a meeting, a call by its peer): the app decides where. */
    fun open(target: OpenTarget)

    /** The screen share needs the person's consent (MediaProjection) and the service's type. */
    fun askScreenShare()

    /** The camera's lens: front or back. */
    fun flipCamera()

    /** Background blur on the camera's frames. */
    fun setBlur(on: Boolean)

    /** The audio route (Core-Telecom's endpoints). */
    fun setRoute(route: Route)

    /** The Recents handle resolved to the person to call back, or null (a guest, a block). */
    fun resolveHandle(handle: String, done: (Peer?) -> Unit)
}
