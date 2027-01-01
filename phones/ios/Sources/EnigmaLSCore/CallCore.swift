import Foundation

/// The signalling the core speaks through: the shell's own Socket.IO connection (`SocketIOClient`),
/// or the tests' fake.
public protocol CallSignalling: AnyObject {
    /// This connection's socket id now (the `sid` a lock names), nil while it is down.
    var socketId: String? { get }
    func emit(_ event: String, _ payload: JSON, ack: ((JSON?) -> Void)?)
}

/// `POST /api/calls/speech/:peerId?lang=` with the shell's `native-call` token: a piece of 16 kHz
/// 16-bit mono PCM in, its text out (call-protocol.md 3.5).
public enum SpeechResult: Equatable, Sendable {
    case text(String)
    /// 503: the speech model is away (`caption-status` `stopped`).
    case unavailable
    /// 404, 429, offline: the piece is dropped.
    case dropped
}

public protocol SpeechRoute: AnyObject {
    func transcribe(_ piece: Data, peerId: String, language: String?, done: @escaping (SpeechResult) -> Void)
}

/// What the session told about the call, beyond the ring (NativeSession.Grant).
public struct CallSetup: Equatable, Sendable {
    public var iceServers: [IceServer] = []
    /// The admin's codec mode: `auto`, `h264` or `vp9`.
    public var videoCodec: String?
    /// The person's language, for the speech route.
    public var language: String?
    /// The call the session named (its id; a meeting's when `meeting`), and its other person.
    public var callId: String?
    public var peerId: String?
    public var meeting = false
    /// The call's context as the host checked it, sent with a call this phone places.
    public var context: JSON?
    /// The host's locator of the conversation, or nil: none given.
    public var path: String?
    /// The call's relay limit as the session said (a ring's and `call-joined`'s say it again).
    public var relayLimit: RelayLimit?
    /// The other person's name, as the session or the push said.
    public var peerName: String?
    /// A call this phone places: the other person's reach class, as the session said.
    public var peerReach: ReachClass?
    public init() {}

    public init(grant: NativeSession.Grant) {
        iceServers = grant.iceServers
        videoCodec = grant.videoCodec
        language = grant.language
        callId = grant.call.callId
        peerId = grant.call.peerId.isEmpty ? nil : grant.call.peerId
        meeting = grant.call.meeting
        context = grant.call.context
        path = grant.call.path
        relayLimit = grant.call.relayLimit
        peerName = grant.call.name
        peerReach = grant.call.peerReach
    }
}

/// What came of an answer, for CallKit, which fulfils its answer only once the signalling answered
/// (app-shell-calls.md 3.3, step 4).
public enum AnswerOutcome: Equatable, Sendable {
    case confirmed
    /// Another device of the person answered first.
    case elsewhere
    /// The call was over before the answer took.
    case failed
}

/// The call engine of a shell: call protocol 2 (docs/design/call-protocol.md) as one more window
/// of the person, the engine's interface of its section 6, and the rules of the web's `useCall.js`
/// a native engine has to keep. Pure Swift on Foundation: the connection is a `PeerLink`, the
/// signalling a `CallSignalling`, time a `CallScheduler`; the fixtures replay it on Linux.
///
/// Not thread-safe: everything runs on the engine's queue (the main queue in the app).
public final class CallCore: CallEngine {
    // call-protocol.md section 4
    public static let ringLimitMs: Double = 60_000
    public static let aliveMs: Double = 15_000
    public static let reconnectRetryMs: Double = 5_000
    public static let reconnectNoticeMs: Double = 3_000
    /// A lost link (or one made again) not up after this long ends the call: the owner's 10 s (3 December).
    public static let reconnectLimitMs: Double = 10_000
    public static let connectLimitMs: Double = 30_000
    public static let inactiveMs: Double = 5 * 60_000
    public static let promptMs: Double = 60_000
    /// While its link is up, the engine says so to the server this often (`call-media-alive`): the
    /// call goes on while the other side's window is gone (its app in the background, its socket lost).
    public static let mediaAliveMs: Double = 5_000
    /// How long CallKit's answer waits for the server's acknowledgement before it goes ahead.
    public static let answerAckMs: Double = 8_000
    public static let pointerAskMs: Double = 30_000
    /// A tap or a shared screen here keeps the call for the other side too: told at most this often.
    public static let tellEveryMs: Double = 60_000
    /// Pointer moves at most 20 a second.
    public static let pointerMoveMs: Double = 50
    public static let maxQueuedCandidates = 100
    /// One's own candidates kept to send again once the other side's answer is set (as the web's 50).
    public static let maxKeptCandidates = 50
    public static let maxLines = 200
    /// A peer's data channel: a burst of 40 messages, then 20 a second; the rest is dropped (web/ai/src/call.ts).
    public static let dataBurst = DataBudget.burst
    public static let dataPerSecond = DataBudget.perSecond
    // The path a call starts on (docs/design/reach-sensor.md 1, the web's relayUpgrade.js): a
    // connection on the relay alone that is not up this long after its first exchange opens every
    // path; a relayed path is tried again this often by the side that placed the call, never while
    // a restart waits this long for its answer; and read again this long after a restart was answered
    public static let relayFirstMs: Double = 3_000
    public static let relayRetryMs: Double = 30_000
    public static let restartPendingMs: Double = 15_000
    public static let pathChecksMs: [Double] = [3_000, 10_000]

    public private(set) var state = CallState() {
        didSet {
            guard state != oldValue else { return }
            // The device's AI is told whether a call of the app is live: the page's plugin may not
            // recognise anything meanwhile (the review's I-1)
            if let ai, busy != aiToldLive {
                aiToldLive = busy
                ai.callLive(busy)
            }
            onChange?(state)
        }
    }
    private var aiToldLive = false
    public var onChange: ((CallState) -> Void)?
    public var onEvent: ((CallEvent) -> Void)?
    /// CallKit's answer waits for this.
    public var onAnswerSettled: ((AnswerOutcome) -> Void)?
    public var setup = CallSetup()
    /// The reach sensor: this device's class for the start rule and `call-user`, and the
    /// `call-reach` told on a socket that connects; nil: none.
    public var reach: CallReach?
    /// The microphone's audio for the old speech route (WebRTC's capture delegate pushes into it),
    /// used only without the device's AI.
    public let captionAudio: CaptionPieces
    /// The device's AI (on-device-ai.md 10.2): captions recognised on this device, lines on the call's
    /// own data channel, translation here, a transcript kept here. With it the engine never sends audio
    /// or a line to the service (`live-spoken-line`, the speech route, `caption-translation`); nil: the
    /// old speech route of call-protocol.md 3.5, which the design's step A9 removes.
    public var ai: CallAI? {
        didSet { aiConfigured() }
    }
    /// The call's id on the server, once known.
    public private(set) var callId: String?
    /// This side placed the call (it offers the restarts).
    public private(set) var placed = false

    private let scheduler: CallScheduler
    /// What the engine sends goes in its order, its descriptions signed where the phone has the person's keys.
    private let signalling: CallSignalling
    private let signed: SignedCalls?
    /// The description whose event is being heard now, for the connection that takes it (`take`)
    private var hearing: Heard?
    /// The descriptions the current connection took that were not checked, and whether it took any
    private var doubted: [Heard] = []
    private var taken = false
    /// Which call this is: a description of one that is over ends no other
    private var era = 0
    /// Closed for good: nothing is heard any more
    private var closed = false
    private let host: CallHost
    private let speech: SpeechRoute
    private let app: String
    private let hop: (@escaping () -> Void) -> Void

    private var link: PeerLink?
    private var linkState: LinkState = .new
    /// The context a call this phone places is sent with (the session's)
    private var context: JSON?
    private var answered = false
    private var up = false
    private var reported = false
    private var answeredAt: Double = 0
    private var ringCallId: String?
    private var ringEarly = false
    private var ringOffer: SessionDescription?
    private var earlyAnswer: SessionDescription?
    private var earlyRemoteSet = false
    private var answerWhenReady = false
    private var earlyInFlight = false
    private var theirCodec: JSON?
    private var use: String?
    private var queued: [IceCandidate] = []
    private var ownCandidatesHeld: [IceCandidate] = []
    private var mayTrickle = false
    /// One's own candidates sent on this connection, sent again after an answer is set
    private var ownSent: [IceCandidate] = []
    /// The early answer this side's call took while it rang (its SDP)
    private var earlyAnswerSdp: String?
    private var ownSids: Set<String> = []
    private var foreground: Bool
    private var cameraWanted = false
    private var answerPending = false
    private var qualityRev = 0
    /// The host's standing notices about the other side, on now (`call-notice`, `call-state`)
    private var standing: [CallNotice] = []
    private var relayWarning: Int?
    private var promptLeft: Int?
    private var lastActivity: Double = 0
    private var lastTold: Double = -.infinity
    /// The voices of the connection's stats, and when they were last read (`listenForVoices`)
    private var voices = Voices()
    private var voicesAt: Double = 0
    private var lastPointerMove: Double = -.infinity
    private var captionStopped = false
    private var relaySpent: Double = 0
    private var relaySince: Double?
    /// The other side's reach class (the session, the ring or `call-joined`)
    private var theirReach: ReachClass?
    /// What the start rule predicted (`call-setup`): `direct`, `relay` or `unknown`
    private var predicted = "unknown"
    /// The connection started on the relay alone and has not opened every path yet
    private var relayFirst = false
    /// Every path was opened: the restart toward them goes once it may (answered, nothing pending)
    private var upgradeWanted = false
    /// A restart this side offered waits for its answer until then
    private var restartPendingUntil: Double = 0
    /// The last path told in a `call-relay` that was not the relay's first seconds
    private var reportedRelayed: Bool?
    // The device's AI (on-device-ai.md 5, 6): the other device's hello, this one's last, the data
    // channel open, what is recognised and in which language, what stopped by itself, the kept
    // transcript, the consent's rule, and the other person's refusal of captions of their voice
    private var peerHello: AIHello?
    private var helloSent: AIHello?
    private var dataOpen = false
    private var recognising: [CaptionSource: String] = [:]
    private var aiStopped: [CaptionSource: String] = [:]
    private var transcriptSink: CallTranscriptSink?
    private var gate = TranscriptGate()
    /// The other person's refusal of captions as the service relayed it (their hello may say it too)
    private var peerRefusedCaptions = false
    /// The other device's data channel within its budget (a burst, then a rate): checked before any work,
    /// here for a link that does not count it on its own thread before the hop (`PeerLink.countsDataBudget`)
    private let dataBudget = DataBudget()

    private var ringTimer: CallTimer?
    private var heartbeat: CallTimer?
    private var mediaBeat: CallTimer?
    private var connectTimer: CallTimer?
    private var retryTimer: CallTimer?
    private var noticeTimer: CallTimer?
    private var limitTimer: CallTimer?
    private var answerTimer: CallTimer?
    private var rulesTimer: CallTimer?
    private var relayWarnTimer: CallTimer?
    private var relayLimitTimer: CallTimer?
    private var pointerTimer: CallTimer?
    private var relayFirstTimer: CallTimer?
    private var relayRetryTimer: CallTimer?
    private var pathTimers: [CallTimer] = []

