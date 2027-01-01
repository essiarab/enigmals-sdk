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
    /// transcript it holds that has no newer summary). Never one that this device's own disappearing time for
    /// the conversation ended already: that time may be an old one, and says nothing to the other devices.
    func takes(_ head: NoteHead) async -> Bool
    /// A note as the vault holds it (`sv`: its content version there), kept here: its content when newer
    /// than this device's, its head joined with this device's and capped by this device's disappearing time.
    func keepFromVault(_ head: NoteHead, _ content: NoteContent) async throws
    /// Notes the vault dropped, as the sync read them: removed here, no tombstone. One the person chose to keep since
    /// stays, with what was made from it, as not in the vault (`sv` 0): the next sync sees whether it may be put again.
    func removeFromVault(_ heads: [NoteHead]) async
    func settle(_ changes: [NoteSettle]) async
    /// What the vault's list has still to be told: the ids of notes the person removed here, and the names of
    /// the ends of notes whose keep they turned off (`end/<id>/<keptAt>`).
    func tombs() async -> [String]
    func buried(_ ids: [String]) async
    /// What the vault's list last said was removed, and when: an older list brings none of it back.
    func wereGone() async -> [String: Double]
    func keepGone(_ gone: [String: Double]) async
    /// Blobs of notes that went, by their names, with their numbers: the vault has them still.
    func leftBlobs() async -> [String: Int]
    func keepLeftBlobs(_ blobs: [String: Int]) async
}

