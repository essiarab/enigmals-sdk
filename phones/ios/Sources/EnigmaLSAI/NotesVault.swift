import Foundation
import EnigmaLSCore

/// The key directory as the vault's client reaches it (docs/design/key-directory.md 4, protocol 2):
/// an event and its acknowledgement's fields, or a refusal. The app's is a socket bound to this
/// device by its hello (EnigmaLSAIVault's `DirectorySocket`); the tests' a fake.
public protocol VaultDirectory: AnyObject {
    /// The acknowledgement of `{ ok: true, … }`; throws `DirectoryError` for `{ ok: false, code, rev? }`
    /// and for no answer (`unavailable`).
    func ask(_ event: String, _ payload: JSON) async throws -> JSON
}

/// A refusal of the directory, by its code (`stale_rev` with the current revision).
public struct DirectoryError: Error, Equatable, Sendable {
    public let event: String
    public let code: String
    public let rev: Int?

    public init(event: String, code: String, rev: Int? = nil) {
        self.event = event
        self.code = code
        self.rev = rev
    }

    /// The acknowledgement's fields, or the refusal it says.
    public static func check(_ event: String, _ ack: JSON?) throws -> JSON {
        guard let ack, ack["ok"]?.bool == true else {
            let rev = ack?["rev"]?.number.flatMap { Int(exactly: $0) }
            throw DirectoryError(event: event, code: ack?["code"]?.string ?? "unavailable", rev: rev)
        }
        return ack
    }
}

/// The vault's sealing, the core's (E2eeCore's `sealVault`, `openVault`, `vaultIsBound`: one
/// definition with the web's and the directory's, pinned by contracts/fixtures/e2ee/vectors/vault.json).
public protocol VaultSealing: AnyObject {
    /// A blob of a name for the revision it will have.
    func seal(backupKey: Data, name: String, rev: Int, data: Data) throws -> Data
    /// What a blob holds, opened under the revision the directory gave it as; one of the old form
    /// (the name alone) only when `legacy`.
    func open(backupKey: Data, name: String, rev: Int, blob: Data, legacy: Bool) throws -> Data
    /// Whether a blob is of the form bound to its revision.
    func isBound(_ blob: Data) -> Bool
}

/// What this device last saw of a vault name (vault.js `seen`): its revision, and whether a blob of
/// it bound to its revision was among what it saw.
public struct VaultSeen: Equatable, Sendable {
    public var rev: Int
    public var bound: Bool

    public init(rev: Int, bound: Bool) {
        self.rev = rev
        self.bound = bound
    }
}

/// Where the vault's client keeps what it saw of each name (the phone: the transcripts' sealed state).
public protocol VaultMemory: AnyObject {
    func seen(_ name: String) -> VaultSeen
    func remember(_ name: String, _ seen: VaultSeen)
    func forget(_ names: [String])
}

/// Why a vault's read or write did not happen (vault.js `VaultError`), or the directory's code.
public enum VaultFailure: Error, Equatable, Sendable {
    /// This device holds no backup key: the backup is off.
    case noBackup
    /// The directory gave an older blob of a name than one this device saw, or none after one.
    case rolledBack
    /// A blob that does not open (another backup key, a blob changed).
    case unreadable

    public var code: String {
        switch self {
        case .noBackup: return "no_backup"
        case .rolledBack: return "rolled_back"
        case .unreadable: return "unreadable"
        }
    }
}

/// The part of the person's vault the notes use (web/keys/engine/vault/vault.js `read`, `write`, `seen`,
/// `removeAll`), written natively over the core's sealing so that the app's own transcripts reach the
/// vault without the page (the owner's decision of 13 December: a page never reads them).
///
/// A blob is sealed for the revision it will have (the one its put replaces, plus one) and opened
/// under the revision the directory gives it as, never one below the last this device saw of the name
/// (`rolledBack`). A put another device overtook (`stale_rev`) is read again and merged, three tries.
/// Values are JSON (vault.js `encode`: the notes hold no bytes).
public final class NotesVault {
    private let directory: VaultDirectory
    private let sealing: VaultSealing
    private let memory: VaultMemory
    private let backupKey: () -> Data?
    private static let putTries = 3

    /// `backupKey`: the person's backup key as this device holds it, or nil while the backup is off.
    public init(directory: VaultDirectory, sealing: VaultSealing, memory: VaultMemory, backupKey: @escaping () -> Data?) {
        self.directory = directory
        self.sealing = sealing
        self.memory = memory
        self.backupKey = backupKey
    }

