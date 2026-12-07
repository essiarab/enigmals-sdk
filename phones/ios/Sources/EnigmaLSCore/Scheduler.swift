import Foundation
import Dispatch

/// Time for the call engine: what time it is and a timer. The app runs on the main queue
/// (`MainScheduler`); the tests run on a clock they move by hand, as the fixtures' `wait` steps do.
public protocol CallScheduler: AnyObject {
    /// Milliseconds since 1970.
    func now() -> Double
    /// Runs `block` once after `ms`, on the engine's queue, unless the timer is cancelled first.
    @discardableResult
    func after(_ ms: Double, _ block: @escaping () -> Void) -> CallTimer
}

public protocol CallTimer: AnyObject {
    func cancel()
}

extension CallScheduler {
    /// Runs `block` every `ms` until cancelled (the first time after `ms`).
    public func every(_ ms: Double, _ block: @escaping () -> Void) -> CallTimer {
        let repeating = RepeatingTimer()
        func arm() {
            repeating.current = after(ms) { [weak repeating] in
                guard let repeating, !repeating.cancelled else { return }
                block()
                if !repeating.cancelled { arm() }
            }
        }
        arm()
        return repeating
    }
}

final class RepeatingTimer: CallTimer {
    var current: CallTimer?
    var cancelled = false
    func cancel() {
        cancelled = true
        current?.cancel()
        current = nil
    }
}

/// The app's scheduler: the main queue (or the one given), wall-clock time.
public final class MainScheduler: CallScheduler {
    private let queue: DispatchQueue

    public init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    public func now() -> Double { Date().timeIntervalSince1970 * 1000 }

    @discardableResult
    public func after(_ ms: Double, _ block: @escaping () -> Void) -> CallTimer {
        let timer = DispatchTimer()
        // The work holds its timer until it ran or was cancelled: a timer nobody keeps still fires
        let work = DispatchWorkItem {
            guard !timer.cancelled else { return }
            timer.work = nil
            block()
        }
        timer.work = work
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(max(0, ms).rounded())), execute: work)
        return timer
    }
}

final class DispatchTimer: CallTimer {
    var work: DispatchWorkItem?
    var cancelled = false
    func cancel() {
        cancelled = true
        work?.cancel()
        work = nil
    }
}