    /// `app`: the shell's tag on `call-user` and `answer-call` (`ios`); `foreground`: the app is in
    /// front now (the camera may run); `identity`: the person's keys, offers and answers signed and
    /// checked (docs/design/e2ee.md 4.1.2; nil: every call as before the signatures); `hop`: moves a
    /// caption piece from the audio thread to the engine's queue.
    public init(scheduler: CallScheduler, signalling: CallSignalling, host: CallHost, speech: SpeechRoute,
                app: String = "ios", foreground: Bool, identity: CallIdentity? = nil,
                hop: @escaping (@escaping () -> Void) -> Void = { $0() }) {
        self.scheduler = scheduler
        let signed = identity.map { SignedCalls(socket: signalling, identity: $0, scheduler: scheduler) }
        self.signed = signed
        self.signalling = signed ?? signalling
        self.host = host
        self.speech = speech
        self.app = app
        self.foreground = foreground
        self.hop = hop
        captionAudio = CaptionPieces(now: scheduler.now)
        captionAudio.onPiece = { [weak self] piece in
            hop { self?.transcribe(piece) }
        }
        signed?.hear = { [weak self] in self?.hear($0, $1, $2) }
        signed?.refused = { [weak self] in self?.refuse($0, $1) }
        signed?.late = { [weak self] in self?.foundLate($0, $1) }
    }

    /// The app is done with this engine: an event still being checked is not heard, and rings nothing.
    public func close() { closed = true }

    private var peerId: String? { state.peer?.id }
    private var busy: Bool { ![.idle, .ended, .incomingRinging].contains(state.phase) }
    private var live: Bool { [.inCall, .reconnecting].contains(state.phase) }

    // MARK: - Commands (call-protocol.md section 6)

    public func start(peer: CallPeer, media: CallMedia, context: JSON?) {
        guard state.phase == .idle || state.phase == .ended else { return }
        fresh()
        placed = true
        self.context = HostContext.checked(context)
        state.relayLimit = setup.relayLimit
        state.peer = peer
        state.media = media
        state.phase = .outgoingOpening
        cameraWanted = media == .video
        theirReach = setup.peerReach
        let mine = reach?.mine()
        let link = startLink(mine: mine)
        link.makeOffer(iceRestart: false) { [weak self, weak link] result in
            guard let self, let link, link === self.link, self.state.phase == .outgoingOpening else { return }
            guard case .success(let offer) = result else { return self.end(.connectFailed) }
            self.signalling.emit("call-user", .fields([
                ("to", .string(peer.id)), ("offer", offer.json), ("media", .string(media.wire)),
                ("context", self.context ?? .null), ("codec", CodecChoice.ownProfile()),
                ("early", .bool(true)), ("app", .string(self.app)), ("reach", mine.map { .string($0.rawValue) })
            ]), ack: nil)
            self.state.phase = .outgoingRinging
            self.releaseOwnCandidates()
            self.ringTimer = self.scheduler.after(CallCore.ringLimitMs) { [weak self] in self?.ringRanOut() }
        }
    }

    public func answer() {
        guard state.phase == .incomingRinging, let link, peerId != nil else { return onAnswerSettled?(.failed) ?? () }
        ringTimer?.cancel()
        answered = true
        answerPending = true
        answeredAt = scheduler.now()
        state.phase = .connecting
        if state.peer?.guest == true { link.setRelayOnly(false) }
        cameraWanted = state.media == .video
        state.camera = cameraWanted && foreground
        sendTracks()
        // The answer made while it rang goes again; one being made goes once it is there (WebRTC
        // refuses a second answer to the same offer); else the answer is made now, or once the
        // ring's offer is set
        if let earlyAnswer {
            sendAnswer(earlyAnswer)
        } else if link.hasRemoteDescription, !earlyInFlight {
            answerOffer(reply: "answer-call")
        } else {
            answerWhenReady = true
        }
        startHeartbeat()
        connectTimer = scheduler.after(CallCore.connectLimitMs) { [weak self] in
            guard let self, !self.up else { return }
            self.failToConnect()
        }
        if linkState == .connected || linkState == .completed { linkUp() }
        upgrade()
    }

    public func decline() {
        guard state.phase == .incomingRinging, let peerId else { return }
        signalling.emit("hang-up", ["to": .string(peerId), "decline": true], ack: nil)
        ringOver(.declined)
    }

    public func hangUp() {
        guard let peerId else { return }
        switch state.phase {
        case .incomingRinging:
            decline()
        case .outgoingOpening, .outgoingRinging:
            signalling.emit("hang-up", ["to": .string(peerId)], ack: nil)
            end(.cancelled)
        case .connecting, .inCall, .reconnecting:
            if let meeting = state.meeting, meeting.waitingForPage {
                signalling.emit("meeting-leave", ["callId": .string(meeting.callId)], ack: { _ in })
            } else {
                signalling.emit("hang-up", ["to": .string(peerId)], ack: nil)
            }
            end(.left)
        case .idle, .ended:
            break
        }
    }

    public func setMic(_ on: Bool) {
        guard state.mic != on else { return }
        state.mic = on
        guard answered else { return }
        sendTracks()
        tellMedia()
        updateListening()
    }

    /// The camera turned on in voice only (the call's, chosen or by itself, on either side) brings the
    /// pictures back for both sides first, as Turn video back on does (the owner, 2026-12-02: "the cam
    /// should do it too"); the camera's button shows off while no picture goes (CallScreenModel.cameraSends).
    public func setCamera(_ on: Bool) {
        if on, state.audioOnly { setAudioOnly(false) }
        cameraWanted = on
        applyCamera()
    }

    public func flipCamera() { host.flipCamera() }

    public func setBlur(_ on: Bool) {
        state.blur = on
        host.setBlur(on)
    }

    public func startScreenShare() {
        guard answered, !state.screen else { return }
        state.screen = true
        link?.sendVideo(.screen)
        tellMedia()
        activity()
    }

    public func stopScreenShare() {
        guard state.screen else { return }
        state.screen = false
        state.pointer.theirs = nil
        link?.sendVideo(videoSending)
        tellMedia()
    }

    public func setCaptions(_ on: Bool) {
        guard state.captions.shown != on, let peerId else { return }
        state.captions.shown = on
        // Turned on again: what stopped by itself is tried again
        if on { aiStopped = [:] }
        signalling.emit("captions-shown", ["to": .string(peerId), "on": .bool(on)], ack: nil)
        captionsChanged()
    }

    public func setTranslation(_ on: Bool) {
        guard let peerId else { return }
        state.captions.translation = on
        // On the device with the kit's AI (5.5): the service's translation is never asked
        guard ai == nil else { return updateAI() }
        signalling.emit("caption-translation", ["to": .string(peerId), "on": .bool(on)], ack: nil)
    }

    /// This side keeps a transcript on this device, or stops (6.2): the other side is asked, and its
    /// words are written only while its yes stands. Needs the kit's AI.
    public func keepTranscript(_ on: Bool) {
        guard let ai, let peerId, state.transcript.keeping != on else { return }
        let now = scheduler.now()
        if on {
            guard live, let callId,
                  let sink = ai.keepTranscript(TranscriptCall(callId: callId, peerId: peerId, peerName: state.peer?.name ?? "",
                                                              context: context, startedAt: now)) else { return }
            transcriptSink = sink
            sink.consent(ConsentEntry(person: nil, what: .keeps, at: now))
            // What holds of the other person's answer and refusal when it begins (an answer holds for the call)
            if let answer = peerAnswer() { sink.consent(ConsentEntry(person: peerId, what: answer ? .allowed : .denied, at: now)) }
            if peerRefused { sink.consent(ConsentEntry(person: peerId, what: .refusedCaptions, at: now)) }
        } else {
            closeTranscript(at: now)
        }
        state.transcript.keeping = on
        signalling.emit("call-ai", CallAIWire.switched(to: peerId, feature: .transcript, on: on), ack: nil)
        refreshNotices()
        updateAI()
    }

    /// This person's answer to the other side's transcript (no answer is no; it can be taken back).
    /// Works without the kit's AI: a phone that keeps nothing still answers for its person's words.
    public func answerTranscript(allow: Bool) {
        guard let peerId, state.transcript.myAnswer != allow else { return }
        state.transcript.myAnswer = allow
        signalling.emit("call-ai-consent", CallAIWire.consent(to: peerId, feature: .transcript, allow: allow), ack: nil)
        // Said again in the hello (the stricter of the two ways holds on the other side)
        updateAI()
    }

    /// This person refuses captions of their own voice, or takes it back (the owner's answer 6 of 13
    /// December): no device makes lines of it, this one's neither. Works without the kit's AI.
    public func refuseCaptions(_ on: Bool) {
        guard let peerId, state.captions.refused != on else { return }
        state.captions.refused = on
        signalling.emit("call-ai-consent", CallAIWire.consent(to: peerId, feature: .captions, allow: !on), ack: nil)
        updateAI()
    }

    public func setAudioOnly(_ on: Bool) {
        guard let peerId, answered else { return }
        qualityRev += 1
        state.audioOnly = on
        state.audioOnlyAuto = false
        link?.sendVideo(videoSending)
        signalling.emit("call-quality", ["to": .string(peerId), "audioOnly": .bool(on), "rev": .number(Double(qualityRev))], ack: nil)
    }

    public func keepCall() {
        guard let peerId else { return }
        signalling.emit("call-alive", ["to": .string(peerId)], ack: nil)
        lastTold = scheduler.now()
        heard()
    }

    public func askPointer() {
        guard live, state.peerMedia.screen, !state.pointer.asked, !state.pointer.allowed else { return }
        state.pointer.asked = true
        sendPointer(["t": "ask"])
        pointerTimer = scheduler.after(CallCore.pointerAskMs) { [weak self] in self?.state.pointer.asked = false }
    }

    /// A phone declines a pointer on its own shared screen by itself (it cannot draw over other apps,
    /// app-shell-calls.md 9.3), so no request of theirs waits here. What the call screen asks with it
    /// is this side's own: `allow: false` while this side may point stops pointing (`stopPointer`).
    public func answerPointer(allow: Bool) {
        if !allow { stopPointer() }
    }

    public func stopPointer() {
        guard state.pointer.allowed else { return }
        state.pointer.allowed = false
        sendPointer(["t": "stop"])
    }

    public func point(x: Double, y: Double, tap: Bool) {
        guard state.pointer.allowed else { return }
        let now = scheduler.now()
        guard tap || now - lastPointerMove >= CallCore.pointerMoveMs else { return }
        if !tap { lastPointerMove = now }
        let round = { (value: Double) in (min(1, max(0, value)) * 10_000).rounded() / 10_000 }
        sendPointer(["t": .string(tap ? "ping" : "move"), "x": .number(round(x)), "y": .number(round(y))])
    }