    /// Whether this device holds the backup key.
    public var on: Bool { backupKey() != nil }

    private func key() throws -> Data {
        guard let key = backupKey() else { throw VaultFailure.noBackup }
        return key
    }

    /// The revision of a name this device last saw (0: never).
    public func seen(_ name: String) -> Int { memory.seen(name).rev }

    /// A blob's bytes and revision, or nil: none under the name.
    private func fetch(_ name: String) async throws -> (rev: Int, blob: Data)? {
        do {
            let ack = try await directory.ask("vault:get", ["name": .string(name)])
            // The directory's word, compared and bound below: a whole number, or no answer at all
            guard let number = ack["rev"]?.number, let rev = Int(exactly: number), rev >= 1,
                  let blob = ack["blob"]?.string.flatMap(Base64URL.decode) else {
                throw DirectoryError(event: "vault:get", code: "unavailable")
            }
            return (rev, blob)
        } catch let error as DirectoryError where error.code == "not_found" {
            return nil
        }
    }

    /// What a blob holds, never one below the last revision this device saw of the name.
    private func content(_ key: Data, _ name: String, _ found: (rev: Int, blob: Data)) throws -> (value: JSON, bound: Bool) {
        let last = memory.seen(name)
        if found.rev < last.rev { throw VaultFailure.rolledBack }
        let opened: Data
        do {
            opened = try sealing.open(backupKey: key, name: name, rev: found.rev, blob: found.blob, legacy: !last.bound)
        } catch {
            throw VaultFailure.unreadable
        }
        guard let value = JSON.parse(opened) else { throw VaultFailure.unreadable }
        return (value, last.bound || sealing.isBound(found.blob))
    }

    /// The value under a name, or nil.
    public func read(_ name: String) async throws -> JSON? {
        let key = try key()
        guard let found = try await fetch(name) else { return nil }
        let (value, bound) = try content(key, name, found)
        memory.remember(name, VaultSeen(rev: found.rev, bound: bound))
        return value
    }

    /// Writes a value, merged with what another device wrote there when `merge` is given (`merge(theirs,
    /// ours)`); else ours replaces theirs.
    public func write(_ name: String, _ value: JSON, merge: ((JSON?, JSON) -> JSON)? = nil) async throws {
        let key = try key()
        var current = merge == nil ? nil : try await fetch(name)
        var rev = merge == nil ? memory.seen(name).rev : (current?.rev ?? 0)
        for tries in 1...NotesVault.putTries {
            let theirs = try current.flatMap { found in merge == nil ? nil : try content(key, name, found).value }
            let next = current != nil && merge != nil ? merge!(theirs, value) : value
            let blob = try sealing.seal(backupKey: key, name: name, rev: rev + 1, data: Data(next.serialized().utf8))
            do {
                _ = try await directory.ask("vault:put", ["name": .string(name), "rev": .number(Double(rev)),
                                                          "blob": .string(Base64URL.encode(blob))])
                // The revision the blob was sealed for, in the form bound to it
                memory.remember(name, VaultSeen(rev: rev + 1, bound: true))
                return
            } catch let error as DirectoryError where error.code == "stale_rev" && tries < NotesVault.putTries {
                current = try await fetch(name)
                rev = current?.rev ?? 0
            }
        }
    }

    /// Deletes every blob under a prefix (a note's), as the directory lists them: one another device
    /// changed or deleted meanwhile is left to it. This device forgets their revisions.
    @discardableResult
    public func removeAll(prefix: String) async throws -> Int {
        let ack = try await directory.ask("vault:list", ["prefix": .string(prefix)])
        let items = (ack["items"]?.array ?? []).compactMap { item -> (String, Int)? in
            guard let name = item["name"]?.string, let rev = item["rev"]?.number.flatMap({ Int(exactly: $0) }) else { return nil }
            return (name, rev)
        }
        var removed = 0
        for (name, rev) in items {
            do {
                _ = try await directory.ask("vault:delete", ["name": .string(name), "rev": .number(Double(rev))])
                removed += 1
            } catch let error as DirectoryError where ["stale_rev", "not_found"].contains(error.code) {
                continue
            }
        }
        memory.forget(items.map(\.0))
        return removed
    }
}

/// base64url without padding, as every blob and key goes on the wire.
public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base += String(repeating: "=", count: (4 - base.count % 4) % 4)
        return Data(base64Encoded: base)
    }
}
