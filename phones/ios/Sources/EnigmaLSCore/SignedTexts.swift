import Foundation

/// The cryptography the calls' signatures need (CryptoKit in the app; none on Linux).
public protocol CallCrypto: AnyObject {
    func sha256(_ data: Data) -> Data
    /// Whether an ECDSA P-256 SHA-256 signature (r ‖ s, 64 bytes) over `message` is this key's (its SPKI).
    /// Never traps: false for what is no key or no signature.
    func verify(spki: Data, message: Data, signature: Data) -> Bool
}

/// The identity layer's signed texts and their checks, as far as a call needs them (docs/design/e2ee.md 2
/// and 4.1): byte for byte the Rust core's `portable/signed.rs`, against the vectors every kit replays
/// (contracts/fixtures/e2ee). Texts are compared and ordered by their UTF-16 units, as JavaScript does:
/// Swift's own `==`, `<`, `contains` and `split` go by characters, where "\r\n" and "|" with an accent
/// are each one, and two spellings of an accent the same.
struct SignedTexts {
    let crypto: CallCrypto

    private struct NotOne: Error {}

    private static let signature = 64
    private static let deviceBytes = 16
    private static let maxSafe: Double = 9_007_199_254_740_991

    static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    private static func sorted(_ texts: [String]) -> [String] { texts.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) } }

    static func unb64(_ text: String) -> Data? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.utf8.count % 4) % 4))
    }

    static func b64(_ data: Data) -> String { NativeSession.base64url(data) }

    func hash(_ text: String) -> String { Self.b64(crypto.sha256(Data(text.utf8))) }

    /// A JSON number that is whole and exact, else nil; a text is none.
    static func whole(_ value: JSON?) -> Int64? {
        guard let number = value?.number, number.isFinite, number == number.rounded(), abs(number) <= maxSafe else { return nil }
        return Int64(number)
    }

    private static func field(_ text: String) throws -> String {
        guard !text.utf8.contains(UInt8(ascii: "|")) else { throw NotOne() }
        return text
    }

    /// A field of a signed text: a string without "|", or a whole number JavaScript holds exactly.
    private static func field(_ value: JSON?) throws -> String {
        if let text = value?.string { return try field(text) }
        guard let number = whole(value) else { throw NotOne() }
        return String(number)
    }

    /// The device id of a key (SPKI, base64url); nil: no key.
    func deviceId(_ key: String) -> String? { Self.unb64(key).map { Self.b64(crypto.sha256($0).prefix(Self.deviceBytes)) } }

    private func certificateText(_ tenant: String, _ cert: JSON) throws -> String {
        guard let kind = cert["kind"]?.string, Self.same(kind, "full") || Self.same(kind, "call") else { throw NotOne() }
        return try ["comms-cert.v1", Self.field(tenant), Self.field(cert["user"]), Self.field(cert["device"]), kind,
                    Self.field(cert["key"]), Self.field(cert["addedAt"])].joined(separator: "|")
    }

    static func devices(_ list: JSON) -> [JSON]? {
        list["devices"]?.array.flatMap { all in all.allSatisfy { $0.object != nil } ? all : nil }
    }

    static func lost(_ list: JSON) -> [String]? {
        list["lost"]?.array.flatMap { ids in try? ids.map { try field($0) } }
    }

    private func text(_ tenant: String, _ list: JSON) throws -> String {
        guard let devices = Self.devices(list), let lost = Self.lost(list) else { throw NotOne() }
        let ids = try devices.map { try Self.field($0["device"]) }
        guard Set(ids.map { Data($0.utf8) }).count == ids.count else { throw NotOne() }
        let entries = try zip(ids, devices).map { "\($0):\(hash(try certificateText(tenant, $1)))" }
        return try ["comms-list.v1", Self.field(tenant), Self.field(list["user"]), Self.field(list["gen"]), Self.field(list["rev"]),
                    Self.field(list["prev"]), Self.field(list["at"]), Self.sorted(entries).joined(separator: ","),
                    Self.sorted(lost).joined(separator: ",")].joined(separator: "|")
    }

    func listText(_ tenant: String, _ list: JSON) -> String? { try? text(tenant, list) }

    /// What the next list's `prev`, and the directory's `head`, is.
    func listHash(_ tenant: String, _ list: JSON) -> String? { listText(tenant, list).map(hash) }

    /// Whether a certificate is the account key's for its device key.
    func checkCertificate(_ tenant: String, accountKey: String, _ cert: JSON) -> Bool {
        guard Self.whole(cert["v"]) == 1, let device = cert["device"]?.string, let key = cert["key"]?.string, let sig = cert["sig"]?.string,
              let id = deviceId(key), Self.same(device, id), let text = try? certificateText(tenant, cert) else { return false }
        return verify(accountKey, text, sig)
    }

    /// Whether a device list is the account key's, each of its certificates too.
    func checkList(_ tenant: String, accountKey: String, _ list: JSON) -> Bool {
        guard Self.whole(list["v"]) == 1, let sig = list["sig"]?.string, let text = listText(tenant, list), verify(accountKey, text, sig),
              let user = try? Self.field(list["user"]), let devices = Self.devices(list) else { return false }
        return devices.allSatisfy { cert in
            guard let theirs = try? Self.field(cert["user"]), Self.same(theirs, user) else { return false }
            return checkCertificate(tenant, accountKey: accountKey, cert)
        }
    }

    // MARK: - Fingerprints

    /// White space as JavaScript's `\s` has it.
    private static func isSpace(_ c: UInt16) -> Bool {
        switch c {
        case 9...13, 32, 0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff: return true
        default: return false
        }
    }

    private static func isHex(_ c: UInt16) -> Bool { (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c) }

    private static func isFingerprint(_ value: ArraySlice<UInt16>) -> Bool {
        value.count >= 5 && value.count % 3 == 2 && value.enumerated().allSatisfy { $0.offset % 3 == 2 ? $0.element == 58 : isHex($0.element) }
    }

    private static let prefix = Array("a=fingerprint:".utf16)
    private static let word = Array("fingerprint".utf16)

    private static func lines(_ sdp: String) -> [ArraySlice<UInt16>] {
        Array(sdp.utf16).split(separator: 10, omittingEmptySubsequences: false).map { $0.last == 13 ? $0.dropLast() : $0 }
    }

    private static func fingerprint(_ line: ArraySlice<UInt16>) -> String? {
        guard line.starts(with: prefix) else { return nil }
        let rest = line.dropFirst(prefix.count)
        // The algorithm runs to the first white space, which must be one plain space
        guard let end = rest.firstIndex(where: isSpace), end > rest.startIndex, rest[end] == 32 else { return nil }
        var value = rest[(end + 1)...]
        while let last = value.last, isSpace(last) { value.removeLast() }
        guard isFingerprint(value) else { return nil }
        return "\(String(decoding: rest[..<end], as: UTF16.self).lowercased(with: Locale(identifier: "en"))) \(String(decoding: value, as: UTF16.self).uppercased())"
    }

    /// The fingerprints of an SDP, as a call's signed text names them.
    static func fingerprints(_ sdp: String) -> [String] {
        var seen = Set<Data>()
        return sorted(lines(sdp).compactMap(fingerprint).filter { seen.insert(Data($0.utf8)).inserted })
    }

    /// Whether a line names a fingerprint the text would leave out, or may hide one: what WebRTC would
    /// connect by has to be in it.
    private static func hides(_ line: ArraySlice<UInt16>) -> Bool {
        if line.contains(13) { return true }
        let lower = line.map { (65...90).contains($0) ? $0 + 32 : $0 }
        guard lower.count >= word.count, (0...(lower.count - word.count)).contains(where: { lower[$0...].starts(with: word) }) else { return false }
        return fingerprint(line) == nil
    }

    /// A call's signed text: an offer's or an answer's fingerprints; nil where the description has none, or
    /// one the text would leave out.
    static func callText(from: String, to: String, type: String, sdp: String, ts: Int64) -> String? {
        guard type == "offer" || type == "answer", !lines(sdp).contains(where: hides) else { return nil }
        let found = fingerprints(sdp)
        guard !found.isEmpty, let fields = try? [from, to, type, found.joined(separator: ",")].map({ try field($0) }) else { return nil }
        return (["call-e2e.v1"] + fields + [String(ts)]).joined(separator: "|")
    }

    /// What the account key signs for a phone's call key, for a call link's guests (docs/design/e2ee.md 4.1.4).
    static func guestsText(key: String, until: Int64) -> String { "call-guest.v1|\(key)|\(until)" }

    // MARK: - Signatures

    /// Whether a signature (P1363 or DER, base64url) over a text is this key's (SPKI, base64url).
    func verify(_ key: String, _ text: String, _ sig: String) -> Bool {
        guard let spki = Self.unb64(key), let bytes = Self.unb64(sig),
              let both = bytes.count == Self.signature ? bytes : Self.p1363(der: bytes) else { return false }
        return crypto.verify(spki: spki, message: Data(text.utf8), signature: both)
    }

    /// A DER signature's two numbers side by side, or nil where it is not written the one way DER has.
    static func p1363(der: Data) -> Data? {
        let bytes = [UInt8](der)
        guard bytes.count >= 2, bytes[0] == 0x30, Int(bytes[1]) == bytes.count - 2 else { return nil }
        var out = Data()
        var at = 2
        for _ in 0..<2 {
            guard at + 2 <= bytes.count, bytes[at] == 2 else { return nil }
            let size = Int(bytes[at + 1])
            at += 2
            guard size >= 1, at + size <= bytes.count else { return nil }
            var digits = bytes[at..<(at + size)]
            at += size
            guard digits.first! < 0x80 else { return nil }
            if digits.first! == 0 {
                guard size > 1, digits[digits.startIndex + 1] >= 0x80 else { return nil }
                digits.removeFirst()
            }
            guard digits.count <= signature / 2 else { return nil }
            out.append(Data(repeating: 0, count: signature / 2 - digits.count))
            out.append(contentsOf: digits)
        }
        return at == bytes.count ? out : nil
    }
}
