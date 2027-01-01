import Foundation
import E2eeCore
import EnigmaLSAI
import EnigmaLSCore
import EnigmaLSKeys

/// The key directory reached from the app's native code (docs/design/key-directory.md 4): a socket of
/// the service's own on the kit's Socket.IO client, signed in with the host's call token for the person
/// (`auth`: `{ token, v: 2 }`, which the app gets from its host as its page does; the kit adds
/// `keysOnly: true`: a socket for the key directory alone, which the service never counts as a page,
/// takes with no Origin and closes after five minutes at most), bound to this device by its hello (`id:hello`: the device key's
/// signature over `comms-hello.v1|<tenant>|<user>|<device>|<ts>|<nonce>`, the core's text, the Secure
/// Enclave's signature through EnigmaLSKeys). Every ask waits for the hello; one not answered within
/// 15 s of being asked (the socket not connected, the hello not answered, the ask itself) is
/// `unavailable`, and a socket with nothing left to ask that never connected stops trying. The socket is opened at the first ask and closed when it has been idle 30 s,
/// so that no connection is held between syncs (the owner's rule: light).
///
/// Its own state on its scheduler's queue (the main queue in the app).
public final class DirectorySocket: VaultDirectory, SocketIOClientDelegate {
    public static let timeoutMs: Double = 15_000
    public static let idleMs: Double = 30_000

    private let tenant: String
    private let user: String
    private let keys: KeysCore
    private let scheduler: CallScheduler
    private let hop: (@escaping () -> Void) -> Void
    private let makeClient: () -> SocketIOClient
    private var client: SocketIOClient?
    private var bound = false
    /// What the directory answered to this connection's last hello
    private var said: JSON = .object([:])
    private var waiting: [(event: String, run: (SocketIOClient) -> Void, done: (Result<JSON, Error>) -> Void, timer: CallTimer)] = []
    private var inFlight = 0
    private var idle: CallTimer?

    /// `site`: the service's address (its socket at `/socket.io/`): https, or http on this machine
    /// alone (localhost, 127.0.0.1, ::1: a developer's service), nil otherwise, as the person's token
    /// would travel in the clear; `hop`: onto the scheduler's queue.
    public init?(site: URL, tenant: String, user: String, keys: KeysCore, scheduler: CallScheduler = MainScheduler(),
                hop: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                makeTransport: @escaping () -> WebSocketTransport, auth: @escaping (@escaping (JSON?) -> Void) -> Void) {
        let scheme = site.scheme?.lowercased(), host = site.host?.lowercased() ?? ""
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        guard !host.isEmpty, scheme == "https" || (scheme == "http" && local) else { return nil }
        self.tenant = tenant
        self.user = user
        self.keys = keys
        self.scheduler = scheduler
        self.hop = hop
        // For the key directory only (`keysOnly`): the service never counts it as a page of the person
        // (no presence, no room, no messaging or calls), and it lasts a few minutes at most
        let keysOnly: (@escaping (JSON?) -> Void) -> Void = { done in
            auth { credential in
                guard var fields = credential?.object else { return done(nil) }
                fields["keysOnly"] = true
                done(.object(fields))
            }
        }
        makeClient = { SocketIOClient(site: site, scheduler: scheduler, makeTransport: makeTransport, auth: keysOnly) }
    }

    public func ask(_ event: String, _ payload: JSON) async throws -> JSON {
        try await withCheckedThrowingContinuation { continuation in
            let done = { continuation.resume(with: $0) }
            hop { self.enqueue(event, done) { self.send($0, event, payload, done) } }
        }
    }

    /// The hello's answer: this connection's, or a hello said anew on it (`again`). Without a connection
    /// one is made, whose own hello is the answer.
    public func greet(again: Bool) async throws -> JSON {
        try await withCheckedThrowingContinuation { continuation in
            hop {
                let done = { continuation.resume(with: $0) }
                if again, self.bound, let client = self.client, client.state == .connected { return self.sayHello(client, done) }
                self.enqueue("id:hello", done) { _ in
                    done(.success(self.said))
                    self.armIdle()
                }
            }
        }
    }

    private func sayHello(_ client: SocketIOClient, _ done: @escaping (Result<JSON, Error>) -> Void) {
        guard let hello = try? hello() else { return done(.failure(DirectoryError(event: "id:hello", code: "refused"))) }
        idle?.cancel()
        idle = nil
        send(client, "id:hello", hello) { [weak self] result in
            if let self, self.client === client, case .success(let ack) = result { self.said = ack }
            done(result)
        }
    }

