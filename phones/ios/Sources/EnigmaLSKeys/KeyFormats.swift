import Foundation

/// The formats the page's end-to-end encryption takes from the keys plugin (web/keys/engine/platform/ios.js;
/// shared/seal/signed.js), in pure Swift on Foundation so that they are tested on Linux too:
///
/// - a public key: the X.509 SubjectPublicKeyInfo DER of the P-256 point (91 bytes), base64url
///   without padding (122 characters), as the page's `KEY` pattern (engine/platform/device.js) wants;
/// - a signature: ECDSA P-256 with SHA-256, the 64 bytes of IEEE P1363 (r ‖ s), base64url (86
///   characters). The Security framework signs in DER (X9.62); P1363 is what WebCrypto makes, so the
///   page, the key directory and the MLS binding all read it without a conversion of their own;
/// - the storage key: 32 bytes, base64url (43 characters).
public enum KeyFormats {
    /// The fixed DER header of a P-256 public key's SubjectPublicKeyInfo (id-ecPublicKey, prime256v1,
    /// a BIT STRING of 66 bytes), before the 65-byte uncompressed point (EnigmaLSCore's NativeSession
    /// has the same bytes for the calls' `callKey`).
    public static let p256SpkiHeader: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a,
        0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00
    ]
    /// A P1363 signature's length: r and s, 32 bytes each
    public static let p1363Bytes = 64
    /// The storage key's length (AES-256)
    public static let storageKeyBytes = 32

    /// base64url without padding.
    public static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The SubjectPublicKeyInfo of an X9.63 point (0x04 ‖ x ‖ y, 65 bytes); nil for anything else.
    public static func spki(x963 point: Data) -> Data? {
        guard point.count == 65, point.first == 0x04 else { return nil }
        return Data(p256SpkiHeader) + point
    }

    /// A DER (X9.62) ECDSA signature as the 64 bytes of P1363, by the rules the page's own
    /// conversion holds (signed.js `derToP1363`): a SEQUENCE of exactly two INTEGERs, each of 1 to 33
    /// bytes, positive, a leading zero only before a byte whose high bit is set, at most 32 bytes of
    /// value, and nothing after them. nil for anything else.
    public static func p1363(der: Data) -> Data? {
        let bytes = [UInt8](der)
        guard bytes.count >= 8, bytes[0] == 0x30, Int(bytes[1]) == bytes.count - 2 else { return nil }
        var out = [UInt8](repeating: 0, count: p1363Bytes)
        var at = 2
        for half in 0..<2 {
            guard at + 2 <= bytes.count, bytes[at] == 0x02 else { return nil }
            let length = Int(bytes[at + 1])
            at += 2
            guard length >= 1, length <= 33, at + length <= bytes.count else { return nil }
            var value = Array(bytes[at..<(at + length)])
            at += length
            // Positive, and minimal: a zero first only where the next byte's high bit is set
            guard value[0] < 0x80, !(value[0] == 0 && (value.count == 1 || value[1] < 0x80)) else { return nil }
            if value[0] == 0 { value.removeFirst() }
            guard value.count <= 32 else { return nil }
            let end = half * 32 + 32
            out.replaceSubrange((end - value.count)..<end, with: value)
        }
        guard at == bytes.count else { return nil }
        return Data(out)
    }
}
