import Foundation
import EnigmaLSKeys

/// Where the phone is: degrees, `acc` metres, `ageMs` how old it was as it was given.
public struct PlaceFix: Equatable, Sendable {
    public var lat: Double
    public var lon: Double
    public var acc: Double?
    public var ageMs: Double?

    public init(lat: Double, lon: Double, acc: Double? = nil, ageMs: Double? = nil) {
        self.lat = lat
        self.lon = lon
        self.acc = acc
        self.ageMs = ageMs
    }

    private static let weekMs = 7.0 * 24 * 3600 * 1000

    /// Whether it is one: what is not would be shown to nobody.
    var valid: Bool {
        (-90.0...90.0).contains(lat) && (-180.0...180.0).contains(lon)
            && (acc.map { (0.0...1e7).contains($0) } ?? true) && (ageMs.map { (0.0...Self.weekMs).contains($0) } ?? true)
    }
}

/// The texts a place given with the app closed is sealed and signed for (docs/design/away-places.md 3),
/// byte for byte as the web kit and the Android kit write them: the three replay
/// contracts/fixtures/v2/places. Pure Foundation, so that they are tested on Linux too.
enum PlaceTexts {
    /// base64url without padding, read; nil for what is not.
    static func unb64(_ text: String) -> Data? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        let standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: standard + String(repeating: "=", count: (4 - standard.count % 4) % 4))
    }

    /// The point of a P-256 public key's SPKI (X9.63, 65 bytes); nothing else is one here.
    static func point(spki: String) -> Data? {
        guard let bytes = unb64(spki), bytes.count == KeyFormats.p256SpkiHeader.count + 65,
              bytes.starts(with: KeyFormats.p256SpkiHeader) else { return nil }
        let point = Data(bytes.dropFirst(KeyFormats.p256SpkiHeader.count))
        return point.first == 0x04 ? point : nil
    }

    /// What a place is sealed and signed for.
    static func bound(tenant: String, conv: String, user: String, device: String, share: String, epoch: Int64) -> String {
        ["enigmals-location.v1", tenant, conv, user, device, share, String(epoch)].joined(separator: "|")
    }

    /// What a wrapped base is for: the epoch, this phone, and who wrapped it.
    static func wrapInfo(tenant: String, conv: String, epoch: Int64, to: String, byUser: String, byDevice: String) -> String {
        ["enigmals-place-base.v1", tenant, conv, String(epoch), to, byUser, byDevice].joined(separator: "|")
    }

    /// What the place key signs of a post: its number, and the hash (SHA-256) of its very bytes.
    static func post(n: Int64, hash: Data) -> String {
        "enigmals-place-put.v1|\(n)|\(KeyFormats.base64url(hash))"
    }

    /// The place as it is sealed, before it is filled up: five decimals, about a metre.
    static func place(n: Int64, fix: PlaceFix) -> String {
        var text = "{\"v\":1,\"n\":\(n),\"lat\":\(degrees(fix.lat)),\"lon\":\(degrees(fix.lon))"
        if let acc = fix.acc { text += ",\"acc\":\(Int64(acc.rounded(.up)))" }
        if let age = fix.ageMs { text += ",\"age\":\(Int64((age + 0.5).rounded(.down)))" }
        return text + "}"
    }

    /// The number as JavaScript writes it: no trailing zero, no minus before nothing.
    private static func degrees(_ value: Double) -> String {
        let units = Int64((value * 1e5 + 0.5).rounded(.down))
        let size = units.magnitude
        var part = String(size % 100_000)
        part = String(repeating: "0", count: 5 - part.count) + part
        while part.hasSuffix("0") { part.removeLast() }
        return (units < 0 ? "-" : "") + String(size / 100_000) + (part.isEmpty ? "" : ".\(part)")
    }
}
