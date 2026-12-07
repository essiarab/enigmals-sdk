import Foundation

/// Who a notification's references are, as this phone shows them (docs/design/
/// phone-notification-avatars.md 6). The rule, each reference on its own:
///
/// - kept and under a day old: shown, with no network;
/// - else the host's lookup is asked: an answer is kept (its picture made small first) and shown; a
///   404 forgets what was kept and shows nobody; no answer (or one that is not one) shows what was
///   kept while it is under 30 days old, else nobody.
///
/// A person and a group are resolved side by side inside one limit (2.5 s): what has not answered by
/// then is resolved as unanswered. `done` is called exactly once. Pure: the clock, the timer, the
/// lookup and the picture's shrinking are given, so every row of the rule is tested on Linux.
public final class PeopleResolver {
    public static let fresh: TimeInterval = 24 * 60 * 60
    public static let stale: TimeInterval = 30 * 24 * 60 * 60
    public static let limit: TimeInterval = 2.5
    /// At most this many references a prefetch, two lookups at a time
    public static let prefetchAtMost = 50
    static let prefetchLanes = 2

    public typealias Ask = (String, @escaping (LookupAnswer) -> Void) -> Void

    public struct Resolved: Equatable {
        public let person: NotifyPerson?
        public let group: NotifyPerson?
    }

    let cache: PeopleCache
    let ask: Ask?
    let shrink: (Data) -> Data?
    let now: () -> Date
    let after: (TimeInterval, @escaping () -> Void) -> Void

    /// - Parameters:
    ///   - ask: the host's lookup (nil: the app gave none, or the phone has not been unlocked yet)
    ///   - shrink: a picture as the phone keeps it (at most 160 px, JPEG), nil for one it cannot read
    ///   - after: runs a closure once a delay has passed (the limit's timer)
    public init(cache: PeopleCache, ask: Ask?, shrink: @escaping (Data) -> Data?, now: @escaping () -> Date = Date.init,
                after: @escaping (TimeInterval, @escaping () -> Void) -> Void) {
        self.cache = cache
        self.ask = ask
        self.shrink = shrink
        self.now = now
        self.after = after
    }

    private func age(_ kept: NotifyPerson) -> TimeInterval { now().timeIntervalSince(kept.at) }

    /// What was kept, while it may still be shown without an answer
    private func usable(_ kept: NotifyPerson?) -> NotifyPerson? {
        guard let kept, age(kept) < PeopleResolver.stale else { return nil }
        return kept
    }

    /// One reference by the rule; `finish` once with whom to show (or nil), and what was kept before.
    private func one(_ reference: String, finish: @escaping (NotifyPerson?) -> Void) {
        let kept = cache.read(reference)
        if let kept, age(kept) >= 0, age(kept) < PeopleResolver.fresh { return finish(kept) }
        guard let ask else { return finish(usable(kept)) }
        ask(reference) { [self] answer in
            switch answer {
            case let .found(name, picture):
                let person = NotifyPerson(name: name, picture: picture.flatMap(shrink), at: now())
                cache.put(reference, person)
                finish(person)
            case .gone:
                cache.remove(reference)
                finish(nil)
            case .failed:
                finish(usable(kept))
            }
        }
    }

    /// A notification's person and group (see the top of this file).
    public func resolve(person: String, group: String?, done: @escaping (Resolved) -> Void) {
        let lock = NSLock()
        var settled = false
        var answers: [String: NotifyPerson?] = [:]
        let wanted = [person] + (group.map { [$0] } ?? [])
        /// The answers so far, what has not answered resolved as unanswered; once
        func finish() {
            lock.lock()
            guard !settled else { return lock.unlock() }
            settled = true
            let resolve = { (reference: String) -> NotifyPerson? in
                if let answer = answers[reference] { return answer }
                return self.usable(self.cache.read(reference))
            }
            let resolved = Resolved(person: resolve(person), group: group.flatMap(resolve))
            lock.unlock()
            done(resolved)
        }
        after(PeopleResolver.limit) { finish() }
        for reference in wanted {
            one(reference) { answer in
                lock.lock()
                answers[reference] = .some(answer)
                let all = wanted.allSatisfy { answers[$0] != nil }
                lock.unlock()
                if all { finish() }
            }
        }
    }

    /// Asks the host of the references that are not kept, or kept for a day or more (the app's
    /// conversations, so that a known person's notification needs no network): at most 50, two at a
    /// time. `done` once all have answered.
    public func prefetch(_ references: [String], done: @escaping () -> Void = {}) {
        var seen = Set<String>()
        let due = references.filter { reference in
            guard NotifyPush.isReference(reference), seen.insert(reference).inserted else { return false }
            guard let kept = cache.read(reference) else { return true }
            return !(age(kept) >= 0 && age(kept) < PeopleResolver.fresh)
        }.prefix(PeopleResolver.prefetchAtMost)
        guard ask != nil, !due.isEmpty else { return done() }
        let lock = NSLock()
        var queue = Array(due)
        var running = 0
        func next() {
            lock.lock()
            guard !queue.isEmpty else {
                running -= 1
                let over = running == 0
                lock.unlock()
                if over { done() }
                return
            }
            let reference = queue.removeFirst()
            lock.unlock()
            one(reference) { _ in next() }
        }
        lock.lock()
        let lanes = min(PeopleResolver.prefetchLanes, queue.count)
        running = lanes
        lock.unlock()
        for _ in 0..<lanes { next() }
    }
}