    public func setRoute(_ route: AudioRoute) {
        state.earChosen = route == .earpiece
        host.setRoute(route)
    }

    /// Shell: the person's place goes to the app's page, which rejoins the call and opens its Add
    /// someone (app-shell-calls.md 9.6 A); this side lets go on the `call-moved` that follows. The app
    /// decides where that is: the kit hands it the locator, the peer and the media.
    public func addSomeone() {
        guard live, let peerId else { return }
        host.open(.addSomeone(locator: setup.path, peerId: peerId, media: state.camera ? .video : .voice))
    }

    /// Opens the call in the app (9.6 B and C): the meeting it grew into, by its id; else the
    /// conversation by the host's locator; else the call by its peer. The kit makes no path.
    public func open() {
        if let meeting = state.meeting {
            host.open(.meeting(meeting.callId))
        } else if setup.meeting, let id = setup.callId {
            host.open(.meeting(id))
        } else if let path = setup.path {
            host.open(.conversation(path))
        } else if let peer = peerId ?? setup.peerId {
            host.open(.call(peer))
        } else {
            host.open(.conversation(nil))
        }
    }

    // MARK: - From the app

    /// The app came to the front or left it (the camera may run only in front; state C hands over
    /// to the page as soon as the app is opened).
    public func setForeground(_ on: Bool) {
        foreground = on
        applyCamera()
        if on, state.meeting?.waitingForPage == true { open() }
    }

    /// The system held the call (a GSM call) or let it go on (CallKit's `CXSetHeldCallAction`): no
    /// audio either way, the connection and the heartbeat kept, the other side told.
    public func setHold(_ on: Bool) {
        guard answered, state.onHold != on else { return }
        state.onHold = on
        sendTracks()
        tellMedia()
        updateListening()
    }

    /// The call's servers as its session was renewed: their relay credentials run out, and Cloudflare
    /// cuts a relay whose credentials did. The next ICE restart gathers with them (a relayed call has
    /// one every `relayRetryMs`), and a new connection. Without a relay (a budget reached) nothing
    /// changes: what the connection holds carries the call for as long as it lasts.
    public func renewServers(_ fresh: [IceServer]) {
        guard fresh.contains(where: \.isRelay) else { return }
        setup.iceServers = fresh
        link?.setServers(fresh)
    }

    /// The device's network changed (NWPathMonitor): the side that placed the call restarts at once,
    /// the other asks it to.
    public func networkChanged() {
        guard answered, let peerId, link?.hasRemoteDescription == true else { return }
        if placed { offerRestart() } else { signalling.emit("call-network", ["to": .string(peerId)], ack: nil) }
    }

    /// Someone is there: a voice heard (`listenForVoices`), a touch (`activity`), or the other side
    /// says so (`call-alive`).
    private func heard() {
        lastActivity = scheduler.now()
        if promptLeft != nil {
            promptLeft = nil
            refreshNotices()
        }
    }

    /// A touch on the call screen: kept here, and told to the other side at most once a minute, at
    /// once when it answers the prompt.
    public func activity() {
        let every = promptLeft == nil ? CallCore.tellEveryMs : 1_000
        heard()
        guard let peerId, live, scheduler.now() - lastTold >= every else { return }
        lastTold = scheduler.now()
        signalling.emit("call-alive", ["to": .string(peerId)], ack: nil)
    }

    /// The audio route the system reports now, and the ones there are; `name`: the output's, which changes
    /// alone from one headset to another.
    public func routeChanged(_ route: AudioRoute, available: [AudioRoute], name: String? = nil) {
        var next = state
        next.route = route
        next.routes = available
        next.routeName = name
        state = next
    }

    /// The socket connected (again): the call's heartbeat names it at once, the other side is asked
    /// to tell its state again, a lost connection is restarted (call-protocol.md 1, `call-resync`);
    /// and the person's call is asked (`call-state`), which also rings a kept ring again.
    public func socketConnected() {
        if let sid = signalling.socketId { ownSids.insert(sid) }
        if answered, let peerId {
            beat()
            signalling.emit("call-resync", ["to": .string(peerId)], ack: nil)
            let lost = limitTimer != nil
            if placed {
                if lost || link?.hasLocalOffer == true { offerRestart() }
            } else if lost {
                signalling.emit("call-network", ["to": .string(peerId)], ack: nil)
            }
        }
        signalling.emit("call-state", .object([:]), ack: { [weak self] lock in
            if let lock, lock != .null { self?.lockChanged(lock) }
        })
        // This device's reach class, when it changed or a day passed (reach-sensor.md 4)
        if let told = reach?.tellNow() { signalling.emit("call-reach", told, ack: nil) }
    }

    // MARK: - From the server

    /// One event from the socket. With the person's keys an offer or an answer is checked first, and what
    /// comes after it waits for it (3 s at the most): `after` runs once this one was heard, or refused.
    public func receive(_ event: String, _ data: JSON, after: (() -> Void)? = nil) {
        if let signed { return signed.receive(event, data, after: after) }
        hear(event, data, nil)
        after?()
    }

    /// An event in its turn, its description checked by now.
    private func hear(_ event: String, _ data: JSON, _ description: Heard?) {
        guard !closed else { return }
        hearing = description
        heard(event, data)
        hearing = nil
        // A ring starts a call: its era is the one after its event
        description?.era = era
    }

    // MARK: - Whether the other side is who the service says (SignedCalls)

    /// The connection takes the other side's description: every one goes through here, so that a call is
    /// called checked by what its connection runs on, and by nothing else the service sent. One that was
    /// not checked counts from before it is applied, until that very one is checked after all (`foundLate`).
    private func take(_ link: PeerLink, _ description: SessionDescription, done: @escaping (Error?) -> Void) {
        if let hearing {
            taken = true
            if hearing.security != .verified, !doubted.contains(where: { $0 === hearing }) { doubted.append(hearing) }
            secured()
        }
        link.setRemote(description, done: done)
    }

    private func secured() {
        guard state.security != .refused else { return }
        state.security = !doubted.isEmpty ? .unchecked : taken ? .verified : nil
    }

    /// A description that was heard as not checked is checked now; one of a call that is over ends no other.
    private func foundLate(_ description: Heard, _ security: CallSecurity) {
        guard !closed, description.security == .unchecked else { return }
        description.security = security
        if security == .verified {
            guard doubted.contains(where: { $0 === description }) else { return }
            doubted.removeAll { $0 === description }
            secured()
        } else if description.era == era, state.phase != .idle, state.phase != .ended {
            refuse(description.event, description.data)
        }
    }

    /// A description that is not its person's: nothing connects by it, and a call or a ring with them ends,
    /// saying why.
    private func refuse(_ event: String, _ data: JSON) {
        guard !closed, let from = data["from"]?.string else { return }
        let on = state.phase != .idle && state.phase != .ended
        let theirs = on && from == peerId
        // Of a call that is over, or of nobody this phone is in a call with: nothing to stop
        guard theirs || event == "incoming-call" else { return }
        signalling.emit("hang-up", ["to": .string(from), "reason": .string(EndReason.connectFailed.rawValue)], ack: nil)
        guard !on || theirs else { return }
        if let meeting = state.meeting { signalling.emit("meeting-leave", ["callId": .string(meeting.callId)], ack: { _ in }) }
        if !on {
            // A ring that never rang here: who it said it was, for what the phone says of it
            fresh()
            state.peer = CallPeer(id: from, name: setup.peerName ?? "", guest: false)
            state.media = CallMedia(wire: data["media"]?.string ?? "video")
        }
        state.security = .refused
        if !on || state.phase == .incomingRinging { ringOver(.connectFailed) } else { end(.connectFailed) }
    }

