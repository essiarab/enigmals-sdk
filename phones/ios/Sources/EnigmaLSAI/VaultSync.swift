import Foundation
import EnigmaLSCore

/// The person's other devices get the transcripts and summaries kept on this phone, and this phone
/// theirs, through the person's own encrypted vault, sealed end to end (the owner's answer 9 of 13
/// December 2026). A page never reads the transcripts the app's own calls keep (the owner's decision
/// of 13 December), so the phone writes the vault itself, natively over the core's sealing, in the
/// web's names and formats (on-device-ai.md 22.3, web/keys/engine/notes/sync.js): `NotesVaultSync`,
/// which EnigmaLSAIVault makes over E2eeCore, the page's backup key and the key directory.
///
/// Called on the main queue. When: the first time the person lists the transcripts (in the
/// background); 2 s and a random spread of up to 30 s after a transcript ends, is kept or let go, or
/// is summarised; at once after a removal; and when the person asks. No timer runs otherwise.
public protocol AIVaultSync: AnyObject {
    /// The person's backup is on (this device holds the backup key): a removal leaves a tombstone.
    var isOn: Bool { get }
    /// A kept transcript or its summary changed here (ended, kept or let go, summarised).
    func changed()
    /// The person removed one here: a sync now.
    func removed()
    /// The person's screen listed the transcripts: the first sync of this launch.
    func listed()
    /// The person asked: a sync now; `done` with nil, or the error's code.
    func sync(_ done: @escaping (String?) -> Void)
    /// Signed out, the device removed: no sync any more.
    func stop()
    /// Transcripts here changed by the vault (taken from another device, removed there), on the main queue.
    var onChanged: (() -> Void)? { get set }
}

/// Nothing synced: the transcripts exist on this device alone (with a file export).
public final class NoVaultSync: AIVaultSync {
    public init() {}
    public var isOn: Bool { false }
    public func changed() {}
    public func removed() {}
    public func listed() {}
    public func sync(_ done: @escaping (String?) -> Void) { done(nil) }
    public func stop() {}
    public var onChanged: (() -> Void)?
}

/// The phone's transcripts in the person's vault (on-device-ai.md 22.3): the web's sync, run natively
/// (`NoteSync`) over the vault's client (`NotesVault`) and the phone's transcripts (`PhoneNotes`). A
/// backup key other than the one the vault's state was for (the person's keys were reset: a new vault)
/// starts afresh: what this device saw of the old vault is forgotten, and its transcripts are put into
/// the new one.
public final class NotesVaultSync: AIVaultSync {
    private let notes: PhoneNotes
    private let state: NotesVaultState
    /// The vault's memory, written no more once stopped (a sync on its way after a sign-out)
    private let memory: GatedMemory
    private let backupKey: () -> Data?
    private let forget: () -> Void
    private let main: (@escaping () -> Void) -> Void
    private var sync: NoteSync!
    /// A sync failed: its code (`rolled_back`, `unreadable`, a directory's code), on the main queue.
    public var onError: ((String) -> Void)?
    public var onChanged: (() -> Void)?

    /// `backupKey`: the person's backup key as this device holds it (nil: the backup is off); `me`: the
    /// person's id; `scheduler`: the main queue's in the app.
    public init(store: TranscriptStore, me: String, directory: VaultDirectory, sealing: VaultSealing, backupKey: @escaping () -> Data?,
                scheduler: CallScheduler, configuration: AIConfiguration? = nil, limits: NoteSync.Limits = NoteSync.Limits(),
                random: @escaping () -> Double = { Double.random(in: 0..<1) }, forget: @escaping () -> Void = {},
                main: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        state = store.vaultState
        let memory = GatedMemory(state)
        self.memory = memory
        // Once stopped, no key: nothing opens the Keychain's item again for a sync on its way
        self.backupKey = { memory.closed ? nil : backupKey() }
        self.forget = forget
        self.main = main
        let vault = NotesVault(directory: directory, sealing: sealing, memory: memory, backupKey: self.backupKey)
        notes = PhoneNotes(store: store, me: me, now: { scheduler.now() }, main: main,
                           disappearing: configuration?.disappearing ?? { _ in nil },
                           personName: configuration?.personName ?? { _ in nil })
        notes.changed = { [weak self] in self?.onChanged?() }
        sync = NoteSync(vault: vault, local: notes, scheduler: scheduler, limits: limits, random: random,
                        failed: { [weak self] code in self?.onError?(code) },
                        prepare: { [weak self] in try await self?.checkKey() })
    }

    public var isOn: Bool { backupKey() != nil }

    /// Before each sync: a new key forgets the marks of the old vault on every transcript first, and
    /// only then what this device saw of the old vault, so that a reset cut short is done again before
    /// the next sync (a transcript still marked put there would be read as removed in the new vault).
    /// Nothing crosses generations; what the device holds is put anew.
    private func checkKey() async throws {
        guard let key = backupKey() else { return }
        var hash = Sha256()
        hash.update(Data("enigmals-notes-vault-key|".utf8) + key)
        let mark = String(hash.finish().prefix(16))
        if state.keyDiffers(mark), !(await notes.forgetMarks()) { throw VaultFailure.unreadable }
        state.adopt(mark)
    }

    public func changed() {
        Task { await sync.changed(now: false) }
    }

    public func removed() {
        Task { await sync.changed(now: true) }
    }

    public func listed() {
        Task { await sync.first() }
    }

    public func sync(_ done: @escaping (String?) -> Void) {
        Task {
            var code: String?
            do { try await sync.run() } catch {
                code = (error as? VaultFailure)?.code ?? (error as? DirectoryError)?.code ?? "unavailable"
            }
            main { done(code) }
        }
    }

    /// A sync now, awaited (the tests'; the person's ask is `sync(_:)`).
    public func syncNow() async throws {
        try await sync.run()
    }

    /// Called on the main queue: from now on a sync on its way writes nothing here, and the backup key
    /// is out of the app's memory (`forget`).
    public func stop() {
        notes.closed = true
        memory.closed = true
        forget()
        Task { await sync.stop() }
    }
}

/// The vault state's memory, gated: once closed, nothing more is written (the folder may be gone).
final class GatedMemory: VaultMemory {
    private let state: NotesVaultState
    private let lock = NSLock()
    private var shut = false

    init(_ state: NotesVaultState) { self.state = state }

    var closed: Bool {
        get { lock.lock(); defer { lock.unlock() }; return shut }
        set { lock.lock(); shut = newValue; lock.unlock() }
    }

    func seen(_ name: String) -> VaultSeen { state.seen(name) }
    func remember(_ name: String, _ seen: VaultSeen) { if !closed { state.remember(name, seen) } }
    func forget(_ names: [String]) { if !closed { state.forget(names) } }
    func heard() -> VaultHeard { state.heard() }
    func hear(_ heard: VaultHeard) { if !closed { state.hear(heard) } }
}
