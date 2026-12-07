import Foundation

// The engine's interface (docs/design/call-protocol.md section 6), in Swift: what the iPhone's call
// screens (EnigmaLSCallScreen, or an app's own) build against, so that the screens and the engine are built apart and
// a screen can run on a fake engine. `CallCore` is its implementation; the web's `useCall` is the
// first one, and the names in the comments are its.

/// `states/calls.js` `CALL_PHASES`.
public enum CallPhase: String, Equatable, Sendable {
    case idle, incomingRinging, outgoingOpening, outgoingRinging, connecting, inCall, reconnecting, ended
}

/// Why a call ended (`END_REASONS`), and the shell's own `answered-elsewhere`.
public enum EndReason: String, Equatable, Sendable {
    case hangUp = "hang-up"
    case inactive
    case relayLimit = "relay-limit"
    case connectionLost = "connection-lost"
    case mediaFailed = "media-failed"
    case connectFailed = "connect-failed"
    case noPath = "no-path"
    case hungUp = "hung-up"
    case declined
    case noAnswer = "no-answer"
    case busy
    case refused
    case moved
    case noMedia = "no-media"
    case cancelled
    case left
    case answeredElsewhere = "answered-elsewhere"

    /// The reasons a `call-hung-up` may carry on the wire (`states/calls.js` `wire: true`).
    static let wire: Set<String> = ["hang-up", "inactive", "left-inactive", "relay-limit", "connection-lost",
                                    "media-failed", "connect-failed", "no-path"]
}

public enum CallMedia: String, Equatable, Sendable {
    case voice, video

    /// The wire's word (`media`: `audio` or `video`).
    public var wire: String { self == .video ? "video" : "audio" }

    public init(wire: String?) { self = wire == "video" ? .video : .voice }
}

public struct CallPeer: Equatable, Sendable {
    public var id: String
    public var name: String
    public var image: String?
    public var guest: Bool

    public init(id: String, name: String, image: String? = nil, guest: Bool = false) {
        self.id = id
        self.name = name
        self.image = image
        self.guest = guest
    }
}

/// The other side's media, from its `call-media`.
public struct PeerMedia: Equatable, Sendable {
    public var mic = true
    public var camera = false
    public var screen = false
    public var away = false
    public var hold = false
    public init() {}
}

public struct CaptionLine: Equatable, Sendable {
    public var mine: Bool
    /// Who said it: the line's `from` (the other person's id); nil for one's own.
    public var from: String?
    public var name: String
    public var text: String
    public var translation: String?
    public init(mine: Bool, from: String? = nil, name: String, text: String, translation: String? = nil) {
        self.mine = mine
        self.from = from
        self.name = name
        self.text = text
        self.translation = translation
    }
}

public enum CaptionPeerStatus: String, Equatable, Sendable { case unsupported, stopped }

public struct Captions: Equatable, Sendable {
    /// This side shows its captions.
    public var shown = false
    /// The other side said it shows them.
    public var othersShowing = false
    public var lines: [CaptionLine] = []
    public var peerStatus: CaptionPeerStatus?
    /// This side's lines are translated for it (`caption-translation`).
    public var translation = false
    public init() {}
}

/// The notices the screen MUST show while they hold.
public enum CallNotice: Equatable, Sendable {
    /// This side or the other reads captions.
    case captionsOn
    /// A standing notice of the host's about the other side (`call-notice`, `call-state`): `assistant`
    /// in the kit's own words, any other code as the host's `text`, shown as plain text.
    case standing(from: String, code: String, text: String?)
    /// The call's relayed time reached its `warnS`: `minutesLeft` before its `limitS` ends it.
    case relayWarning(minutesLeft: Int)
    /// Nobody spoke or shared for five minutes: `secondsLeft` before the call ends; `keepCall` answers.
    case inactivity(secondsLeft: Int)
    case peerAway
    case peerOnHold
}

public struct PointerState: Equatable, Sendable {
    /// This side asked to point at the other side's shared screen, and waits.
    public var asked = false
    /// The other side allowed this side's pointer.
    public var allowed = false
    /// Where the other side points on this side's shared screen (a phone declines: never set).
    public var theirs: PointerSpot?
    public init() {}
}