    private func heard(_ event: String, _ data: JSON) {
        if let sid = signalling.socketId { ownSids.insert(sid) }
        let from = data["from"]?.string
        let fromPeer = from != nil && from == peerId
        switch event {
        case "incoming-call": incoming(data)
        case "call-joined": joined(data)
        case "call-early-answered":
            guard placed, fromPeer, !answered, earlyAnswerSdp == nil, let answer = SessionDescription(json: data["answer"]) else { return }
            theirCodec = data["codec"]
            earlyRemoteSet = true
            earlyAnswerSdp = answer.sdp
            setRemote(answer) { [weak self] in
                self?.resendCandidates()
                self?.firstExchange()
            }
        case "call-answered": callAnswered(data, fromPeer: fromPeer)
        case "call-moved":
            guard state.phase != .idle, state.phase != .ended, data["callId"]?.string == callId || data["peerId"]?.string == peerId else { return }
            if state.phase == .incomingRinging { return ringOver(.answeredElsewhere, elsewhere: true) }
            settle(.elsewhere)
            end(.moved)
        case "call-busy":
            if placed, fromPeer, busy { end(.busy) }
        case "call-refused":
            if placed, data["to"]?.string == peerId, busy { end(.refused) }
        case "ice-candidate":
            guard fromPeer, let candidate = IceCandidate(json: data["candidate"]) else { return }
            if let link, link.hasRemoteDescription {
                link.addCandidate(candidate)
            } else if queued.count < CallCore.maxQueuedCandidates {
                queued.append(candidate)
            }
        case "call-renegotiate": renegotiate(data, fromPeer: fromPeer)
        case "call-renegotiated":
            guard fromPeer, let answer = SessionDescription(json: data["answer"]) else { return }
            restartPendingUntil = 0
            setRemote(answer) { [weak self] in
                self?.resendCandidates()
                self?.firstExchange()
                self?.readPathAgain()
            }
        case "call-media": peerMediaChanged(data, fromPeer: fromPeer)
        case "call-quality":
            // A lower revision is left alone; of the same revision, audio only on wins (two changes
            // made at once settle the same on both sides: call-protocol.md); none (an older client's) is followed
            guard fromPeer, let audioOnly = data["audioOnly"]?.bool else { return }
            if let rev = data["rev"]?.number.map({ Int($0) }) {
                guard rev > qualityRev || (rev == qualityRev && (audioOnly || !state.audioOnly)) else { return }
                qualityRev = rev
            }
            state.audioOnly = audioOnly
            state.audioOnlyAuto = audioOnly && data["auto"]?.bool == true
            link?.sendVideo(videoSending)
        case "call-network-changed":
            if fromPeer, answered, placed { offerRestart() }
        case "call-resync":
            if fromPeer, answered { resyncAsked() }
        case "call-alive":
            if fromPeer { heard() }
        case "call-video":
            if fromPeer, let step = data["step"]?.string { link?.videoRequest(step) }
        case "call-hung-up": hungUp(data, fromPeer: fromPeer)
        case "call-state": lockChanged(data)
        case "call-shell-ask":
            guard data["callId"]?.string == callId else { return }
            switch data["ask"]?.string {
            case "captions-on": setCaptions(true)
            case "captions-off": setCaptions(false)
            default: break
            }
        case "captions-shown":
            guard fromPeer, let on = data["on"]?.bool else { return }
            state.captions.othersShowing = on
            captionsChanged()
        case "live-spoken-line":
            // The line's speaker is its `from`, named by the name this side holds for that person
            guard fromPeer, let text = data["text"]?.string else { return }
            if ai != nil {
                // An older build's line through the relay: the AI's, under the same refusal and consent
                return relayedLine(text)
            }
            state.captions.peerStatus = nil
            addLine(CaptionLine(mine: false, from: from, name: state.peer?.name ?? "", text: text))
        case "live-spoken-line-translated":
            guard fromPeer, let text = data["text"]?.string, let translation = data["translation"]?.string,
                  let index = state.captions.lines.lastIndex(where: { !$0.mine && $0.text == text }) else { return }
            state.captions.lines[index].translation = translation
        case "caption-status":
            guard fromPeer, let status = data["state"]?.string.flatMap(CaptionPeerStatus.init(rawValue:)) else { return }
            state.captions.peerStatus = status
        case "call-ai":
            guard fromPeer, let (feature, on) = CallAIWire.readSwitch(data), feature == .transcript else { return }
            let was = state.transcript.peerKeeps
            state.transcript.peerKeeps = on
            refreshNotices()
            if on, !was, state.transcript.myAnswer == nil { emit(.transcriptAsked) }
            // A keeper is told this side's answer again (it may have come before they kept)
            if on, let answer = state.transcript.myAnswer, let peerId {
                signalling.emit("call-ai-consent", CallAIWire.consent(to: peerId, feature: .transcript, allow: answer), ack: nil)
            }
        case "call-ai-consent":
            guard fromPeer, let from, let (feature, allow) = CallAIWire.readConsent(data) else { return }
            let now = scheduler.now()
            switch feature {
            case .transcript:
                // Recorded only when it changes what holds (the same answer said again is no change)
                let before = peerAnswer()
                state.transcript.peerAnswer = allow
                gate.answer(person: from, allow: allow, at: now)
                if peerAnswer() != before { transcriptSink?.consent(ConsentEntry(person: from, what: allow ? .allowed : .denied, at: now)) }
            case .captions:
                let before = peerRefused
                peerRefusedCaptions = !allow
                if peerRefused != before {
                    transcriptSink?.consent(ConsentEntry(person: from, what: allow ? .allowedCaptions : .refusedCaptions, at: now))
                }
            }
            updateAI()
        case "call-notice":
            guard fromPeer, busy, let from, let code = data["code"]?.string, let on = data["on"]?.bool else { return }
            standing.removeAll { CallCore.isStanding($0, from: from, code: code) }
            if on, let notice = StandingNotices.read(from: from, code: code, text: data["text"]?.string) {
                standing.append(notice)
                if standing.count > StandingNotices.max { standing.removeFirst(standing.count - StandingNotices.max) }
            }
            refreshNotices()
        case "meeting-upgraded": upgraded(data, fromPeer: fromPeer)
        case "meeting-people":
            guard let meeting = state.meeting, data["callId"]?.string == meeting.callId else { return }
            if let people = data["people"]?.array { state.meeting?.people = people }
            // Someone's coming or going changed the meeting's relay limit (null: lifted)
            if data["relayLimit"] != nil { setRelayLimit(RelayLimit(json: data["relayLimit"])) }
        case "meeting-ended":
            guard let meeting = state.meeting, data["callId"]?.string == meeting.callId else { return }
            end(data["reason"]?.string == EndReason.relayLimit.rawValue ? .relayLimit : .hungUp)
        default:
            break
        }
    }

    // MARK: - Ringing

    private func incoming(_ data: JSON) {
        guard let from = data["from"]?.string, let offer = SessionDescription(json: data["offer"]), offer.type == .offer else { return }
        if busy || state.phase == .connecting {
            if from != peerId {
                signalling.emit("hang-up", ["to": .string(from)], ack: nil)
            } else if data["rejoin"]?.bool == true, answered {
                rejoin(offer, codec: data["codec"], reply: "answer-call")
            }
            return
        }
        if state.phase == .incomingRinging {
            // The same ring again (asked by `call-state`, or the push's and the socket's): left alone
            if from == peerId, data["callId"]?.string == ringCallId { return }
            signalling.emit("hang-up", ["to": .string(from)], ack: nil)
            return
        }
        guard data["rejoin"]?.bool != true else { return }
        fresh()
        // A call link's guest is told by the ring's `guest`, never by its id
        let guestName = data["guest"]?["name"]?.string
        let guest = guestName != nil
        let name = guestName ?? setup.peerName ?? ""
        state.peer = CallPeer(id: from, name: name, guest: guest)
        state.media = CallMedia(wire: data["media"]?.string ?? "video")
        callId = data["callId"]?.string
        ringCallId = callId
        state.relayLimit = data["relayLimit"] != nil ? RelayLimit(json: data["relayLimit"]) : setup.relayLimit
        theirCodec = data["codec"]
        use = CodecChoice.choose(mode: setup.videoCodec, theirs: theirCodec)
        ringEarly = data["early"]?.bool == true
        ringOffer = offer
        state.phase = .incomingRinging
        emit(.ringing(state.peer!, state.media))
        ringTimer = scheduler.after(CallCore.ringLimitMs) { [weak self] in self?.ringOver(.noAnswer) }
        theirReach = ReachClass(wire: data["reach"])
        // A call link's guest's ring stays on the relay until answered (the host's addresses private)
        if guest { newLink(relayOnly: true) } else { startLink(mine: reach?.mine()) }
        setRemote(offer)
    }

    /// The ring is over here without a call: back to idle (as the web's window), with why.
    private func ringOver(_ reason: EndReason, elsewhere: Bool = false) {
        cleanup()
        state.phase = .idle
        state.endReason = reason
        if elsewhere { emit(.ringOverElsewhere(answered: true)) }
        emit(.ended(reason))
    }

    private func ringRanOut() {
        guard state.phase == .outgoingRinging || state.phase == .outgoingOpening, let peerId else { return }
        // The service holds the call's context: an unanswered ring names none
        signalling.emit("hang-up", ["to": .string(peerId), "unanswered": true], ack: nil)
        end(.noAnswer)
    }

    private func joined(_ data: JSON) {
        guard placed, data["peerId"]?.string == peerId, let id = data["callId"]?.string else { return }
        callId = id
        if let theirs = ReachClass(wire: data["peerReach"]) { theirReach = theirs }
        if let since = data["since"]?.number { state.since = since }
        if data["relayLimit"] != nil { setRelayLimit(RelayLimit(json: data["relayLimit"])) }
        if let ringsFor = data["ringsForMs"]?.number, ringTimer != nil, !answered {
            ringTimer?.cancel()
            ringTimer = scheduler.after(ringsFor) { [weak self] in self?.ringRanOut() }
        }
        if heartbeat == nil { startHeartbeat() }
    }

    private func callAnswered(_ data: JSON, fromPeer: Bool) {
        guard placed, fromPeer, !answered, state.phase == .outgoingRinging,
              let answer = SessionDescription(json: data["answer"]) else { return }
        ringTimer?.cancel()
        answered = true
        answeredAt = scheduler.now()
        if data["codec"] != nil { theirCodec = data["codec"] }
        state.phase = .connecting
        state.camera = cameraWanted && foreground
        if let early = earlyAnswerSdp, early != answer.sdp {
            // Answered on another device of theirs than the one whose answer was taken while it
            // rang: that connection leads nowhere; a new one is offered to the window that answered
            redial()
        } else {
            if !earlyRemoteSet {
                setRemote(answer) { [weak self] in
                    self?.resendCandidates()
                    self?.firstExchange()
                }
            }
            sendTracks()
        }
        connectTimer = scheduler.after(CallCore.connectLimitMs) { [weak self] in
            guard let self, !self.up else { return }
            self.failToConnect()
        }
        if linkState == .connected || linkState == .completed { linkUp() }
        upgrade()
    }

    private func sendAnswer(_ description: SessionDescription) {
        guard let peerId else { return }
        signalling.emit("answer-call", .fields([
            ("to", .string(peerId)), ("answer", description.json), ("codec", CodecChoice.ownProfile(use: use)), ("app", .string(app))
        ]), ack: { [weak self] ack in
            guard let self, self.answerPending else { return }
            if ack?["elsewhere"]?.bool == true {
                self.settle(.elsewhere)
                self.end(.answeredElsewhere)
            } else if ack?["ok"]?.bool == false {
                // The answer took no ring (over, the caller unreachable, the budget spent): nothing to
                // hang up; CallKit's answer fails once and the call ends as one the caller ended
                self.settle(.failed)
                self.end(.hungUp)
            } else {
                self.settle(.confirmed)
            }
        })
        releaseOwnCandidates()
        answerTimer = scheduler.after(CallCore.answerAckMs) { [weak self] in self?.settle(.confirmed) }
    }

    /// Tells CallKit how the answer went, once.
    private func settle(_ outcome: AnswerOutcome) {
        guard answerPending else { return }
        answerPending = false
        answerTimer?.cancel()
        answerTimer = nil
        onAnswerSettled?(outcome)
    }

    // MARK: - The connection

    @discardableResult
    private func newLink(relayOnly: Bool) -> PeerLink {
        link?.delegate = nil
        link?.close()
        let made = host.makeLink(iceServers: setup.iceServers, relayOnly: relayOnly)
        made.delegate = self
        link = made
        // What the connection before it took says nothing of this one
        doubted = []
        taken = false
        secured()
        voices = Voices()
        // A new connection's data channel opens anew; its hello goes then
        dataOpen = false
        helloSent = nil
        linkState = .new
        mayTrickle = false
        ownCandidatesHeld = []
        ownSent = []
        relayFirst = false
        upgradeWanted = false
        relayFirstTimer?.cancel()
        relayFirstTimer = nil
        return made
    }

    /// A connection at a call's start, as the start rule says (reach-sensor.md 1): the relay alone
    /// when either side is blocked or both are restricted, else every path.
    @discardableResult
    private func startLink(mine: ReachClass?) -> PeerLink {
        predicted = Reach.predicted(mine: mine, theirs: theirReach)
        let first = Reach.startPolicy(mine: mine, theirs: theirReach) == .relayFirst
        let made = newLink(relayOnly: first)
        relayFirst = first
        return made
    }

    /// The first offer and answer of a connection on the relay alone are set: not up within
    /// `relayFirstMs`, it opens every path and restarts (a relay down or blocked).
    private func firstExchange() {
        guard relayFirst, relayFirstTimer == nil, !linkConnected else { return }
        relayFirstTimer = scheduler.after(CallCore.relayFirstMs) { [weak self] in
            guard let self else { return }
            self.relayFirstTimer = nil
            if !self.linkConnected { self.widen() }
        }
    }

