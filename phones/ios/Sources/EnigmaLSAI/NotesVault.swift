import Foundation
import EnigmaLSCore

/// The key directory as the vault's client reaches it (docs/design/key-directory.md 4, protocol 2):
/// an event and its acknowledgement's fields, or a refusal. The app's is a socket bound to this
/// device by its hello (EnigmaLSAIVault's `DirectorySocket`); the tests' a fake.
public protocol VaultDirectory: AnyObject {
    /// The acknowledgement of `{ ok: true, … }`; throws `DirectoryError` for `{ ok: false, code, rev? }`
    /// and for no answer (`unavailable`).
    func ask(_ event: String, _ payload: JSON) async throws -> JSON
    /// What the directory answered to this device's hello (`id:hello`): its `vault` says whether a put
    /// may name its number (`to`) and when the directory was last put back from a copy (`restored`).
    /// `again`: said anew, so that a restore since the connection's own hello is heard of. One that does
    /// not say it is a directory of before 0.33.0 (the default).
    func greet(again: Bool) async throws -> JSON
}

public extension VaultDirectory {
    func greet(again: Bool) async throws -> JSON { .object([:]) }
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

/// What this device heard of the directory at its hellos (vault.js `heard`): that a put may name its
/// number (it cannot be unsaid), when it was last put back from a copy (ms, 0: never), and the restore
/// the notes were joined after.
public struct VaultHeard: Equatable, Sendable {
    public var to: Bool
    public var restored: Int
    public var joined: Int

    public init(to: Bool = false, restored: Int = 0, joined: Int = 0) {
        self.to = to
        self.restored = restored
        self.joined = joined
    }
}

/// Where the vault's client keeps what it saw of each name (the phone: the transcripts' sealed state).
public protocol VaultMemory: AnyObject {
    func seen(_ name: String) -> VaultSeen
    func remember(_ name: String, _ seen: VaultSeen)
    func forget(_ names: [String])
    func heard() -> VaultHeard
    func hear(_ heard: VaultHeard)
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
/// A blob is sealed for the revision it will have and opened under the revision the directory gives it
/// as. The numbers of a name only rise (docs/design/backup-numbers.md): where the directory has a lower
/// one than this device saw, or nothing (the name was deleted, the directory was put back from a copy, or
/// it lies), that is not the name's state. It is opened under its own number as an older state, which only
/// adds, and a put goes to the number after the highest this device remembers. That takes a directory that
/// knows a put's `to`, which it says at the hello (`greet`); until a device heard it, an older blob is
/// refused (`rolledBack`) and a name that is gone starts at 1 again.
/// A put another device overtook (`stale_rev`) is read again and merged, three tries.
/// Values are JSON (vault.js `encode`: the notes hold no bytes).
public final class NotesVault {
    private let directory: VaultDirectory
    private let sealing: VaultSealing
    private let memory: VaultMemory
    private let backupKey: () -> Data?
    private static let putTries = 3
    /// The highest number a put may name (service/keydir/src/socket/schemas.js)
    private static let revMax = 1 << 52
    /// Whether the directory said at the last hello that a put may name its number: one put back to a
    /// release before 0.33.0 numbers by itself.
    private var namesNow = true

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

    /// Hears what the directory says of the vault at this device's hello (vault.js `heard`). Answers whether it
    /// can tell of a restore: one put back to a release before 0.33.0 says nothing of one (`tellsRestore`).
    @discardableResult
    public func greet(again: Bool) async throws -> Bool {
        let said = try await directory.greet(again: again)["vault"]
        namesNow = said?["to"]?.bool == true
        guard namesNow else { return !joinsOlder }
        var heard = memory.heard()
        heard.to = true
        if let restored = NoteHead.whole(said?["restored"], in: 0...NoteHead.safeInteger) { heard.restored = max(heard.restored, restored) }
        memory.hear(heard)
        return true
    }

    /// Whether an older state is joined with (a directory whose numbers never start again), not refused.
    public var joinsOlder: Bool { memory.heard().to }

    /// Whether the directory was put back from a copy since the notes were joined with what it has.
    public var notesBehind: Bool {
        let heard = memory.heard()
        return heard.restored != heard.joined
    }

    public func notesJoined() {
        var heard = memory.heard()
        heard.joined = heard.restored
        memory.hear(heard)
    }

    /// The revision of a name this device last saw (0: never).
    public func seen(_ name: String) -> Int { memory.seen(name).rev }

    /// A blob's bytes and revision, or nil: none under the name.
    private func fetch(_ name: String) async throws -> (rev: Int, blob: Data)? {
        do {
            let ack = try await directory.ask("vault:get", ["name": .string(name)])
            // The directory's word, compared and bound below: a whole number, or no answer at all
            guard let number = ack["rev"]?.number, let rev = Int(exactly: number), (1...NotesVault.revMax).contains(rev),
                  let blob = ack["blob"]?.string.flatMap(Base64URL.decode) else {
                throw DirectoryError(event: "vault:get", code: "unavailable")
            }
            return (rev, blob)
        } catch let error as DirectoryError where error.code == "not_found" {
            return nil
        }
    }

