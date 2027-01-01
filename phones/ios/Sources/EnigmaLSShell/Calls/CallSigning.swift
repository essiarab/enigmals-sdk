import Foundation
import CryptoKit
import EnigmaLSCore

/// CryptoKit for the calls' signatures (docs/design/e2ee.md 4.1.2).
final class KitCrypto: CallCrypto {
    func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    func verify(spki: Data, message: Data, signature: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(derRepresentation: spki),
              let signature = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
        return key.isValidSignature(signature, for: message)
    }
}

/// The account keys this iPhone saw of the people it had calls with, in a file of the app's own that no
/// backup has, readable from the first unlock on (a ring comes to a locked phone).
enum CallPins {
    static let shared = KeyPins(load: {
        do {
            return try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }, save: { data in
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var unsaved = folder
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? unsaved.setResourceValues(values)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Pinned again at the next call
            NSLog("EnigmaLS: the keys' pins were not kept: %@", String(describing: type(of: error)))
        }
    })

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("enigmals-calls", isDirectory: true)
    private static let file = folder.appendingPathComponent("pins")
}

/// What signs a call and checks the other side's.
enum CallSigning {
    /// The keys' own queue: hashes, signatures and the pins' file, one after another.
    private static let queue = DispatchQueue(label: "enigmals.calls.keys", qos: .userInitiated)

    /// The marks of the keys this iPhone relied on, for its page (EnigmaLSCore/CallPinMarks.swift); nil: none, or
    /// they cannot be read now. Others of the older ones go along each hour.
    static func marks(key: String, done: @escaping (String?) -> Void) {
        queue.async {
            let pins = (try? CallPins.shared.every()) ?? []
            let text = CallPinMarks(key: key, crypto: KitCrypto()).text(pins, turn: Int(Date().timeIntervalSince1970 / 3_600))
            DispatchQueue.main.async { done(text) }
        }
    }

    /// nil from a service that does not name this person yet, or on a phone without its call key.
    /// `token`: the call's `native-call` token as it is now.
    static func keys(tenant: String, grant: NativeSession.Grant, backend: CallBackend, token: @escaping () -> String?) -> CallKeys? {
        guard let me = grant.user, let key = backend.callKey else { return nil }
        return CallKeys(tenant: tenant, me: me, key: key, crypto: KitCrypto(), signer: { [weak backend] in backend?.sign($0) },
                        reader: { [weak backend] user, done in
                            guard let backend, let token = token() else { return done(nil) }
                            backend.keys(of: user, signal: grant.signal, token: token, done: done)
                        },
                        pins: CallPins.shared, now: { Date().timeIntervalSince1970 * 1000 },
                        work: { queue.async(execute: $0) }, post: { DispatchQueue.main.async(execute: $0) })
    }
}
