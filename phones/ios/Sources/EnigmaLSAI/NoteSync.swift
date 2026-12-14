import Foundation
import EnigmaLSCore

/// A mark the sync leaves on a note of this device once the catalogue lists what it says (sync.js
/// `Settle`), applied against the note as it is then: `sv` only when its content is still the one the
/// sync saw (`seen`), a keep only when later, a cap only when earlier.
public struct NoteSettle: Equatable, Sendable {
    public var id: String
    public var seen: Int
    public var sv: Int?
    public var sq: Bool?
    public var kept: Bool?
    public var keptAt: Double?
    public var cap: Double??

    public init(id: String, seen: Int, sv: Int? = nil, sq: Bool? = nil, kept: Bool? = nil, keptAt: Double? = nil, cap: Double?? = nil) {
        self.id = id
        self.seen = seen
        self.sv = sv
        self.sq = sq
        self.kept = kept
        self.keptAt = keptAt
        self.cap = cap
    }
}

/// The notes this device holds, as the sync sees them (notes.js `local`). Each change is made against
/// the note as it is then: the sync holds no lock while it waits on the network.
public protocol NoteSyncLocal: AnyObject {
    /// Every note held here (their ends already swept).
    func heads() async -> [NoteHead]
    func content(_ head: NoteHead) async throws -> NoteContent
    /// Whether this device takes a note only the vault has (the phone: transcripts, and a summary of a
    /// transcript it holds that has no newer summary).
    func takes(_ head: NoteHead) async -> Bool
    /// A note as the vault holds it (`sv`: its content version there), kept here: its content when newer
    /// than this device's, its head joined with this device's and capped by this device's disappearing time.
    func keepFromVault(_ head: NoteHead, _ content: NoteContent) async throws
    /// Notes the vault dropped: removed here, no tombstone.
    func removeFromVault(_ heads: [NoteHead]) async
    func settle(_ changes: [NoteSettle]) async
    /// Notes the person removed here that the vault has still to drop.
    func tombs() async -> [String]
    func buried(_ ids: [String]) async
}

