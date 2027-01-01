import Foundation

/// A person's keys as this phone last saw them (docs/design/e2ee.md 2.5).
public struct KeyPin: Equatable, Sendable {
    public var ak: String
    public var gen: Int64
    public var rev: Int64
    public var head: String
    /// Another account key than the first one seen.
    public var changed: Bool

    public init(ak: String, gen: Int64, rev: Int64, head: String, changed: Bool = false) {
        self.ak = ak
        self.gen = gen
        self.rev = rev
        self.head = head
        self.changed = changed
    }
}

/// The pins this phone keeps, of the person signed in (`me`) about others, in one small file (`load`,
/// `save`), a line a person. What cannot be read as pins is started anew: the next key seen is then trusted
/// as the first one was. `load` answers nil where nothing is kept, and throws where something is that cannot
/// be read now: that is not started anew, nor written over. Called on the keys' own queue.
public final class KeyPins {
    public static let max = 1_000

    private let load: () throws -> Data?
    private let save: (Data) -> Void
    private var kept: [(of: String, pin: KeyPin)]?

    public init(load: @escaping () throws -> Data?, save: @escaping (Data) -> Void) {
        self.load = load
        self.save = save
    }

    private func all() throws -> [(of: String, pin: KeyPin)] {
        if let kept { return kept }
        let lines = try load()?.split(separator: 10) ?? []
        let read: [(of: String, pin: KeyPin)] = lines.compactMap { line in
            guard let one = JSON.parse(Data(line)), let of = one["of"]?.string, let ak = one["ak"]?.string, let head = one["head"]?.string,
                  let gen = SignedTexts.whole(one["gen"]), let rev = SignedTexts.whole(one["rev"]) else { return nil }
            return (of, KeyPin(ak: ak, gen: gen, rev: rev, head: head, changed: one["changed"]?.bool == true))
        }
        kept = read
        return read
    }

    /// All of them, the first ones first.
    public func every() throws -> [(me: String, user: String, pin: KeyPin)] {
        try all().compactMap { of, pin in
            let parts = of.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            return parts.count == 2 ? (String(parts[0]), String(parts[1]), pin) : nil
        }
    }

    public func get(me: String, user: String) throws -> KeyPin? {
        try all().last { SignedTexts.same($0.of, "\(me)|\(user)") }?.pin
    }

    /// False: there is no room for one more person. No pin ever goes for another's: who made room could push
    /// one out.
    public func put(me: String, user: String, _ pin: KeyPin) throws -> Bool {
        let of = "\(me)|\(user)"
        let others = try all().filter { !SignedTexts.same($0.of, of) }
        guard others.count < Self.max else { return false }
        let pins = others + [(of, pin)]
        kept = pins
        save(Data(pins.map { of, one in
            JSON.object(["of": .string(of), "ak": .string(one.ak), "gen": .number(Double(one.gen)), "rev": .number(Double(one.rev)),
                         "head": .string(one.head), "changed": .bool(one.changed)]).serialized()
        }.joined(separator: "\n").utf8))
        return true
    }
}

/// The phone's half of signed calls (docs/design/e2ee.md 4.1.2): the phone's call key, which the person's
/// page put on their signed device list as a device of the kind `call`, signs the fingerprints of every
/// offer and answer; and the other side's signature is checked with the device keys of their list, as
/// this phone pinned it.
///
/// Nothing here takes the service's word: an entry counts only with the account key's signature over it,
/// and that key only while it is the one pinned (the first seen is trusted, as on the web). Somebody is
/// pinned only once a signature by a device of their list held: an entry alone is the service's to send, for
/// as many made-up rings as it likes. A key of a newer generation leaves the call unchecked, since only the
/// service says whose it is; an older list, or another key of the same generation, is refused.
///
/// Cryptography runs by `work`, every answer comes by `post` (the engine's queue), where this is called too.
public final class CallKeys: CallIdentity {
    /// Reads a person's entry of the key directory (`GET /v1/keys/users/:id`, its `person`); nil: it could
    /// not be read. The answer on the engine's queue.
    public typealias Reader = (_ user: String, _ done: @escaping (JSON?) -> Void) -> Void
    public typealias Runner = (@escaping () -> Void) -> Void

    /// A list that does not name a device is read again only after this.
    public static let againMs: Double = 5_000
    /// How long this phone signs by its own person's list as it read it: it may be taken off during a call, and a
    /// signature after that would end the call where a missing one leaves it `unchecked`.
    public static let ownMs: Double = 30_000
    /// Whom a call link's guest knows the link's owner as.
    private static let owner = "host"

    private enum Status { case read, none, refused, unread }

    /// A person's list as it was found: `status` says whether it counts, `pin` what is pinned once a signature
    /// by it holds.
    private struct Person {
        var status: Status
        var pin: KeyPin?
        var devices: [JSON] = []
        var at: Double = 0

        func certificate(_ device: String) -> JSON? {
            devices.first { $0["device"]?.string.map { SignedTexts.same($0, device) } == true }
        }
    }

