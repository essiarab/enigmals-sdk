import Foundation

/// The CallKit UUID of a call: the call's own id made a UUID, so that a second VoIP push of the same
/// call names the same CallKit call and cannot show a second one (app-shell-calls.md 3.3). A call's
/// id is a UUID (call-protocol.md 2) and is taken as it is; a 24-hex id is padded with zeros; any
/// other id is hashed (FNV-1a, twice, 128 bits). The same id always gives the same UUID.
public enum CallIds {
    public static func uuid(for callId: String) -> UUID {
        if let uuid = UUID(uuidString: callId) { return uuid }
        var bytes = [UInt8](repeating: 0, count: 16)
        let hex = Array(callId.utf8)
        if hex.count == 24, callId.allSatisfy(\.isHexDigit) {
            for index in 0..<12 {
                let pair = String(decoding: hex[(index * 2)..<(index * 2 + 2)], as: UTF8.self)
                bytes[4 + index] = UInt8(pair, radix: 16) ?? 0
            }
        } else {
            var first: UInt64 = 0xcbf2_9ce4_8422_2325
            var second: UInt64 = 0x8422_2325_cbf2_9ce4
            for byte in hex {
                first = (first ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
                second = (second ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 &+ 1
            }
            for index in 0..<8 {
                bytes[index] = UInt8(truncatingIfNeeded: first >> (index * 8))
                bytes[8 + index] = UInt8(truncatingIfNeeded: second >> (index * 8))
            }
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