/// The notes in the person's vault, natively (on-device-ai.md 22.3; the web's web/keys/engine/notes/
/// sync.js step by step, so that both write and read one catalogue). A sync:
///
///  1. reads the catalogue (one that does not open, or is gone after this device saw it, is an error,
///     never read as "nothing there");
///  2. ends what this device removed (its tombstones) and what ended (its end, or its transcript's for a
///     summary that is not kept): out of the catalogue into `gone`, with their blobs;
///  3. removes here what another device removed (`gone`), and what this device had put there or taken
///     from it and is no longer listed;
///  4. joins each note both hold: the later keep wins, the earliest end wins; content that changed
///     (`cv`) goes the way it is newer;
///  5. puts this device's notes the vault lacks, newest first, within the notes' share of the vault;
///     past it a note is kept here only (`sq`);
///  6. takes the notes only the vault has (transcripts first, so that their summaries find them);
///  7. writes the catalogue once, merged with one another device wrote meanwhile (a note that one lists
///     `gone` is never listed again), and only then marks this device's notes as put.
///
/// A note that fails waits for the next sync; the others go on. A sync puts or gets at most 40 blobs;
/// the rest follows a minute later. No timer runs otherwise.
public actor NoteSync {
    public struct Limits: Sendable {
        public var notes: Int
        public var bytes: Int
        public var calls: Int

        public init(notes: Int = NotesVaultFormat.notesMax, bytes: Int = NotesVaultFormat.notesBytes, calls: Int = NotesVaultFormat.vaultCalls) {
            self.notes = notes
            self.bytes = bytes
            self.calls = calls
        }
    }

    private let vault: NotesVault
    private let local: NoteSyncLocal
    private let scheduler: CallScheduler
    private let limits: Limits
    private let random: () -> Double
    /// A sync failed: its code (`rolled_back`, `unreadable`, a directory's code), on the scheduler's queue.
    private let failed: (String) -> Void
    /// Run before each sync (the phone: a backup key other than the vault state's starts afresh).
    private let prepare: () async throws -> Void
    private var running: Task<Bool, Error>?
    private var queued: Task<Bool, Error>?
    private var timer: CallTimer?
    private var stopped = false
    private var began = false

    public init(vault: NotesVault, local: NoteSyncLocal, scheduler: CallScheduler, limits: Limits = Limits(),
                random: @escaping () -> Double = { Double.random(in: 0..<1) }, failed: @escaping (String) -> Void = { _ in },
                prepare: @escaping () async throws -> Void = {}) {
        self.prepare = prepare
        self.vault = vault
        self.local = local
        self.scheduler = scheduler
        self.limits = limits
        self.random = random
        self.failed = failed
    }

    // MARK: - When

    /// A sync now; while one runs, the next one after it (so that what the caller changed is in the
    /// sync it waits for). Answers whether nothing was left for a next one.
    @discardableResult
    public func run() async throws -> Bool {
        try await start().value
    }

    private func start() -> Task<Bool, Error> {
        if stopped { return Task { true } }
        if let running {
            if let queued { return queued }
            let next = Task { () throws -> Bool in
                _ = try? await running.value
                self.queuedDone()
                return try await self.start().value
            }
            queued = next
            return next
        }
        let work = Task { () throws -> Bool in
            do {
                let done = try await self.once()
                self.finished(done)
                return done
            } catch {
                self.finished(nil)
                let code = (error as? VaultFailure)?.code ?? (error as? DirectoryError)?.code ?? "unavailable"
                self.scheduler.after(0) { [failed] in failed(code) }
                throw error
            }
        }
        running = work
        return work
    }

    private func queuedDone() { queued = nil }

    private func finished(_ done: Bool?) {
        running = nil
        if done == false, queued == nil { later(NotesVaultFormat.syncAgainMs) }
    }

    /// A sync in a while (one already waiting stays as it is).
    public func later(_ ms: Double = NotesVaultFormat.syncSoonMs) {
        guard !stopped, timer == nil else { return }
        timer = scheduler.after(ms) { [weak self] in
            Task { await self?.fire() }
        }
    }

    private func fire() {
        timer = nil
        Task { _ = try? await self.run() }
    }

    /// A note changed here: a sync 2 s and a random spread of up to 30 s later (so that the time of a
    /// put says less about the end of a call); a removal: at once.
    public func changed(now: Bool) {
        if now {
            Task { _ = try? await self.run() }
        } else {
            later(NotesVaultFormat.syncSoonMs + (random() * NotesVaultFormat.syncSpreadMs).rounded(.down))
        }
    }

    /// The first sync of this launch, in the background, when the person first lists the transcripts.
    public func first() {
        guard !began else { return }
        began = true
        Task { _ = try? await self.run() }
    }

    /// The next list syncs again, as at the start (the backup was just turned on).
    public func rearm() { began = false }

    /// No sync any more (signed out, the device removed).
    public func stop() {
        stopped = true
        timer?.cancel()
        timer = nil
    }

    // MARK: - One sync

    private func once() async throws -> Bool {
        try await prepare()
        guard vault.on else { return true }
        let read = try await vault.read(NotesVaultFormat.list)
        // A catalogue this device saw and that is gone: the directory gave an older state, never a fresh one
        if read == nil, vault.seen(NotesVaultFormat.list) > 0 { throw VaultFailure.rolledBack }
        let fresh = read == nil
        let catalogue = NotesCatalogue(read?["v"])
        let at = scheduler.now()
        var calls = 0
        var put: [String: JSON] = [:]
        var gone: [String: Double] = [:]
        var settle: [NoteSettle] = []

        // What this device removed, and what ended: out of the catalogue, and their blobs
        let tombs = await local.tombs()
        for id in tombs { gone[id] = at }
        for id in endedIn(catalogue, gone, at) { gone[id] = at }

        let heads = await local.heads()
        let mine = Set(heads.map(\.id))
        var removed: [NoteHead] = []
        let listedNow = catalogue.notes.keys.filter { gone[$0] == nil }
        var notes = listedNow.count
        var used = listedNow.compactMap { catalogue.head($0)?.size }.reduce(0, +)

        func upload(_ head: NoteHead, _ joined: NoteHead, _ content: NoteContent) async throws {
            for (name, value) in content.blobs(head.id) {
                calls += 1
                try await vault.write(name, NotesVaultFormat.padded(value))
            }
            var listed = joined
            listed.size = content.size
            put[head.id] = listed.listed(size: content.size)
            settle.append(NoteSettle(id: head.id, seen: head.cv, sv: head.cv, sq: false))
        }

        func download(_ note: NoteHead, _ joined: NoteHead) async throws {
            let (content, missing, blobs) = try await fetchContent(note)
            calls += blobs
            guard !missing else { return }
            var kept = joined
            kept.sv = note.cv
            kept.sq = false
            kept.size = 0
            try await local.keepFromVault(kept, content)
        }

        for head in heads.sorted(by: { $0.made > $1.made }) {
            do {
                let there = gone[head.id] == nil ? catalogue.head(head.id) : nil
                if catalogue.gone[head.id] != nil || gone[head.id] != nil || (there == nil && head.sv > 0 && !fresh) {
                    removed.append(head)
                    continue
                }
                if let until = head.until, until <= at { continue }
                if head.open { continue }
                if let there, there.cv == head.cv {
                    // The same content: the heads joined, put where they changed, kept here as joined
                    let joined = NoteHead.join(head, there)
                    let listed = joined.listed(size: there.size)
                    if listed != catalogue.notes[head.id] { put[head.id] = listed }
                    settle.append(NoteSettle(id: head.id, seen: head.cv, sv: head.cv, sq: false, kept: joined.kept,
                                             keptAt: joined.keptAt, cap: .some(joined.cap)))
                    continue
                }
                if let there, there.cv > head.cv {
                    if calls < limits.calls { try await download(there, NoteHead.join(head, there)) }
                    continue
                }
                let content = try await local.content(head)
                if there == nil {
                    // Only here: put, within the notes' share
                    let size = content.size
                    if notes + 1 > limits.notes || used + size > limits.bytes {
                        if !head.sq { settle.append(NoteSettle(id: head.id, seen: head.cv, sq: true)) }
                        continue
                    }
                    notes += 1
                    used += size
                }
                if calls < limits.calls { try await upload(head, there.map { NoteHead.join(head, $0) } ?? head, content) }
            } catch {
                // This note waits for the next sync; the others go on
            }
        }

        // Only in the vault: taken here, transcripts first (a summary is taken beside its transcript)
        let only = catalogue.notes.keys.compactMap { id -> NoteHead? in
            guard !mine.contains(id), gone[id] == nil else { return nil }
            return catalogue.head(id)
        }.sorted { ($0.kind == .transcript ? 0 : 1, -$0.made, $0.id) < ($1.kind == .transcript ? 0 : 1, -$1.made, $1.id) }
        for note in only where calls < limits.calls {
            guard await local.takes(note) else { continue }
            try? await download(note, note)
        }

        if !removed.isEmpty { await local.removeFromVault(removed) }

        let apply = { (current: JSON?) -> JSON in
            var next = NotesCatalogue(current?["v"])
            for (id, when) in gone {
                next.notes[id] = nil
                next.gone[id] = when
            }
            for (id, note) in put {
                // A note another device listed gone is never listed again
                if next.gone[id] != nil { continue }
                guard let other = next.head(id), let ours = NoteHead(listed: note, id: id) else {
                    next.notes[id] = note
                    continue
                }
                next.notes[id] = NoteHead.join(ours, other).listed(size: other.cv > ours.cv ? other.size : ours.size)
            }
            let kept = next.gone.filter { $0.value + NotesVaultFormat.goneMs > at }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(NotesVaultFormat.goneMax)
            next.gone = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            return NotesVaultFormat.padded(next.json)
        }
        let dropped = gone.keys.filter { catalogue.notes[$0] != nil }
        if !put.isEmpty || !dropped.isEmpty {
            try await vault.write(NotesVaultFormat.list, apply(read), merge: { current, _ in apply(current) })
        }
        // Only now, the catalogue listing them: the notes put are marked so
        await local.settle(settle)
        for id in gone.keys.sorted() { try await vault.removeAll(prefix: "ai/\(id)/") }
        await local.buried(tombs)
        return calls < limits.calls
    }

    /// The notes of a catalogue that ended at a time: by their own end, or, for a summary that is not
    /// kept, by its transcript's (ended, or gone).
    private func endedIn(_ catalogue: NotesCatalogue, _ gone: [String: Double], _ at: Double) -> Set<String> {
        var ended = Set<String>()
        let heads = catalogue.notes.keys.compactMap { catalogue.head($0) }
        for note in heads { if let until = note.until, until <= at { ended.insert(note.id) } }
        for note in heads {
            if let from = note.from, !note.kept, ended.contains(from) || gone[from] != nil || catalogue.gone[from] != nil { ended.insert(note.id) }
        }
        return ended
    }

    /// A note's content from the vault; `missing` when a blob of it is not there (another device removed
    /// it meanwhile); the blobs it asked for.
    private func fetchContent(_ note: NoteHead) async throws -> (NoteContent, Bool, Int) {
        if note.kind == .summary {
            let body = try await vault.read(NotesVaultFormat.bodyName(note.id))?["v"]
            return (.body(body ?? .null), body == nil, 1)
        }
        // Up to the first chunk missing (another device removed the note meanwhile, or a head that says
        // more lines than there are), never more than the store's lines
        var chunks: [JSON] = []
        var k = 0
        while k * NotesVaultFormat.chunkLines < max(1, min(note.lines, NotesVaultFormat.maxLines)) {
            k += 1
            guard let chunk = try await vault.read(NotesVaultFormat.chunkName(note.id, k - 1))?["v"] else { return (.chunks(chunks), true, k) }
            chunks.append(chunk)
        }
        return (.chunks(chunks), false, k)
    }
}
