import Foundation

/// The one WebSocket the Socket.IO client speaks over (the app: URLSessionWebSocketTask; the tests: a
/// fake). Text frames only: the service's call events carry no binary.
public protocol WebSocketTransport: AnyObject {
    var delegate: WebSocketTransportDelegate? { get set }
    func open(_ url: URL)
    func send(_ text: String)
    func close()
}

public protocol WebSocketTransportDelegate: AnyObject {
    func transportOpened()
    func transport(received text: String)
    /// Closed by either side or lost; no further message comes.
    func transportClosed()
}

/// Engine.IO 4 / Socket.IO 5 packets over one WebSocket, as the call service speaks them
/// (https://socket.io/docs/v4/socket-io-protocol/): the main namespace only, JSON payloads only.
public enum SocketIOPacket: Equatable {
    /// Engine.IO open: the handshake, with the server's ping timing.
    case open(pingInterval: Double, pingTimeout: Double)
    case ping
    case pong
    case close
    case noop
    /// Socket.IO CONNECT to the main namespace (client: with its auth; server: with the socket id).
    case connect(JSON?)
    case connectError(String)
    case disconnect
    /// An event with its arguments, and the id of the acknowledgement asked for.
    case event(name: String, args: [JSON], ackId: Int?)
    case ack(id: Int, args: [JSON])

    /// The text frame of this packet.
    public func encoded() -> String {
        switch self {
        case .open(let interval, let timeout):
            return "0" + JSON.object(["pingInterval": .number(interval), "pingTimeout": .number(timeout)]).serialized()
        case .ping: return "2"
        case .pong: return "3"
        case .close: return "1"
        case .noop: return "6"
        case .connect(let auth): return "40" + (auth?.serialized() ?? "")
        case .connectError(let message): return "44" + JSON.object(["message": .string(message)]).serialized()
        case .disconnect: return "41"
        case .event(let name, let args, let ackId):
            return "42" + (ackId.map(String.init) ?? "") + JSON.array([.string(name)] + args).serialized()
        case .ack(let id, let args):
            return "43" + String(id) + JSON.array(args).serialized()
        }
    }

    /// A text frame read, or nil for one this client does not read (another namespace, binary, upgrades).
    public static func decode(_ text: String) -> SocketIOPacket? {
        guard let first = text.first else { return nil }
        let rest = String(text.dropFirst())
        switch first {
        case "0":
            guard let handshake = JSON.parse(rest), let interval = handshake["pingInterval"]?.number,
                  let timeout = handshake["pingTimeout"]?.number else { return nil }
            return .open(pingInterval: interval, pingTimeout: timeout)
        case "1": return .close
        case "2": return .ping
        case "3": return .pong
        case "6": return .noop
        case "4": return decodeSocketIO(rest)
        default: return nil
        }
    }

    private static func decodeSocketIO(_ text: String) -> SocketIOPacket? {
        guard let type = text.first else { return nil }
        var rest = Substring(text.dropFirst())
        // The main namespace only: another one starts with "/"
        if rest.first == "/" { return nil }
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        let id = digits.isEmpty ? nil : Int(digits)
        rest = rest.dropFirst(digits.count)
        let payload = rest.isEmpty ? nil : JSON.parse(String(rest))
        if !rest.isEmpty, payload == nil { return nil }
        switch type {
        case "0": return .connect(payload)
        case "1": return .disconnect
        case "2":
            guard let items = payload?.array, let name = items.first?.string else { return nil }
            return .event(name: name, args: Array(items.dropFirst()), ackId: id)
        case "3":
            guard let id, let items = payload?.array else { return nil }
            return .ack(id: id, args: items)
        case "4":
            return .connectError(payload?["message"]?.string ?? payload?.string ?? "refused")
        default: return nil
        }
    }
}

