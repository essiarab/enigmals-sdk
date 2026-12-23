import Foundation
import CryptoKit
import EnigmaLSKeys

/// How a place given with the app closed is sealed, signed and posted, and how the base of a group's
/// new epoch is taken (docs/design/away-places.md 3): HKDF-SHA-256, AES-256-GCM and P-256 of CryptoKit.
/// The two private keys are the phone's own (PlaceKeys): this has only what they answer.
struct PlaceSeal: PlaceSealer {
    enum Failure: Error { case notSealed }

    /// A sealed place is 525 bytes: the nonce, the signature, the filled-up place, the tag.
    static let body = 433

    /// A text signed by `key`, DER.
    var signer: (Data) throws -> Data
    /// The secret `agree` shares with a point.
    var agree: (Data) throws -> Data
    var nonce: () -> AES.GCM.Nonce = { AES.GCM.Nonce() }

    func seal(base: String, bound: String, place: String) throws -> String {
        guard let base = PlaceTexts.unb64(base) else { throw Failure.notSealed }
        var body = Data(place.utf8)
        guard body.count <= Self.body else { throw Failure.notSealed }
        body.append(Data(repeating: 0x20, count: Self.body - body.count))
        let signature = try signed("\(bound)|\(KeyFormats.base64url(body))")
        let box = try AES.GCM.seal(signature + body, using: Self.subkey(base, bound), nonce: nonce(), authenticating: Data(bound.utf8))
        guard let sealed = box.combined else { throw Failure.notSealed }
        return KeyFormats.base64url(sealed)
    }

    func open(info: String, wrap: PlaceWrap, key: String) -> String? {
        guard let point = PlaceTexts.point(spki: key), let by = try? P256.Signing.PublicKey(x963Representation: point),
              let moment = PlaceTexts.point(spki: wrap.eph), let box = PlaceTexts.unb64(wrap.box), let sig = PlaceTexts.unb64(wrap.sig),
              let signature = try? P256.Signing.ECDSASignature(rawRepresentation: sig),
              by.isValidSignature(signature, for: Data("\(info)|\(wrap.eph)|\(wrap.box)".utf8)),
              let secret = try? agree(moment), let sealed = try? AES.GCM.SealedBox(combined: box),
              let base = try? AES.GCM.open(sealed, using: Self.subkey(secret, info), authenticating: Data(info.utf8)),
              base.count == 32 else { return nil }
        return KeyFormats.base64url(base)
    }

    func sign(n: Int64, body: Data) throws -> String {
        KeyFormats.base64url(try signed(PlaceTexts.post(n: n, hash: Data(SHA256.hash(data: body)))))
    }

    private func signed(_ text: String) throws -> Data {
        guard let signature = KeyFormats.p1363(der: try signer(Data(text.utf8))) else { throw Failure.notSealed }
        return signature
    }

    /// HKDF-SHA-256, the salt 32 zeros.
    private static func subkey(_ secret: Data, _ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data(repeating: 0, count: 32), info: Data(info.utf8), outputByteCount: 32)
    }
}
