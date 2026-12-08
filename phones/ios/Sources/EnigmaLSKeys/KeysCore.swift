import Foundation

/// The iPhone's key stores as the keys plugin needs them (SecureKeyStore on the phone; a fake in the
/// tests). Each makes its key on first use and finds the same one after.
public protocol DeviceKeyStore: AnyObject {
    /// The device key's public half, X9.63 (65 bytes).
    func devicePoint() throws -> Data
    /// The device key's ECDSA P-256 SHA-256 signature over `message` (not its hash), DER (X9.62).
    func sign(_ message: Data) throws -> Data
    /// The storage key's 32 bytes.
    func storageKey() throws -> Data
    /// A Keychain item's bytes under its account, nil when there is none.
    func secret(_ account: String) throws -> Data?
    /// Keeps bytes under an account (replacing what was there).
    func putSecret(_ account: String, _ value: Data) throws
    /// Forgets an account's item (none there is no error).
    func deleteSecret(_ account: String) throws
}

/// Why the plugin refuses; `code` is the rejection's code the page sees.
public enum KeysFailure: Error, Equatable {
    /// The device key could not be found or made (`NO_DEVICE_KEY`)
    case noDeviceKey
    /// The storage key could not be found or made (`NO_STORAGE_KEY`)
    case noStorageKey
    /// No text to sign (`NO_TEXT`)
    case noText
    /// The key did not sign (`NOT_SIGNED`)
    case notSigned
    /// A secret's name not on the list (`NO_NAME`)
    case noName
    /// A secret's value not base64url, empty or too long (`BAD_VALUE`)
    case badValue
    /// The Keychain did not keep, give or forget a secret (`NO_SECRET`)
    case noSecret

    public var code: String {
        switch self {
        case .noDeviceKey: return "NO_DEVICE_KEY"
        case .noStorageKey: return "NO_STORAGE_KEY"
        case .noText: return "NO_TEXT"
        case .notSigned: return "NOT_SIGNED"
        case .noName: return "NO_NAME"
        case .badValue: return "BAD_VALUE"
        case .noSecret: return "NO_SECRET"
        }
    }
}

/// The keys plugin's answers (web/keys/engine/platform/ios.js), in the page's formats (KeyFormats).
/// One at a time: the stores make a key on first use, and two first calls at once must not make two
/// keys under one name.
public final class KeysCore {
    /// A secret's value at most (base64url characters): the identity record with a long device list
    public static let secretMaxLength = 65_536

    private let store: DeviceKeyStore
    /// The page's secrets' accounts by name (the configuration's)
    private let secretAccounts: [String: String]
    private let lock = NSLock()

    public init(configuration: EnigmaLSKeysConfiguration, store: DeviceKeyStore) {
        self.store = store
        self.secretAccounts = configuration.secretAccounts
    }

    private func serial<T>(_ run: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try run()
    }

    /// `deviceKey → { key }`: the device key's SubjectPublicKeyInfo, base64url (122 characters).
    public func deviceKey() throws -> String {
        try serial {
            guard let point = try? store.devicePoint(), let spki = KeyFormats.spki(x963: point) else { throw KeysFailure.noDeviceKey }
            return KeyFormats.base64url(spki)
        }
    }

    /// `storageKey → { key }`: the storage key, base64url (43 characters).
    public func storageKey() throws -> String {
        try serial {
            guard let key = try? store.storageKey(), key.count == KeyFormats.storageKeyBytes else { throw KeysFailure.noStorageKey }
            return KeyFormats.base64url(key)
        }
    }

    /// `sign { text } → { sig }`: the device key's signature over the UTF-8 text, P1363, base64url
    /// (86 characters).
    public func sign(text: String?) throws -> String {
        guard let text, !text.isEmpty else { throw KeysFailure.noText }
        return try serial {
            guard let der = try? store.sign(Data(text.utf8)), let p1363 = KeyFormats.p1363(der: der) else { throw KeysFailure.notSigned }
            return KeyFormats.base64url(p1363)
        }
    }

    /// `secretGet { name } → { value }`: the secret kept under that name, or nil.
    public func secretGet(name: String?) throws -> String? {
        let account = try accountOf(name)
        return try serial {
            let kept: Data?
            do { kept = try store.secret(account) } catch { throw KeysFailure.noSecret }
            return kept.flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// `secretPut { name, value }`: keeps a base64url value under that name.
    public func secretPut(name: String?, value: String?) throws {
        let account = try accountOf(name)
        guard let value, !value.isEmpty, value.count <= Self.secretMaxLength,
              value.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil else { throw KeysFailure.badValue }
        try serial {
            do { try store.putSecret(account, Data(value.utf8)) } catch { throw KeysFailure.noSecret }
        }
    }

    /// `secretDelete { name }`: forgets the secret under that name.
    public func secretDelete(name: String?) throws {
        let account = try accountOf(name)
        try serial {
            do { try store.deleteSecret(account) } catch { throw KeysFailure.noSecret }
        }
    }

    private func accountOf(_ name: String?) throws -> String {
        guard let name, let account = secretAccounts[name] else { throw KeysFailure.noName }
        return account
    }
}