    private let tenant: String
    private let me: String
    private let device: String
    private let key: String
    private let texts: SignedTexts
    /// The call key's signature, DER.
    private let signer: (Data) -> Data?
    private let reader: Reader
    private let pins: KeyPins
    private let now: () -> Double
    private let work: Runner
    private let post: Runner
    private var known: [String: Person] = [:]
    private var asked: [String: [(Person) -> Void]] = [:]

    /// `me`: the person signed in on this phone, as the session named them; `key`: the call key's public
    /// half (SPKI, base64url). nil for what is no key.
    public init?(tenant: String, me: String, key: String, crypto: CallCrypto, signer: @escaping (Data) -> Data?, reader: @escaping Reader,
                 pins: KeyPins, now: @escaping () -> Double, work: @escaping Runner, post: @escaping Runner) {
        texts = SignedTexts(crypto: crypto)
        guard let device = texts.deviceId(key) else { return nil }
        self.tenant = tenant
        self.me = me
        self.device = device
        self.key = key
        self.signer = signer
        self.reader = reader
        self.pins = pins
        self.now = now
        self.work = work
        self.post = post
    }

    /// Where a person's entry is read: the service's own address where the session named one, else the
    /// routes' (`site`).
    public static func directory(site: URL, signal: URL?, user: String) -> URL? {
        guard var parts = URLComponents(url: signal ?? site, resolvingAgainstBaseURL: false) else { return nil }
        if parts.scheme == "wss" { parts.scheme = "https" }
        if parts.scheme == "ws" { parts.scheme = "http" }
        // As encodeURIComponent: an id is one step of the path, whatever is in it
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        guard let id = user.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        let base = signal == nil ? (parts.percentEncodedPath.hasSuffix("/") ? String(parts.percentEncodedPath.dropLast()) : parts.percentEncodedPath) : ""
        parts.percentEncodedPath = "\(base)/v1/keys/users/\(id)"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// The directory's answer read: the person's entry.
    public static func entry(status: Int, body: Data?) -> JSON? {
        guard status == 200, let said = body.flatMap({ JSON.parse($0) }), SignedTexts.whole(said["v"]) == 2 else { return nil }
        return said["person"].flatMap { $0.object == nil ? nil : $0 }
    }

    /// Reads this person's own list and the other side's before they are needed: a ring then waits for neither.
    public func prepare(_ peer: String?) {
        person(me, device: nil) { _ in }
        if let peer, !peer.isEmpty { person(peer, device: nil) { _ in } }
    }

    public func sign(to: String, type: String, sdp: String, done: @escaping (JSON?) -> Void) {
        person(me, device: device, good: Self.ownMs) { [self] own in
            guard let cert = own.certificate(device), let ak = own.pin?.ak else { return done(nil) }
            let ts = Int64(now())
            work { [self] in
                // The key is gone (a restored phone), or the description has nothing to sign: it goes without
                var e2e: JSON?
                if let sig = signature(from: me, to: to, type: type, sdp: sdp, ts: ts) {
                    // The word for guests is this person's own to read
                    let bare = JSON.object((cert.object ?? [:]).filter { $0.key != "guests" })
                    e2e = ["v": 1, "device": .string(device), "cert": bare, "ak": .string(ak), "ts": .number(Double(ts)), "sig": .string(sig)]
                }
                post { [e2e] in done(e2e) }
            }
        }
    }

    /// A guest knows the person as `owner`, and by the hash of their account key: the account key's word for this
    /// phone's key and until when, which a page of the person's put beside the key in the directory, and this key's
    /// signature. Without that word, over, or not the account key's (a guest's page would end the call), nothing is
    /// signed.
    public func signForGuest(to: String, type: String, sdp: String, done: @escaping (JSON?) -> Void) {
        person(me, device: device, good: Self.ownMs) { [self] own in
            let ts = Int64(now())
            guard let ak = own.pin?.ak, let word = own.certificate(device)?["guests"], let until = SignedTexts.whole(word["until"]),
                  let said = word["sig"]?.string, until > ts else { return done(nil) }
            work { [self] in
                var e2e: JSON?
                if texts.verify(ak, SignedTexts.guestsText(key: key, until: until), said),
                   let sig = signature(from: Self.owner, to: to, type: type, sdp: sdp, ts: ts) {
                    e2e = ["v": 2, "ak": .string(ak), "key": .string(key), "until": .number(Double(until)), "word": .string(said),
                           "ts": .number(Double(ts)), "sig": .string(sig)]
                }
                post { [e2e] in done(e2e) }
            }
        }
    }

    /// This phone's signature over a description, or nil where that has nothing to sign or the key is gone.
    private func signature(from: String, to: String, type: String, sdp: String, ts: Int64) -> String? {
        guard let text = SignedTexts.callText(from: from, to: to, type: type, sdp: sdp, ts: ts) else { return nil }
        return signer(Data(text.utf8)).flatMap { SignedTexts.p1363(der: $0) }.map(SignedTexts.b64)
    }

    public func check(from: String, type: String, sdp: String, e2e: JSON, done: @escaping (CallSecurity) -> Void) {
        // A form of a kit to come
        guard SignedTexts.whole(e2e["v"]) == 1 else { return done(.unchecked) }
        // No text: no fingerprint, or one in a form WebRTC may take and the text would leave out
        guard let by = e2e["device"]?.string, let ts = SignedTexts.whole(e2e["ts"]), let sig = e2e["sig"]?.string,
              let text = SignedTexts.callText(from: from, to: me, type: type, sdp: sdp, ts: ts) else { return done(.refused) }
        person(from, device: by) { [self] person in
            guard person.status != .unread else { return done(.unchecked) }
            guard let key = person.certificate(by)?["key"]?.string, let seen = person.pin else { return done(.refused) }
            work { [self] in
                let said = texts.verify(key, text, sig) ? pinned(from, seen) : .refused
                post { done(said) }
            }
        }
    }

    /// A person as read before, or read now: again where what was read some time ago does not name this
    /// device (one linked since), or was read longer than `good` ago.
    private func person(_ user: String, device: String?, good: Double = .infinity, _ done: @escaping (Person) -> Void) {
        if let before = known[user], before.status != .unread, now() - before.at < good,
           device == nil || before.certificate(device!) != nil || now() - before.at < Self.againMs { return done(before) }
        if asked[user] != nil {
            asked[user]?.append(done)
            return
        }
        asked[user] = [done]
        reader(user) { [self] entry in
            let at = now()
            work { [self] in
                // The pins away: nothing is known of anybody
                let found = entry.flatMap { try? seen(user, $0, at: at) } ?? Person(status: .unread)
                post { [self] in
                    known[user] = found
                    asked.removeValue(forKey: user)?.forEach { $0(found) }
                }
            }
        }
    }

    /// An entry against this phone's pin. Of the people not pinned yet, only this phone's own is pinned here:
    /// their list is what it signs by.
    private func seen(_ user: String, _ entry: JSON, at: Double) throws -> Person {
        let refused = Person(status: .refused, at: at)
        guard let named = entry["user"]?.string, SignedTexts.same(named, user) else { return refused }
        let pin = try pins.get(me: me, user: user)
        if entry["ak"] == nil || entry["ak"] == .null { return pin == nil ? Person(status: .none, at: at) : refused }
        guard let ak = entry["ak"]?.string, let list = entry["list"], let gen = SignedTexts.whole(entry["gen"]), let rev = SignedTexts.whole(list["rev"]),
              let head = texts.listHash(tenant, list), let of = list["user"]?.string, SignedTexts.same(of, user),
              SignedTexts.whole(list["gen"]) == gen, let said = entry["head"]?.string, SignedTexts.same(said, head) else { return refused }
        let next = KeyPin(ak: ak, gen: gen, rev: rev, head: head)
        if let pin, against(pin, next) || (gen == pin.gen && rev < pin.rev) { return refused }
        guard texts.checkList(tenant, accountKey: ak, list), let devices = SignedTexts.devices(list), let lost = SignedTexts.lost(list) else { return refused }
        if SignedTexts.same(user, me) {
            if next != pin { _ = try pins.put(me: me, user: user, next) }
        } else if let pin, gen == pin.gen, rev > pin.rev {
            // Signed by the key pinned: from here on, no older list, whatever this call's signature is worth
            var forward = next
            forward.changed = pin.changed
            _ = try pins.put(me: me, user: user, forward)
        }
        // Neither lost (the list's word) nor suspended (the service's)
        let out = lost + (entry["suspended"]?.array ?? []).compactMap(\.string)
        let held = devices.filter { cert in !out.contains { SignedTexts.same($0, cert["device"]?.string ?? "") } }
        return Person(status: .read, pin: next, devices: held, at: at)
    }

    /// What a pin rules out: an older generation, or another account key in the same one.
    private func against(_ pin: KeyPin, _ next: KeyPin) -> Bool {
        next.gen < pin.gen || (next.gen == pin.gen && !SignedTexts.same(next.ak, pin.ak))
    }

    /// What a signature that held is worth, by the pin as it is now (another call may have pinned since the
    /// entry was read), and the person pinned by it. Without room for them, or with the pins away, nothing is
    /// known.
    private func pinned(_ user: String, _ seen: KeyPin) -> CallSecurity {
        do {
            guard let pin = try pins.get(me: me, user: user) else { return try pins.put(me: me, user: user, seen) ? .verified : .unchecked }
            // Read before they began again: the call goes on, and nothing is said of it
            if seen.gen < pin.gen { return .unchecked }
            if against(pin, seen) { return .refused }
            var next = seen
            next.changed = seen.gen > pin.gen || pin.changed
            // What is pinned goes forward only
            if seen.gen > pin.gen || seen.rev > pin.rev { _ = try pins.put(me: me, user: user, next) }
            return next.changed ? .unchecked : .verified
        } catch {
            return .unchecked
        }
    }
}
