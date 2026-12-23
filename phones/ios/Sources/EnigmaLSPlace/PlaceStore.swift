import Foundation
import CryptoKit
import EnigmaLSKeys

/// The phone's keys for places (docs/design/away-places.md 3), beside the page's device key and the
/// calls' own: `key` signs a place and a post, `agree` takes a group's new base. Both are made in the
/// Secure Enclave, whose private halves never leave it, in the App Group's keychain access group, which
/// the app and its extension share, and usable once the phone was unlocked after its start.
struct PlaceKeys {
    private let key: SecureKeyStore
    private let agreeing: SecureKeyStore

    init?(group: String) {
        guard let key = EnigmaLSKeysConfiguration(prefix: "enigmals-place", accessGroup: group),
              let agreeing = EnigmaLSKeysConfiguration(prefix: "enigmals-place-agree", accessGroup: group) else { return nil }
        self.key = SecureKeyStore(configuration: key)
        self.agreeing = SecureKeyStore(configuration: agreeing)
    }

    /// The public halves (SPKI, base64url), made at the first call.
    func publicKeys() throws -> (key: String, agree: String) {
        guard let key = KeyFormats.spki(x963: try key.devicePoint()), let agree = KeyFormats.spki(x963: try agreeing.devicePoint()) else {
            throw SecureKeyStore.Failure.notMade
        }
        return (KeyFormats.base64url(key), KeyFormats.base64url(agree))
    }

    var sealer: PlaceSeal { PlaceSeal(signer: key.sign, agree: agreeing.agree) }

    /// What the kept file is sealed with.
    func storageKey() throws -> SymmetricKey { SymmetricKey(data: try key.storageKey()) }

    /// Both keys gone: what was certified of them is worth nothing.
    func forget() throws {
        try key.deleteDeviceKey()
        try agreeing.deleteDeviceKey()
    }
}

/// What the phone keeps between two wakes (PlaceState): the newest base of each conversation alone, in a
/// file of the App Group's container sealed by a key of the Keychain ("after first unlock, this device
/// only"), which no backup takes and which goes with the app. What cannot be read any more is nothing:
/// the app's next opening hands it over anew.
struct PlaceStore: PlaceBook {
    private let folder: URL
    private let key: () throws -> SymmetricKey

    init(folder: URL, key: @escaping () throws -> SymmetricKey) {
        self.folder = folder
        self.key = key
    }

    private var file: URL { folder.appendingPathComponent("held") }

    func read() -> PlaceState {
        (try? locked { self.kept() }) ?? PlaceState()
    }

    @discardableResult
    func change(_ how: (inout PlaceState) -> Void) throws -> PlaceState {
        try locked {
            let before = kept()
            var after = before
            how(&after)
            if after != before { try keep(after) }
            return after
        }
    }

    private func kept() -> PlaceState {
        guard let sealed = try? Data(contentsOf: file), let box = try? AES.GCM.SealedBox(combined: sealed),
              let key = try? key(), let plain = try? AES.GCM.open(box, using: key),
              let state = try? JSONDecoder().decode(PlaceState.self, from: plain) else { return PlaceState() }
        return state
    }

    /// Written whole or not at all, readable after the first unlock (a phone in a pocket is locked).
    private func keep(_ state: PlaceState) throws {
        guard let sealed = try AES.GCM.seal(try JSONEncoder().encode(state), using: try key()).combined else { throw PlaceSeal.Failure.notSealed }
        #if os(iOS)
        try sealed.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try sealed.write(to: file, options: .atomic)
        #endif
    }

    /// One at a time across the app and its extension, two processes: the page hands over anew while a
    /// wake is under way. Held for milliseconds, never over a post or a fix.
    private func locked<T>(_ run: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let handle = open(folder.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard handle >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(handle) }
        guard flock(handle, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        return try run()
    }
}