    private var linkConnected: Bool { linkState == .connected || linkState == .completed }

    /// Every path opened on a connection that started on the relay alone, and the restart toward
    /// them asked: offered by the side that placed the call, asked of it by the other (`call-network`).
    private func widen() {
        guard relayFirst else { return }
        openAllPaths()
        upgradeWanted = true
        upgrade()
    }

    /// The connection gathers every kind of candidate from its next gathering on (every restart).
    private func openAllPaths() {
        guard relayFirst else { return }
        relayFirst = false
        relayFirstTimer?.cancel()
        relayFirstTimer = nil
        link?.setRelayOnly(false)
    }

    /// The restart toward every path, once the call is answered and the connection's descriptions
    /// are set (an offer in flight is never crossed).
    private func upgrade() {
        guard upgradeWanted, answered, let link, let peerId, link.hasRemoteDescription, !link.hasLocalOffer else { return }
        upgradeWanted = false
        if placed { offerRestart() } else { signalling.emit("call-network", ["to": .string(peerId)], ack: nil) }
    }

    private func setRemote(_ description: SessionDescription, then: (() -> Void)? = nil) {
        guard let link else { return }
        take(link, description) { [weak self, weak link] error in
            guard let self, let link, link === self.link, error == nil else { return }
            let waiting = self.queued
            self.queued = []
            waiting.forEach(link.addCandidate)
            then?()
            self.upgrade()
            guard description.type == .offer else { return }
            if self.state.phase == .incomingRinging, self.ringEarly, self.earlyAnswer == nil {
                self.answerEarly(link)
            } else if self.answerWhenReady, !self.earlyInFlight {
                self.answerWhenReady = false
                self.answerOffer(reply: "answer-call")
            }
        }
    }

    private func answerEarly(_ link: PeerLink) {
        guard let peerId else { return }
        earlyInFlight = true
        link.makeAnswer(preferring: use) { [weak self, weak link] result in
            guard let self, let link, link === self.link else { return }
            self.earlyInFlight = false
            guard case .success(let answer) = result else {
                // No answer made while it rang: the Accept makes its own
                if self.answerWhenReady {
                    self.answerWhenReady = false
                    self.answerOffer(reply: "answer-call")
                }
                return
            }
            self.earlyAnswer = answer
            self.firstExchange()
            if self.state.phase == .incomingRinging {
                self.signalling.emit("call-early-answer", ["to": .string(peerId), "answer": answer.json,
                                                           "codec": CodecChoice.ownProfile(use: self.use)], ack: nil)
                self.releaseOwnCandidates()
            } else if self.answerWhenReady {
                self.answerWhenReady = false
                self.sendAnswer(answer)
            }
        }
    }

    /// Answers the remote offer on the call's connection: `answer-call` (a ring or a rejoin) or
    /// `renegotiate-answer` (a restart, a new connection within the call).
    private func answerOffer(reply: String, codec: JSON? = nil) {
        guard let link, let peerId else { return }
        link.makeAnswer(preferring: use) { [weak self, weak link] result in
            guard let self, let link, link === self.link, case .success(let answer) = result else { return }
            if reply == "answer-call" {
                self.sendAnswer(answer)
                self.firstExchange()
            } else {
                self.signalling.emit(reply, .fields([("to", .string(peerId)), ("answer", answer.json), ("codec", codec)]), ack: nil)
                self.readPathAgain()
            }
        }
    }

    /// The peer of the call dialled it again (a reload, a new window: `incoming-call` with `rejoin`),
    /// or offered a new connection (`fresh`): answered on a new connection with everything as it is;
    /// they placed it now. The same offer twice is answered once.
    private func rejoin(_ offer: SessionDescription, codec: JSON?, reply: String) {
        if let ringOffer, ringOffer.sdp == offer.sdp { return }
        ringOffer = offer
        clearReconnect()
        placed = false
        queued = []
        if codec != nil { theirCodec = codec }
        let link = newLink(relayOnly: false)
        // A call that was up gives its new link reconnectLimitMs too: one whose other side went before
        // it came up (a crashed app's) never said it was lost, and the call stayed open
        if up, let peerId { limitLoss(peerId) }
        take(link, offer) { [weak self, weak link] error in
            guard let self, let link, link === self.link, error == nil else { return }
            // The offer made the answering side's sections: the tracks go on them now
            self.sendTracks()
            self.mayTrickle = true
            self.answerOffer(reply: reply, codec: reply == "answer-call" ? nil : CodecChoice.ownProfile(use: self.use))
        }
    }

    private func renegotiate(_ data: JSON, fromPeer: Bool) {
        guard fromPeer, let offer = SessionDescription(json: data["offer"]), let link else { return }
        if data["fresh"]?.bool == true, answered {
            return rejoin(offer, codec: data["codec"], reply: "renegotiate-answer")
        }
        // A restart: every path from it on (a connection that started on the relay alone)
        openAllPaths()
        take(link, offer) { [weak self, weak link] error in
            guard let self, let link, link === self.link, error == nil else { return }
            self.answerOffer(reply: "renegotiate-answer")
        }
    }

    /// A new connection of the call, offered as `fresh` (the web's `redial`): the window that answered
    /// answers it on a new connection too; nothing rings again.
    private func redial() {
        guard let peerId else { return }
        earlyAnswerSdp = nil
        earlyRemoteSet = false
        queued = []
        let link = startLink(mine: reach?.mine())
        link.makeOffer(iceRestart: false) { [weak self, weak link] result in
            guard let self, let link, link === self.link, case .success(let offer) = result else { return }
            self.sendTracks()
            self.signalling.emit("renegotiate-call", ["to": .string(peerId), "offer": offer.json, "fresh": true,
                                                      "codec": CodecChoice.ownProfile()], ack: nil)
            self.releaseOwnCandidates()
        }
    }

    private func offerRestart() {
        guard placed, let link, let peerId else { return }
        openAllPaths()
        restartPendingUntil = scheduler.now() + CallCore.restartPendingMs
        link.makeOffer(iceRestart: true) { [weak self, weak link] result in
            guard let self, let link, link === self.link, case .success(let offer) = result else { return }
            self.signalling.emit("renegotiate-call", ["to": .string(peerId), "offer": offer.json], ack: nil)
        }
    }

    /// One's own candidates wait until the offer or the answer they belong to has gone.
    private func releaseOwnCandidates() {
        mayTrickle = true
        let held = ownCandidatesHeld
        ownCandidatesHeld = []
        held.forEach(sendCandidate)
    }

    private func sendCandidate(_ candidate: IceCandidate) {
        guard let peerId else { return }
        if ownSent.count < CallCore.maxKeptCandidates { ownSent.append(candidate) }
        signalling.emit("ice-candidate", ["to": .string(peerId), "candidate": candidate.json], ack: nil)
    }

    /// One's own candidates again, once the other side's answer is set: those sent with the offer
    /// before the window that took the ring was there reached nobody (the web's `resendCandidates`;
    /// a candidate twice is taken as once).
    private func resendCandidates() {
        guard let peerId else { return }
        for candidate in ownSent {
            signalling.emit("ice-candidate", ["to": .string(peerId), "candidate": candidate.json], ack: nil)
        }
    }

    private func linkUp() {
        guard answered else { return }
        connectTimer?.cancel()
        if limitTimer != nil {
            clearReconnect()
            reportRelay()
        }
        if state.phase == .reconnecting || state.phase == .connecting { state.phase = .inCall }
        guard !up else { return }
        up = true
        if state.since == nil { state.since = scheduler.now() }
        tellMedia()
        // Up on the relay alone: its first seconds are not the call's path yet (`trial`); every path
        // is opened and tried at once, and the path read again after it
        let trial = relayFirst
        reportRelay(trial: trial)
        if trial {
            widen()
            checkPath()
        }
        if !reported {
            reported = true
            let ms = min(120_000, max(0, (scheduler.now() - answeredAt).rounded()))
            signalling.emit("call-setup", ["side": .string(placed ? "caller" : "callee"), "connectMs": .number(ms),
                                           "mediaMs": .null, "relayed": .null, "predicted": .string(predicted)], ack: nil)
        }
        lastActivity = scheduler.now()
        voicesAt = lastActivity
        rulesTimer = scheduler.every(1_000) { [weak self] in self?.checkRules() }
        updateListening()
    }

    private func linkDown() {
        guard answered, limitTimer == nil, let peerId else { return }
        if placed {
            offerRestart()
            retryTimer = scheduler.every(CallCore.reconnectRetryMs) { [weak self] in self?.offerRestart() }
        }
        limitLoss(peerId)
    }

    /// The call's link is not up (lost, or made again and not up yet): "Reconnecting…" after
    /// reconnectNoticeMs, the end after reconnectLimitMs unless it came up meanwhile (linkUp).
    private func limitLoss(_ peerId: String) {
        if up {
            noticeTimer = scheduler.after(CallCore.reconnectNoticeMs) { [weak self] in
                guard let self, self.state.phase == .inCall else { return }
                self.state.phase = .reconnecting
                self.updateListening()
            }
        }
        limitTimer = scheduler.after(CallCore.reconnectLimitMs) { [weak self] in self?.giveUp(peerId) }
    }

    private func giveUp(_ peerId: String) {
        // The other side away or not: the call goes on while its media do, and only while they do (the owner, 3 December)
        if let meeting = state.meeting {
            // State C: the first link was all this shell had of the meeting
            signalling.emit("meeting-leave", ["callId": .string(meeting.callId), "reason": "connection-lost"], ack: { _ in })
            return end(.connectionLost)
        }
        guard up else { return failToConnect() }
        signalling.emit("hang-up", ["to": .string(peerId), "reason": "connection-lost"], ack: nil)
        end(.connectionLost)
    }

    private func clearReconnect() {
        retryTimer?.cancel()
        noticeTimer?.cancel()
        limitTimer?.cancel()
        retryTimer = nil
        noticeTimer = nil
        limitTimer = nil
    }

    /// An answered call whose connection never came up: the kinds of candidates each side had, then
    /// `no-path` (call-protocol.md 3.3).
    private func failToConnect() {
        guard let peerId, let link else { return }
        let side = placed ? "caller" : "callee"
        let ms = min(600_000, max(0, (scheduler.now() - answeredAt).rounded()))
        let iceState = linkState.rawValue
        link.readStats { [weak self] stats in
            guard let self, self.answered, !self.up, self.state.phase != .ended else { return }
            self.signalling.emit("call-failed", ["side": .string(side), "local": .string(CallCore.kinds(stats.localKinds)),
                                                 "remote": .string(CallCore.kinds(stats.remoteKinds)),
                                                 "state": .string(iceState), "ms": .number(ms)], ack: nil)
            self.signalling.emit("hang-up", ["to": .string(peerId), "reason": "no-path"], ack: nil)
            self.end(.noPath)
        }
    }

