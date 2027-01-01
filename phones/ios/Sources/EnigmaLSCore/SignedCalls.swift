import Foundation

/// What a description of the other side's is (docs/design/e2ee.md 4.1.1).
public enum CallSecurity: String, Equatable, Sendable {
    /// Signed by a device of theirs, as this phone knows their keys.
    case verified
    /// Not signed (an older kit, a call link's guest), or not checked (the directory out of reach, their
    /// security code changed).
    case unchecked
    /// Signed, and not by them: no connection takes it.
    case refused
}

/// The person's keys, as far as a call needs them (`CallKeys`); each answer comes on the engine's queue.
public protocol CallIdentity: AnyObject {
    /// This phone's signature over a description's fingerprints, for the person it goes to; nil: none can
    /// be made now.
    func sign(to: String, type: String, sdp: String, done: @escaping (JSON?) -> Void)
    /// The same for a call link's guest, naming nobody (docs/design/e2ee.md 4.1.4); nil: none can be made now.
    func signForGuest(to: String, type: String, sdp: String, done: @escaping (JSON?) -> Void)
    /// What the other side's signature is worth.
    func check(from: String, type: String, sdp: String, e2e: JSON, done: @escaping (CallSecurity) -> Void)
}

public extension CallIdentity {
    func signForGuest(to: String, type: String, sdp: String, done: @escaping (JSON?) -> Void) { done(nil) }
}

/// One description heard: its event, what it is by now, and the call it was heard in (`CallCore`).
final class Heard {
    let event: String
    let data: JSON
    var security: CallSecurity
    var era = 0

    init(event: String, data: JSON, security: CallSecurity) {
        self.event = event
        self.data = data
        self.security = security
    }
}

/// Signed fingerprints (docs/design/e2ee.md 4.1), as the web kit's `signed.ts`: the DTLS fingerprints a
/// call is keyed by travel through the service, so each side signs its own with its device's key and
/// checks the other's before any connection takes them. This stands between the engine and its socket:
/// what the engine sends and hears stays in its order, a signature is waited for at most `signMs` and a
/// check `checkMs`, and while none is under way everything passes at once. A call that ends waits for
/// nothing: what was said to that person before goes first, as it is.
///
/// A check that took longer, or found nothing out, goes on beside the call and is asked once more
/// (`checkAgainMs`): its answer comes as `late`.
final class SignedCalls: CallSignalling {
    /// The longest a description waits for its signature: then it goes without one.
    static let signMs: Double = 1_500
    /// The longest a description waits to be checked: then it is unchecked, until its check says more.
    static let checkMs: Double = 3_000
    /// One that was not checked is asked for once more after this.
    static let checkAgainMs: Double = 10_000

    /// The descriptions this side sends, by event, and the field each is in; and those it hears.
    private static let sent = ["call-user": "offer", "answer-call": "answer", "call-early-answer": "answer",
                               "renegotiate-call": "offer", "renegotiate-answer": "answer"]
    private static let heard = ["incoming-call": "offer", "call-answered": "answer", "call-early-answered": "answer",
                                "call-renegotiate": "offer", "call-renegotiated": "answer"]

    private final class Out {
        let event: String
        var data: JSON
        let ack: ((JSON?) -> Void)?
        var ready: Bool

        init(_ event: String, _ data: JSON, _ ack: ((JSON?) -> Void)?, ready: Bool) {
            self.event = event
            self.data = data
            self.ack = ack
            self.ready = ready
        }
    }

    private final class In {
        var run: (() -> Void)?
        init(_ run: (() -> Void)?) { self.run = run }
    }

    private let socket: CallSignalling
    private let identity: CallIdentity
    private let scheduler: CallScheduler
    /// An event in its turn; with a description, what that is.
    var hear: (String, JSON, Heard?) -> Void = { _, _, _ in }
    /// A description that was refused: the engine does not hear its event.
    var refused: (String, JSON) -> Void = { _, _ in }
    /// What a description turned out to be after its event was heard as unchecked.
    var late: (Heard, CallSecurity) -> Void = { _, _ in }

    private var out: [Out] = []
    private var waiting: [In] = []

    init(socket: CallSignalling, identity: CallIdentity, scheduler: CallScheduler) {
        self.socket = socket
        self.identity = identity
        self.scheduler = scheduler
    }

    var socketId: String? { socket.socketId }