public protocol SocketIOClientDelegate: AnyObject {
    /// Connected (again): `socketId` is this socket's id on the server, the `sid` a lock names.
    func socketConnected(socketId: String)
    func socketEvent(_ name: String, _ payload: JSON)
    /// Lost; the client connects again by itself unless `final`.
    func socketDisconnected(final: Bool)
}

/// A Socket.IO client written for the service's calls (docs/design/app-shell-calls.md section 12: the
/// official Swift client is not maintained enough): one WebSocket to `/socket.io/?EIO=4&transport=websocket`,
/// the main namespace, its CONNECT carrying `auth` (a native socket's `{ nativeCall: <token> }`, asked
/// anew before each connection, since a token runs out), events with acknowledgements, the server's
/// pings answered and watched, and a lost connection made again with a growing wait. Events emitted
/// while it is down wait and go once it is back, as socket.io-client does.
public final class SocketIOClient: WebSocketTransportDelegate {
    public enum State: Equatable { case idle, opening, handshaking, connected, waiting, closed }

    public weak var delegate: SocketIOClientDelegate?
    public private(set) var state: State = .idle
    public private(set) var socketId: String?
    /// Which connection this is, counted: a credential asked for belongs to the one that asked.
    public private(set) var connection = 0

    private let url: URL
    private let makeTransport: () -> WebSocketTransport
    private let scheduler: CallScheduler
    /// The CONNECT's auth for the next connection, or nil: no credential any more (gives up). One that
    /// cannot be had now alone is said by `credentialLater`, and nothing answered.
    private let auth: (@escaping (JSON?) -> Void) -> Void
    private var transport: WebSocketTransport?
    private var acks: [Int: (JSON?) -> Void] = [:]
    private var nextAckId = 0
    private var buffer: [SocketIOPacket] = []
    private var watchdog: CallTimer?
    private var retry: CallTimer?
    private var pingWindow: Double = 45_000
    private var attempts = 0

    /// The waits before connecting again: 0.5 s, 1 s, 2 s, then 4 s at most (the server's grace for
    /// the person's call is 10 s).
    public static let backoffMs: [Double] = [500, 1000, 2000, 4000]
    public static let bufferLimit = 200

    /// `site`: the configured REST base (https://calls.example.test); the socket goes to wss://<host>/socket.io/. `signal`: the session
    /// answer's `signal.url` (call-protocol.md section 1), the call service's socket, which wins when
    /// the server names one: https://calls.example.test/socket.io/ goes to wss://calls.example.test/socket.io/.
    public init(site: URL, signal: URL? = nil, scheduler: CallScheduler, makeTransport: @escaping () -> WebSocketTransport,
                auth: @escaping (@escaping (JSON?) -> Void) -> Void) {
        self.url = SocketIOClient.socketURL(site: site, signal: signal)
        self.scheduler = scheduler
        self.makeTransport = makeTransport
        self.auth = auth
    }

    public var socketURL: URL { url }

