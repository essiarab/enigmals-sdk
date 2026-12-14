import Foundation

/// The other device's budget on the call's data channel (on-device-ai.md 23.1, web/ai/src/call.ts): a
/// burst of 40 messages, then 20 a second; a message past it is dropped before any work. A token bucket
/// that any thread may take from: the app's link (WebRTC's `WebRTCLink`) counts on WebRTC's own thread,
/// before the hop to the main queue, so that a peer's flood never queues work there (the review of
/// 13 December, on-device-ai.md 24.4); the core counts for a link that does not (`PeerLink.countsDataBudget`).
public final class DataBudget: @unchecked Sendable {
    public static let burst = 40
    public static let perSecond = 20.0

    private let lock = NSLock()
    private var tokens = Double(DataBudget.burst)
    /// When the bucket was last filled (ms); 0 before its first message.
    private var at: Double = 0

    public init() {}

    /// One message's token at `now` (ms since 1970), or false: over the budget, drop the message.
    public func take(now: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if at == 0 { at = now }
        // A clock that went back gives nothing and takes nothing
        tokens = min(Double(DataBudget.burst), tokens + max(0, now - at) / 1000 * DataBudget.perSecond)
        at = max(at, now)
        guard tokens >= 1 else { return false }
        tokens -= 1
        return true
    }

    /// A full bucket again (a new connection).
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        tokens = Double(DataBudget.burst)
        at = 0
    }
}