    /// What a blob holds. One below the last revision this device saw of the name is refused, or, where a
    /// put may name its number, opened as what it is: an older state (`old`), of either form.
    private func content(_ key: Data, _ name: String, _ found: (rev: Int, blob: Data)) throws -> (value: JSON, old: Bool, bound: Bool) {
        let last = memory.seen(name)
        let old = found.rev < last.rev
        if old, !joinsOlder { throw VaultFailure.rolledBack }
        let opened: Data
        do {
            opened = try sealing.open(backupKey: key, name: name, rev: found.rev, blob: found.blob, legacy: old || !last.bound)
        } catch {
            throw VaultFailure.unreadable
        }
        guard let value = JSON.parse(opened) else { throw VaultFailure.unreadable }
        return (value, old, last.bound || sealing.isBound(found.blob))
    }

    /// The value under a name, or nil.
    public func read(_ name: String) async throws -> JSON? { try await readAs(name).value }

    /// The value under a name, or nil; `old`: it is an older state than this device saw, or nothing where
    /// it saw something. An older state is never remembered as the name's.
    public func readAs(_ name: String) async throws -> (value: JSON?, old: Bool) {
        let key = try key()
        guard let found = try await fetch(name) else { return (nil, memory.seen(name).rev > 0) }
        let (value, old, bound) = try content(key, name, found)
        if !old { memory.remember(name, VaultSeen(rev: found.rev, bound: bound)) }
        return (value, old)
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
            let data = Data(next.serialized().utf8)
            // The number after the one it replaces, or after the highest this device saw of the name
            let plain = rev + 1, highest = joinsOlder ? memory.seen(name).rev : 0
            let to = namesNow ? max(plain, highest + 1) : plain
            do {
                let ack = try await put(name, rev, to, try sealing.seal(backupKey: key, name: name, rev: to, data: data))
                // A service put back to a release before 0.33.0 since the last hello passed over `to`: sealed for
                // a number it does not have, the blob opens nowhere. Put again, for the number it gets
                if to != plain, ack["rev"]?.number != Double(to) {
                    _ = try await put(name, plain, plain + 1, try sealing.seal(backupKey: key, name: name, rev: plain + 1, data: data))
                }
                // The revision the blob was sealed for, in the form bound to it; never below the highest
                memory.remember(name, VaultSeen(rev: max(to, highest), bound: true))
                return
            } catch let error as DirectoryError where error.code == "stale_rev" && tries < NotesVault.putTries {
                current = try await fetch(name)
                rev = current?.rev ?? 0
            }
        }
    }

    /// Puts a blob over the revision it replaces, for the number it will have (named where it is not the next).
    private func put(_ name: String, _ rev: Int, _ to: Int, _ blob: Data) async throws -> JSON {
        try await directory.ask("vault:put", .fields([("name", .string(name)), ("rev", .number(Double(rev))),
                                                      ("to", to == rev + 1 ? nil : .number(Double(to))),
                                                      ("blob", .string(Base64URL.encode(blob)))]))
    }

    /// The blobs under a prefix (a note's), with their numbers.
    public func blobs(prefix: String) async throws -> [(name: String, rev: Int)] {
        var found: [(name: String, rev: Int)] = []
        var after: String?
        while true {
            let ack = try await directory.ask("vault:list", .fields([("prefix", .string(prefix)), ("after", after.map(JSON.string))]))
            let items = ack["items"]?.array ?? []
            found += items.compactMap { item in
                guard let name = item["name"]?.string, let rev = item["rev"]?.number.flatMap({ Int(exactly: $0) }) else { return nil }
                return (name, rev)
            }
            // The list's next page, from the last name of this one on
            guard ack["more"]?.bool == true, let last = items.last?["name"]?.string, last > after ?? "" else { return found }
            after = last
        }
    }

    /// Deletes every blob under a prefix (a note's), as the directory lists them: one another device
    /// changed or deleted meanwhile is left to it. This device keeps their numbers, which never start
    /// again; with a directory whose numbers do, it forgets them.
    /// `blobs`: as `blobs(prefix:)` listed them before; by default as they are now.
    @discardableResult
    public func removeAll(prefix: String, blobs: [(name: String, rev: Int)]? = nil) async throws -> Int {
        var items = blobs ?? []
        if blobs == nil { items = try await self.blobs(prefix: prefix) }
        var removed = 0
        for (name, rev) in items {
            do {
                _ = try await directory.ask("vault:delete", ["name": .string(name), "rev": .number(Double(rev))])
                removed += 1
            } catch let error as DirectoryError where ["stale_rev", "not_found"].contains(error.code) {
                continue
            }
        }
        if !joinsOlder { memory.forget(items.map(\.name)) }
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
