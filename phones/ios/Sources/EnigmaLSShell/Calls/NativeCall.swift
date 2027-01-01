import Foundation
import UIKit
import Network
import AVFoundation
import EnigmaLSCore

/// One call held by the app (docs/design/app-shell-calls.md 3): the session's grant, the shell's own
/// Socket.IO connection with its `native-call` token (renewed before it runs out, and again within a
/// minute after a failure), the engine's core on it, WebRTC's connection, the speech route for captions, and what the system tells about the
/// app's place (in front or not), the network and the audio route.
final class NativeCall: NSObject {
    let uuid: UUID
    private(set) var core: CallCore!
    private(set) var grant: NativeSession.Grant
    /// The ring's Decline ticket (an incoming call).
    let ticket: String?
    private let backend: CallBackend
    private let media = WebRTCMedia.shared
    private var socket: SocketIOClient!
    private var token: String
    private var expires: Date
    private var renewal: SessionRenewal!
    private let monitor = NWPathMonitor()
    private var lastPath: NWPath?
    private var closed = false
    /// The server let the socket go for good (the session was signed out): the call is lost.
    var onLost: (() -> Void)?

    /// Renewed this long before the token runs out.
    private static let renewAhead: TimeInterval = 60

    init(uuid: UUID, grant: NativeSession.Grant, ticket: String?, backend: CallBackend) {
        self.uuid = uuid
        self.grant = grant
        self.ticket = ticket
        self.backend = backend
        token = grant.token
        expires = Date().addingTimeInterval(grant.expiresInS)
        super.init()
        renewal = SessionRenewal(scheduler: MainScheduler()) { [weak self] in self?.renew { _ in } }
        let keys = CallSigning.keys(tenant: backend.tenant, grant: grant, backend: backend) { [weak self] in self?.token }
        let core = CallCore(scheduler: MainScheduler(), signalling: self, host: self, speech: self, app: "ios",
                            foreground: UIApplication.shared.applicationState == .active, identity: keys,
                            hop: { DispatchQueue.main.async(execute: $0) })
        core.setup = CallSetup(grant: grant)
        // The device's AI: captions made here, never the speech route (on-device-ai.md 5)
        core.ai = EnigmaLS.configuration?.ai
        // The start rule's own class, `call-reach` on the socket; the session's STUN servers for its next runs
        core.reach = ReachProbe.shared.sensor
        ReachProbe.shared.sensor.remember(grant.iceServers)
        self.core = core
        // Both people's lists at once: the ring or the answer then waits for neither (a call link's guest has none)
        keys?.prepare(grant.ring?["guest"]?.object == nil ? grant.call.peerId : nil)
        socket = SocketIOClient(site: backend.site, signal: grant.signal, scheduler: MainScheduler(), makeTransport: { URLSessionTransport() },
                                auth: { [weak self] done in self?.credential(done) })
        socket.delegate = self
    }

