import Foundation

/// Why the phone was woken: somebody asked, or it is time for the regular place.
enum PlaceWhy: String { case ask, beat }

/// Why the phone cannot say where it is (the service's words, and the code the page sees).
public enum PlaceTrouble: String, Sendable {
    /// The app may not know the place while it is closed ("Always" not given)
    case denied
    /// The phone's location is off
    case off
    /// Allowed and on, and not found in time
    case lost
}

enum PlaceFound {
    case at(PlaceFix)
    case not(PlaceTrouble)
}

/// The service's answer to a post: its HTTP status (0: no connection) and its body.
struct PlaceAnswer {
    var status: Int
    var body: Data
}

/// What needs the phone's keys (PlaceSeal on the phone; a fake in the tests on Linux).
protocol PlaceSealer {
    /// A place sealed for one share in one epoch, base64url.
    func seal(base: String, bound: String, place: String) throws -> String
    /// The base a wrap holds, base64url: nil unless its signature is of the key given and it is for `info`.
    func open(info: String, wrap: PlaceWrap, key: String) -> String?
    /// A post's signature (`x-place-sig`).
    func sign(n: Int64, body: Data) throws -> String
}

protocol PlaceBook {
    func read() -> PlaceState
    /// Changes what is kept, one at a time across the app and its extension, and answers it as it is then.
    @discardableResult
    func change(_ how: (inout PlaceState) -> Void) throws -> PlaceState
}

/// How a wake ended (the log's word; nothing is shown).
enum PlaceDone: String { case nothingHeld, tooSoon, given, trouble, waits, notTaken, offline, forgotten }

/// One wake of a closed phone (docs/design/away-places.md 3 and 4): one fix, sealed for each
/// conversation the page handed over, one post; where the group moved on meanwhile the new base is
/// taken from the answer and the same fix given again. A few seconds at most, on the caller's thread,
/// and never the page.
struct PlaceGiver {
    /// The service takes this many places a post, and this many posts a minute of a phone.
    static let gives = 4
    static let posts = 4
    static let pausesMs: [Int64] = [3_000, 5_000, 8_000, 0]

    var book: PlaceBook
    var sealer: PlaceSealer
    var finder: (PlaceWhy) -> PlaceFound
    var door: (URL, Data, String) -> PlaceAnswer
    var now: () -> Int64
    var pause: (Int64) -> Void
    /// A new share's name: 24 hexadecimal digits, random.
    var newShare: () -> String

    func give(_ why: PlaceWhy) throws -> PlaceDone {
        guard let held = book.read().held else { return .nothingHeld }
        if held.notAfter <= now() {
            try book.change { $0 = $0.forgotten }
            return .forgotten
        }
        var may = false
        try book.change { state in
            guard let pace = PlacePace.take(state.pace, now: now(), ask: why == .ask) else { return }
            may = true
            state.pace = pace
        }
        guard may else { return .tooSoon }
        let foundAt = now()
        let found = finder(why)
        if case .at(let fix) = found, fix.valid { return try giveAll(fix, foundAt: foundAt, why: why) }
        var trouble = PlaceTrouble.lost
        if case .not(let said) = found { trouble = said }
        let n = try numbers(1)[0]
        var body = head(held, n: n, why: why)
        body["cannot"] = trouble.rawValue
        let done = try ended(try post(body, n: n), gives: []).done
        return done == .given ? .trouble : done
    }