    /// Candidate kinds as `call-failed` takes them: `none`, or the kinds there are joined with `+`
    /// in a fixed order.
    static func kinds(_ seen: [String]) -> String {
        let order = ["host", "srflx", "prflx", "relay"].filter(seen.contains)
        return order.isEmpty ? "none" : order.joined(separator: "+")
    }

    /// Reads the path and reports it (`call-relay`): `trial` the relay's first seconds of a
    /// connection that started on it; `onChange` only when it differs from the last told.
    private func reportRelay(trial: Bool = false, onChange: Bool = false) {
        link?.readStats { [weak self] stats in
            guard let self, self.answered, let relayed = stats.relayed else { return }
            self.state.relayed = relayed
            self.state.pathKnown = true
            self.link?.relayCap(relayed)
            if !onChange || relayed != self.reportedRelayed {
                if !trial { self.reportedRelayed = relayed }
                self.signalling.emit("call-relay", .fields([
                    ("relayed", .bool(relayed)),
                    ("trial", trial ? .bool(true) : nil),
                    // A meeting's id when the call grew into one, which the engine knows from its state
                    ("callId", self.state.meeting.map { JSON.string($0.callId) })
                ]), ack: nil)
            }
            self.relayRule()
            self.keepTrying(relayed)
        }
    }

    /// The path read again `pathChecksMs` after a restart was answered while relayed (the new
    /// candidates' checks take a moment): a direct one ends the tries and lifts the relay's cap.
    private func readPathAgain() {
        guard state.relayed else { return }
        checkPath()
    }

    private func checkPath() {
        pathTimers.forEach { $0.cancel() }
        pathTimers = CallCore.pathChecksMs.map { ms in
            scheduler.after(ms) { [weak self] in self?.reportRelay(onChange: true) }
        }
    }

    /// While the path goes through a relay, the side that placed the call offers an ICE restart every
    /// `relayRetryMs` (make before break: the relay carries the call until a direct pair is chosen).
    private func keepTrying(_ relayed: Bool) {
        guard relayed, placed, live else {
            relayRetryTimer?.cancel()
            relayRetryTimer = nil
            return
        }
        guard relayRetryTimer == nil else { return }
        relayRetryTimer = scheduler.every(CallCore.relayRetryMs) { [weak self] in
            guard let self, self.limitTimer == nil, self.scheduler.now() >= self.restartPendingUntil,
                  self.link?.hasRemoteDescription == true else { return }
            self.offerRestart()
        }
    }

    // MARK: - Media

    private var videoSending: VideoSending {
        if state.screen { return .screen }
        return state.camera && !state.audioOnly ? .camera : .none
    }

    /// The microphone and the picture on their senders, as the call stands (nothing before the answer).
    private func sendTracks() {
        guard answered, let link else { return }
        link.sendAudio(state.mic && !state.onHold)
        link.sendVideo(videoSending)
    }

    private func applyCamera() {
        let camera = cameraWanted && foreground
        guard camera != state.camera else { return }
        state.camera = camera
        guard answered else { return }
        link?.sendVideo(videoSending)
        tellMedia()
    }

    /// This side's microphone, camera and screen to the other side (once the call is joined).
    private func tellMedia() {
        guard up, let peerId else { return }
        signalling.emit("call-media", .fields([
            ("to", .string(peerId)), ("mic", .bool(state.mic && !state.onHold)), ("camera", .bool(state.camera)),
            ("screen", .bool(state.screen)), ("hold", state.onHold ? .bool(true) : nil)
        ]), ack: nil)
    }

    private func resyncAsked() {
        guard let peerId else { return }
        tellMedia()
        if qualityRev > 0 || state.audioOnly {
            signalling.emit("call-quality", .fields([("to", .string(peerId)), ("audioOnly", .bool(state.audioOnly)),
                                                     ("auto", state.audioOnlyAuto ? .bool(true) : nil), ("rev", .number(Double(qualityRev)))]), ack: nil)
        }
        if state.captions.shown { signalling.emit("captions-shown", ["to": .string(peerId), "on": true], ack: nil) }
        // The other side lost what it was told: the transcript kept here, this person's answers
        if state.transcript.keeping { signalling.emit("call-ai", CallAIWire.switched(to: peerId, feature: .transcript, on: true), ack: nil) }
        if let answer = state.transcript.myAnswer {
            signalling.emit("call-ai-consent", CallAIWire.consent(to: peerId, feature: .transcript, allow: answer), ack: nil)
        }
        if state.captions.refused {
            signalling.emit("call-ai-consent", CallAIWire.consent(to: peerId, feature: .captions, allow: false), ack: nil)
        }
        if placed, link?.hasLocalOffer == true { offerRestart() }
    }

    private func peerMediaChanged(_ data: JSON, fromPeer: Bool) {
        guard fromPeer else { return }
        var media = PeerMedia()
        media.mic = data["mic"]?.bool ?? true
        media.camera = data["camera"]?.bool ?? false
        media.screen = data["screen"]?.bool ?? false
        media.away = data["away"]?.bool ?? false
        media.hold = data["hold"]?.bool ?? false
        if !media.screen {
            state.pointer.asked = false
            state.pointer.allowed = false
            pointerTimer?.cancel()
        }
        state.peerMedia = media
        refreshNotices()
    }

    // MARK: - Ending

    private func hungUp(_ data: JSON, fromPeer: Bool) {
        guard fromPeer else { return }
        if state.phase == .incomingRinging { return ringOver(.hungUp) }
        guard busy else { return }
        var reason = EndReason.hungUp
        if let wire = data["reason"]?.string, EndReason.wire.contains(wire), let known = EndReason(rawValue: wire) {
            reason = known
        } else if data["declined"]?.bool == true {
            reason = .declined
        }
        end(reason)
    }

    /// The call is over here (nothing sent: the caller of `end` sent what the end needs).
    private func end(_ reason: EndReason) {
        settle(.failed)
        cleanup()
        state.phase = .ended
        state.endReason = reason
        emit(.ended(reason))
    }

    private func cleanup() {
        for timer in [ringTimer, heartbeat, mediaBeat, connectTimer, retryTimer, noticeTimer, limitTimer, answerTimer, rulesTimer,
                      relayWarnTimer, relayLimitTimer, pointerTimer, relayFirstTimer, relayRetryTimer] + pathTimers { timer?.cancel() }
        ringTimer = nil
        heartbeat = nil
        mediaBeat = nil
        connectTimer = nil
        retryTimer = nil
        noticeTimer = nil
        limitTimer = nil
        answerTimer = nil
        rulesTimer = nil
        relayWarnTimer = nil
        relayLimitTimer = nil
        pointerTimer = nil
        relayFirstTimer = nil
        relayRetryTimer = nil
        pathTimers = []
        answerPending = false
        captionAudio.listening = false
        stopRecognisingAll()
        closeTranscript(at: scheduler.now())
        link?.delegate = nil
        link?.close()
        link = nil
        queued = []
        ownCandidatesHeld = []
        standing = []
        relayWarning = nil
        state.notices = []
        state.screen = false
    }

    /// A new call starts from a clean state (the peer's, the media's and the clock's of the last go).
    private func fresh() {
        cleanup()
        era += 1
        doubted = []
        taken = false
        let route = state.route
        let routes = state.routes
        let routeName = state.routeName
        state = CallState()
        state.route = route
        state.routes = routes
        state.routeName = routeName
        callId = nil
        ringCallId = nil
        placed = false
        context = nil
        answered = false
        up = false
        reported = false
        ringEarly = false
        ringOffer = nil
        earlyAnswer = nil
        earlyRemoteSet = false
        earlyAnswerSdp = nil
        answerWhenReady = false
        earlyInFlight = false
        theirCodec = nil
        use = nil
        cameraWanted = false
        qualityRev = 0
        standing = []
        relayWarning = nil
        promptLeft = nil
        captionStopped = false
        relaySpent = 0
        relaySince = nil
        lastTold = -.infinity
        theirReach = nil
        predicted = "unknown"
        relayFirst = false
        upgradeWanted = false
        restartPendingUntil = 0
        reportedRelayed = nil
        peerHello = nil
        helloSent = nil
        dataOpen = false
        aiStopped = [:]
        gate = TranscriptGate()
        peerRefusedCaptions = false
        dataBudget.reset()
        aiConfigured()
    }

    // MARK: - The person's call as the server holds it

    private func lockChanged(_ lock: JSON) {
        guard let lockCallId = lock["callId"]?.string else { return }
        let sid = lock["sid"]?.string
        let elsewhere = sid != nil && !ownSids.contains(sid!) && sid != signalling.socketId
        if state.phase == .incomingRinging {
            if lockCallId == ringCallId, elsewhere { ringOver(.answeredElsewhere, elsewhere: true) }
            return
        }
        // The call's own lock, or the meeting's it grew into: the meeting has its own id
        // (call-protocol.md 2 and 3.6, corrected 2026-11-30), told by `meeting-upgraded` or by the lock
        let meetingLock = lock["meeting"]?.bool == true || (state.meeting != nil && lockCallId == state.meeting?.callId)
        guard answered, busy, lockCallId == callId || meetingLock else { return }
        if meetingLock, state.meeting == nil {
            state.meeting = MeetingState(callId: lockCallId, people: [], waitingForPage: false)
        }
        if let since = lock["since"]?.number { state.since = since }
        // The call's standing notices on now, told again to a window that connects (absent: none)
        let told = (lock["notices"]?.array ?? []).compactMap {
            StandingNotices.read(from: $0["from"]?.string, code: $0["code"]?.string, text: $0["text"]?.string)
        }
        standing = Array(told.prefix(StandingNotices.max))
        refreshNotices()
        if elsewhere {
            // Another window of the person holds the call now (its page, after the meeting grew;
            // "Return to call" elsewhere): let go quietly
            settle(.elsewhere)
            end(.moved)
        } else if sid != nil {
            settle(.confirmed)
        }
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        mediaBeat?.cancel()
        beat()
        heartbeat = scheduler.every(CallCore.aliveMs) { [weak self] in self?.beat() }
        mediaBeat = scheduler.every(CallCore.mediaAliveMs) { [weak self] in self?.mediaAlive() }
    }

    /// The media path up, said while the link is (CallKit keeps it in the background): the server
    /// keeps the call as long as it is said while the other side's window is gone.
    private func mediaAlive() {
        guard let callId, let peerId, up, state.meeting == nil, linkConnected else { return }
        signalling.emit("call-media-alive", ["to": .string(peerId), "callId": .string(callId)], ack: nil)
    }

    private func beat() {
        guard let callId, let peerId else { return }
        if let meeting = state.meeting, meeting.waitingForPage {
            signalling.emit("meeting-heartbeat", ["callId": .string(meeting.callId)], ack: nil)
        } else {
            signalling.emit("call-heartbeat", ["to": .string(peerId), "callId": .string(callId)], ack: nil)
        }
    }

