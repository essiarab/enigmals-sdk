import Foundation
import EnigmaLSCore

/// The phone's transcripts as the vault's notes (on-device-ai.md 22.3), in the web's formats, so that
/// a transcript kept on the iPhone is read on the person's laptop and one kept there is read here:
///
/// - a transcript is a note `transcript` of `{ kind: 'call', id: <call id> }`, its lines in chunks of
///   200 `{ at, who, text, lang?, n }` (`who` the speaker's id, the person's own for this side's lines;
///   `at` never older than the line before, as the web keeps them), chunk 0 with its `meta`:
///   `{ kind: 'call-transcript', v: 1, by, call: 'pair', consentLines: true, consent: [{ at, who, event }],
///   peer: { id, name }, context? }` (web/ai/src/call.ts's, with the other person and the host's context,
///   which the phone's screen shows);
/// - its summary is a note `summary` of the same call, `from` the transcript, its body the summary's
///   object (7.4); the phone holds one summary a transcript, the newest.
///
/// A note made on another device is kept as a transcript of this store with its `of` and `meta` as
/// they came, so that it goes back to the vault as it was. The phone takes transcripts (a room's too),
/// and the summaries of the transcripts it holds; a chat's summary, or one whose transcript it does not
/// hold, stays in the vault for the person's other devices.
///
/// Every change is made on the store's queue (the main queue: the kit's and the call engine's), against
/// the transcript as it is then.
public final class PhoneNotes: NoteSyncLocal {
    private let store: TranscriptStore
    /// The person's own id: their lines' and consent's `who`.
    private let me: String
    private let now: () -> Double
    private let main: (@escaping () -> Void) -> Void
    /// The disappearing time of the conversation a call belongs to (ms), as the kit's configuration says.
    private let disappearing: (String) -> Double?
    /// A person's name for the phone's screen, as the app knows it.
    private let personName: (String) -> String?
    /// Transcripts here changed by the vault (taken, removed), on the main queue.
    var changed: () -> Void = {}
    /// Stopped (signed out, the device removed): a sync still on its way writes nothing more here.
    /// Set and read on the main queue.
    var closed = false

    public init(store: TranscriptStore, me: String, now: @escaping () -> Double,
                main: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                disappearing: @escaping (String) -> Double? = { _ in nil }, personName: @escaping (String) -> String? = { _ in nil }) {
        self.store = store
        self.me = me
        self.now = now
        self.main = main
        self.disappearing = disappearing
        self.personName = personName
    }

