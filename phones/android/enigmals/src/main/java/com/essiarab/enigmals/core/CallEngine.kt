package com.essiarab.enigmals.core

import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToLong

/** What the engine says of itself. */
data class EngineConfig(
    /** The device's codec profile (never `apple` on Android). */
    val device: CodecProfile,
    /** `android` (`ios` on the iPhone): told on `call-user` and `answer-call` (phase 1's `app`). */
    val app: String = "android",
    /** The language the speech route is asked to hear (a BCP 47 tag). */
    val language: String = "en",
)

/**
 * The two-person call of call protocol 2 (docs/design/call-protocol.md) as a native shell runs it:
 * "another window of this person" to the server and to the other side. Pure Kotlin behind its ports
 * (Ports.kt): the signalling, the peer connection, the clock, the speech route and the app. Not
 * thread-safe: every method runs on the engine's one thread (calls/service/CallService). The JVM
 * tests replay the protocol's fixtures through it (src/test, CallProtocolFixturesTest).
 *
 * What it does, as the web's `chat/useCall.js` does: rings and answers early (ICE and DTLS up while
 * it rings, nothing sent before the answer), answers, places calls (`early: true`, the pointer's
 * channel, both sections), keeps the lock (`call-heartbeat`), restarts ICE from the side that placed
 * the call, ends a call whose connection is lost 10 s, follows media, quality, captions, the pointer
 * and the notices (the host's standing ones, the relay's limit of the host's numbers); and the
 * shell's own: hold (a GSM call), the Recents call-back, the hand-over to the page (9.6), the speech
 * route for captions. Ids are opaque: nothing reads their shape.
 */