    // MARK: - The call grows into a meeting (app-shell-calls.md 9.6)

    private func upgraded(_ data: JSON, fromPeer: Bool) {
        guard fromPeer, live, let id = data["callId"]?.string else { return }
        let people = data["people"]?.array ?? []
        if data["relayLimit"] != nil { state.relayLimit = RelayLimit(json: data["relayLimit"]) }
        if foreground {
            // B: the app is in front, its page takes the person's place
            state.meeting = MeetingState(callId: id, people: people, waitingForPage: false, addedBy: data["from"]?.string)
            applyRelayLimit()
            host.open(.meeting(id))
            return
        }
        // C: the shell holds the person's place on the first link until the app is opened
        state.meeting = MeetingState(callId: id, people: people, waitingForPage: true, addedBy: data["from"]?.string)
        applyRelayLimit()
        signalling.emit("meeting-join", ["callId": .string(id)], ack: { [weak self] ack in
            guard let self, ack?["ok"]?.bool != false, self.state.meeting?.callId == id else { return }
            if let people = ack?["people"]?.array { self.state.meeting?.people = people }
            if ack?["relayLimit"] != nil { self.setRelayLimit(RelayLimit(json: ack?["relayLimit"])) }
        })
        startHeartbeat()
    }

    // MARK: - Captions (call-protocol.md 3.5)

    private func captionsChanged() {
        refreshNotices()
        updateListening()
    }

    /// The microphone's audio goes to the speech route only while this side or the other shows
    /// captions, the call runs, the microphone is on and the call is not held; with the device's AI,
    /// never (`updateAI`).
    private func updateListening() {
        guard ai == nil else {
            captionAudio.listening = false
            return updateAI()
        }
        let captions = state.captions.shown || state.captions.othersShowing
        captionAudio.listening = captions && up && state.phase == .inCall && state.mic && !state.onHold
    }

    private func transcribe(_ piece: Data) {
        guard let peerId, captionAudio.listening else { return }
        speech.transcribe(piece, peerId: peerId, language: setup.language) { [weak self] result in
            guard let self, self.state.peer?.id == peerId, self.live else { return }
            switch result {
            case .text(let text):
                let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { return }
                self.captionStopped = false
                self.signalling.emit("live-spoken-line", ["to": .string(peerId), "text": .string(line)], ack: nil)
                self.addLine(CaptionLine(mine: true, name: "", text: line))
            case .unavailable:
                guard !self.captionStopped else { return }
                self.captionStopped = true
                self.signalling.emit("caption-status", ["to": .string(peerId), "state": "stopped"], ack: nil)
            case .dropped:
                break
            }
        }
    }

    private func addLine(_ line: CaptionLine) {
        state.captions.lines.append(line)
        if state.captions.lines.count > CallCore.maxLines { state.captions.lines.removeFirst() }
        emit(.captionLine(line))
    }

    // MARK: - Captions on the device (on-device-ai.md 5, 6; the web's rules, web/ai/src/call.ts)

    /// The language this person speaks: their setting as the session said, else English.
    private var myLanguage: String { AILanguage.base(setup.language) ?? "en" }

    private func aiConfigured() {
        state.transcript.available = ai != nil
        state.captions.onDevice = ai != nil
    }

    /// The other person refuses captions of their speech: through the service, or in their hello.
    private var peerRefused: Bool { peerRefusedCaptions || peerHello?.refused == true }

    /// Their answer to this side's transcript through the service at a time (the last that came before
    /// it), with their hello not saying otherwise now: a yes needs the relayed yes and no hello that
    /// says no or not yet. nil: no answer (no).
    private func peerAnswer(at time: Double = .infinity) -> Bool? {
        guard let peerId, let said = gate.answer(of: peerId, at: time) else { return nil }
        switch peerHello?.allow {
        case .given(false)?, .unanswered?: return false
        default: return said
        }
    }

    /// The other person's language as the recogniser takes it (`nl` of `nl-BE`), and as a line keeps it
    /// (a peer announcing `zxx`, the consent lines' language, is `und`).
    private var peerLang: String? { peerHello.map { $0.lang == AILine.consentLang ? "und" : $0.lang } }

    /// What this device recognises, from what both sides want and can (5.1): the other person heard
    /// here first, else their own lines asked of their device; this person's own speech only when the
    /// other device asked for it (and this person does not refuse), or for this side's own transcript.
    /// Then the hello, when it changed.
    private func updateAI() {
        guard let ai, let peerId else { return }
        let running = up && state.phase == .inCall && !state.onHold
        var way = CaptionWay.off
        var reason: String?
        var status: CaptionPeerStatus?
        var heardPossible = false
        if let hello = peerHello {
            let base = AILanguage.base(hello.lang) ?? "und"
            let ability = ai.captionAbility(base)
            heardPossible = ability.isReady && aiStopped[.heard] == nil
            if peerRefused {
                status = .refused
                reason = "refused"
            } else if heardPossible {
                way = .heard
            } else if hello.ownReady {
                way = .own
            } else {
                if let stopped = aiStopped[.heard] { reason = stopped } else if case .off(let why) = ability { reason = why } else { reason = "device" }
                status = .unsupported
            }
        }
        // The other person's words: read as captions, or kept in this side's transcript with their yes
        let theirsWanted = state.captions.shown || (state.transcript.keeping && peerAnswer() == true)
        state.captions.peerWay = theirsWanted ? way : .off
        state.captions.peerOffReason = reason
        // Known from the other device's hello (its `caption-status` of an own line that stopped is
        // followed by a hello that says so)
        if peerHello != nil { state.captions.peerStatus = status }
        setRecognising(.heard, on: running && theirsWanted && way == .heard, language: peerHello.flatMap { AILanguage.base($0.lang) })

        // This person's own speech: for the other device that asked (unless refused), or for this side's transcript
        let mine = myLanguage
        let ownAbility = ai.captionAbility(mine)
        let ownWanted = (sendsOwn && !state.captions.refused) || state.transcript.keeping
        setRecognising(.own, on: running && state.mic && ownWanted && ownAbility.isReady && aiStopped[.own] == nil, language: mine)

        // Translation here (5.5): a pair this device cannot do shows the lines alone, and says so
        if let theirs = peerHello.flatMap({ AILanguage.base($0.lang) }), state.captions.translation, theirs != mine {
            state.captions.translationOff = !ai.translateAbility(from: theirs, to: mine).isReady
        } else {
            state.captions.translationOff = false
        }

        // The hello: what this device can do for its own speech, whether it needs the other's lines,
        // this person's refusal and answer
        let own: AIAbility = state.captions.refused ? .off("refused") : (aiStopped[.own].map { AIAbility.off($0) } ?? ownAbility)
        let hello = AIHello(lang: mine, own: own, need: theirsWanted && peerHello != nil && !heardPossible && !peerRefused,
                            refused: state.captions.refused, allow: state.transcript.myAnswer.map { .given($0) } ?? .unanswered)
        if dataOpen, hello != helloSent, let text = AIChannelMessage.hello(hello).text {
            helloSent = hello
            link?.sendData(text)
        }
    }

    /// The other device asked for this person's own lines, and reads captions.
    private var sendsOwn: Bool { peerHello?.need == true && state.captions.othersShowing }

    private func setRecognising(_ source: CaptionSource, on: Bool, language: String?) {
        guard let ai else { return }
        let current = recognising[source]
        if on, let language {
            guard current != language else { return }
            if current != nil { ai.stopRecognising(source) }
            recognising[source] = language
            ai.recognise(source, language: language, line: { [weak self] id, text, final, spokenAt in
                self?.recognised(source, id: id, text: text, final: final, spokenAt: spokenAt, language: language)
            }, stopped: { [weak self] reason in
                self?.recognitionStopped(source, reason: reason, language: language)
            })
            countUse("started", language: language)
        } else if let current {
            recognising[source] = nil
            ai.stopRecognising(source)
            countUse("finished", language: current)
        }
    }

    private func stopRecognisingAll() {
        for (source, language) in recognising {
            ai?.stopRecognising(source)
            countUse("finished", language: language)
        }
        recognising = [:]
    }

    /// A source stopped by itself (too warm, too slow, failed): not tried again until captions are
    /// turned on again; the other side is told only that this side's own captions stopped (4.4).
    private func recognitionStopped(_ source: CaptionSource, reason: String, language: String) {
        guard recognising[source] == language else { return }
        recognising[source] = nil
        aiStopped[source] = reason
        countUse("stopped", language: language, reason: reason)
        if source == .own, let peerId, live {
            signalling.emit("caption-status", ["to": .string(peerId), "state": "stopped"], ack: nil)
        }
        updateAI()
    }

    private func recognised(_ source: CaptionSource, id: String, text raw: String, final: Bool, spokenAt: Double?, language: String) {
        guard recognising[source] == language, let peerId, live else { return }
        let text = AILine.oneLine(raw)
        guard !text.isEmpty else { return }
        switch source {
        case .heard:
            // Kept only when their yes stood when their speech began; a line without that time is never kept
            theirLine(CaptionLine(mine: false, from: peerId, name: state.peer?.name ?? "", text: text, id: "h-\(id)",
                                  lang: peerLang, final: final), spokenAt: spokenAt, keepable: spokenAt != nil)
        case .own:
            // A refusal sends no line of this person's speech, even one recognised for the transcript
            if sendsOwn, !state.captions.refused,
               let message = AIChannelMessage.caption(AICaptionLine(id: id, text: text, final: final, lang: language)).text {
                link?.sendData(message)
            }
            let line = CaptionLine(mine: true, name: "", text: text, id: "o-\(id)", lang: language, final: final)
            if state.captions.shown { putLine(line) }
            if final, let sink = transcriptSink, let spokenAt {
                sink.line(TranscriptLine(at: spokenAt, person: nil, name: "", text: CallCore.spoken(text), lang: language))
            }
        }
    }

    /// A spoken line never looks like a consent line: a backslash before a text that begins `consent:`.
    static func spoken(_ text: String) -> String {
        text.hasPrefix(AILine.consentPrefix) ? "\\" + text : text
    }

    /// A line of the other person, recognised here or sent by their device: shown while this side reads
    /// captions, translated here when asked, kept while their yes stood at `spokenAt`. A person who
    /// refuses is shown and kept nowhere, whatever was on its way.
    private func theirLine(_ line: CaptionLine, spokenAt: Double?, keepable: Bool) {
        guard let peerId, !peerRefused else { return }
        if state.captions.shown {
            putLine(line)
            if line.final { translate(line) }
        }
        if line.final, keepable, let at = spokenAt, let sink = transcriptSink, peerAnswer(at: at) == true {
            sink.line(TranscriptLine(at: at, person: peerId, name: line.name, text: CallCore.spoken(line.text), lang: line.lang ?? "und"))
        }
    }

