import Foundation

/// A session description on the wire: `{ type, sdp }` (call-protocol.md section 2).
public struct SessionDescription: Equatable, Sendable {
    public enum Kind: String, Sendable { case offer, answer, pranswer, rollback }
    public var type: Kind
    public var sdp: String

    public init(type: Kind, sdp: String) {
        self.type = type
        self.sdp = sdp
    }

    public init?(json: JSON?) {
        guard let raw = json?["type"]?.string, let type = Kind(rawValue: raw) else { return nil }
        let sdp = json?["sdp"]?.string ?? ""
        guard sdp.utf8.count <= 100_000 else { return nil }
        self.init(type: type, sdp: sdp)
    }

    public var json: JSON { ["type": .string(type.rawValue), "sdp": .string(sdp)] }
}

/// A candidate on the wire: only these four fields.
public struct IceCandidate: Equatable, Sendable {
    public var candidate: String
    public var sdpMid: String?
    public var sdpMLineIndex: Int?
    public var usernameFragment: String?

    public init(candidate: String, sdpMid: String?, sdpMLineIndex: Int?, usernameFragment: String? = nil) {
        self.candidate = candidate
        self.sdpMid = sdpMid
        self.sdpMLineIndex = sdpMLineIndex
        self.usernameFragment = usernameFragment
    }

    public init?(json: JSON?) {
        guard let text = json?["candidate"]?.string, text.count <= 5000 else { return nil }
        candidate = text
        sdpMid = json?["sdpMid"]?.string
        sdpMLineIndex = json?["sdpMLineIndex"]?.number.map { Int($0) }
        usernameFragment = json?["usernameFragment"]?.string
    }

    public var json: JSON {
        .fields([("candidate", .string(candidate)), ("sdpMid", sdpMid.map(JSON.string) ?? .null),
                 ("sdpMLineIndex", sdpMLineIndex.map { .number(Double($0)) } ?? .null),
                 ("usernameFragment", usernameFragment.map(JSON.string))])
    }

    /// The candidate's kind (`typ host|srflx|prflx|relay`), never its address.
    public var kind: String? {
        let words = candidate.split(separator: " ")
        guard let at = words.firstIndex(of: "typ"), at + 1 < words.count else { return nil }
        let kind = String(words[at + 1])
        return ["host", "srflx", "prflx", "relay"].contains(kind) ? kind : nil
    }
}

/// A TURN or STUN server of the call's (the session's `iceServers`, RTCIceServer's shape).
public struct IceServer: Equatable, Sendable {
    public var urls: [String]
    public var username: String?
    public var credential: String?

    public init(urls: [String], username: String? = nil, credential: String? = nil) {
        self.urls = urls
        self.username = username
        self.credential = credential
    }

    /// A relay (TURN) with its credentials.
    public var isRelay: Bool {
        credential != nil && urls.contains { $0.hasPrefix("turn:") || $0.hasPrefix("turns:") }
    }

    public static func list(_ json: JSON?) -> [IceServer] {
        (json?.array ?? []).compactMap { one in
            let urls = one["urls"]?.array?.compactMap(\.string) ?? one["urls"]?.string.map { [$0] } ?? []
            guard !urls.isEmpty else { return nil }
            return IceServer(urls: urls, username: one["username"]?.string, credential: one["credential"]?.string)
        }
    }
}

/// ICE's state of a connection (RTCIceConnectionState).
public enum LinkState: String, Sendable { case new, checking, connected, completed, disconnected, failed, closed }

/// What the video sender carries: nothing, the camera, or the shared screen (a `replaceTrack`, never
/// a renegotiation: call-protocol.md section 5).
public enum VideoSending: Equatable, Sendable { case none, camera, screen }

/// What the call's connection reports for the rules and the reports.
public struct LinkStats: Equatable, Sendable {
    /// The selected pair goes through a TURN relay.
    public var relayed: Bool?
    /// The kinds of candidates gathered here and given by the other side (`call-failed`).
    public var localKinds: [String] = []
    public var remoteKinds: [String] = []
    /// The microphone sent and the voices received, as measured (`Voices`).
    public var voices: [VoiceStat] = []
    public init(relayed: Bool? = nil, localKinds: [String] = [], remoteKinds: [String] = [], voices: [VoiceStat] = []) {
        self.relayed = relayed
        self.localKinds = localKinds
        self.remoteKinds = remoteKinds
        self.voices = voices
    }
}