public struct PointerSpot: Equatable, Sendable {
    public var x: Double
    public var y: Double
}

public enum AudioRoute: String, Equatable, Sendable { case earpiece, speaker, bluetooth, wired }

public struct MeetingState: Equatable, Sendable {
    public var callId: String
    /// The meeting's people: `{ userId, name, image, state }` as the server tells them.
    public var people: [JSON]
    /// State C of app-shell-calls.md 9.6: the shell holds the person's place with the first link only,
    /// until the app is opened and the page takes over.
    public var waitingForPage: Bool
    /// Who added someone: `meeting-upgraded`'s `from` (nil when the meeting was learnt from the lock).
    public var addedBy: String?

    public init(callId: String, people: [JSON], waitingForPage: Bool, addedBy: String? = nil) {
        self.callId = callId
        self.people = people
        self.waitingForPage = waitingForPage
        self.addedBy = addedBy
    }
}

/// Everything a call screen reads (section 6, "State").
public struct CallState: Equatable, Sendable {
    public var phase: CallPhase = .idle
    public var endReason: EndReason?
    public var peer: CallPeer?
    public var media: CallMedia = .voice
    /// When the call was answered (ms since 1970), for the clock.
    public var since: Double?
    public var mic = true
    public var camera = false
    public var screen = false
    public var blur = false
    public var peerMedia = PeerMedia()
    public var audioOnly = false
    public var audioOnlyAuto = false
    public var relayed = false
    /// The call's relay limit (the host's numbers), or nil: none.
    public var relayLimit: RelayLimit?
    /// The path was read since the connection came up (`relayed` says it); false: not known yet.
    public var pathKnown = false
    public var captions = Captions()
    public var notices: [CallNotice] = []
    public var pointer = PointerState()
    public var route: AudioRoute = .earpiece
    public var routes: [AudioRoute] = [.earpiece, .speaker]
    public var meeting: MeetingState?
    /// Held by the system (a GSM call).
    public var onHold = false
    public init() {}
}

/// The events of section 6 besides state changes.
public enum CallEvent: Equatable, Sendable {
    case ringing(CallPeer, CallMedia)
    case ended(EndReason)
    /// A ring that was over on another device: answered there (true) or declined there (false).
    case ringOverElsewhere(answered: Bool)
    case notice(CallNotice)
    case captionLine(CaptionLine)
    case pointerAsked
}

/// The commands of section 6. `addSomeone` and `open` hand the call to the app (app-shell-calls.md
/// 9.6), which decides where each target opens; `setRoute` and `flipCamera` are the glue's.
public protocol CallEngine: AnyObject {
    var state: CallState { get }
    /// Called on the main queue after every change of `state`, and for every event.
    var onChange: ((CallState) -> Void)? { get set }
    var onEvent: ((CallEvent) -> Void)? { get set }

    /// `context`: the host's own object for the call (`HostContext`), or nil.
    func start(peer: CallPeer, media: CallMedia, context: JSON?)
    func answer()
    func decline()
    func hangUp()
    func setMic(_ on: Bool)
    func setCamera(_ on: Bool)
    func flipCamera()
    func setBlur(_ on: Bool)
    func startScreenShare()
    func stopScreenShare()
    func setCaptions(_ on: Bool)
    func setTranslation(_ on: Bool)
    func setAudioOnly(_ on: Bool)
    func keepCall()
    func askPointer()
    func answerPointer(allow: Bool)
    /// Stops this side's pointing (`{ t: "stop" }`).
    func stopPointer()
    func point(x: Double, y: Double, tap: Bool)
    func setRoute(_ route: AudioRoute)
    func addSomeone()
    /// Asks the app to open the call's target: the meeting it grew into, the conversation by the
    /// host's locator, or the call by its peer (`OpenTarget`).
    func open()
}

extension CallEngine {
    /// An engine built before `stopPointer` joined the interface stops as `answerPointer(allow: false)`.
    public func stopPointer() { answerPointer(allow: false) }
}