    /// An older build's line through the service's relay (`live-spoken-line`), with the device's AI:
    /// only from someone this device does not hear, judged by when it arrived.
    private func relayedLine(_ raw: String) {
        guard let peerId, !peerRefused, state.captions.peerWay != .heard else { return }
        let text = AILine.oneLine(raw)
        guard !text.isEmpty else { return }
        let now = scheduler.now()
        theirLine(CaptionLine(mine: false, from: peerId, name: state.peer?.name ?? "", text: text, id: "r-\(Int(now))",
                              lang: peerLang ?? "und", final: true), spokenAt: now, keepable: true)
    }

    /// A line in the captions: a partial one replaced by the next of its id.
    private func putLine(_ line: CaptionLine) {
        if let id = line.id, let index = state.captions.lines.lastIndex(where: { $0.id == id }),
           state.captions.lines.count - index <= 10 {
            state.captions.lines[index] = line
            if line.final { emit(.captionLine(line)) }
            return
        }
        state.captions.lines.append(line)
        if state.captions.lines.count > CallCore.maxLines { state.captions.lines.removeFirst() }
        if line.final { emit(.captionLine(line)) }
    }

    /// The other person's finished line in this person's language, on this device (5.5).
    private func translate(_ line: CaptionLine) {
        let mine = myLanguage
        guard let ai, state.captions.translation, let id = line.id, let from = AILanguage.base(line.lang), from != mine,
              ai.translateAbility(from: from, to: mine).isReady else { return }
        ai.translate(line.text, from: from, to: mine) { [weak self] translation in
            guard let self, let translation, !translation.isEmpty,
                  let index = self.state.captions.lines.lastIndex(where: { $0.id == id }) else { return }
            self.state.captions.lines[index].translation = AILine.oneLine(translation)
        }
    }

    /// The other device's data channel within its budget: a burst, then `dataPerSecond`. A link that
    /// counted it on its own thread, before the hop to this queue, passed only what was within it.
    private func withinBudget() -> Bool {
        if link?.countsDataBudget == true { return true }
        return dataBudget.take(now: scheduler.now())
    }

    /// A message on the call's data channel: the other device's hello, or a line of its own speech
    /// (taken only from someone this device does not hear). Held to its budget before anything else.
    private func dataReceived(_ text: String) {
        guard ai != nil, withinBudget(), let message = AIChannelMessage(text: text), let peerId else { return }
        switch message {
        case .hello(let hello):
            peerHello = hello
            state.captions.peerLanguage = peerLang
            updateAI()
        case .caption(let line):
            guard live, !peerRefused, state.captions.peerWay != .heard else { return }
            let text = AILine.oneLine(line.text)
            guard !text.isEmpty else { return }
            let lang = line.lang == AILine.consentLang ? "und" : line.lang
            // Judged by when it arrived: the best this device knows of when it was said
            theirLine(CaptionLine(mine: false, from: peerId, name: state.peer?.name ?? "", text: text, id: "p-\(line.id)",
                                  lang: lang, final: line.final), spokenAt: scheduler.now(), keepable: true)
        }
    }

    private func closeTranscript(at now: Double) {
        guard let sink = transcriptSink else { return }
        transcriptSink = nil
        sink.consent(ConsentEntry(person: nil, what: .stops, at: now))
        sink.close()
        state.transcript.keeping = false
    }

    /// One use for the counts (section 16): never a person, a call or a text.
    private func countUse(_ event: String, language: String, reason: String? = nil) {
        guard let ai, let usage = AIUsage(capability: "captions", runner: ai.captionRunner(language),
                                          kind: state.meeting == nil ? "pair" : "meeting", event: event, reason: reason, lang: language) else { return }
        signalling.emit("ai-usage", usage.json, ack: nil)
    }

    // MARK: - Notices and rules

    private func refreshNotices() {
        var notices: [CallNotice] = []
        if state.captions.shown || state.captions.othersShowing { notices.append(.captionsOn) }
        if state.transcript.keeping || state.transcript.peerKeeps {
            notices.append(.transcriptKept(mine: state.transcript.keeping, theirs: state.transcript.peerKeeps))
        }
        notices += standing
        if let relayWarning { notices.append(.relayWarning(minutesLeft: relayWarning)) }
        if let promptLeft { notices.append(.inactivity(secondsLeft: promptLeft)) }
        if state.peerMedia.away { notices.append(.peerAway) }
        if state.peerMedia.hold { notices.append(.peerOnHold) }
        let before = state.notices
        state.notices = notices
        for notice in notices where !before.contains(where: { CallCore.sameKind($0, notice) }) { emit(.notice(notice)) }
    }

    static func isStanding(_ notice: CallNotice, from: String, code: String) -> Bool {
        if case .standing(let who, let what, _) = notice { return who == from && what == code }
        return false
    }

    static func sameKind(_ a: CallNotice, _ b: CallNotice) -> Bool {
        switch (a, b) {
        case (.relayWarning, .relayWarning), (.inactivity, .inactivity): return true
        default: return a == b
        }
    }

    /// Once a second: five minutes with nobody heard, nothing shared and nothing touched asks; a
    /// minute more ends the call (`chat/callRules.js`).
    private func checkRules() {
        guard live, let peerId else { return }
        let now = scheduler.now()
        if now - voicesAt >= Voices.everyMs { listenForVoices() }
        if state.screen || state.peerMedia.screen { lastActivity = now }
        let quiet = now - lastActivity
        guard quiet >= CallCore.inactiveMs else {
            if promptLeft != nil {
                promptLeft = nil
                refreshNotices()
            }
            return
        }
        let left = Int(((CallCore.inactiveMs + CallCore.promptMs - quiet) / 1000).rounded(.up))
        if left <= 0 {
            signalling.emit("hang-up", ["to": .string(peerId), "reason": "inactive"], ack: nil)
            return end(.inactive)
        }
        if promptLeft != left {
            promptLeft = left
            refreshNotices()
        }
    }

    /// The connection's own measure of both voices, read every few seconds while the call runs: a voice
    /// keeps the call, and so does a microphone that is on and cannot be measured (`Voices`).
    private func listenForVoices() {
        voicesAt = scheduler.now()
        link?.readStats { [weak self, weak link] stats in
            guard let self, let link, link === self.link, self.live else { return }
            let mic = self.state.mic && !self.state.onHold
            if self.voices.read(stats.voices, micOn: mic).keeps(micOn: mic, theirMicOn: self.state.peerMedia.mic) { self.heard() }
        }
    }

    /// The call's relayed time (docs/design/protocol-v2.md 2.3): counted while the path goes through
    /// a relay and the call runs, whatever its limit, so that a limit lifted while someone exempt was
    /// in the meeting comes back with the time spent meanwhile.
    private func relayRule() {
        let counting = state.relayed && live
        let now = scheduler.now()
        if let since = relaySince, !counting {
            relaySpent += now - since
            relaySince = nil
        } else if counting, relaySince == nil {
            relaySince = now
        }
        applyRelayLimit()
    }

    /// The call's relay limit changed (`call-joined`, the meeting's people, `meeting-join`'s answer).
    private func setRelayLimit(_ limit: RelayLimit?) {
        state.relayLimit = limit
        applyRelayLimit()
    }

    /// The host's numbers against the relayed time counted so far: warned at `warnS`, ended at
    /// `limitS`; nothing while the path is direct or no limit holds (the warning goes).
    private func applyRelayLimit() {
        relayWarnTimer?.cancel()
        relayLimitTimer?.cancel()
        relayWarnTimer = nil
        relayLimitTimer = nil
        guard let limit = state.relayLimit, let since = relaySince, live else {
            if relayWarning != nil {
                relayWarning = nil
                refreshNotices()
            }
            return
        }
        let spent = relaySpent + scheduler.now() - since
        let end = Double(limit.limitS) * 1000
        guard spent < end else { return relayLimitReached() }
        let warn = Double(limit.warnS) * 1000
        if limit.warnS > 0, spent >= warn {
            if relayWarning == nil { warnRelay(minutesLeft: CallCore.minutes(end - spent)) }
        } else {
            if relayWarning != nil {
                relayWarning = nil
                refreshNotices()
            }
            if limit.warnS > 0 {
                relayWarnTimer = scheduler.after(warn - spent) { [weak self] in self?.warnRelay(minutesLeft: CallCore.minutes(end - warn)) }
            }
        }
        relayLimitTimer = scheduler.after(end - spent) { [weak self] in self?.relayLimitReached() }
    }

    private static func minutes(_ ms: Double) -> Int { Int((ms / 60_000).rounded(.up)) }

    private func warnRelay(minutesLeft: Int) {
        relayWarning = minutesLeft
        refreshNotices()
    }

    /// The limit is reached: a two-person call is hung up, a meeting ended, both with `relay-limit`.
    private func relayLimitReached() {
        if let meeting = state.meeting {
            signalling.emit("meeting-end", ["callId": .string(meeting.callId), "reason": "relay-limit"], ack: nil)
        } else if let peerId {
            signalling.emit("hang-up", ["to": .string(peerId), "reason": "relay-limit"], ack: nil)
        }
        end(.relayLimit)
    }

    // MARK: - The pointer (call-protocol.md section 5)

    private func sendPointer(_ message: JSON) {
        link?.sendPointer(message.serialized())
    }

    private func pointerReceived(_ text: String) {
        guard text.count <= 100, let message = JSON.parse(text), let kind = message["t"]?.string else { return }
        switch kind {
        case "ask":
            // A phone cannot draw over other apps: asked to allow a pointer on its shared screen, it declines
            sendPointer(["t": "decline"])
        case "allow":
            guard state.pointer.asked else { return }
            pointerTimer?.cancel()
            state.pointer.asked = false
            state.pointer.allowed = true
        case "decline":
            pointerTimer?.cancel()
            state.pointer.asked = false
            state.pointer.allowed = false
        case "stop":
            state.pointer.allowed = false
        default:
            break
        }
    }

    private func emit(_ event: CallEvent) {
        onEvent?(event)
    }
}

extension CallCore: PeerLinkDelegate {
    public func link(_ link: PeerLink, generated candidate: IceCandidate) {
        guard link === self.link else { return }
        if mayTrickle {
            sendCandidate(candidate)
        } else {
            ownCandidatesHeld.append(candidate)
        }
    }

    public func link(_ link: PeerLink, changed newState: LinkState) {
        guard link === self.link else { return }
        linkState = newState
        switch newState {
        case .connected, .completed: linkUp()
        case .disconnected, .failed: linkDown()
        default: break
        }
    }

    public func link(_ link: PeerLink, pointer text: String) {
        guard link === self.link else { return }
        pointerReceived(text)
    }

    public func linkDataOpened(_ link: PeerLink) {
        guard link === self.link else { return }
        dataOpen = true
        helloSent = nil
        updateAI()
    }

    public func link(_ link: PeerLink, data text: String) {
        guard link === self.link else { return }
        dataReceived(text)
    }
}