    /// Runs an ask on a connection bound by its hello: now, or once there is one.
    private func enqueue(_ event: String, _ done: @escaping (Result<JSON, Error>) -> Void, _ run: @escaping (SocketIOClient) -> Void) {
        idle?.cancel()
        idle = nil
        // Asked only on a connection bound by its hello: one that dropped meanwhile (the client would hold
        // the ask and send it before the next connection's hello) waits for the hello like the rest
        guard bound, let client, client.state == .connected else {
            // Its 15 s run from now: a socket that cannot connect (no network, a token refused) never holds a sync
            var timer: CallTimer?
            timer = scheduler.after(DirectorySocket.timeoutMs) { [weak self] in
                guard let self, let index = self.waiting.firstIndex(where: { $0.timer === timer }) else { return }
                let item = self.waiting.remove(at: index)
                item.done(.failure(DirectoryError(event: item.event, code: "unavailable")))
                if self.waiting.isEmpty, !self.bound { self.drop() }
            }
            waiting.append((event, run, done, timer!))
            if client == nil {
                let made = makeClient()
                made.delegate = self
                client = made
                made.connect()
            }
            return
        }
        run(client)
    }

    private func send(_ client: SocketIOClient, _ event: String, _ payload: JSON, _ done: @escaping (Result<JSON, Error>) -> Void) {
        inFlight += 1
        var answered = false
        let finish = { [weak self] (result: Result<JSON, Error>) in
            guard !answered else { return }
            answered = true
            self?.inFlight -= 1
            done(result)
            self?.armIdle()
        }
        let timer = scheduler.after(DirectorySocket.timeoutMs) {
            finish(.failure(DirectoryError(event: event, code: "unavailable")))
        }
        client.emit(event, payload) { ack in
            timer.cancel()
            finish(Result { try DirectoryError.check(event, ack) })
        }
    }

    private func armIdle() {
        guard inFlight == 0, waiting.isEmpty, client != nil, idle == nil else { return }
        idle = scheduler.after(DirectorySocket.idleMs) { [weak self] in
            guard let self else { return }
            self.idle = nil
            self.drop()
        }
    }

    private func drop() {
        let old = client
        client = nil
        bound = false
        old?.delegate = nil
        old?.close()
    }

    private func failWaiting(_ code: String) {
        let failed = waiting
        waiting = []
        for item in failed {
            item.timer.cancel()
            item.done(.failure(DirectoryError(event: item.event, code: code)))
        }
    }

    /// The hello that binds the socket to this device (`id:hello`).
    func hello() throws -> JSON {
        let device = try deviceId(key: try keys.deviceKey())
        let ts = Int64(scheduler.now())
        var nonce = [UInt8](repeating: 0, count: 16)
        var random = SystemRandomNumberGenerator()
        for index in nonce.indices { nonce[index] = random.next() }
        let word = Base64URL.encode(Data(nonce))
        let text = try helloText(tenant: tenant, user: user, device: device, ts: ts, nonce: word)
        return ["device": .string(device), "ts": .number(Double(ts)), "nonce": .string(word), "sig": .string(try keys.sign(text: text))]
    }

    // MARK: - SocketIOClientDelegate

    public func socketConnected(socketId: String) {
        guard let client else { return }
        guard let hello = try? hello() else {
            failWaiting("refused")
            return drop()
        }
        send(client, "id:hello", hello) { [weak self] result in
            guard let self, self.client === client else { return }
            switch result {
            case .success(let ack):
                self.bound = true
                self.said = ack
                let ready = self.waiting
                self.waiting = []
                for item in ready {
                    item.timer.cancel()
                    item.run(client)
                }
            case .failure(let error):
                // Not a device of the person's list (removed, suspended), or the directory away
                self.failWaiting((error as? DirectoryError)?.code ?? "unavailable")
                self.drop()
            }
        }
    }

    public func socketEvent(_ name: String, _ payload: JSON) {}

    public func socketDisconnected(final: Bool) {
        // A new connection says its hello again; asks in flight end by their timeout
        bound = false
        if final {
            failWaiting("unavailable")
            drop()
        }
    }
}