public enum LinkError: Error, Equatable { case failed(String) }

/// The call's peer connection, as the core uses it. The app's is WebRTC's (EnigmaLSShell,
/// `WebRTCLink`); the tests' a fake. Every completion comes back on the engine's queue.
///
/// Made with an audio and a video transceiver, both `sendrecv` with no track on their senders, the
/// pointer's negotiated data channel (id 7, its label the tenant's) and the call's own data channel
/// (id 8, `<tenant>-data`: on-device-ai.md 5.3), before any offer or answer (section 5).
public protocol PeerLink: AnyObject {
    var delegate: PeerLinkDelegate? { get set }
    var hasRemoteDescription: Bool { get }
    /// An offer of this side waits for its answer.
    var hasLocalOffer: Bool { get }

    func setRemote(_ description: SessionDescription, done: @escaping (Error?) -> Void)
    /// Makes an offer (an ICE restart when asked) and sets it as the local description.
    func makeOffer(iceRestart: Bool, done: @escaping (Result<SessionDescription, Error>) -> Void)
    /// Makes the answer to the remote offer, the video codec `use` first, and sets it as local.
    func makeAnswer(preferring use: String?, done: @escaping (Result<SessionDescription, Error>) -> Void)
    func addCandidate(_ candidate: IceCandidate)
    /// The microphone's track on the audio sender, or none (muted, held, not answered yet).
    func sendAudio(_ on: Bool)
    func sendVideo(_ what: VideoSending)
    /// Relay only (a "Call me" guest's ring: the host's addresses stay private until answered), or every path.
    func setRelayOnly(_ relayOnly: Bool)
    /// Other STUN and relay servers, from the connection's next gathering on (an ICE restart).
    func setServers(_ servers: [IceServer])
    func restartIce()
    /// A message on the pointer's channel.
    func sendPointer(_ text: String)
    /// A message on the call's data channel (dropped while it is not open).
    func sendData(_ text: String)
    /// The other side's video watchdog asks: `keyframe`, `lower`, `raise` (served where the library allows).
    func videoRequest(_ step: String)
    /// The path goes through a relay (TURN) or not: the picture capped as the web caps it (`VideoCap`).
    func relayCap(_ relayed: Bool)
    func readStats(_ done: @escaping (LinkStats) -> Void)
    func close()
    /// The link counts the other device's data channel budget itself (`DataBudget`), on the thread its
    /// messages arrive on, and hands on only what is within it: the core does not count them again.
    var countsDataBudget: Bool { get }
}

extension PeerLink {
    public var countsDataBudget: Bool { false }
    public func setServers(_ servers: [IceServer]) {}
}

public protocol PeerLinkDelegate: AnyObject {
    func link(_ link: PeerLink, generated candidate: IceCandidate)
    func link(_ link: PeerLink, changed state: LinkState)
    func link(_ link: PeerLink, pointer text: String)
    /// The call's data channel opened (both sides made it: a peer that did not never sends on it).
    func linkDataOpened(_ link: PeerLink)
    /// A message on the call's data channel.
    func link(_ link: PeerLink, data text: String)
}

extension PeerLinkDelegate {
    public func linkDataOpened(_ link: PeerLink) {}
    public func link(_ link: PeerLink, data text: String) {}
}

/// The things around the connection the core asks of the app (EnigmaLSShell, the tests' fake).
public protocol CallHost: AnyObject {
    /// A new connection with the call's servers.
    func makeLink(iceServers: [IceServer], relayOnly: Bool) -> PeerLink
    /// The person's place moves to the app: it opens the target where it decides (the kit makes no path).
    func open(_ target: OpenTarget)
    func flipCamera()
    func setBlur(_ on: Bool)
    func setRoute(_ route: AudioRoute)
}