    /// Connects, and follows the app, the network and the audio route until `close`.
    func connect() {
        if let ai = core.ai {
            media.captionAudio = (ai.audio(for: .own), ai.audio(for: .heard))
        } else {
            media.captionPieces = core.captionAudio
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(foreground), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(routeChanged), name: AVAudioSession.routeChangeNotification, object: nil)
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.pathChanged(path) }
        }
        monitor.start(queue: DispatchQueue(label: "enigmals.calls.network"))
        scheduleRenewal()
        routeChanged()
        socket.connect()
    }

    /// The call is over here: the socket, the connection's media and the watchers go.
    func close() {
        guard !closed else { return }
        closed = true
        core.close()
        NotificationCenter.default.removeObserver(self)
        monitor.cancel()
        renewal.stop()
        socket.close()
        media.callEnded()
    }

    // MARK: - The token

    /// `hears`: this kit listens for the call's voices itself (CallCore `listenForVoices`). To an iPhone
    /// that does not say so the service says now and then that someone is there (call-protocol.md 3.2).
    private func credential(_ done: @escaping (JSON?) -> Void) {
        if Date() < expires.addingTimeInterval(-30) { return done(["nativeCall": .string(token), "hears": true]) }
        let connection = socket.connection
        renew { [weak self] failure in
            guard let self else { return done(nil) }
            // The service away for a moment (it restarts, and the sockets with it) is not the call's end: the
            // two still hear each other. The token at hand while it lasts, else asked again at the next try
            if failure == nil || (failure?.passes == true && Date() < self.expires) {
                done(["nativeCall": .string(self.token), "hears": true])
            } else if failure?.passes == true {
                self.socket.credentialLater(of: connection)
            } else {
                done(nil)
            }
        }
    }

    private func scheduleRenewal() {
        renewal.renewed((expires.timeIntervalSinceNow - NativeCall.renewAhead) * 1000)
    }

    /// A new token for the same call (`callId`), signed by the device key; none now, and it is asked for again
    /// within a minute. `done` hears why there is none, or nil.
    private func renew(_ done: @escaping (NativeSession.Failure?) -> Void) {
        guard let callId = core.callId ?? grant.call.callId else {
            renewal.failed()
            return done(.refused(status: 404))
        }
        backend.nativeSession(.callId, callId) { [weak self] result in
            guard let self, !self.closed else { return done(.refused(status: 404)) }
            let fresh: NativeSession.Grant
            switch result {
            case .success(let grant): fresh = grant
            case .failure(let failure):
                self.renewal.failed()
                return done(failure)
            }
            self.token = fresh.token
            self.expires = Date().addingTimeInterval(fresh.expiresInS)
            if !fresh.iceServers.isEmpty {
                self.core.renewServers(fresh.iceServers)
                ReachProbe.shared.sensor.remember(fresh.iceServers)
            }
            self.scheduleRenewal()
            done(nil)
        }
    }

    // MARK: - What the system says

    @objc private func foreground() { core.setForeground(true) }
    @objc private func background() { core.setForeground(false) }

    @objc private func routeChanged() {
        DispatchQueue.main.async { [weak self] in
            let (route, available, name) = WebRTCMedia.currentRoutes()
            self?.core.routeChanged(route, available: available, name: name)
        }
    }

    private func pathChanged(_ path: NWPath) {
        defer { lastPath = path }
        // A network of another kind, or back after none: the call's connection restarts at once
        guard let before = lastPath, path.status == .satisfied else { return }
        let kinds: [NWInterface.InterfaceType] = [.wifi, .cellular, .wiredEthernet]
        let changed = before.status != .satisfied || kinds.contains { before.usesInterfaceType($0) != path.usesInterfaceType($0) }
        if changed { core.networkChanged() }
    }
}

extension NativeCall: CallSignalling {
    var socketId: String? { socket.socketId }

    func emit(_ event: String, _ payload: JSON, ack: ((JSON?) -> Void)?) {
        socket.emit(event, payload, ack: ack)
    }
}

extension NativeCall: SocketIOClientDelegate {
    func socketConnected(socketId: String) { core.socketConnected() }
    func socketEvent(_ name: String, _ payload: JSON) { core.receive(name, payload) }
    func socketDisconnected(final: Bool) {
        if final, !closed { onLost?() }
    }
}

extension NativeCall: CallHost {
    func makeLink(iceServers: [IceServer], relayOnly: Bool) -> PeerLink {
        // The factory refuses a connection only for a configuration it cannot read: the servers
        // dropped, the call still made (STUN-less, host candidates only)
        let link = WebRTCLink(media: media, iceServers: iceServers, relayOnly: relayOnly)
            ?? WebRTCLink(media: media, iceServers: [], relayOnly: false)!
        link.onRemoteVideo = { [weak media] track in media?.setRemoteTrack(track) }
        return link
    }

    func open(_ target: OpenTarget) { CallCenter.shared.open(target) }
    func flipCamera() { media.flipCamera() }
    func setBlur(_ on: Bool) { media.blur = on }

    func setRoute(_ route: AudioRoute) {
        media.setRoute(route)
        routeChanged()
    }
}

extension NativeCall: SpeechRoute {
    func transcribe(_ piece: Data, peerId: String, language: String?, done: @escaping (SpeechResult) -> Void) {
        backend.speech(piece, peerId: peerId, language: language, token: token, done: done)
    }
}