class CallEngine(
    private val config: EngineConfig,
    private val socket: Signal,
    private val peers: PeerFactory,
    private val clock: Clock,
    private val speech: SpeechPort,
    private val host: Host,
    /** The microphone's feed of captions, turned on while they run. */
    val captionFeed: CaptionFeed = CaptionFeed(),
    /** This device's class from the reach sensor (none: every call starts as before the sensor). */
    private val reach: ReachPort? = null,
    /**
     * AI on the phone (:enigmals-ai, on-device-ai.md 5, 6): captions, their translation and the
     * transcript made here. With it the speech route is never used; without it a call has none.
     */
    private val ai: CallAiFactory? = null,
    /** The person's keys: offers and answers signed and checked (docs/design/e2ee.md 4.1.2). Without them every call is as before the signatures. */
    identity: CallIdentity? = null,
) : CallEngineApi {
    private val signed = identity?.let { SignedCalls(socket, it, clock, ::hear, ::refuse, ::foundLate) }

    /** What the engine sends goes in its order, its descriptions signed where the phone has the person's keys. */
    private val signal: Signal = signed ?: socket

    /** The description whose event is being heard now, for the connection that takes it ([take]). */
    private var hearing: Heard? = null

    /** The descriptions the current connection took that were not checked, and whether it took any. */
    private val doubted = HashSet<Heard>()
    private var taken = false

    /** Which call this is: a description of one that is over ends no other. */
    private var era = 0

    private val stateFlow = MutableStateFlow(CallState())
    private val eventFlow = MutableSharedFlow<EngineEvent>(extraBufferCapacity = 64)
    override val state: StateFlow<CallState> = stateFlow.asStateFlow()
    override val events: SharedFlow<EngineEvent> = eventFlow.asSharedFlow()
    private val s get() = stateFlow.value

    private var pc: PeerPort? = null
    // The servers of the session's last renewal ([renewServers]); null: those the factory was made with
    private var servers: List<IceServer>? = null
    private var placed = false
    private var answered = false
    private var joined = false
    private var remoteSet = false
    private val queued = ArrayList<Candidate>()
    private var earlyAnswer: Sdp? = null

    /** The other side's early answer this side (the caller) set while it rang. */
    private var theirEarly: String? = null

    /** This side's candidates of its current connection, sent again once the other side's answer is set. */
    private val localCandidates = ArrayList<Candidate>()

    /** A new connection this side offered (`fresh`), whose answer is still to come. */
    private var freshPending = false
    private var theirCodec: CodecProfile? = null
    private var use: String = "vp9"
    /** The session's call: its context (sent with `call-user`), its locator, its peer, its meeting. */
    private var session: SessionCall? = null
    private var cameraWanted = false
    private var pendingOffer: Sdp? = null
    private var qualityRev = 0
    private var captionsStopped = false
    private val pieces = ArrayDeque<Long>()
    private var pointerAskTimer: Cancellable? = null
    private var aiPart: CallAiPart? = null

    /** The call's AI and its peer, read from the audio threads ([aiAudio]). */
    @Volatile
    private var aiNow: CallAi? = null

    @Volatile
    private var aiPeer: String? = null

    /** This person's microphone is sent (the audio threads drop this phone's own voice while muted). */
    @Volatile
    private var aiMic = true
    private var lastPoint = 0L
    private var connectSince = 0L
    private var lostSince = 0L
    private var setupTold = false

    /** The connection is up (ICE connected), possibly while it still rang (an early answer). */
    private var linkUp = false
    private var timers = Timers()

    // ---- the start rule (call-protocol.md addendum "The reach sensor") ----
    /** The other side's class: the session's (a call this phone places), the ring's, `call-joined`'s. */
    private var theirReach: Reach? = null
    private var sessionReach: Reach? = null

    /** The predicted path of the call's first connection, told with `call-setup`. */
    private var predicted = StartPolicy.DEFAULT.predicted

    /** The current connection gathers relay candidates only (relay first). */
    private var relayOnly = false

    /** Every path was opened before the call was answered: the restart toward a direct path waits for it. */
    private var widenAtAnswer = false

    /** When this side last offered an ICE restart (its answer pending while [pendingOffer] is set). */
    private var restartAt = 0L

    /** This side (the callee) sent its answer: the caller can take a restart now. */
    private var answerSent = false

    /** The call's timers, cancelled together when it ends. */
    private inner class Timers {
        var ring: Cancellable? = null
        var connect: Cancellable? = null
        var heartbeat: Cancellable? = null
        var mediaBeat: Cancellable? = null
        var meetingBeat: Cancellable? = null
        var notice: Cancellable? = null
        var limit: Cancellable? = null
        var retry: Cancellable? = null
        var rules: Cancellable? = null
        var prompt: Cancellable? = null
        var relayWarn: Cancellable? = null
        var relayEnd: Cancellable? = null
        var relayFirst: Cancellable? = null
        var relayRetry: Cancellable? = null

        fun cancelAll() {
            listOf(ring, connect, heartbeat, mediaBeat, meetingBeat, notice, limit, retry, rules, prompt, relayWarn, relayEnd, relayFirst, relayRetry).forEach { it?.cancel() }
        }
    }

    // ---- rules state (call-protocol.md 4) ----
    private var lastHeard = 0L
    private var voices = Voices()

    /** When this side last told the other that someone is there ([activity]). */
    private var lastTold: Long? = null

    /** Relayed time before [relaySince], whatever the limit (a limit that comes back counts it). */
    private var relaySpent = 0L

    /** When the path last became relayed; 0: not relayed now. */
    private var relaySince = 0L
    private val inCallPhases = setOf(Phase.CONNECTING, Phase.IN_CALL, Phase.RECONNECTING)

    // ------------------------------------------------------------------------------------------
    // The call's details the session gives (calls/service): its context, its locator, its limit
    // ------------------------------------------------------------------------------------------

    /**
     * The session's `call`: the context a call this phone places carries (the host's own), the
     * conversation's locator, the call's relay limit, whether it is a meeting, and the class the other
     * person told last (`peerReach`, a call this phone places).
     */
    fun setCallInfo(call: SessionCall) {
        session = call
        sessionReach = call.peerReach
        if (s.phase != Phase.IDLE && s.phase != Phase.ENDED) setRelayLimit(call.relayLimit)
    }

    /**
     * Right after the socket connected (after the heartbeat and the resync): this device's class,
     * told only when it or the network's kind changed since the last one told, or a day passed.
     */
    fun tellReach() {
        val port = reach ?: return
        val mine = port.fresh() ?: return
        val now = clock.now()
        if (!ReachTold.due(mine, port.told(), now)) return
        signal.emit("call-reach", JSONObject().put("reach", mine.reach.wire).put("net", mine.net.wire))
        port.tell(ReachTold(mine.reach, mine.net, now))
    }

    private fun mine(): Reach? = reach?.fresh()?.reach

    // ------------------------------------------------------------------------------------------
    // Commands (call-protocol.md 6)
    // ------------------------------------------------------------------------------------------

    override fun start(peer: Peer, media: Media) {
        if (s.phase != Phase.IDLE && s.phase != Phase.ENDED) return
        reset()
        placed = true
        cameraWanted = media == Media.VIDEO
        stateFlow.value = CallState(phase = Phase.OUTGOING_OPENING, peer = peer, media = media, camera = false, relayLimit = session?.relayLimit)
        theirReach = sessionReach
        val port = newPeer(first = true)
        port.preferVideoCodec(config.device.choose(null))
        port.createOffer(false) { offer ->
            if (pc !== port || offer == null) return@createOffer failOpening(port)
            port.setLocal(offer) { ok ->
                if (pc !== port) return@setLocal
                if (!ok) return@setLocal failOpening(port)
                val call = JSONObject().put("to", peer.id).put("offer", offer.toJson()).put("media", media.wire)
                    .put("context", session?.context ?: JSONObject.NULL).put("codec", config.device.toJson()).put("early", true).put("app", config.app)
                mine()?.let { call.put("reach", it.wire) }
                signal.emit("call-user", call)
                stateFlow.update { it.copy(phase = Phase.OUTGOING_RINGING) }
                timers.ring = clock.schedule(RING_LIMIT_MS) { ringRanOut() }
            }
        }
    }

    /** A call-back from Recents or a missed call's notification: the handle names the person (app-shell-calls.md 8). */
    fun callBack(handle: String, media: Media) {
        host.resolveHandle(handle) { peer -> if (peer != null) start(peer, media) }
    }

    override fun answer() {
        if (s.phase != Phase.INCOMING_RINGING) return
        val port = pc ?: return
        val peer = s.peer ?: return
        answered = true
        timers.ring?.cancel()
        val camera = cameraWanted && host.foreground
        stateFlow.update { it.copy(phase = Phase.CONNECTING, camera = camera, mic = true) }
        port.sendAudio(true)
        port.sendVideo(videoSource())
        startHeartbeat()
        connectSince = clock.now()
        timers.connect = clock.schedule(CONNECT_LIMIT_MS) { failToConnect() }
        liveIfUp()
        val send = { answer: Sdp ->
            answerSent = true
            signal.emit("answer-call", JSONObject().put("to", peer.id).put("answer", answer.toJson())
                .put("codec", config.device.copy(use = use).toJson()).put("app", config.app)) { ack ->
                if (pc !== port) return@emit
                if (ack?.optBoolean("elsewhere") == true) {
                    eventFlow.tryEmit(EngineEvent.RingOverElsewhere(true))
                    end(EndReason.ANSWERED_ELSEWHERE)
                } else if (ack?.optBoolean("ok", true) == false) {
                    // The answer took no ring (the ring is over, the caller is out of reach, the
                    // budget is spent): nothing is sent back, the call ends here
                    end(EndReason.HUNG_UP)
                }
            }
            // Every path opened while it rang (or as it was answered): the restart is asked for now
            if (widenAtAnswer) towardDirect()
        }
        val early = earlyAnswer
        if (early != null) {
            send(early)
        } else {
            makeAnswer(port) { answer -> if (answer != null) send(answer) }
        }
    }

    override fun decline() {
        if (s.phase != Phase.INCOMING_RINGING) return
        s.peer?.let { signal.emit("hang-up", JSONObject().put("to", it.id).put("decline", true)) }
        ringOver(EndReason.DECLINED)
    }

    override fun hangUp() {
        val peer = s.peer ?: return
        when (s.phase) {
            Phase.INCOMING_RINGING -> decline()
            Phase.OUTGOING_OPENING, Phase.OUTGOING_RINGING -> {
                signal.emit("hang-up", JSONObject().put("to", peer.id))
                end(EndReason.CANCELLED)
            }
            in inCallPhases -> {
                signal.emit("hang-up", JSONObject().put("to", peer.id))
                s.meeting?.let { signal.emit("meeting-leave", JSONObject().put("callId", it.callId)) }
                end(EndReason.LEFT)
            }
            else -> Unit
        }
    }

    override fun setMic(on: Boolean) {
        if (s.mic == on) return
        stateFlow.update { it.copy(mic = on) }
        pc?.sendAudio(on && answeredOrPlacedLive() && !s.held)
        refreshCaptions()
        tellMedia()
    }

    /**
     * The camera turned on in voice only (the call's, chosen or by itself, on either side) brings
     * the pictures back for both sides first, as Turn video back on does (the owner, 2026-12-02:
     * "the cam should do it too"); the camera's button shows off while no picture goes.
     */
    override fun setCamera(on: Boolean) {
        if (on && s.audioOnly) setAudioOnly(false)
        cameraWanted = on
        val camera = on && host.foreground
        if (s.camera == camera) return
        stateFlow.update { it.copy(camera = camera) }
        if (answeredOrPlacedLive()) pc?.sendVideo(videoSource())
        tellMedia()
    }

    /**
     * The app came to the screen or left it (calls/service): a video call's camera runs only while
     * the app is in front (Android 14 refuses it in the background; app-shell-calls.md 5).
     */
    fun foregroundChanged() {
        val camera = cameraWanted && host.foreground
        if (s.camera == camera || s.phase !in inCallPhases) return
        stateFlow.update { it.copy(camera = camera) }
        pc?.sendVideo(videoSource())
        tellMedia()
    }

    override fun flipCamera() = host.flipCamera()

    override fun setBlur(on: Boolean) {
        stateFlow.update { it.copy(blur = on) }
        host.setBlur(on)
    }

    override fun startScreenShare() {
        if (s.phase in inCallPhases && !s.screen) host.askScreenShare()
    }

    /** The person allowed the share and the capture runs (calls/service, after MediaProjection's consent). */
    fun screenStarted() {
        if (s.phase !in inCallPhases) return
        stateFlow.update { it.copy(screen = true) }
        pc?.sendVideo(VideoSource.SCREEN)
        tellMedia()
    }

    override fun stopScreenShare() {
        if (!s.screen) return
        stateFlow.update { it.copy(screen = false, pointer = PointerState()) }
        pc?.sendVideo(videoSource())
        tellMedia()
    }

    override fun setCaptions(on: Boolean) {
        val peer = s.peer ?: return
        if (s.captions.shown == on) return
        if (on) captionsStopped = false
        stateFlow.update { it.copy(captions = it.captions.copy(shown = on)) }
        signal.emit("captions-shown", JSONObject().put("to", peer.id).put("on", on))
        refreshCaptions()
    }

    override fun setTranslation(on: Boolean) {
        val peer = s.peer ?: return
        stateFlow.update { it.copy(captions = it.captions.copy(translation = on)) }
        // With AI on the phone, lines are translated here (5.5): the service's translation is never asked
        if (ai == null) signal.emit("caption-translation", JSONObject().put("to", peer.id).put("on", on)) else aiCaptions()
    }

    override fun setTranscript(on: Boolean) {
        // Only an app with :enigmals-ai keeps a transcript; without it nothing says one is kept
        if (ai == null) return
        aiPart()?.keep(on)
    }

    override fun answerTranscript(allow: Boolean) {
        aiPart()?.answer(allow)
    }

    override fun refuseCaptions(refuse: Boolean) {
        aiPart()?.refuseCaptions(refuse)
    }

    /**
     * Audio for the call's AI, from the audio threads: this phone's microphone ([own]) or what it plays
     * of the other side. Nothing happens unless a recogniser of that voice runs.
     */
    fun aiAudio(own: Boolean, pcm: ByteArray, rate: Int, channels: Int) {
        val a = aiNow ?: return
        // Muted: this person's voice never reaches the recogniser, whatever the capture still does
        if (own && !aiMic) return
        val voice = if (own) CallAi.OWN else aiPeer ?: return
        a.audio(voice, pcm, rate, channels)
    }

    override fun setAudioOnly(on: Boolean) {
        val peer = s.peer ?: return
        qualityRev += 1
        applyAudioOnly(on, auto = false)
        signal.emit("call-quality", JSONObject().put("to", peer.id).put("audioOnly", on).put("rev", qualityRev))
    }

    override fun keepCall() {
        if (s.notices.none { it is Notice.Inactivity }) return
        activity()
    }

    override fun activity() {
        val peer = s.peer ?: return
        if (s.phase !in inCallPhases) return
        val every = if (s.notices.any { it is Notice.Inactivity }) TELL_ANSWER_MS else TELL_EVERY_MS
        heard()
        val told = lastTold
        if (told != null && clock.now() - told < every) return
        lastTold = clock.now()
        signal.emit("call-alive", JSONObject().put("to", peer.id))
    }

    override fun askPointer() {
        if (!s.peerMedia.screen || s.pointer.asked || s.pointer.allowed) return
        stateFlow.update { it.copy(pointer = it.pointer.copy(asked = true)) }
        sendPointer(JSONObject().put("t", "ask"))
        pointerAskTimer?.cancel()
        pointerAskTimer = clock.schedule(POINTER_ASK_MS) { stateFlow.update { it.copy(pointer = it.pointer.copy(asked = false)) } }
    }

    /**
     * A phone cannot draw over other apps: a pointer on its own screen is always declined (9.3), so
     * the only answer left is a `false` while this side points, which stops it (the contract's rule).
     */
    override fun answerPointer(allow: Boolean) {
        if (!allow) stopPointer()
    }

    override fun stopPointer() {
        if (!s.pointer.allowed) return
        sendPointer(JSONObject().put("t", "stop"))
        stateFlow.update { it.copy(pointer = PointerState()) }
    }

    override fun point(x: Double, y: Double, tap: Boolean) {
        if (!s.pointer.allowed) return
        val now = clock.now()
        if (!tap && now - lastPoint < 1000 / POINTER_PER_SECOND) return
        lastPoint = now
        sendPointer(JSONObject().put("t", if (tap) "ping" else "move").put("x", place(x)).put("y", place(y)))
    }

    override fun setRoute(route: Route) = host.setRoute(route)

    override fun addSomeone() {
        val peer = s.peer ?: return
        if (s.phase !in inCallPhases) return
        host.open(OpenTarget.AddSomeone(session?.path, peer.id, if (s.camera) Media.VIDEO else Media.VOICE))
    }

    override fun open() {
        val call = session
        val meeting = s.meeting?.callId ?: call?.callId?.takeIf { call.meeting }
        val peer = s.peer?.id ?: call?.peerId?.takeIf { it.isNotEmpty() }
        host.open(
            when {
                meeting != null -> OpenTarget.Meeting(meeting)
                call?.path != null || peer == null -> OpenTarget.Conversation(call?.path)
                else -> OpenTarget.Call(peer)
            },
        )
    }

    // ------------------------------------------------------------------------------------------
    // The system's and the phone's own inputs (calls/service)
    // ------------------------------------------------------------------------------------------

    /**
     * The system holds the call (a GSM call: Core-Telecom's onSetInactive) or gives it back: no
     * sound either way, the connection and the heartbeat kept; the other side says "on another call".
     */
    fun hold(on: Boolean) {
        if (s.held == on || s.phase !in inCallPhases) return
        stateFlow.update { it.copy(held = on) }
        pc?.sendAudio(!on && s.mic)
        pc?.playAudio(!on)
        refreshCaptions()
        tellMedia()
    }

    /** The routes Core-Telecom offers and the one in use. */
    fun routesChanged(current: Route?, available: List<Route>) = stateFlow.update { it.copy(route = current, routes = available) }

    /** The socket connected (again): this window names itself the call's at once, then asks the other side's state (1). */
    fun connected() {
        val peer = s.peer ?: return
        val callId = s.callId ?: return
        if (s.phase !in inCallPhases && s.phase != Phase.OUTGOING_RINGING) return
        val meeting = s.meeting
        if (meeting != null) {
            signal.emit("meeting-heartbeat", JSONObject().put("callId", meeting.callId))
        } else {
            signal.emit("call-heartbeat", JSONObject().put("to", peer.id).put("callId", callId))
        }
        if (s.phase in inCallPhases) signal.emit("call-resync", JSONObject().put("to", peer.id))
    }

    /**
     * The call's servers as its session was renewed: their relay credentials run out, and Cloudflare
     * cuts a relay whose credentials did. The next ICE restart gathers with them (a relayed call has
     * one every [RELAY_RETRY_MS]). Without a relay (a budget reached) nothing changes: what the
     * connection holds carries the call for as long as it lasts.
     */
    fun renewServers(fresh: List<IceServer>) {
        if (fresh.none { it.isRelay }) return
        servers = fresh
        pc?.setServers(fresh)
    }

    /** The phone's network changed during a call: the side that did not place it asks for a restart. */
    fun networkChanged() {
        val peer = s.peer ?: return
        if (s.phase !in inCallPhases) return
        if (placed) restartIce() else signal.emit("call-network", JSONObject().put("to", peer.id))
    }

    /** A whole piece of the microphone's audio (CaptionFeed): to the speech route, its text as a line. */
    fun speechPiece(pcm: ByteArray) {
        if (ai != null) return
        // A person who refused captions of their voice sends nothing through the old route either
        if (s.ai.refusing) return
        val peer = s.peer ?: return
        if (!captionsRunning() || !s.mic || s.held || s.phase != Phase.IN_CALL) return
        if (CaptionFeed.rms(pcm) < CaptionFeed.SILENCE_RMS) return
        val now = clock.now()
        while (pieces.isNotEmpty() && now - pieces.first() >= 60_000) pieces.removeFirst()
        if (pieces.size >= CaptionFeed.PER_MINUTE) return
        pieces.addLast(now)
        val callId = s.callId
        speech.recognise(peer.id, pcm) { result ->
            if (s.callId != callId || s.phase !in inCallPhases) return@recognise
            when (result) {
                is SpeechResult.Text -> {
                    val text = result.text.trim().take(MAX_LINE)
                    if (text.isEmpty()) return@recognise
                    signal.emit("live-spoken-line", JSONObject().put("to", peer.id).put("text", text))
                    addLine(CaptionLine(mine = true, from = null, name = "", text = text))
                }
                is SpeechResult.Failed -> if (result.status == 503 && !captionsStopped) {
                    captionsStopped = true
                    refreshCaptions()
                    signal.emit("caption-status", JSONObject().put("to", peer.id).put("state", "stopped"))
                }
            }
        }
    }

    // ------------------------------------------------------------------------------------------
    // The server's events (call-protocol.md 3)
    // ------------------------------------------------------------------------------------------

    /** One event from the socket. Unknown events and malformed payloads are dropped. */
    fun onEvent(event: String, data: JSONObject) {
        signed?.receive(event, data) ?: hear(event, data, null)
    }

    /** An event in its turn, its description checked by now. */
    private fun hear(event: String, data: JSONObject, description: Heard?) {
        hearing = description
        try {
            heard(event, data)
        } finally {
            hearing = null
        }
        // A ring starts a call: its era is the one after its event
        description?.era = era
    }

    private fun heard(event: String, data: JSONObject) {
        when (event) {
            "incoming-call" -> incoming(data)
            "call-joined" -> joinedCall(data)
            "call-early-answered" -> if (fromPeer(data) && placed && s.phase == Phase.OUTGOING_RINGING) setAnswer(data, early = true)
            "call-answered" -> if (fromPeer(data) && placed) callAnswered(data)
            "call-moved" -> if (data.optString("callId") == s.callId || s.callId == null) letGo()
            "call-busy" -> if (fromPeer(data) && placed && !answered) end(EndReason.BUSY)
            "call-refused" -> if (placed && !answered && s.phase != Phase.ENDED) end(EndReason.REFUSED)
            "call-hung-up" -> if (fromPeer(data)) hungUp(data)
            "call-state" -> lockChanged(data)
            "ice-candidate" -> if (fromPeer(data)) Candidate.of(data.optJSONObject("candidate"))?.let { candidate(it) }
            "call-renegotiate" -> if (fromPeer(data)) renegotiate(data)
            "call-renegotiated" -> if (fromPeer(data)) Sdp.of(data.optJSONObject("answer"))?.let { answer -> renegotiated(answer) }
            "call-network-changed" -> if (fromPeer(data) && placed && s.phase in inCallPhases) restartIce()
            "call-resync" -> if (fromPeer(data)) resync()
            "call-media" -> if (fromPeer(data)) peerMedia(data)
            "call-quality" -> if (fromPeer(data)) quality(data)
            "call-alive" -> if (fromPeer(data)) heard()
            "call-video" -> if (fromPeer(data)) data.optString("step").takeIf { it in setOf("keyframe", "lower", "raise") }?.let { pc?.videoStep(it) }
            "captions-shown" -> if (fromPeer(data)) {
                stateFlow.update { it.copy(captions = it.captions.copy(othersShowing = data.optBoolean("on"))) }
                refreshCaptions()
            }
            "live-spoken-line" -> if (fromPeer(data) && ai != null) {
                // An older build's relayed line: under the same refusal, cleaning and consent (23.5 #15)
                aiPart()?.relayedLine(data.optString("text"))
            } else if (fromPeer(data) && !s.ai.peerRefused) {
                val text = AiWire.clean(data.optString("text")).take(MAX_LINE)
                if (text.isNotBlank()) {
                    stateFlow.update { it.copy(captions = it.captions.copy(peerStatus = null)) }
                    addLine(CaptionLine(mine = false, from = peer(data), name = s.peer?.name.orEmpty(), text = text))
                }
            }
            "live-spoken-line-translated" -> if (fromPeer(data)) translated(data)
            "caption-status" -> if (fromPeer(data)) data.optString("state").takeIf { it == "unsupported" || it == "stopped" }?.let { state ->
                stateFlow.update { it.copy(captions = it.captions.copy(peerStatus = state)) }
            }
            "call-ai", "call-ai-consent" -> if (fromPeer(data) && s.phase in inCallPhases) aiPart()?.onEvent(event, data)
            "call-notice" -> if (fromPeer(data) && s.phase != Phase.IDLE && s.phase != Phase.ENDED) standing(data)
            "meeting-upgraded" -> if (fromPeer(data)) upgraded(data)
            "meeting-people" -> if (data.optString("callId") == s.meeting?.callId) meetingPeople(data)
            "meeting-ended" -> if (data.optString("callId") == s.meeting?.callId) {
                end(if (data.optString("reason") == EndReason.RELAY_LIMIT.wire) EndReason.RELAY_LIMIT else EndReason.HUNG_UP)
            }
        }
    }

    // ---- whether the other side is who the service says (SignedCalls.kt) ----

    /**
     * The connection takes the other side's description: every one goes through here, so that a call is called checked by
     * what its connection runs on, and by nothing else the service sent. One that was not checked counts from before it is
     * applied, until that very one is checked after all ([foundLate]).
     */
    private fun take(port: PeerPort, description: Sdp, done: (Boolean) -> Unit) {
        val from = hearing ?: return port.setRemote(description, done)
        taken = true
        if (from.security != CallSecurity.VERIFIED) doubted.add(from)
        secured()
        port.setRemote(description, done)
    }

    private fun secured() {
        if (s.security == CallSecurity.REFUSED) return
        val now = if (doubted.isNotEmpty()) CallSecurity.UNCHECKED else if (taken) CallSecurity.VERIFIED else null
        if (s.security != now) stateFlow.update { it.copy(security = now) }
    }

    /** A description that was heard as not checked is checked now; one of a call that is over ends no other. */
    private fun foundLate(description: Heard, security: CallSecurity) {
        if (description.security != CallSecurity.UNCHECKED) return
        description.security = security
        if (security == CallSecurity.VERIFIED) {
            if (doubted.remove(description)) secured()
        } else if (description.era == era && s.phase != Phase.IDLE && s.phase != Phase.ENDED) {
            refuse(description.event, description.data)
        }
    }

    /** A description that is not its person's: nothing connects by it, and a call or a ring with them ends, saying why. */
    private fun refuse(event: String, data: JSONObject) {
        val from = data.optString("from")
        val on = s.phase != Phase.IDLE && s.phase != Phase.ENDED
        val theirs = on && from == s.peer?.id
        // Of a call that is over, or of nobody this phone is in a call with: nothing to stop
        if (!theirs && event != "incoming-call") return
        signal.emit("hang-up", JSONObject().put("to", from).put("reason", EndReason.CONNECT_FAILED.wire))
        if (on && !theirs) return
        s.meeting?.let { signal.emit("meeting-leave", JSONObject().put("callId", it.callId)) }
        if (!on) {
            // A ring that never rang here: who it said it was, for what the phone says of it
            reset()
            stateFlow.value = CallState(peer = Peer(from, host.nameOf(from).orEmpty()), media = Media.of(data.optString("media")))
        }
        stateFlow.update { it.copy(security = CallSecurity.REFUSED) }
        if (!on || s.phase == Phase.INCOMING_RINGING) ringOver(EndReason.CONNECT_FAILED) else end(EndReason.CONNECT_FAILED)
    }

    private fun fromPeer(data: JSONObject): Boolean = s.peer != null && data.optString("from") == s.peer?.id

    private fun peer(data: JSONObject): String = data.optString("from")

    private fun incoming(data: JSONObject) {
        val from = data.optString("from")
        val callId = data.optString("callId")
        val offer = Sdp.of(data.optJSONObject("offer"))
        if (from.isEmpty() || callId.isEmpty() || offer == null) return
        val busy = s.phase != Phase.IDLE && s.phase != Phase.ENDED
        if (busy) {
            when {
                // A rejoin of the call in progress: the other person's new window offers a new connection; nothing rings
                data.optBoolean("rejoin") && from == s.peer?.id && s.phase in inCallPhases -> rejoined(offer, data)
                // The same ring again (asked by call-state): it rings already
                callId == s.callId -> Unit
                // Anyone but the peer of the call in progress is declined
                from != s.peer?.id -> signal.emit("hang-up", JSONObject().put("to", from))
            }
            return
        }
        reset()
        // A call link's guest is told by the ring's `guest`, never by its id
        val guest = data.optJSONObject("guest")
        val guestName = guest?.optString("name")?.takeIf { it.isNotBlank() }
        val name = guestName ?: host.nameOf(from).orEmpty()
        val peer = Peer(from, name, guest = guest != null)
        val media = Media.of(data.optString("media"))
        theirCodec = CodecProfile.of(data.optJSONObject("codec"))
        use = config.device.choose(theirCodec)
        cameraWanted = media == Media.VIDEO
        stateFlow.value = CallState(phase = Phase.INCOMING_RINGING, callId = callId, peer = peer, media = media, relayLimit = RelayLimit.of(data.opt("relayLimit")))
        timers.ring = clock.schedule(RING_LIMIT_MS) { ringOver(EndReason.NO_ANSWER) }
        eventFlow.tryEmit(EngineEvent.Ringing(peer, media))
        // The caller's class as it said it: with this side's, the start rule of the connection made while it rings
        theirReach = Reach.of(data.opt("reach"))
        val port = newPeer(first = true)
        port.preferVideoCodec(use)
        take(port, offer) { ok ->
            if (pc !== port || !ok) return@take
            remoteSet = true
            flushCandidates(port)
            if (data.optBoolean("early")) {
                makeAnswer(port) { answer ->
                    if (answer == null || s.phase != Phase.INCOMING_RINGING) return@makeAnswer
                    earlyAnswer = answer
                    signal.emit("call-early-answer", JSONObject().put("to", from).put("answer", answer.toJson())
                        .put("codec", config.device.copy(use = use).toJson()))
                }
            }
        }
    }

    /** The other person's new window offered a new connection to this call: answered on a new connection, the call goes on. */
    private fun rejoined(offer: Sdp, data: JSONObject) {
        val peer = s.peer ?: return
        pc?.close()
        remoteSet = false
        linkUp = false
        queued.clear()
        CodecProfile.of(data.optJSONObject("codec"))?.let { theirCodec = it }
        val port = newPeer()
        // A call that was up gives its new connection 10 s too: one whose other side went before it
        // came up (a crashed app's) never said it was lost, and the call stayed open
        if (s.phase == Phase.IN_CALL && lostSince == 0L) limitLoss(peer)
        port.preferVideoCodec(use)
        take(port, offer) { ok ->
            if (pc !== port || !ok) return@take
            remoteSet = true
            flushCandidates(port)
            // After the offer made the transceivers (a rejoin's new connection): before, nothing would be sent
            port.sendAudio(s.mic && !s.held)
            port.sendVideo(videoSource())
            makeAnswer(port) { answer ->
                if (answer == null) return@makeAnswer
                signal.emit("answer-call", JSONObject().put("to", peer.id).put("answer", answer.toJson())
                    .put("codec", config.device.copy(use = use).toJson()).put("app", config.app))
                // A side that shows captions says so again to the window that came back
                if (s.captions.shown) signal.emit("captions-shown", JSONObject().put("to", peer.id).put("on", true))
                // and what it lost of the call's AI: the transcript kept here, this person's answers
                aiPart?.retell()
            }
        }
    }

    private fun joinedCall(data: JSONObject) {
        if (!placed || s.peer?.id != data.optString("peerId")) return
        val callId = data.optString("callId").takeIf { it.isNotEmpty() } ?: return
        val since = if (data.isNull("since")) null else data.optLong("since")
        stateFlow.update { it.copy(callId = callId, since = since ?: it.since) }
        // The call's relay limit, as the host's answer gave it
        if (data.has("relayLimit")) setRelayLimit(RelayLimit.of(data.opt("relayLimit")))
        // The class the callee told last: the start rule of any later connection of the call (a
        // redial); the first one's gathering runs already and keeps its policy
        Reach.of(data.opt("peerReach"))?.let { theirReach = it }
        startHeartbeat()
    }

    /** Sets the other side's answer (early or not): their queued candidates go in, this side's are sent again. */
    private fun setAnswer(data: JSONObject, early: Boolean) {
        val answer = Sdp.of(data.optJSONObject("answer")) ?: return
        val port = pc ?: return
        // The answer's `use` is the call's codec: the caller's later offers keep it first
        CodecProfile.of(data.optJSONObject("codec"))?.let { theirCodec = it; it.use?.let { chosen -> use = chosen; port.preferVideoCodec(chosen) } }
        if (remoteSet) return
        remoteSet = true
        if (early) theirEarly = answer.sdp
        take(port, answer) { ok ->
            if (!ok || pc !== port) return@take
            flushCandidates(port)
            resendCandidates()
            exchanged(port)
        }
    }

    /**
     * This side's candidates again: those sent with the offer, before the window that answers had
     * the ring, reached nobody (the web's `resendCandidates`; a candidate twice counts once).
     */
    private fun resendCandidates() {
        val peer = s.peer ?: return
        localCandidates.forEach { signal.emit("ice-candidate", JSONObject().put("to", peer.id).put("candidate", it.toJson())) }
    }

    /**
     * Answered on another device of theirs than the one whose early answer was set (the web's
     * `redial`): that connection goes nowhere, so a new one is offered to the window that answered.
     */
    private fun redial() {
        val peer = s.peer ?: return
        pc?.close()
        remoteSet = false
        linkUp = false
        theirEarly = null
        queued.clear()
        val port = newPeer()
        port.preferVideoCodec(use)
        port.sendAudio(s.mic && !s.held)
        port.sendVideo(videoSource())
        port.createOffer(false) { offer ->
            if (offer == null || pc !== port) return@createOffer
            port.setLocal(offer) { ok ->
                if (!ok || pc !== port) return@setLocal
                freshPending = true
                signal.emit("renegotiate-call", JSONObject().put("to", peer.id).put("offer", offer.toJson()).put("fresh", true).put("codec", config.device.toJson()))
            }
        }
    }

    /** The answer to this side's renegotiation; a fresh connection's sends this side's candidates again. */
    private fun renegotiated(answer: Sdp) {
        val port = pc ?: return
        pendingOffer = null
        val fresh = freshPending
        freshPending = false
        take(port, answer) { ok ->
            if (!ok || pc !== port) return@take
            if (fresh) {
                remoteSet = true
                flushCandidates(port)
                resendCandidates()
                exchanged(port)
            }
        }
    }

    private fun callAnswered(data: JSONObject) {
        if (answered || s.phase != Phase.OUTGOING_RINGING) return
        val answer = Sdp.of(data.optJSONObject("answer"))
        val other = theirEarly != null && answer != null && answer.sdp != theirEarly
        if (other) redial() else setAnswer(data, early = false)
        answered = true
        timers.ring?.cancel()
        val camera = cameraWanted && host.foreground
        stateFlow.update { it.copy(phase = Phase.CONNECTING, camera = camera) }
        pc?.sendAudio(s.mic)
        pc?.sendVideo(videoSource())
        connectSince = clock.now()
        timers.connect = clock.schedule(CONNECT_LIMIT_MS) { failToConnect() }
        liveIfUp()
        if (widenAtAnswer) towardDirect()
    }

    private fun hungUp(data: JSONObject) {
        val reason = EndReason.of(data.optString("reason").takeIf { it.isNotEmpty() })
            ?: if (data.optBoolean("declined")) EndReason.DECLINED else EndReason.HUNG_UP
        if (s.phase == Phase.INCOMING_RINGING) ringOver(reason) else if (s.phase != Phase.IDLE && s.phase != Phase.ENDED) end(reason)
    }

    /** The person's call as the server holds it: a window that is not this one took it. */
    private fun lockChanged(data: JSONObject) {
        val callId = data.optString("callId")
        // The call's lock, or once it grew, the meeting's (its own id: call-protocol.md 3.6)
        if (callId.isEmpty() || (callId != s.callId && callId != s.meeting?.callId)) return
        val sid = if (data.isNull("sid")) null else data.optString("sid")
        val mine = sid == null || sid == signal.sid
        // The call's standing notices as the service keeps them (a window that connects during the call); absent: none on
        val notices = data.optJSONArray("notices")
        setStanding((0 until (notices?.length() ?: 0)).mapNotNull { notices?.optJSONObject(it) }.mapNotNull { standingOf(it) })
        when {
            s.phase == Phase.INCOMING_RINGING && !mine -> {
                eventFlow.tryEmit(EngineEvent.RingOverElsewhere(true))
                ringOver(EndReason.ANSWERED_ELSEWHERE)
            }
            s.phase in inCallPhases && !mine -> letGo()
            s.phase in inCallPhases && !data.isNull("since") -> stateFlow.update { it.copy(since = data.optLong("since")) }
        }
    }

    private fun candidate(candidate: Candidate) {
        val port = pc ?: return
        if (remoteSet) port.addCandidate(candidate) else if (queued.size < MAX_QUEUED) queued.add(candidate)
    }

    private fun renegotiate(data: JSONObject) {
        val offer = Sdp.of(data.optJSONObject("offer")) ?: return
        val peer = s.peer ?: return
        if (s.phase !in inCallPhases) return
        val fresh = data.optBoolean("fresh")
        CodecProfile.of(data.optJSONObject("codec"))?.let { theirCodec = it; it.use?.let { chosen -> use = chosen } }
        val port = if (fresh) {
            pc?.close()
            remoteSet = false
            linkUp = false
            newPeer().also {
                it.preferVideoCodec(use)
                // As a rejoin's ([rejoined]): 10 s for the new connection of a call that was up
                if (s.phase == Phase.IN_CALL && lostSince == 0L) limitLoss(peer)
            }
        } else {
            // A restart (toward a direct path, or after a loss) answers on every path
            (pc ?: return).also { openAllPaths(it) }
        }
        take(port, offer) { ok ->
            if (pc !== port || !ok) return@take
            remoteSet = true
            // The offer made the answering side's audio and video transceivers: only now can the
            // microphone and the camera go on them (before, WebRTC would send nothing)
            if (fresh) {
                port.sendAudio(s.mic && !s.held)
                port.sendVideo(videoSource())
            }
            flushCandidates(port)
            makeAnswer(port) { answer ->
                if (answer == null) return@makeAnswer
                val reply = JSONObject().put("to", peer.id).put("answer", answer.toJson())
                if (fresh) reply.put("codec", config.device.copy(use = use).toJson())
                signal.emit("renegotiate-answer", reply)
            }
        }
    }

    private fun resync() {
        if (s.phase !in inCallPhases) return
        tellMedia()
        if (qualityRev > 0) s.peer?.let { signal.emit("call-quality", JSONObject().put("to", it.id).put("audioOnly", s.audioOnly).put("rev", qualityRev)) }
        pendingOffer?.let { offer -> s.peer?.let { signal.emit("renegotiate-call", JSONObject().put("to", it.id).put("offer", offer.toJson())) } }
        // The other side lost what it was told of this side's AI (the iPhone kit does the same)
        aiPart?.retell()
    }

    private fun peerMedia(data: JSONObject) {
        if (data.opt("mic") !is Boolean || data.opt("camera") !is Boolean) return
        val media = PeerMedia(
            mic = data.getBoolean("mic"),
            camera = data.getBoolean("camera"),
            screen = data.optBoolean("screen"),
            away = data.optBoolean("away"),
            hold = data.optBoolean("hold"),
        )
        stateFlow.update {
            it.copy(peerMedia = media, pointer = if (media.screen) it.pointer else PointerState())
        }
        if (media.screen) heard()
        notice(Notice.PeerAway, media.away)
        notice(Notice.PeerOnHold, media.hold)
    }

    /**
     * The other side's audio only, unless older than this side's (call-protocol.md: a lower revision
     * is left alone; of the same revision, audio only on wins, so two changes made at once settle
     * the same on both sides; none, an older client's, is followed).
     */
    private fun quality(data: JSONObject) {
        if (data.opt("audioOnly") !is Boolean) return
        val on = data.getBoolean("audioOnly")
        if (data.opt("rev") is Number) {
            val rev = data.getInt("rev")
            if (rev < qualityRev || (rev == qualityRev && !on && s.audioOnly)) return
            qualityRev = rev
        }
        applyAudioOnly(on, auto = data.optBoolean("auto"))
    }

    private fun applyAudioOnly(on: Boolean, auto: Boolean) {
        stateFlow.update { it.copy(audioOnly = on, audioOnlyAuto = on && auto) }
        if (answeredOrPlacedLive()) pc?.sendVideo(videoSource())
    }

    private fun translated(data: JSONObject) {
        val text = data.optString("text")
        val translation = data.optString("translation").takeIf { it.isNotBlank() } ?: return
        stateFlow.update { state ->
            val lines = state.captions.lines.toMutableList()
            val at = lines.indexOfLast { !it.mine && it.text == text }
            if (at >= 0) lines[at] = lines[at].copy(translation = translation.take(MAX_LINE))
            state.copy(captions = state.captions.copy(lines = lines))
        }
    }

    /**
     * The other side added someone (3.6): the shell holds this person's place in the meeting
     * (`meeting-join`, `meeting-heartbeat`, both naming the meeting's own id; the call's heartbeat
     * stops, the server ignores the call's id once the lock is the meeting's) on the first link,
     * until the page takes it (9.6 B, C).
     */
    private fun upgraded(data: JSONObject) {
        // The meeting's own id, not the call's: the one the app opens it by and its events take
        val callId = data.optString("callId").takeIf { it.isNotEmpty() } ?: return
        if (s.phase !in inCallPhases || s.meeting != null) return
        stateFlow.update { it.copy(meeting = Meeting(callId, people(data.optJSONArray("people")), waitingForPage = !host.foreground, addedBy = data.optString("from"))) }
        if (data.has("relayLimit")) setRelayLimit(RelayLimit.of(data.opt("relayLimit")))
        timers.heartbeat?.cancel()
        signal.emit("meeting-join", JSONObject().put("callId", callId)) { ack ->
            if (ack?.optBoolean("ok") == true && s.meeting?.callId == callId) meetingPeople(ack)
        }
        timers.meetingBeat?.cancel()
        timers.meetingBeat = repeat(CALL_ALIVE_MS, now = false) {
            signal.emit("meeting-heartbeat", JSONObject().put("callId", callId))
        }
    }

    /** The meeting's people and its relay limit, told again when someone's coming or going changed them. */
    private fun meetingPeople(data: JSONObject) {
        data.optJSONArray("people")?.let { list -> stateFlow.update { it.copy(meeting = it.meeting?.copy(people = people(list))) } }
        if (data.has("relayLimit")) setRelayLimit(RelayLimit.of(data.opt("relayLimit")))
    }

    private fun people(list: JSONArray?): List<MeetingPerson> = (0 until (list?.length() ?: 0)).mapNotNull { i ->
        list?.optJSONObject(i)?.let { MeetingPerson(it.optString("userId"), it.optString("name"), it.optString("state")) }
    }

    // ------------------------------------------------------------------------------------------
    // The connection
    // ------------------------------------------------------------------------------------------

    /**
     * A new connection of the call, on the start rule of both sides' classes: relay first when
     * either is blocked or both are restricted, else every path. [first]: the call's first
     * connection, whose prediction is told with `call-setup`.
     */
    private fun newPeer(first: Boolean = false): PeerPort {
        val policy = StartPolicy.of(mine(), theirReach)
        if (first) predicted = policy.predicted
        timers.relayFirst?.cancel()
        widenAtAnswer = false
        lateinit var port: PeerPort
        port = peers.create(object : PeerListener {
            override fun onCandidate(candidate: Candidate) {
                val peer = s.peer ?: return
                if (pc !== port) return
                if (localCandidates.size < MAX_KEPT_CANDIDATES) localCandidates.add(candidate)
                signal.emit("ice-candidate", JSONObject().put("to", peer.id).put("candidate", candidate.toJson()))
            }

            override fun onLink(state: LinkState) {
                if (pc === port) link(state)
            }

            override fun onPointer(message: String) {
                if (pc === port) pointerMessage(message)
            }

            override fun onData(message: String) {
                if (pc === port && s.phase in inCallPhases) aiPart()?.onData(message)
            }

            override fun onDataOpen() {
                if (pc === port) aiPart()?.dataOpen()
            }
        })
        servers?.let { port.setServers(it) }
        pc = port
        // What the connection before it took says nothing of this one
        doubted.clear()
        taken = false
        secured()
        voices = Voices()
        localCandidates.clear()
        relayOnly = policy == StartPolicy.RELAY_FIRST
        if (relayOnly) port.setRelayOnly(true)
        return port
    }

    private fun makeAnswer(port: PeerPort, done: (Sdp?) -> Unit) {
        port.createAnswer { answer ->
            if (answer == null || pc !== port) return@createAnswer done(null)
            port.setLocal(answer) { ok ->
                val made = ok && pc === port
                if (made) exchanged(port)
                done(if (made) answer else null)
            }
        }
    }

    /**
     * The connection's offer and answer are both set: a relay-only one not up within
     * [RELAY_FIRST_MS] (a relay down or blocked) opens every path and restarts, so that a call is
     * never worse off than with every path from the start (the web's RELAY_FIRST_MS).
     */
    private fun exchanged(port: PeerPort) {
        if (!relayOnly || linkUp) return
        timers.relayFirst?.cancel()
        timers.relayFirst = clock.schedule(RELAY_FIRST_MS) { if (pc === port && !linkUp) widen() }
    }

    /** The relay-only connection opens every path (from its next gathering) and asks for the restart toward a direct path. */
    private fun widen() {
        val port = pc ?: return
        if (!openAllPaths(port)) return
        towardDirect()
    }

    /** Every path, from the connection's next gathering on; false when it had them already. */
    private fun openAllPaths(port: PeerPort): Boolean {
        timers.relayFirst?.cancel()
        if (!relayOnly) return false
        relayOnly = false
        port.setRelayOnly(false)
        return true
    }

    /**
     * The ICE restart toward a direct path: offered by the side that placed the call, asked for
     * (`call-network`) by the other once its answer went. Before that (still ringing), it waits for
     * the answer.
     */
    private fun towardDirect() {
        val peer = s.peer ?: return
        if (s.phase !in inCallPhases || (!placed && !answerSent)) {
            widenAtAnswer = true
            return
        }
        widenAtAnswer = false
        if (placed) restartIce() else signal.emit("call-network", JSONObject().put("to", peer.id))
    }

    private fun flushCandidates(port: PeerPort) {
        queued.forEach { port.addCandidate(it) }
        queued.clear()
    }

    private fun link(state: LinkState) {
        when (state) {
            LinkState.CONNECTED -> {
                linkUp = true
                connectedLink()
            }
            LinkState.DISCONNECTED, LinkState.FAILED -> {
                linkUp = false
                lostLink()
            }
            else -> Unit
        }
    }

    /** The call was answered: a connection that came up while it rang (the early answer) makes it live at once. */
    private fun liveIfUp() {
        if (linkUp) connectedLink()
    }

    private fun connectedLink() {
        // Up while it still rings: the call goes live when it is answered (liveIfUp)
        if (s.phase !in inCallPhases) return
        timers.connect?.cancel()
        timers.notice?.cancel()
        timers.limit?.cancel()
        timers.retry?.cancel()
        lostSince = 0L
        val first = !joined
        joined = true
        stateFlow.update { it.copy(phase = Phase.IN_CALL, since = it.since ?: clock.now()) }
        refreshCaptions()
        if (first) {
            tellMedia()
            lastHeard = clock.now()
            timers.rules = repeat(RULES_EVERY_MS, now = false) { readRules() }
        }
        tellRelay(first)
        // Relay first: the relay is up, so the call is safe; now every path, and the restart toward a direct one
        if (relayOnly) widen()
    }

    /** The path is down: the side that placed the call restarts ICE now and every 5 s; the rest as [limitLoss]. */
    private fun lostLink() {
        val peer = s.peer ?: return
        if (s.phase != Phase.IN_CALL || lostSince != 0L) return
        if (placed) {
            restartIce()
            timers.retry = repeat(RECONNECT_RETRY_MS, now = false) { restartIce() }
        } else {
            signal.emit("call-network", JSONObject().put("to", peer.id))
        }
        limitLoss(peer)
    }

    /** The call's connection is not up (lost, or made again and not up yet): "Reconnecting…" after 3 s; the end after 10 s unless it came up ([connectedLink]). */
    private fun limitLoss(peer: Peer) {
        lostSince = clock.now()
        timers.notice = clock.schedule(RECONNECT_NOTICE_MS) { if (s.phase == Phase.IN_CALL) stateFlow.update { it.copy(phase = Phase.RECONNECTING) } }
        timers.limit = clock.schedule(RECONNECT_LIMIT_MS) {
            signal.emit("hang-up", JSONObject().put("to", peer.id).put("reason", "connection-lost"))
            s.meeting?.let { signal.emit("meeting-leave", JSONObject().put("callId", it.callId).put("reason", "connection-lost")) }
            end(EndReason.CONNECTION_LOST)
        }
    }

    /** An ICE restart offered by this side, on every path (make before break: the path in use carries the call meanwhile). */
    private fun restartIce() {
        val port = pc ?: return
        val peer = s.peer ?: return
        openAllPaths(port)
        port.createOffer(true) { offer ->
            if (offer == null || pc !== port) return@createOffer
            port.setLocal(offer) { ok ->
                if (!ok || pc !== port) return@setLocal
                pendingOffer = offer
                restartAt = clock.now()
                signal.emit("renegotiate-call", JSONObject().put("to", peer.id).put("offer", offer.toJson()))
            }
        }
    }

    /**
     * While the path goes through a relay, the side that placed the call offers an ICE restart
     * toward a direct path every [RELAY_RETRY_MS], as the web's relayUpgrade.js and the iPhone's
     * engine do (the other side does not ask as well: the restarts would double): never while its
     * restart waits for its answer (at most [RESTART_PENDING_MS]), nor while the connection is
     * being set up again after a loss.
     */
    private fun watchRelay(relayed: Boolean) {
        if (!relayed || !placed) {
            timers.relayRetry?.cancel()
            timers.relayRetry = null
        } else if (timers.relayRetry == null) {
            timers.relayRetry = repeat(RELAY_RETRY_MS, now = false) {
                val pending = pendingOffer != null && clock.now() - restartAt < RESTART_PENDING_MS
                if (s.phase == Phase.IN_CALL && s.relayed == true && lostSince == 0L && !pending) restartIce()
            }
        }
    }

    /** An answered call whose connection never came up in 30 s: `call-failed`, then `hang-up { reason: 'no-path' }`. */
    private fun failToConnect() {
        val peer = s.peer ?: return
        signal.emit("call-failed", JSONObject().put("side", if (placed) "caller" else "callee").put("local", "none").put("remote", "none")
            .put("state", "checking").put("ms", (clock.now() - connectSince).coerceIn(0, 600_000)))
        signal.emit("hang-up", JSONObject().put("to", peer.id).put("reason", "no-path"))
        end(EndReason.NO_PATH)
    }

    private fun failOpening(port: PeerPort) {
        if (pc === port) end(EndReason.MEDIA_FAILED)
    }

    private fun ringRanOut() {
        val peer = s.peer ?: return
        if (s.phase != Phase.OUTGOING_RINGING) return
        // The service holds the call's context: an unanswered ring names none
        signal.emit("hang-up", JSONObject().put("to", peer.id).put("unanswered", true))
        end(EndReason.NO_ANSWER)
    }

    /** The relay meter (`call-relay`) and the setup clock (`call-setup`), once the path is up. */
    private fun tellRelay(first: Boolean) {
        val port = pc ?: return
        port.stats { stats ->
            if (pc !== port) return@stats
            stateFlow.update { it.copy(relayed = stats.relayed) }
            port.relayCap(stats.relayed)
            // `callId` names the meeting the call grew into, which the engine knows from its state
            signal.emit("call-relay", JSONObject().put("relayed", stats.relayed).put("turn", stats.relayed).put("callId", s.meeting?.callId ?: JSONObject.NULL))
            if (first && !setupTold) {
                setupTold = true
                val ms = (clock.now() - connectSince).coerceIn(0, 120_000)
                signal.emit("call-setup", JSONObject().put("side", if (placed) "caller" else "callee").put("connectMs", ms).put("mediaMs", ms)
                    .put("relayed", stats.relayed).put("codec", if (s.camera || s.screen) use else "none").put("predicted", predicted))
            }
            relayCount(stats.relayed)
            watchRelay(stats.relayed)
        }
    }

    // ------------------------------------------------------------------------------------------
    // The call rules: five silent minutes, the relay's limit of the host's numbers
    // ------------------------------------------------------------------------------------------

    private fun readRules() {
        val port = pc ?: return
        port.stats { stats ->
            if (pc !== port || s.phase !in inCallPhases) return@stats
            val mic = s.mic && !s.held
            if (voices.read(stats.voices, mic).keeps(mic, s.peerMedia.mic)) heard()
            if (s.screen || s.peerMedia.screen) heard()
            if (stats.relayed != s.relayed) {
                stateFlow.update { it.copy(relayed = stats.relayed) }
                port.relayCap(stats.relayed)
                relayCount(stats.relayed)
                watchRelay(stats.relayed)
            }
            if (clock.now() - lastHeard >= INACTIVE_MS && s.notices.none { it is Notice.Inactivity }) prompt()
        }
    }

    /** A voice, a shared screen or the other side's `call-alive`: the call is kept. */
    private fun heard() {
        lastHeard = clock.now()
        timers.prompt?.cancel()
        stateFlow.update { it.copy(notices = it.notices.filterNot { n -> n is Notice.Inactivity }) }
    }

    private fun prompt() {
        val peer = s.peer ?: return
        notice(Notice.Inactivity((PROMPT_MS / 1000).toInt()), true)
        timers.prompt = clock.schedule(PROMPT_MS) {
            signal.emit("hang-up", JSONObject().put("to", peer.id).put("reason", "inactive"))
            end(EndReason.INACTIVE)
        }
    }

    /**
     * The path is relayed or not: relayed time counts whenever it is, limit or none (a limit that comes
     * back, someone exempt having left the meeting, counts what went before); time on a direct path
     * does not count.
     */
    private fun relayCount(relayed: Boolean) {
        if (relayed && relaySince == 0L) {
            relaySince = clock.now()
        } else if (!relayed && relaySince != 0L) {
            relaySpent += clock.now() - relaySince
            relaySince = 0L
        }
        applyRelayLimit()
    }

    /** The call's relay limit changed (the ring's, `call-joined`'s, a meeting's people coming or going). */
    private fun setRelayLimit(limit: RelayLimit?) {
        if (s.relayLimit == limit) return
        stateFlow.update { it.copy(relayLimit = limit) }
        applyRelayLimit()
    }

    /**
     * The host's limit on the call's relayed time (call-protocol.md 4): warned at its `warnS`, ended at
     * its `limitS` (a meeting by `meeting-end`, a two-person call by `hang-up`); none while the path is
     * direct or the call has no limit.
     */
    private fun applyRelayLimit() {
        timers.relayWarn?.cancel()
        timers.relayEnd?.cancel()
        val limit = s.relayLimit
        if (limit == null || relaySince == 0L || s.phase !in inCallPhases) {
            stateFlow.update { it.copy(notices = it.notices.filterNot { n -> n is Notice.RelayWarning }) }
            return
        }
        val spent = relaySpent + clock.now() - relaySince
        val end = limit.limitS * 1000L
        if (spent >= end) return relayLimitReached()
        val warn = limit.warnS * 1000L
        if (limit.warnS > 0) {
            timers.relayWarn = clock.schedule((warn - spent).coerceAtLeast(0)) {
                notice(Notice.RelayWarning(((end - maxOf(warn, spent) + 59_999) / 60_000).toInt()), true)
            }
        }
        timers.relayEnd = clock.schedule(end - spent) { relayLimitReached() }
    }

    private fun relayLimitReached() {
        val meeting = s.meeting
        if (meeting != null) {
            signal.emit("meeting-end", JSONObject().put("callId", meeting.callId).put("reason", EndReason.RELAY_LIMIT.wire))
        } else {
            s.peer?.let { signal.emit("hang-up", JSONObject().put("to", it.id).put("reason", EndReason.RELAY_LIMIT.wire)) }
        }
        end(EndReason.RELAY_LIMIT)
    }

    // ------------------------------------------------------------------------------------------
    // Media, captions, pointer, notices
    // ------------------------------------------------------------------------------------------

    private fun answeredOrPlacedLive() = answered && s.phase in inCallPhases

    private fun videoSource(): VideoSource = when {
        s.screen -> VideoSource.SCREEN
        s.camera && !s.audioOnly -> VideoSource.CAMERA
        else -> VideoSource.NONE
    }

    /** `call-media`: once the call is joined and on every change (`hold` only while held). */
    private fun tellMedia() {
        val peer = s.peer ?: return
        if (!joined) return
        val data = JSONObject().put("to", peer.id).put("mic", s.mic && !s.held).put("camera", s.camera).put("screen", s.screen)
        if (s.held) data.put("hold", true)
        signal.emit("call-media", data)
    }

    private fun captionsRunning() = (s.captions.shown || s.captions.othersShowing) && !captionsStopped

    /** The microphone's feed runs while captions run, the microphone is sent and the call is live. */
    private fun refreshCaptions() {
        val running = captionsRunning()
        // The speech route's feed only in a kit without AI on the phone (5: never both, never a fallback)
        captionFeed.active = ai == null && running && s.mic && !s.held && s.phase == Phase.IN_CALL
        notice(Notice.CaptionsOn, s.captions.shown || s.captions.othersShowing)
        aiCaptions()
    }

    /** The call's AI, made at its first use in a call that has a peer and an id. */
    private fun aiPart(): CallAiPart? {
        aiPart?.let { return it }
        // Without :enigmals-ai the consent part runs all the same (refusal, the question, the marks)
        val factory = ai ?: CallAiFactory { _, _, _, _, _ -> NoCallAi }
        val peer = s.peer ?: return null
        val callId = s.callId ?: return null
        val consent = CallConsent(ME)
        lateinit var part: CallAiPart
        val listener = object : CallAi.Listener {
            override fun onLine(voice: String, id: String, text: String, final: Boolean, lang: String, spokenAt: Long?) {
                if (aiPart === part) part.line(voice, id, text, final, lang, spokenAt)
            }

            override fun onStopped(voice: String, reason: String) {
                if (aiPart === part) part.stopped(voice, reason)
            }

            override fun onTranscriptError(code: String) {
                if (aiPart === part) part.transcriptFailed(code)
            }
        }
        val callAi = factory.open(callId, ME, consent, { task -> clock.schedule(0) { task.run() } }, listener)
        part = CallAiPart(
            ai = callAi,
            consent = consent,
            peerId = peer.id,
            peerName = { s.peer?.name.orEmpty() },
            myLanguage = config.language.substringBefore('-').lowercase(),
            sendData = { message -> pc?.sendData(message) },
            emit = { event, data -> signal.emit(event, data) },
            callId = { s.callId },
            now = { clock.now() },
            onState = { ai -> stateFlow.update { it.copy(ai = ai) } },
            onLine = { line ->
                stateFlow.update { it.copy(captions = it.captions.copy(peerStatus = null)) }
                addLine(line)
            },
            onTranslation = { id, translation ->
                stateFlow.update { state ->
                    val lines = state.captions.lines.map { if (it.id == id) it.copy(translation = translation.take(MAX_LINE)) else it }
                    state.copy(captions = state.captions.copy(lines = lines))
                }
            },
            inMeeting = { s.meeting != null },
        )
        aiPart = part
        aiNow = callAi
        aiPeer = peer.id
        part.captions(reading = s.captions.shown, peerReading = s.captions.othersShowing, translating = s.captions.translation, live = s.phase == Phase.IN_CALL && !s.held, mic = s.mic)
        return part
    }

    /** The captions' switches to the call's AI; a reader whose peer nobody can caption is told `unsupported`. */
    private fun aiCaptions() {
        aiMic = s.mic && !s.held
        val live = s.phase == Phase.IN_CALL && !s.held
        // Every live call runs the consent part (with or without :enigmals-ai): refusal, the question, the marks
        if (aiPart == null && !live) return
        val part = aiPart() ?: return
        part.captions(reading = s.captions.shown, peerReading = s.captions.othersShowing, translating = s.captions.translation, live = live, mic = s.mic)
        if (ai != null && s.captions.shown && s.ai.peerMode == "off" && !s.ai.peerRefused) {
            stateFlow.update { it.copy(captions = it.captions.copy(peerStatus = "unsupported")) }
        }
    }

    private fun addLine(line: CaptionLine) {
        stateFlow.update { it.copy(captions = it.captions.copy(lines = (it.captions.lines + line).takeLast(MAX_LINES))) }
        eventFlow.tryEmit(EngineEvent.CaptionLineArrived(line))
    }

    /** A `call-notice` of the peer: its standing notice on (its words, or the host's text), or off. */
    private fun standing(data: JSONObject) {
        val code = data.optString("code")
        val others = s.notices.filterIsInstance<Notice.Standing>().filterNot { it.from == peer(data) && it.code == code }
        if (!data.optBoolean("on")) return setStanding(others)
        val notice = standingOf(data) ?: return
        setStanding(others + notice)
        eventFlow.tryEmit(EngineEvent.NoticeShown(notice))
    }

    private fun standingOf(data: JSONObject): Notice.Standing? =
        StandingNotices.read(data.optString("from"), data.optString("code"), data.optString("text").takeIf { data.has("text") && !data.isNull("text") })

    /** The call's standing notices, at most [StandingNotices.MAX], in place of those it had. */
    private fun setStanding(list: List<Notice.Standing>) {
        stateFlow.update { state -> state.copy(notices = state.notices.filterNot { it is Notice.Standing } + list.takeLast(StandingNotices.MAX)) }
    }

    private fun notice(notice: Notice, on: Boolean) {
        val has = s.notices.any { it::class == notice::class }
        if (on && !has) {
            stateFlow.update { it.copy(notices = it.notices + notice) }
            eventFlow.tryEmit(EngineEvent.NoticeShown(notice))
        } else if (!on && has) {
            stateFlow.update { it.copy(notices = it.notices.filterNot { n -> n::class == notice::class }) }
        }
    }

    private fun pointerMessage(message: String) {
        if (message.length > POINTER_MAX_CHARS) return
        val data = runCatching { JSONObject(message) }.getOrNull() ?: return
        when (data.optString("t")) {
            // A phone cannot draw over other apps: asked to allow a pointer on its own screen, it declines
            "ask" -> if (s.screen) sendPointer(JSONObject().put("t", "decline")) else eventFlow.tryEmit(EngineEvent.PointerAsked)
            "allow" -> if (s.pointer.asked) {
                pointerAskTimer?.cancel()
                stateFlow.update { it.copy(pointer = PointerState(asked = false, allowed = true)) }
            }
            "decline", "stop" -> {
                pointerAskTimer?.cancel()
                stateFlow.update { it.copy(pointer = PointerState()) }
            }
        }
    }

    private fun sendPointer(message: JSONObject) {
        pc?.sendPointer(message.toString())
    }

    private fun place(value: Double): Double = (value.coerceIn(0.0, 1.0) * 10_000).roundToLong() / 10_000.0

    // ------------------------------------------------------------------------------------------
    // Ends
    // ------------------------------------------------------------------------------------------

    private fun startHeartbeat() {
        val callId = s.callId ?: return
        timers.heartbeat?.cancel()
        timers.heartbeat = repeat(CALL_ALIVE_MS, now = true) {
            s.peer?.let { signal.emit("call-heartbeat", JSONObject().put("to", it.id).put("callId", callId)) }
        }
        // The media path up, said while the connection is: the server keeps the call as long as it is
        // said while the other side's window is gone (its app in the background, its socket lost)
        timers.mediaBeat?.cancel()
        timers.mediaBeat = repeat(MEDIA_ALIVE_MS, now = false) {
            val peer = s.peer
            if (joined && linkUp && s.meeting == null && peer != null) signal.emit("call-media-alive", JSONObject().put("to", peer.id).put("callId", callId))
        }
    }

    /** A timer that runs `task` every `every` ms (and at once when `now`). */
    private fun repeat(every: Long, now: Boolean, task: () -> Unit): Cancellable {
        var next: Cancellable? = null
        var gone = false
        fun loop() {
            next = clock.schedule(every) {
                if (gone) return@schedule
                task()
                loop()
            }
        }
        if (now) task()
        loop()
        return Cancellable {
            gone = true
            next?.cancel()
        }
    }

    /** This window's call moved to another window of the person (call-moved, or the lock names another): it lets go quietly. */
    private fun letGo() {
        when (s.phase) {
            Phase.INCOMING_RINGING -> {
                eventFlow.tryEmit(EngineEvent.RingOverElsewhere(true))
                ringOver(EndReason.ANSWERED_ELSEWHERE)
            }
            Phase.IDLE, Phase.ENDED -> Unit
            else -> end(EndReason.MOVED)
        }
    }

    /** A ring that ends unanswered here goes back to idle (states/calls.js), with why. */
    private fun ringOver(reason: EndReason) {
        stop()
        stateFlow.update { it.copy(phase = Phase.IDLE, endReason = reason) }
        eventFlow.tryEmit(EngineEvent.Ended(reason))
    }

    private fun end(reason: EndReason) {
        if (s.phase == Phase.ENDED || s.phase == Phase.IDLE) return
        stop()
        stateFlow.update { it.copy(phase = Phase.ENDED, endReason = reason, screen = false, notices = emptyList(), pointer = PointerState()) }
        eventFlow.tryEmit(EngineEvent.Ended(reason))
    }

    private fun stop() {
        timers.cancelAll()
        pointerAskTimer?.cancel()
        captionFeed.active = false
        aiNow = null
        aiPeer = null
        aiPart?.close()
        aiPart = null
        pc?.close()
        pc = null
    }

    private fun reset() {
        stop()
        era += 1
        doubted.clear()
        taken = false
        timers = Timers()
        placed = false
        answered = false
        joined = false
        remoteSet = false
        queued.clear()
        earlyAnswer = null
        theirCodec = null
        use = config.device.choose(null)
        pendingOffer = null
        theirEarly = null
        freshPending = false
        qualityRev = 0
        captionsStopped = false
        pieces.clear()
        lastHeard = 0L
        lastTold = null
        relaySpent = 0L
        relaySince = 0L
        lostSince = 0L
        setupTold = false
        linkUp = false
        theirReach = null
        predicted = StartPolicy.DEFAULT.predicted
        relayOnly = false
        widenAtAnswer = false
        restartAt = 0L
        answerSent = false
    }

    companion object {
        const val RING_LIMIT_MS = 60_000L
        const val CALL_ALIVE_MS = 15_000L
        /** While its connection is up, the engine says so to the server this often (`call-media-alive`). */
        const val MEDIA_ALIVE_MS = 5_000L
        const val RECONNECT_RETRY_MS = 5_000L
        const val RECONNECT_NOTICE_MS = 3_000L
        /** A lost connection (or one made again) not up after this long ends the call: the owner's 10 s (3 December). */
        const val RECONNECT_LIMIT_MS = 10_000L
        const val CONNECT_LIMIT_MS = 30_000L
        const val INACTIVE_MS = 5 * 60_000L
        const val PROMPT_MS = 60_000L

        /** A relay-only connection not up this long after its offer and answer were set opens every path. */
        const val RELAY_FIRST_MS = 3_000L

        /** While relayed, a direct path is tried this often. */
        const val RELAY_RETRY_MS = 30_000L

        /** This side's restart waits for its answer this long at most before another may go. */
        const val RESTART_PENDING_MS = 15_000L

        /** How often the stats are read for the rules (the web's voice stats: every 5 s). */
        const val RULES_EVERY_MS = 5_000L

        /** The other side is told of a touch at most this often; of one that answers the prompt, a second after the last. */
        const val TELL_EVERY_MS = 60_000L
        const val TELL_ANSWER_MS = 1_000L
        const val POINTER_ASK_MS = 30_000L

        /** This person in the call's consent record (the other side is its peer id). */
        const val ME = "me"
        const val POINTER_PER_SECOND = 20
        const val POINTER_MAX_CHARS = 100
        const val MAX_QUEUED = 100

        /** This side's candidates kept to send again (the web's MAX_KEPT_CANDIDATES). */
        const val MAX_KEPT_CANDIDATES = 50
        const val MAX_LINE = 2000
        const val MAX_LINES = 100
    }
}
