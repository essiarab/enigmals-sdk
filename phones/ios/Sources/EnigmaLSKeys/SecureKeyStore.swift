import Foundation
import Security
import CryptoKit

/// The end-to-end encryption's keys of this iPhone, outside the web view's storage, which a web view
/// may lose, under the names the app gives (EnigmaLSKeysConfiguration):
///
/// - **The device key**: a P-256 key pair made in the Secure Enclave, its private half never leaving
///   it (not extractable), "after first unlock, this device only", no backup, no other phone. Its own
///   tag (`deviceKeyTag`), apart from the calls' device key (EnigmaLSShell's), which a failed pairing
///   forgets: the person's device for messages stays when calls pair again.
/// - **The storage key**: 32 random bytes in a Keychain item of its own ("after first unlock, this
///   device only"), which seals what the page keeps in IndexedDB.
/// - **The page's secrets**: the identity record and the backup key as the page sealed them, each in a
///   Keychain item of its own (`secretAccounts`, the same access), kept beside its store, so that a web
///   view that lost its storage starts as it was.
///
/// Each is made only when the Keychain says there is none (`errSecItemNotFound`): a phone not yet
/// unlocked after a restart answers otherwise, and making a key then would make a second device.
/// Every query names its item by the configuration's `itemIdentity` alone: an app that gives no
/// service or access group finds the items it made before it took the kit.
public final class SecureKeyStore: DeviceKeyStore {
    public enum Failure: Error {
        case keychain(OSStatus)
        case notMade
    }

    private let configuration: EnigmaLSKeysConfiguration

    public init(configuration: EnigmaLSKeysConfiguration) {
        self.configuration = configuration
    }

    // MARK: - The device key

    public func devicePoint() throws -> Data {
        guard let publicKey = SecKeyCopyPublicKey(try deviceKey()),
              let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else { throw Failure.notMade }
        return point
    }

    public func sign(_ message: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(try deviceKey(), .ecdsaSignatureMessageX962SHA256, message as CFData, &error) as Data? else {
            throw (error?.takeRetainedValue() as Error?) ?? Failure.notMade
        }
        return signature
    }

    /// The secret the device key shares with another P-256 key (X9.63, 65 bytes): ECDH's x, 32 bytes, as
    /// it comes. For a key of a purpose of its own (EnigmaLSPlace's `agree`), never one that signs too.
    public func agree(_ point: Data) throws -> Data {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic
        ]
        var error: Unmanaged<CFError>?
        guard let other = SecKeyCreateWithData(point as CFData, attributes as CFDictionary, &error),
              let secret = SecKeyCopyKeyExchangeResult(try deviceKey(), .ecdhKeyExchangeStandard, other, [:] as CFDictionary, &error) as Data? else {
            throw (error?.takeRetainedValue() as Error?) ?? Failure.notMade
        }
        return secret
    }

    /// The device key gone (none there is no error): the next use makes another.
    public func deleteDeviceKey() throws {
        let status = SecItemDelete(deviceKeyQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    private func deviceKeyQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: configuration.deviceKeyTagData,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
        ]
        if let group = configuration.accessGroup { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private func deviceKey() throws -> SecKey {
        var query = deviceKeyQuery()
        query[kSecReturnRef as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() {
            return item as! SecKey
        }
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        return try makeDeviceKey()
    }

    private func makeDeviceKey() throws -> SecKey {
        // The Secure Enclave where there is one (every iPhone the kit supports); a simulator has none,
        // and gets a key of the Keychain's with the same access, for development only
        let enclave = SecureEnclave.isAvailable
        var flags: SecAccessControlCreateFlags = []
        if enclave { flags.insert(.privateKeyUsage) }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, flags, nil) else {
            throw Failure.notMade
        }
        var privateAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: configuration.deviceKeyTagData,
            kSecAttrAccessControl as String: access
        ]
        if let group = configuration.accessGroup { privateAttributes[kSecAttrAccessGroup as String] = group }
        var attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecPrivateKeyAttrs as String: privateAttributes
        ]
        if enclave { attributes[kSecAttrTokenID as String] = kSecAttrTokenIDSecureEnclave }
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw (error?.takeRetainedValue() as Error?) ?? Failure.notMade
        }
        return key
    }

    // MARK: - The storage key

    public func storageKey() throws -> Data {
        let account = configuration.storageKeyAccount
        if let kept = try secret(account) { return kept }
        var fresh = Data(count: KeyFormats.storageKeyBytes)
        let random = fresh.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, KeyFormats.storageKeyBytes, $0.baseAddress!) }
        guard random == errSecSuccess else { throw Failure.keychain(random) }
        let added = SecItemAdd(newItem(account, fresh) as CFDictionary, nil)
        // Another process of the app made it first (an extension, should one ever ask)
        if added == errSecDuplicateItem, let kept = try secret(account) { return kept }
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        return fresh
    }

    // MARK: - The page's secrets (the identity record, the backup key: secretAccounts)

    public func secret(_ account: String) throws -> Data? {
        var query = match(account)
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw Failure.keychain(status) }
        return data
    }

    public func putSecret(_ account: String, _ value: Data) throws {
        // Replaced where it is (never a moment without it), added where it is not
        let updated = SecItemUpdate(match(account) as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw Failure.keychain(updated) }
        let added = SecItemAdd(newItem(account, value) as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure.keychain(added) }
    }

    public func deleteSecret(_ account: String) throws {
        let status = SecItemDelete(match(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
    }

    /// A generic password item by the configuration's names for it.
    private func match(_ account: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword]
        for (attribute, value) in configuration.itemIdentity(account: account) {
            switch attribute {
            case .account: query[kSecAttrAccount as String] = value
            case .service: query[kSecAttrService as String] = value
            case .accessGroup: query[kSecAttrAccessGroup as String] = value
            }
        }
        return query
    }

    /// A new item: this device only, after the first unlock, never synchronised.
    private func newItem(_ account: String, _ value: Data) -> [String: Any] {
        var item = match(account)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        item[kSecValueData as String] = value
        return item
    }
}
