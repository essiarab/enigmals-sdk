import Foundation
import E2eeCore
import EnigmaLSAI
import EnigmaLSCore
import EnigmaLSKeys

/// The vault's sealing, the Rust core's (E2eeCore; key-directory.md 5): `0x02 | nonce | AES-256-GCM(
/// HKDF-SHA256(backup key, "comms-vault.v1|<name>"), nonce, data, aad "<name>|<rev>")`, the same bytes
/// the web's engine and the directory read (contracts/fixtures/e2ee/vectors/vault.json).
public final class CoreVaultSealing: VaultSealing {
    public init() {}

    public func seal(backupKey: Data, name: String, rev: Int, data: Data) throws -> Data {
        try sealVault(backupKey: backupKey, name: name, rev: Int64(rev), data: data)
    }

    public func open(backupKey: Data, name: String, rev: Int, blob: Data, legacy: Bool) throws -> Data {
        try openVault(backupKey: backupKey, name: name, rev: Int64(rev), blob: blob, legacy: legacy)
    }

    public func isBound(_ blob: Data) -> Bool { vaultIsBound(blob: blob) }
}

/// The person's backup key as the page's encryption engine keeps it beside its store, in the app's
/// Keychain (web/keys/engine/store/native.js, sealed.js; EnigmaLSKeys' `backup` secret): base64url of
/// `<tenant>-keychain.v1|<tenant>|<user>|` and the store's sealed value, `0x01 | nonce | AES-256-GCM(
/// storage key, nonce, {"$u8": <the key>}, aad "<tenant>-store.v1|meta|backup")`, opened by the core's
/// `StoreKey`. nil while the person's backup is off on this device, for another person's item, or for
/// one that does not open. The phone holds no copy of its own: the page's is the one it reads.
public final class KeychainBackupKey {
    private let keys: KeysCore
    private let store: DeviceKeyStore
    private let tag: Data
    private let aad: Data
    private let lock = NSLock()
    /// The last item read and the key it held (a Keychain read is cheap, its opening is not repeated)
    private var last: (item: String, key: Data)?

    /// nil for a tenant id that is not one.
    public init?(tenant: String, user: String, keys: KeysCore, store: DeviceKeyStore) {
        guard let names = TenantNames(tenant: tenant) else { return nil }
        self.keys = keys
        self.store = store
        tag = Data("\(names.keychainTag)|\(tenant)|\(user)|".utf8)
        aad = Data("\(names.storeAad)|meta|backup".utf8)
    }

    /// Whether the opened key is held in memory now (the tests').
    var holdsKey: Bool {
        lock.lock()
        defer { lock.unlock() }
        return last != nil
    }

    /// Forgets the opened key (signed out, the device removed): the Keychain is read again if asked.
    public func forget() {
        lock.lock()
        defer { lock.unlock() }
        last = nil
    }

    public func current() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let item = try? keys.secretGet(name: "backup"), !item.isEmpty else {
            last = nil
            return nil
        }
        if let last, last.item == item { return last.key }
        guard let raw = Base64URL.decode(item), raw.count > tag.count, raw.starts(with: tag),
              let storage = try? store.storageKey(), let opened = try? StoreKey(raw: storage).open(blob: Data(raw.dropFirst(tag.count)), aad: aad),
              let value = JSON.parse(opened), value.object?.count == 1, let key = value["$u8"]?.string.flatMap(Base64URL.decode),
              key.count == 32 else { return nil }
        last = (item, key)
        return key
    }
}

/// The native vault client of the app's own transcripts (on-device-ai.md 22.3, 24.3): the kit's
/// transcripts sealed into the person's vault over the core, with the page's backup key, through a
/// directory socket of the app's (`DirectorySocket`). Set it on the kit once the person is signed in:
///
///     guard let directory = DirectorySocket(site: site, tenant: tenant, user: personId, keys: keysCore,
///                                           makeTransport: { URLSessionTransport() },
///                                           auth: { done in done(["token": .string(callToken), "v": 2]) }) else { return }
///     kit.vault = EnigmaLSAIVault.sync(kit: kit, user: personId, keys: keysCore, store: secureKeyStore, directory: directory)
public enum EnigmaLSAIVault {
    public static func sync(kit: EnigmaLSAIKit, user: String, keys: KeysCore, store: DeviceKeyStore, directory: VaultDirectory,
                            scheduler: CallScheduler = MainScheduler()) -> AIVaultSync {
        guard let backup = KeychainBackupKey(tenant: kit.configuration.tenant, user: user, keys: keys, store: store) else { return NoVaultSync() }
        return NotesVaultSync(store: kit.transcripts, me: user, directory: directory, sealing: CoreVaultSealing(),
                              backupKey: { backup.current() }, scheduler: scheduler, configuration: kit.configuration,
                              forget: { backup.forget() })
    }
}