    private func onMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in main { continuation.resume(returning: work()) } }
    }

    // MARK: - Heads

    /// The transcript's note head.
    func head(_ transcript: StoredTranscript, at: Double) -> NoteHead {
        let last = Self.times(transcript.lines.map(\.at), from: transcript.call.startedAt).last ?? transcript.call.startedAt
        let open = transcript.endedAt == nil && max(last, transcript.call.startedAt) + NotesVaultFormat.staleMs > at
        return NoteHead(id: transcript.id, kind: .transcript, of: of(transcript), made: transcript.call.startedAt, kept: transcript.pinned,
                        keptAt: transcript.vault.keptAt, cap: transcript.disappearsAt, lines: transcript.lines.count, parts: 0,
                        open: open, last: last, cv: transcript.vault.cv,
                        sv: transcript.vault.sv, sq: transcript.vault.sq)
    }

    /// Its summary's note head, if it has one.
    func summaryHead(_ transcript: StoredTranscript) -> NoteHead? {
        guard let summary = transcript.summary, let mark = transcript.vault.summary else { return nil }
        return NoteHead(id: mark.id ?? summary.id, kind: .summary, of: mark.of ?? of(transcript), from: transcript.id, made: mark.made, kept: mark.kept,
                        keptAt: mark.keptAt, cap: mark.cap, lines: 0, parts: partsOfBody(summary.json), open: false, last: mark.made,
                        cv: mark.cv, sv: mark.sv, sq: mark.sq)
    }

    private func of(_ transcript: StoredTranscript) -> JSON {
        transcript.vault.of ?? .object(["kind": "call", "id": .string(transcript.call.callId)])
    }

    /// Times never older than the one before (from `start`), as the web's notes keep a transcript's lines.
    static func times(_ times: [Double], from start: Double) -> [Double] {
        var last = start
        return times.map { at in
            last = max(last, at)
            return last
        }
    }

    // MARK: - Content

    /// A transcript's chunks as the web's notes store keeps them.
    func chunks(_ transcript: StoredTranscript) -> [JSON] {
        let times = Self.times(transcript.lines.map(\.at), from: transcript.call.startedAt)
        let lines: [JSON] = transcript.lines.enumerated().map { index, line in
            .fields([("at", .number(times[index])), ("who", .string(line.person ?? me)), ("text", .string(line.text)),
                     ("lang", line.lang.map(JSON.string)), ("n", .number(Double(index)))])
        }
        var chunks: [JSON] = []
        var start = 0
        repeat {
            let slice = Array(lines[start..<min(lines.count, start + NotesVaultFormat.chunkLines)])
            chunks.append(.fields([("lines", .array(slice)), ("meta", start == 0 ? meta(transcript) : nil)]))
            start += NotesVaultFormat.chunkLines
        } while start < lines.count
        return chunks
    }

    /// The transcript's meta: as it came from another device, else the web's record of a call's consent.
    func meta(_ transcript: StoredTranscript) -> JSON? {
        if transcript.vault.of != nil { return transcript.vault.meta }
        var fields: [(String, JSON?)] = [
            ("kind", "call-transcript"), ("v", 1), ("by", .string(me)), ("call", "pair"), ("consentLines", true),
            ("consent", .array(transcript.consent.map { entry in
                .object(["at": .number(entry.at), "who": .string(entry.person ?? me), "event": .string(entry.what.rawValue)])
            })),
            ("peer", .object(["id": .string(transcript.call.peerId), "name": .string(transcript.call.peerName)]))
        ]
        // The host's context when it is small (the meta is at most 8 KiB in all)
        if let context = transcript.call.context, NotesVaultFormat.size(context) <= 2048 { fields.append(("context", context)) }
        return .fields(fields)
    }

    /// A transcript of this store from a note of the vault (made on another device).
    func transcript(_ head: NoteHead, _ chunks: [JSON]) -> StoredTranscript? {
        let meta = chunks.first?["meta"]
        let lines = chunks.flatMap { $0["lines"]?.array ?? [] }
            .sorted { ($0["n"]?.number ?? 0) < ($1["n"]?.number ?? 0) }
        let peer = meta?["peer"]
        let whos = lines.compactMap { $0["who"]?.string } + (meta?["consent"]?.array ?? []).compactMap { $0["who"]?.string }
        let peerId = peer?["id"]?.string ?? whos.first { $0 != me } ?? ""
        let peerName = peer?["name"]?.string ?? personName(peerId) ?? ""
        let callId = head.of["id"]?.string ?? head.id
        var transcript = StoredTranscript(id: head.id, call: TranscriptCall(callId: callId, peerId: peerId, peerName: peerName,
                                                                            context: meta?["context"], startedAt: head.made))
        transcript.consent = (meta?["consent"]?.array ?? []).compactMap { entry in
            guard let what = entry["event"]?.string.flatMap(ConsentEntry.What.init(rawValue:)), let at = entry["at"]?.number,
                  let who = entry["who"]?.string else { return nil }
            return ConsentEntry(person: who == me ? nil : who, what: what, at: at)
        }
        transcript.lines = lines.compactMap { line in
            guard let at = line["at"]?.number, let text = line["text"]?.string, let who = line["who"]?.string else { return nil }
            let name = who == me ? "" : who == peerId ? peerName : personName(who) ?? who
            return TranscriptLine(at: at, person: who == me ? nil : who, name: name, text: text, lang: line["lang"]?.string)
        }
        transcript.endedAt = head.last
        transcript.vault.of = head.of
        transcript.vault.meta = meta
        return transcript
    }

    // MARK: - NoteSyncLocal

    public func heads() async -> [NoteHead] {
        await onMain {
            let at = self.now()
            return self.store.list().flatMap { transcript in [self.head(transcript, at: at)] + (self.summaryHead(transcript).map { [$0] } ?? []) }
        }
    }

    public func content(_ head: NoteHead) async throws -> NoteContent {
        let found: NoteContent? = await onMain { () -> NoteContent? in
            switch head.kind {
            case .transcript:
                guard let transcript = self.store.read(head.id) else { return nil }
                return NoteContent.chunks(self.chunks(transcript))
            case .summary:
                guard let from = head.from, let transcript = self.store.read(from), let summary = transcript.summary,
                      transcript.summaryNoteId == head.id else { return nil }
                return NoteContent.body(summary.json)
            }
        }
        guard let found else { throw VaultFailure.unreadable }
        return found
    }

    public func takes(_ head: NoteHead) async -> Bool {
        switch head.kind {
        // A transcript of an id this store can keep (never one that would fall onto another's file)
        case .transcript:
            guard TranscriptStore.fileName(head.id) != nil else { return false }
            return await onMain { self.cap(nil, callId: head.of["id"]?.string ?? head.id, made: head.made).map { $0 > self.now() } ?? true }
        case .summary:
            // Beside a transcript held here, newer than the summary it has, which the vault holds (one
            // that never reached it, past the share or not yet put, is never replaced)
            return await onMain {
                guard let from = head.from, let transcript = self.store.read(from),
                      self.cap(nil, callId: transcript.call.callId, made: head.made).map({ $0 > self.now() }) ?? true else { return false }
                guard let mark = transcript.vault.summary, transcript.summary != nil else { return true }
                return head.made > mark.made && mark.sv > 0
            }
        }
    }

    /// The earliest of the caps: the vault's, this device's, and this device's disappearing time for
    /// the call's conversation.
    private func cap(_ caps: Double?..., callId: String, made: Double) -> Double? {
        (caps + [disappearing(callId).map { made + $0 }]).compactMap { $0 }.min()
    }

    public func keepFromVault(_ head: NoteHead, _ content: NoteContent) async throws {
        let kept: Bool = await onMain {
            guard !self.closed else { return true }
            switch (head.kind, content) {
            case (.transcript, .chunks(let chunks)):
                let before = self.store.read(head.id)
                let newer = before == nil || head.cv > before!.vault.cv
                let keep = before.map { $0.vault.keptAt > head.keptAt } == true ? (before!.pinned, before!.vault.keptAt) : (head.kept, head.keptAt)
                guard var next = newer ? self.transcript(head, chunks) : before else { return false }
                if newer, let before {
                    next.summary = before.summary
                    next.vault.summary = before.vault.summary
                }
                next.pinned = keep.0
                next.vault.keptAt = keep.1
                next.disappearsAt = self.cap(head.cap, before?.disappearsAt, callId: next.call.callId, made: head.made)
                next.vault.cv = newer ? head.cv : next.vault.cv
                next.vault.sv = newer ? head.sv : next.vault.sv
                next.vault.sq = false
                return (try? self.store.write(next)) != nil
            case (.summary, .body(let body)):
                guard let from = head.from, var transcript = self.store.read(from), let summary = Summary(json: body) else { return false }
                let before = transcript.summaryNoteId == head.id ? transcript.vault.summary : nil
                // Another summary of the phone's that the vault does not hold stays
                if before == nil, transcript.summary != nil, (transcript.vault.summary?.sv ?? 0) == 0 { return true }
                let newer = before == nil || head.cv > before!.cv
                var mark = before ?? .init(made: head.made, cap: nil)
                if newer {
                    // Another summary of the phone's goes from here only (another device may hold it)
                    transcript.summary = summary
                    mark.id = summary.id == head.id ? nil : head.id
                    mark.of = head.of
                    mark.made = head.made
                    mark.cv = head.cv
                    mark.sv = head.sv
                }
                if let before, before.keptAt > head.keptAt {
                    mark.kept = before.kept
                    mark.keptAt = before.keptAt
                } else {
                    mark.kept = head.kept
                    mark.keptAt = head.keptAt
                }
                mark.cap = self.cap(head.cap, before?.cap, callId: transcript.call.callId, made: head.made)
                mark.sq = false
                transcript.vault.summary = mark
                return (try? self.store.write(transcript)) != nil
            default:
                return false
            }
        }
        if !kept { throw VaultFailure.unreadable }
        main { self.changed() }
    }

    public func removeFromVault(_ heads: [NoteHead]) async {
        await onMain {
            guard !self.closed else { return }
            // One the person chose to keep since the sync read it stays, and its summary, as not in the vault: the
            // next sync sees whether it may be put again
            var chosen: Set<String> = []
            for head in heads where head.kind == .transcript {
                guard var transcript = self.store.read(head.id), transcript.vault.keptAt > head.keptAt else { continue }
                chosen.insert(head.id)
                transcript.vault.sv = 0
                try? self.store.write(transcript)
            }
            for head in heads {
                switch head.kind {
                case .transcript:
                    if !chosen.contains(head.id) { self.store.delete(head.id) }
                case .summary:
                    guard let from = head.from, var transcript = self.store.read(from), transcript.summaryNoteId == head.id else { continue }
                    if chosen.contains(from) || transcript.vault.summary.map({ $0.keptAt > head.keptAt }) == true {
                        transcript.vault.summary?.sv = 0
                        try? self.store.write(transcript)
                        continue
                    }
                    transcript.summary = nil
                    transcript.vault.summary = nil
                    try? self.store.write(transcript)
                }
            }
            self.changed()
        }
    }

    public func settle(_ changes: [NoteSettle]) async {
        guard !changes.isEmpty else { return }
        await onMain {
            guard !self.closed else { return }
            let all = self.store.list()
            let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let bySummary = Dictionary(all.compactMap { transcript in transcript.summaryNoteId.map { ($0, transcript.id) } },
                                       uniquingKeysWith: { first, _ in first })
            var touched: [String: StoredTranscript] = [:]
            for change in changes {
                if let id = byId[change.id]?.id {
                    var transcript = touched[id] ?? byId[id]!
                    if let keptAt = change.keptAt, keptAt > transcript.vault.keptAt {
                        transcript.pinned = change.kept ?? transcript.pinned
                        transcript.vault.keptAt = keptAt
                    }
                    if case .some(.some(let cap)) = change.cap { transcript.disappearsAt = min(transcript.disappearsAt ?? cap, cap) }
                    if let sv = change.sv, transcript.vault.cv == change.seen { transcript.vault.sv = sv }
                    if let sq = change.sq { transcript.vault.sq = sq }
                    touched[id] = transcript
                } else if let id = bySummary[change.id] {
                    var transcript = touched[id] ?? byId[id]!
                    guard var mark = transcript.vault.summary else { continue }
                    if let keptAt = change.keptAt, keptAt > mark.keptAt {
                        mark.kept = change.kept ?? mark.kept
                        mark.keptAt = keptAt
                    }
                    if case .some(.some(let cap)) = change.cap { mark.cap = min(mark.cap ?? cap, cap) }
                    if let sv = change.sv, mark.cv == change.seen { mark.sv = sv }
                    if let sq = change.sq { mark.sq = sq }
                    transcript.vault.summary = mark
                    touched[id] = transcript
                }
            }
            for (id, transcript) in touched where transcript != byId[id] { try? self.store.write(transcript) }
        }
    }

    public func tombs() async -> [String] { store.vaultState.tombIds() }

    public func buried(_ ids: [String]) async { store.vaultState.buried(ids) }

    public func wereGone() async -> [String: Double] { store.vaultState.wereGone() }

    public func keepGone(_ gone: [String: Double]) async {
        await onMain { if !self.closed { self.store.vaultState.keepGone(gone) } }
    }

    public func leftBlobs() async -> [String: Int] { store.vaultState.leftBlobs() }

    public func keepLeftBlobs(_ blobs: [String: Int]) async {
        await onMain { if !self.closed { self.store.vaultState.keepLeftBlobs(blobs) } }
    }

    /// Every note's vault marks set back (another backup key: a new vault, in which nothing is put
    /// yet); false when one could not be written (the reset is tried again before the next sync).
    func forgetMarks() async -> Bool {
        await onMain {
            guard !self.closed else { return false }
            var all = true
            for var transcript in self.store.list() where transcript.vault.sv > 0 || transcript.vault.sq
                || (transcript.vault.summary.map { $0.sv > 0 || $0.sq } ?? false) {
                transcript.vault.sv = 0
                transcript.vault.sq = false
                transcript.vault.summary?.sv = 0
                transcript.vault.summary?.sq = false
                if (try? self.store.write(transcript)) == nil { all = false }
            }
            return all
        }
    }
}
