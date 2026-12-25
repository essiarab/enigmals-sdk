import Foundation

/// When a call's session is renewed: ahead of its end after each success, and again within a minute
/// after a failure (no network for a moment, the service away), until the call ends. Without that one
/// failed try left the call with a token and relay credentials that ran out.
public final class SessionRenewal {
    private static let soonest = 30_000.0
    private static let spread = 30_000.0

    private let scheduler: CallScheduler
    private let random: () -> Double
    private let renew: () -> Void
    private var next: CallTimer?
    private var over = false

    /// `random`: from 0 to 1, so that a service that comes back is not asked by every phone at once.
    /// `renew` asks for the new session; its end is told by `renewed` or `failed`.
    public init(scheduler: CallScheduler, random: @escaping () -> Double = { Double.random(in: 0...1) }, renew: @escaping () -> Void) {
        self.scheduler = scheduler
        self.random = random
        self.renew = renew
    }

    /// The session is good: the next one in `after` milliseconds.
    public func renewed(_ after: Double) { plan(max(SessionRenewal.soonest, after)) }

    /// It could not be renewed: again in 30 to 60 seconds.
    public func failed() { plan(SessionRenewal.soonest + random() * SessionRenewal.spread) }

    /// The call is over: nothing more, whatever a late answer says.
    public func stop() {
        over = true
        next?.cancel()
    }

    private func plan(_ ms: Double) {
        next?.cancel()
        if !over { next = scheduler.after(ms, renew) }
    }
}