/// The notes in the person's vault, natively (on-device-ai.md 22.3; the web's web/keys/engine/notes/
/// sync.js step by step, so that both write and read one catalogue). A sync:
///
///  1. says or recalls its hello, then reads the catalogue (one that does not open is an error, never
///     read as "nothing there"). An older one than this device saw, one that is gone, or any after the
///     directory was put back from a copy, says nothing about what was removed (docs/design/
///     backup-numbers.md): it is joined as a fresh one is, this device's notes are put again, and what
///     this device knows was removed stays so. With a directory before 0.33.0 an older one is an error;
///  2. ends what this device removed (its tombstones) and what ended (its end, or its transcript's for a
///     summary that is not kept; one whose transcript is kept stays as long as it): out of the catalogue
///     into `gone`, with their blobs. What the person removed
///     is there by its id, and so is one whose disappearing time came: for good. One whose thirty days were
///     over is there as `end/<id>/<keptAt>`, with the last time the person chose whether to keep it, as the
///     list knew it (0: never): a device that was away and keeps it, by a choice no older than that, puts it
///     again (`standing`). An id that a kit of before wrote says no reason, and is a removal. Such a kit
///     hands the names of the ends on as they came. A choice to keep a note that is older than the one its
///     end tells of was taken back: the person turned keep off on a device whose copy went with that, and its
///     tombstone is the end's name. Such a note is read as not kept, whatever the list or a device says;
///  3. removes here what another device removed or ended (`gone`), and what this device had put there or taken
///     from it and is no longer listed, once the directory said at a hello that no restore is the reason;
///  4. joins each note both hold: the later keep wins, the earliest end wins; content that changed
///     (`cv`) goes the way it is newer;
///  5. puts this device's notes the vault lacks, newest first, within the notes' share of the vault;
///     past it a note is kept here only (`sq`). A summary that only its kept transcript holds past its 30
///     days goes last, and once the transcript is listed: a device that read it alone would end it, and
///     this one put it again, for ever;
///  6. takes the notes only the vault has (transcripts first, so that their summaries find them);
///  7. writes the catalogue once, merged with one another device wrote meanwhile (a note that one lists
///     `gone` is never listed again), and only then marks this device's notes as put.
///
/// A note that fails waits for the next sync; the others go on. A sync puts or gets at most 40 blobs, and
/// deletes at most as many; the rest follows a minute later. The blobs of what goes are asked for at once, all the
/// notes' together, and noted here before the list is written (`leftBlobs`): however many they are, the list says
/// at once what went, and a sync cut short leaves none behind. No timer runs otherwise.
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
                let code = (error as? VaultFailure)?.code ?? (error as? DirectoryError)?.code ?? "unavailable"
                // The directory's budget of this minute was used up: again in the next
                self.finished(code == "rate_limited" ? false : nil)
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
        try await vault.greet(again: false)
        let (read, old) = try await vault.readAs(NotesVaultFormat.list)
        // A catalogue this device saw and that is gone, of a directory whose numbers start again: never a fresh one
        if read == nil, old, !vault.joinsOlder { throw VaultFailure.rolledBack }
        var catalogue = NotesCatalogue(read?["v"])
        let at = scheduler.now()
        let behind = vault.notesBehind
        let fresh = read == nil || old || behind
        if fresh {
            // Not in the vault any more: marked so before anything else, so that no later sync takes them for removed elsewhere
            try await markLacking(catalogue)
            if behind { vault.notesJoined() }
        }
        var calls = 0
        var put: [String: JSON] = [:]
        // Removed, or ended for good; and ended by their thirty days alone, with the last choice to keep them or not
        var gone: [String: Double] = [:]
        var ends: [String: Double] = [:]
        var settle: [NoteSettle] = []

        // What this device removed, and what ended: out of the catalogue, and their blobs
        // (the heads first: a note whose end came goes as they are read, and has its tombstone by then)
        let held = await local.heads()
        let tombs = await local.tombs()
        let were = await local.wereGone()
        var stayGone = were.filter { $0.value + NotesVaultFormat.goneMs > at }
        for (id, when) in stayGone where catalogue.notes[id] != nil { gone[id] = when }
        for name in tombs {
            if NotesCatalogue.isEnd(name) { stayGone[name] = at } else { gone[name] = at }
        }
        let told = NotesCatalogue.ends(stayGone.merging(catalogue.gone) { _, theirs in theirs })
        // Kept by a choice older than the one an end tells of, in the list or here: taken back since, and counts for nothing
        for (id, keptAt) in told {
            guard var note = catalogue.head(id), note.keptAt < keptAt else { continue }
            note.kept = false
            note.keptAt = keptAt
            let listed = note.listed(size: note.size)
            catalogue.notes[id] = listed
            put[id] = listed
        }
        let heads = held.map { head -> NoteHead in
            guard let keptAt = told[head.id], head.keptAt < keptAt else { return head }
            var known = head
            known.kept = false
            known.keptAt = keptAt
            return known
        }
        let mine = Dictionary(heads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let removals = gone
        // Kept here, as no later choice was known where it ended; never one that was removed
        func keeps(_ id: String) -> Bool {
            guard let head = mine[id], head.kept, head.lasts(at) else { return false }
            return removals[id] == nil && catalogue.gone[id] == nil
        }
        // As the list and this device know it together; a summary with its transcript: as listed, or only here and kept
        let joined = Dictionary(uniqueKeysWithValues: catalogue.notes.keys.filter { removals[$0] == nil }.compactMap { id in
            catalogue.head(id).map { there in (id, mine[id].map { NoteHead.join($0, there) } ?? there) }
        })
        func goes(_ head: NoteHead) -> Bool {
            !(joined[head.id] ?? head).lasts(at, beside: head.from.flatMap { joined[$0] ?? (keeps($0) ? mine[$0] : nil) })
        }
        let ending = endedIn(catalogue, Array(joined.values), gone, left: { told[$0] != nil && !keeps($0) }, goes: goes, at)
        for (id, keptAt) in ending {
            if let keptAt { ends[id] = keptAt } else { gone[id] = at }
        }
        let leaves = Set(gone.keys).union(ends.keys)
        func over(_ id: String) -> Bool { gone[id] != nil || catalogue.gone[id] != nil }

        // Ended on another device, and kept here; with it a summary made from it, unless its own end came. Not in the
        // vault any more, and marked so: whatever stops this sync, a later one puts it, also once the list forgot the end
        func ended(_ head: NoteHead) -> Bool { catalogue.notes[head.id] == nil && told[head.id] != nil }
        func standing(_ head: NoteHead) -> Bool {
            if over(head.id) { return false }
            if keeps(head.id) { return true }
            guard let from = head.from, !goes(head) else { return false }
            return catalogue.notes[from] != nil ? !leaves.contains(from) : !over(from) && keeps(from)
        }
        let again = heads.filter { $0.sv > 0 && ended($0) && standing($0) }
        await local.settle(again.map { NoteSettle(id: $0.id, seen: $0.cv, sv: 0) })

        // Listed no more, and not as removed: longer ago than the list says. Or the directory was put back from a
        // copy and this device did not hear of it yet: asked before anything is removed for it
        let unlisted = !fresh && heads.contains { $0.sv > 0 && gone[$0.id] == nil && catalogue.lacks($0.id) && !ended($0) }
        var asked = false
        if unlisted { asked = (try? await vault.greet(again: true)) ?? false }
        if asked, vault.notesBehind { return try await once() }

        // The blobs of what goes, as they are before the list says so: a device that puts an ended note again does it
        // after. With them those of notes that were removed, which a sync before this one, or another device's, left behind
        let inVault = leaves.isEmpty ? [] : try? await vault.blobs(prefix: "ai/")
        if inVault == nil {
            // Not to be had: what ended goes at the next sync, and of what was removed the tombstone stays
            for id in ending.keys {
                gone[id] = nil
                ends[id] = nil
            }
        }
        var left = await local.leftBlobs()
        let going = (inVault ?? []).filter { ends[NoteSync.note(ofBlob: $0.name)] != nil || over(NoteSync.note(ofBlob: $0.name)) }
        if !going.isEmpty {
            for (name, rev) in going { left[name] = rev }
            await local.keepLeftBlobs(left)
        }

        var removed: [NoteHead] = []
        let listedNow = catalogue.notes.keys.filter { !leaves.contains($0) }
        var notes = listedNow.count
        var used = listedNow.compactMap { catalogue.head($0)?.size }.reduce(0, +)

        func upload(_ head: NoteHead, _ joined: NoteHead, _ content: NoteContent) async throws {
            for (name, value) in content.blobs(head.id) {
                // One that a restore took from the vault is put, asked for and put again
                calls += catalogue.notes[head.id] == nil && vault.seen(name) > 0 ? 3 : 1
                try await vault.write(name, NotesVaultFormat.padded(value))
            }
            var listed = joined
            listed.size = content.size
            put[head.id] = listed.listed(size: content.size)
            settle.append(NoteSettle(id: head.id, seen: head.cv, sv: head.cv, sq: false))
        }

        func download(_ note: NoteHead, _ joined: NoteHead) async throws {
            let (content, missing, blobs) = try await fetchContent(note, held: mine[note.id] != nil)
            calls += blobs
            guard !missing else { return }
            var kept = joined
            kept.sv = note.cv
            kept.sq = false
            kept.size = 0
            try await local.keepFromVault(kept, content)
        }

        // A summary past its own end, here for the transcript that is kept
        func carried(_ head: NoteHead) -> Bool { head.from != nil && !head.lasts(at) }
        for head in heads.sorted(by: { carried($0) == carried($1) ? $0.made > $1.made : carried($1) }) {
            do {
                let there = leaves.contains(head.id) ? nil : catalogue.head(head.id)
                let back = ended(head) && standing(head)
                if over(head.id) || leaves.contains(head.id) || (!back && catalogue.lacks(head.id) && (ended(head) || (head.sv > 0 && asked))) {
                    removed.append(head)
                    continue
                }
                // Listed by a head this device cannot read, or asked in vain: left as it is, for a later sync
                if there == nil, catalogue.notes[head.id] != nil || (head.sv > 0 && !fresh && !back) { continue }
                if goes(head) || head.open { continue }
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
                if there == nil, carried(head), let from = head.from, put[from] == nil, catalogue.notes[from] == nil {
                    // Its transcript is past the share: so is it
                    let past = mine[from]?.sq == true || settle.contains { $0.id == from && $0.sq == true }
                    if past, !head.sq { settle.append(NoteSettle(id: head.id, seen: head.cv, sq: true)) }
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
            guard mine[id] == nil, !leaves.contains(id) else { return nil }
            return catalogue.head(id)
        }.sorted { ($0.kind == .transcript ? 0 : 1, -$0.made, $0.id) < ($1.kind == .transcript ? 0 : 1, -$1.made, $1.id) }
        for note in only where calls < limits.calls {
            guard await local.takes(note) else { continue }
            try? await download(note, note)
        }

        if !removed.isEmpty { await local.removeFromVault(removed) }

        var written = catalogue
        let apply = { (current: JSON?) -> JSON in
            var next = NotesCatalogue(current?["v"])
            next.gone.merge(stayGone) { theirs, _ in theirs }
            for (id, when) in gone {
                next.notes[id] = nil
                next.gone[id] = when
            }
            // Kept meanwhile on another device, and a summary with its transcript
            let kept = ends.compactMap { id, keptAt -> NoteHead? in
                next.head(id).flatMap { $0.kept && $0.keptAt > keptAt && $0.lasts(at) ? $0 : nil }
            }
            for (id, keptAt) in ends {
                if kept.contains(where: { $0.id == id }) { continue }
                if let other = next.head(id), let from = other.from, ends[from] == nil || kept.contains(where: { $0.id == from }),
                   let carrier = next.head(from), carrier.kept, other.lasts(at, beside: carrier) { continue }
                next.notes[id] = nil
                next.gone[NotesCatalogue.endName(id, keptAt: keptAt)] = at
            }
            let over = NotesCatalogue.ends(next.gone)
            for (id, note) in put {
                // A note another device listed gone is never listed again; one it ended since this sync began has
                // lost its blobs, and is put again by the next
                if next.gone[id] != nil || (catalogue.notes[id] != nil && next.notes[id] == nil && over[id] != nil) { continue }
                guard let other = next.head(id), let ours = NoteHead(listed: note, id: id) else {
                    next.notes[id] = note
                    continue
                }
                next.notes[id] = NoteHead.join(ours, other).listed(size: other.cv > ours.cv ? other.size : ours.size)
            }
            next.removalsOutlastEnds()
            let latest = next.gone.filter { $0.value + NotesVaultFormat.goneMs > at }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(NotesVaultFormat.goneMax)
            next.gone = Dictionary(uniqueKeysWithValues: latest.map { ($0.key, $0.value) })
            written = next
            return NotesVaultFormat.padded(next.json)
        }
        let dropped = leaves.filter { catalogue.notes[$0] != nil }
        if !put.isEmpty || !dropped.isEmpty || old || (stayGone.keys + tombs).contains(where: { catalogue.gone[$0] == nil }) {
            try await vault.write(NotesVaultFormat.list, apply(read), merge: { current, _ in apply(current) })
        }
        if written.gone != were { await local.keepGone(written.gone) }
        // Only now, the catalogue listing them: the notes put are marked so
        await local.settle(settle)
        // Listed as this sync began, and neither listed nor removed in what it wrote over: the list went back meanwhile
        let vanished = await local.heads().filter { $0.sv > 0 && catalogue.notes[$0.id] != nil && !leaves.contains($0.id) && written.lacks($0.id) }
        await local.settle(vanished.map { NoteSettle(id: $0.id, seen: $0.cv, sv: 0) })
        if inVault != nil { await local.buried(tombs) }
        let cleared = await clear(left, written)
        return calls < limits.calls && vanished.isEmpty && inVault != nil && cleared
    }

    /// The note a blob is of.
    private static func note(ofBlob name: String) -> String {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count > 1 ? String(parts[1]) : ""
    }

    /// Deletes blobs of notes that went, as many as a sync may; what the directory refuses for now, and the rest,
    /// stay noted. A note listed again since keeps its blobs. Whether none is left.
    private func clear(_ blobs: [String: Int], _ list: NotesCatalogue) async -> Bool {
        var left = blobs
        var calls = 0
        for (name, rev) in blobs.sorted(by: { $0.key < $1.key }) {
            if list.notes[NoteSync.note(ofBlob: name)] == nil {
                guard calls < limits.calls else { break }
                calls += 1
                do { try await vault.removeAll(prefix: name, blobs: [(name, rev)]) } catch { break }
            }
            left[name] = nil
        }
        await local.keepLeftBlobs(left)
        return left.isEmpty
    }

    /// The notes marked as put that a fresh catalogue does not have, marked as not put. Read again to see that
    /// it is so: one changed meanwhile, or a file that could not be written, would keep its mark, and the next
    /// sync would take the note for one removed elsewhere.
    private func markLacking(_ catalogue: NotesCatalogue) async throws {
        for _ in 0..<3 {
            let lacking = await local.heads().filter { $0.sv > 0 && catalogue.lacks($0.id) }
            if lacking.isEmpty { return }
            await local.settle(lacking.map { NoteSettle(id: $0.id, seen: $0.cv, sv: 0) })
        }
        guard await local.heads().allSatisfy({ $0.sv == 0 || !catalogue.lacks($0.id) }) else { throw VaultFailure.unreadable }
    }

    /// The notes of a catalogue that ended at a time: by their own end, or, for a summary that is not
    /// kept, by its transcript's (ended, or gone; one that is kept carries it past its thirty days). A note
    /// this device holds ends as both know it (`heads`, joined; `goes`: whether its end came): a list that is older, or that has not heard yet, may not know that the person keeps it. With each, its last choice to
    /// keep it or not, or nil where it ended for good: a disappearing time holds for a kept note too, and a
    /// summary goes with a transcript that was removed. `left`: whether a transcript that is not listed ended,
    /// and is not put again here.
    private func endedIn(_ catalogue: NotesCatalogue, _ heads: [NoteHead], _ gone: [String: Double], left: (String) -> Bool,
                         goes: (NoteHead) -> Bool, _ at: Double) -> [String: Double?] {
        var ended: [String: Double?] = [:]
        for note in heads where goes(note) { ended.updateValue(note.cap.map { $0 <= at } == true ? nil : note.keptAt, forKey: note.id) }
        for note in heads {
            guard let from = note.from, !note.kept else { continue }
            if gone[from] != nil || catalogue.gone[from] != nil || ended[from] == .some(nil) {
                ended.updateValue(nil, forKey: note.id)
            } else if ended[note.id] == nil, ended[from] != nil || (catalogue.notes[from] == nil && left(from)) {
                ended.updateValue(note.keptAt, forKey: note.id)
            }
        }
        return ended
    }

    /// A note's content from the vault; `missing` when a blob of it is not there (another device removed
    /// it meanwhile), or, for a note this device holds, is older than the one it saw; the blobs it asked for.
    private func fetchContent(_ note: NoteHead, held: Bool) async throws -> (NoteContent, Bool, Int) {
        func read(_ name: String) async throws -> JSON? {
            let (value, old) = try await vault.readAs(name)
            return held && old ? nil : value?["v"]
        }
        if note.kind == .summary {
            let body = try await read(NotesVaultFormat.bodyName(note.id))
            return (.body(body ?? .null), body == nil, 1)
        }
        // Up to the first chunk missing (another device removed the note meanwhile, or a head that says
        // more lines than there are), never more than the store's lines
        var chunks: [JSON] = []
        var k = 0
        while k * NotesVaultFormat.chunkLines < max(1, min(note.lines, NotesVaultFormat.maxLines)) {
            k += 1
            guard let chunk = try await read(NotesVaultFormat.chunkName(note.id, k - 1)) else { return (.chunks(chunks), true, k) }
            chunks.append(chunk)
        }
        return (.chunks(chunks), false, k)
    }
}