    /// The WebSocket's address: the session's `signal` as it is (its path kept), else the site's
    /// `/socket.io/`; ws for http, wss otherwise, with Engine.IO 4's query.
    static func socketURL(site: URL, signal: URL?) -> URL {
        let base = signal ?? site
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        let scheme = parts.scheme?.lowercased()
        parts.scheme = scheme == "http" || scheme == "ws" ? "ws" : "wss"
        if signal == nil || parts.path.isEmpty { parts.path = "/socket.io/" }
        parts.queryItems = [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        parts.fragment = nil
        return parts.url ?? base
    }

    public func connect() {
        guard state == .idle || state == .waiting else { return }
        retry?.cancel()
        retry = nil
        state = .opening
        connection += 1
        let transport = makeTransport()
        transport.delegate = self
        self.transport = transport
        transport.open(url)
    }

    /// Closes for good: no reconnection, nothing buffered sent.
    public func close() {
        let wasConnected = state == .connected
        state = .closed
        retry?.cancel()
        watchdog?.cancel()
        buffer.removeAll()
        acks.removeAll()
        if wasConnected { transport?.send(SocketIOPacket.disconnect.encoded()) }
        let closing = transport
        transport = nil
        closing?.delegate = nil
        closing?.close()
        socketId = nil
    }

    /// Emits an event with one object; `ack` hears the server's acknowledgement (its first argument),
    /// if it gives one. Never called for a connection lost before it came.
    public func emit(_ name: String, _ payload: JSON, ack: ((JSON?) -> Void)? = nil) {
        guard state != .closed else { return }
        var id: Int?
        if let ack {
            id = nextAckId
            acks[nextAckId] = ack
            nextAckId += 1
        }
        let packet = SocketIOPacket.event(name: name, args: [payload], ackId: id)
        if state == .connected {
            transport?.send(packet.encoded())
        } else if buffer.count < SocketIOClient.bufferLimit {
            buffer.append(packet)
        }
    }

    // MARK: - The transport's side

    public func transportOpened() {
        guard state == .opening else { return }
        state = .handshaking
        armWatchdog()
    }

    public func transport(received text: String) {
        guard let packet = SocketIOPacket.decode(text) else { return }
        switch packet {
        case .open(let interval, let timeout):
            pingWindow = interval + timeout
            armWatchdog()
            let asked = connection
            auth { [weak self] credential in
                guard let self, self.state == .handshaking, self.connection == asked else { return }
                guard let credential else { return self.giveUp() }
                self.transport?.send(SocketIOPacket.connect(credential).encoded())
            }
        case .ping:
            transport?.send(SocketIOPacket.pong.encoded())
            armWatchdog()
        case .connect(let data):
            guard state == .handshaking, let id = data?["sid"]?.string else { return }
            state = .connected
            socketId = id
            attempts = 0
            let waiting = buffer
            buffer.removeAll()
            waiting.forEach { transport?.send($0.encoded()) }
            delegate?.socketConnected(socketId: id)
        case .connectError:
            // A credential refused (a token that ran out): asked anew at the next attempt
            lost()
        case .event(let name, let args, let ackId):
            if let ackId { transport?.send(SocketIOPacket.ack(id: ackId, args: []).encoded()) }
            delegate?.socketEvent(name, args.first ?? .null)
        case .ack(let id, let args):
            acks.removeValue(forKey: id)?(args.first)
        case .disconnect:
            // The server let this socket go (a session signed out): not again
            giveUp()
        case .close:
            lost()
        case .pong, .noop:
            break
        }
    }

    public func transportClosed() {
        lost()
    }

    /// The credential asked for cannot be had now (the service that gives it is away for a moment): this
    /// connection is let go and made again after the wait, as a lost one is, and `auth` asked anew.
    /// `asked`: the `connection` it was asked for; one made since goes on with its own.
    public func credentialLater(of asked: Int) {
        guard state == .handshaking, connection == asked else { return }
        lost()
    }

    // MARK: - Lost and found

    private func armWatchdog() {
        watchdog?.cancel()
        watchdog = scheduler.after(pingWindow) { [weak self] in self?.lost() }
    }

    private func dropTransport() {
        watchdog?.cancel()
        watchdog = nil
        let old = transport
        transport = nil
        old?.delegate = nil
        old?.close()
        socketId = nil
        // Acknowledgements of a connection gone never come
        acks.removeAll()
    }

    private func lost() {
        guard state != .closed, state != .waiting, state != .idle else { return }
        dropTransport()
        state = .waiting
        delegate?.socketDisconnected(final: false)
        let wait = SocketIOClient.backoffMs[min(attempts, SocketIOClient.backoffMs.count - 1)]
        attempts += 1
        retry = scheduler.after(wait) { [weak self] in self?.connect() }
    }

    private func giveUp() {
        guard state != .closed else { return }
        dropTransport()
        state = .closed
        buffer.removeAll()
        delegate?.socketDisconnected(final: true)
    }
}
