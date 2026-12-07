import Foundation

/// The picture's cap (bit/s) the call's sender gets, as the web's tuneSenders (chat/callTuning.js):
/// a relayed path at `relayBps` (the TURN link carries both sides' pictures; an uncapped one from the
/// app lost packets on it and the web side went voice only, the owner's call of 2026-12-02), the
/// other side's watchdog's lower step at `loweredBps`, the lower of the two; nil: no cap.
public enum VideoCap {
    public static let relayBps = 300_000
    public static let loweredBps = 600_000

    public static func bps(relayed: Bool, lowered: Bool) -> Int? {
        if relayed { return relayBps }
        return lowered ? loweredBps : nil
    }
}