    func emit(_ event: String, _ payload: JSON, ack: ((JSON?) -> Void)?) {
        let said = Self.sent[event].flatMap { Self.description(payload, $0) }
        let to = payload["to"]?.string ?? ""
        let signs = said != nil && !to.isEmpty
        let next = Out(event, payload, ack, ready: !signs)
        out.append(next)
        if let said, signs {
            within(Self.signMs, otherwise: nil, { [identity] done in
                if Self.isPerson(to) {
                    identity.sign(to: to, type: said.type.rawValue, sdp: said.sdp, done: done)
                } else {
                    identity.signForGuest(to: to, type: said.type.rawValue, sdp: said.sdp, done: done)
                }
            }, done: { [weak self] (e2e: JSON?) in
                guard !next.ready else { return }
                if let e2e, var fields = next.data.object {
                    fields["e2e"] = e2e
                    next.data = .object(fields)
                }
                next.ready = true
                self?.send()
            })
        }
        if event == "meeting-leave" { out.forEach { $0.ready = true } }
        // To this person only, and ahead of the others: what is being signed for them keeps its signature
        if event == "hang-up" {
            let theirs = out.filter { $0.data["to"]?.string == to }
            theirs.forEach { $0.ready = true }
            out = theirs + out.filter { $0.data["to"]?.string != to }
        }
        send()
    }

    private func send() {
        while let first = out.first, first.ready {
            out.removeFirst()
            socket.emit(first.event, first.data, ack: first.ack)
        }
    }

    /// One event from the socket: heard at once, or after what is being checked. `after` runs once it was.
    func receive(_ event: String, _ data: JSON, after: (() -> Void)? = nil) {
        guard let said = Self.heard[event].flatMap({ Self.description(data, $0) }) else {
            if waiting.isEmpty {
                hear(event, data, nil)
                after?()
            } else {
                waiting.append(In { [weak self] in
                    self?.hear(event, data, nil)
                    after?()
                })
            }
            return
        }
        let next = In(nil)
        waiting.append(next)
        let description = Heard(event: event, data: data, security: .unchecked)
        check(from: data["from"]?.string ?? "", said, data["e2e"], after: { [weak self] in self?.late(description, $0) }, done: { [weak self] security in
            guard let self else { return }
            description.security = security
            next.run = { [weak self] in
                if security == .refused { self?.refused(event, data) } else { self?.hear(event, data, description) }
                after?()
            }
            while let run = self.waiting.first?.run {
                self.waiting.removeFirst()
                run()
            }
        })
    }

    private func check(from: String, _ said: SessionDescription, _ e2e: JSON?, after: @escaping (CallSecurity) -> Void,
                       done: @escaping (CallSecurity) -> Void) {
        guard let e2e, e2e.object != nil, Self.isPerson(from) else { return done(.unchecked) }
        var told: CallSecurity?
        var found = false
        let ask: (@escaping (CallSecurity) -> Void) -> Void = { [identity] answer in
            identity.check(from: from, type: said.type.rawValue, sdp: said.sdp, e2e: e2e) { security in
                // After the time was over: told once, whichever of the two asked finds it out
                if told != nil, security != .unchecked, !found {
                    found = true
                    after(security)
                }
                answer(security)
            }
        }
        within(Self.checkMs, otherwise: .unchecked, ask, done: { [scheduler] security in
            told = security
            if security == .unchecked { scheduler.after(Self.checkAgainMs) { if !found { ask { _ in } } } }
            done(security)
        })
    }

    /// The work's answer, once: or `otherwise` when it took longer.
    private func within<T>(_ ms: Double, otherwise: T, _ work: (@escaping (T) -> Void) -> Void, done: @escaping (T) -> Void) {
        var over = false
        var timer: CallTimer?
        let once: (T) -> Void = { value in
            guard !over else { return }
            over = true
            timer?.cancel()
            done(value)
        }
        work(once)
        if !over { timer = scheduler.after(ms) { once(otherwise) } }
    }

    private static func description(_ data: JSON, _ field: String) -> SessionDescription? {
        SessionDescription(json: data[field]).flatMap { $0.type == .offer || $0.type == .answer ? $0 : nil }
    }

    /// A call link's guest has no account, and so no keys: they are signed for, and nothing of theirs is checked.
    private static func isPerson(_ id: String) -> Bool { !id.isEmpty && !id.hasPrefix("guest_") }
}