    private func giveAll(_ fix: PlaceFix, foundAt: Int64, why: PlaceWhy) throws -> PlaceDone {
        var left: [String]?
        var done = PlaceDone.notTaken
        var pauses = Self.pausesMs.makeIterator()
        for _ in 0..<Self.posts {
            // (Handed over anew, or forgotten, by the page meanwhile: what is held now counts)
            guard let held = book.read().held else { return .forgotten }
            let convs = held.convs.prefix(Self.gives).filter { left?.contains($0.conv) ?? true }
            if convs.isEmpty { return done }
            let numbers = try numbers(convs.count + 1)
            var aged = fix
            aged.ageMs = (fix.ageMs ?? 0) + Double(max(0, now() - foundAt))
            let gives = convs.map { PlaceGive(conv: $0.conv, event: $0.share == nil ? "share" : "put", share: $0.share ?? newShare(), epoch: $0.epoch) }
            var sealed: [[String: Any]] = []
            for (index, (one, give)) in zip(convs, gives).enumerated() {
                let bound = PlaceTexts.bound(tenant: held.tenant, conv: one.conv, user: held.user, device: held.device, share: give.share, epoch: one.epoch)
                sealed.append(["conv": give.conv, "event": give.event, "share": give.share, "epoch": give.epoch,
                               "sealed": try sealer.seal(base: one.base, bound: bound, place: PlaceTexts.place(n: numbers[index], fix: aged))])
            }
            let n = numbers[convs.count]
            var body = head(held, n: n, why: why)
            body["gives"] = sealed
            let end = try ended(try post(body, n: n), gives: gives)
            done = end.done
            guard let turn = end.turn else { return done }
            left = turn.again + turn.wait
            if turn.again.isEmpty && turn.wait.isEmpty { return done }
            if !turn.wait.isEmpty {
                // Whoever wraps the base is asked right now: it is mostly there in seconds, and else the phone is woken again
                done = .waits
                pause(pauses.next() ?? 0)
            }
        }
        return done
    }

    private func head(_ held: PlaceHeld, n: Int64, why: PlaceWhy) -> [String: Any] {
        ["v": 1, "tenant": held.tenant, "user": held.user, "device": held.device, "n": n, "why": why.rawValue]
    }

    private func post(_ body: [String: Any], n: Int64) throws -> PlaceAnswer {
        guard let url = book.read().door else { return PlaceAnswer(status: 0, body: Data()) }
        let bytes = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        return door(url, bytes, try sealer.sign(n: n, body: bytes))
    }

    /// What an answer changes of what is held, kept; the turn where there may be another post.
    private func ended(_ answer: PlaceAnswer, gives: [PlaceGive]) throws -> (done: PlaceDone, turn: PlaceTurn?) {
        let body = (try? JSONSerialization.jsonObject(with: answer.body)) as? [String: Any]
        let results = answer.status == 200 ? body?["results"] as? [[String: Any]] : nil
        // One place in one conversation is enough: the phone was heard
        let took = !gives.isEmpty && results?.contains { $0["ok"] as? Bool == true } == true
        var turn: PlaceTurn?
        let after = try book.change { state in
            if took { state.given = now() }
            guard let held = state.held else { return }
            let next = PlaceTurn.next(convs: held.convs, gives: gives, status: answer.status, answer: body) { one, epoch, wrap in
                base(held, one, epoch, wrap)
            }
            turn = next
            if next.drop == .refused { state.refused += 1 } else if answer.status == 200 { state.refused = 0 }
            if next.drop == .now || state.refused >= PlaceTurn.refusals {
                state = state.forgotten
            } else {
                state.held?.convs = next.convs
            }
        }
        if after.held == nil { return (.forgotten, nil) }
        if answer.status == 0 { return (.offline, nil) }
        guard answer.status == 200 else { return (.notTaken, nil) }
        return (results?.allSatisfy { $0["ok"] as? Bool == true } == true ? .given : .notTaken, turn)
    }

    /// The base in a wrap: only of a device the page handed over as one of that group's.
    private func base(_ held: PlaceHeld, _ one: PlaceConv, _ epoch: Int64, _ wrap: PlaceWrap) -> String? {
        guard let by = one.devices.first(where: { $0.user == wrap.byUser && $0.device == wrap.byDevice }) else { return nil }
        let info = PlaceTexts.wrapInfo(tenant: held.tenant, conv: one.conv, epoch: epoch, to: held.device, byUser: by.user, byDevice: by.device)
        return sealer.open(info: info, wrap: wrap, key: by.key)
    }

    /// The next numbers of this phone: above every one before, the page's too, kept before they are used.
    private func numbers(_ count: Int) throws -> [Int64] {
        var first: Int64 = 0
        try book.change { state in
            first = max(now(), state.sent + 1)
            state.sent = first + Int64(count) - 1
        }
        return (0..<count).map { first + Int64($0) }
    }
}
