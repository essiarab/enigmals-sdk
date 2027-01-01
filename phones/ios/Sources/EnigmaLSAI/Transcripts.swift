import Foundation
import EnigmaLSCore

/// A call's transcript kept on this device (on-device-ai.md 6, 9.2): its head (who asked, who allowed,
/// when), its lines, the summary made from it, and how long it stays.
public struct StoredTranscript: Equatable, Sendable {
    public var id: String
    public var call: TranscriptCall
    public var consent: [ConsentEntry]
    public var lines: [TranscriptLine]
    public var endedAt: Double?
    /// Kept by the person: no 30-day end (the conversation's disappearing time still holds).
    public var pinned: Bool
    /// The conversation's disappearing-message end, when the call belongs to one and it is earlier.
    public var disappearsAt: Double?
    public var summary: Summary?
    /// What the person's vault knows of it and of its summary (on-device-ai.md 22.3).
    public var vault = VaultMarks()

    /// Its summary's note id in the vault, if it has a summary.
    public var summaryNoteId: String? {
        summary.map { vault.summary?.id ?? $0.id }
    }

    public init(id: String, call: TranscriptCall) {
        self.id = id
        self.call = call
        consent = []
        lines = []
        pinned = false
    }

    /// A transcript's and its summary's marks as the web's notes store keeps a note's head (notes.js):
    /// when the person last kept or let go (`keptAt`: the later keep wins on every device), the content
    /// version `cv` (raised by each change of the lines, the consent record or the end), `sv` (the `cv`
    /// the vault holds, 0: not there), `sq` (past the vault's share: kept here only). A transcript made
    /// on another device keeps its `of` and `meta` as it was made there.
    public struct VaultMarks: Equatable, Sendable {
        public var keptAt: Double = 0
        public var cv = 1
        public var sv = 0
        public var sq = false
        public var of: JSON?
        public var meta: JSON?
        public var summary: SummaryMarks?

        public init() {}

        /// The summary beside the transcript, as a note of its own in the vault: its note's id is the
        /// summary's own for one made here, the note's for one made on another device (`id`).
        public struct SummaryMarks: Equatable, Sendable {
            public var id: String?
            /// What it is of, for one made on another device (it may name a conversation its transcript does not).
            public var of: JSON?
            public var made: Double
            public var kept = false
            public var keptAt: Double = 0
            public var cap: Double?
            public var cv = 1
            public var sv = 0
            public var sq = false

            public init(made: Double, cap: Double?) {
                self.made = made
                self.cap = cap
            }
        }

        var json: JSON {
            .fields([("keptAt", .number(keptAt)), ("cv", .number(Double(cv))), ("sv", .number(Double(sv))), ("sq", .bool(sq)),
                     ("of", of), ("meta", meta),
                     ("summary", summary.map { mark in
                         .fields([("id", mark.id.map(JSON.string)), ("of", mark.of), ("made", .number(mark.made)), ("kept", .bool(mark.kept)), ("keptAt", .number(mark.keptAt)),
                                  ("cap", mark.cap.map(JSON.number)), ("cv", .number(Double(mark.cv))), ("sv", .number(Double(mark.sv))),
                                  ("sq", .bool(mark.sq))])
                     })])
        }

        init(json: JSON?) {
            guard let json else { return }
            keptAt = json["keptAt"]?.number ?? 0
            cv = NoteHead.whole(json["cv"], in: 0...NoteHead.safeInteger) ?? 1
            sv = NoteHead.whole(json["sv"], in: 0...NoteHead.safeInteger) ?? 0
            sq = json["sq"]?.bool ?? false
            of = json["of"]
            meta = json["meta"]
            if let mark = json["summary"], let made = mark["made"]?.number {
                var summary = SummaryMarks(made: made, cap: mark["cap"]?.number)
                summary.kept = mark["kept"]?.bool ?? false
                summary.keptAt = mark["keptAt"]?.number ?? 0
                summary.cv = NoteHead.whole(mark["cv"], in: 0...NoteHead.safeInteger) ?? 1
                summary.sv = NoteHead.whole(mark["sv"], in: 0...NoteHead.safeInteger) ?? 0
                summary.sq = mark["sq"]?.bool ?? false
                summary.id = mark["id"]?.string
                summary.of = mark["of"]
                self.summary = summary
            }
        }
    }

    /// The owner's answer 8: 30 days unless kept or deleted earlier, never longer than the
    /// conversation's disappearing-message time.
    public static let keepMs: Double = 30 * 24 * 3_600_000

    /// When it goes, or nil: kept by the person and no disappearing time.
    public var endsAt: Double? {
        let own = pinned ? nil : call.startedAt + StoredTranscript.keepMs
        switch (own, disappearsAt) {
        case let (own?, disappears?): return min(own, disappears)
        case let (own?, nil): return own
        case let (nil, disappears?): return disappears
        case (nil, nil): return nil
        }
    }

    // MARK: - Its stored form (sealed under the device's key; mirrors the web's notes once they land)

    public var json: JSON {
        .fields([
            ("v", 1), ("id", .string(id)),
            ("call", .fields([("callId", .string(call.callId)), ("peerId", .string(call.peerId)), ("peerName", .string(call.peerName)),
                              ("context", call.context), ("startedAt", .number(call.startedAt))])),
            ("consent", .array(consent.map { entry in
                .fields([("person", entry.person.map(JSON.string)), ("what", .string(entry.what.rawValue)), ("at", .number(entry.at))])
            })),
            ("lines", .array(lines.map { line in
                .fields([("at", .number(line.at)), ("person", line.person.map(JSON.string)), ("name", .string(line.name)),
                         ("text", .string(line.text)), ("lang", line.lang.map(JSON.string))])
            })),
            ("endedAt", endedAt.map(JSON.number)), ("pinned", .bool(pinned)), ("disappearsAt", disappearsAt.map(JSON.number)),
            ("summary", summary?.json), ("vault", vault.json)
        ])
    }

    public init?(json: JSON) {
        guard json["v"]?.number == 1, let id = json["id"]?.string, let call = json["call"], let callId = call["callId"]?.string,
              let peerId = call["peerId"]?.string, let startedAt = call["startedAt"]?.number else { return nil }
        let context = call["context"]
        self.init(id: id, call: TranscriptCall(callId: callId, peerId: peerId, peerName: call["peerName"]?.string ?? "",
                                               context: context == .null ? nil : context, startedAt: startedAt))
        consent = (json["consent"]?.array ?? []).compactMap { entry in
            guard let what = entry["what"]?.string.flatMap(ConsentEntry.What.init(rawValue:)), let at = entry["at"]?.number else { return nil }
            return ConsentEntry(person: entry["person"]?.string, what: what, at: at)
        }
        lines = (json["lines"]?.array ?? []).compactMap { line in
            guard let at = line["at"]?.number, let text = line["text"]?.string else { return nil }
            return TranscriptLine(at: at, person: line["person"]?.string, name: line["name"]?.string ?? "", text: text, lang: line["lang"]?.string)
        }
        endedAt = json["endedAt"]?.number
        pinned = json["pinned"]?.bool ?? false
        disappearsAt = json["disappearsAt"]?.number
        summary = json["summary"].flatMap(Summary.init(json:))
        vault = VaultMarks(json: json["vault"])
        // A summary kept before the vault's marks: a note of its own from now on
        if let summary, vault.summary == nil { vault.summary = .init(made: summary.at, cap: disappearsAt) }
    }

    /// The transcript as a file the person takes away (`text` or `json`): the head first, and the mark
    /// that a machine made it (7.4; the AI Act's Article 50(2)).
    public func export(_ kind: ExportKind, names: (String?) -> String) -> Data {
        switch kind {
        case .json:
            var object = json.object ?? [:]
            object["madeBy"] = ["ai": true, "kind": "transcript"]
            // The vault's marks are this device's, never the person's file's
            object["vault"] = nil
            return Data(JSON.object(object).serialized().utf8)
        case .text:
            // Consent lines marked as such (`# consent`), never read as speech
            var out = "# made-by: machine (automatic transcript, may contain errors)\n"
            for line in lines {
                let when = Self.time(line.at)
                let who = AILine.oneLine(line.person == nil ? names(nil) : line.name)
                if line.lang == AILine.consentLang {
                    out += "# consent [\(when)] \(who): \(line.text.dropFirst(AILine.consentPrefix.count))\n"
                } else {
                    // One line of the file a line, whatever it holds (no line forged inside another)
                    out += "[\(when)] \(who): \(AILine.oneLine(line.text))\n"
                }
            }
            return Data(out.utf8)
        }
    }

    public enum ExportKind: String, Sendable { case text, json }

    static func time(_ ms: Double) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
}

/// Seals what the store writes under a key that never leaves the device (9.1): AES-GCM with a key in
/// the Keychain on the phone (`KeychainSealer`), the transcript's id as associated data (a sealed file
/// renamed to another id does not open); the tests' fake.
public protocol AISealer: AnyObject {
    func seal(_ data: Data, for id: String) throws -> Data
    func open(_ data: Data, for id: String) throws -> Data
    /// Forgets the key: every sealed file is unreadable from then on.
    func forget()
}

/// The transcripts this device keeps (9.2): one sealed file each, in the app's support folder outside
/// its backups. Read, listed, exported, kept, deleted by the person; swept when their time ends. With
/// them, sealed the same way, the vault's state (`vault.state`): the notes removed here that the
/// person's vault has still to drop (tombstones), and what this device saw of each vault name.
public final class TranscriptStore {
    public let folder: URL
    private let sealer: AISealer
    private let now: () -> Double
    private let files = FileManager.default
    /// The vault's state: its tombstones and its memory (`VaultMemory`)
    public private(set) lazy var vaultState = NotesVaultState(folder: folder, sealer: sealer)

    public init(folder: URL, sealer: AISealer, now: @escaping () -> Double) {
        self.folder = folder
        self.sealer = sealer
        self.now = now
    }

    /// A transcript's file; nil for an id that is not one (never a file of another).
    private func url(_ id: String) -> URL? { Self.fileName(id).map { folder.appendingPathComponent("\($0).sealed") } }

    public enum StoreError: Error { case invalidId }

    /// A transcript's file name: its id as the phone makes them (a UUID in lower case), else, for a
    /// note made on another device (base64url: both cases, which a Mac's or an iPhone's file system may
    /// not tell apart), `n-` and its hex. nil for an id that is not one.
    static func fileName(_ id: String) -> String? {
        guard id.range(of: #"^[A-Za-z0-9_-]{1,100}$"#, options: .regularExpression) != nil else { return nil }
        if ModelAddress.validName(id), !id.hasPrefix("n-") { return id }
        return "n-" + Data(id.utf8).map { String(format: "%02x", $0) }.joined()
    }

    /// The id a file name holds (`fileName`'s inverse), or nil.
    static func id(ofFile base: String) -> String? {
        if base.hasPrefix("n-") {
            let hex = Array(base.dropFirst(2))
            guard hex.count.isMultiple(of: 2) else { return nil }
            let bytes = stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(String(hex[$0..<$0 + 2]), radix: 16) }
            guard bytes.count == hex.count / 2, let id = String(bytes: bytes, encoding: .utf8), fileName(id) == base else { return nil }
            return id
        }
        return fileName(base) == base ? base : nil
    }

    public func write(_ transcript: StoredTranscript) throws {
        guard let target = url(transcript.id) else { throw StoreError.invalidId }
        try Self.writeSealed(Data(transcript.json.serialized().utf8), id: transcript.id, to: target, folder: folder, sealer: sealer)
    }

    fileprivate static func writeSealed(_ data: Data, id: String, to target: URL, folder: URL, sealer: AISealer) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The folder itself out of the backups (an atomic write makes a new file each time)
        excludeFromBackup(folder)
        let sealed = try sealer.seal(data, for: id)
        #if canImport(Darwin)
        try sealed.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try sealed.write(to: target, options: .atomic)
        #endif
        excludeFromBackup(target)
    }

    fileprivate static func readSealed(id: String, at source: URL, sealer: AISealer) -> Data? {
        guard let data = try? Data(contentsOf: source) else { return nil }
        return try? sealer.open(data, for: id)
    }

    private static func excludeFromBackup(_ url: URL) {
        #if canImport(Darwin)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        #endif
    }

    /// A transcript still in its time; one whose time ended is deleted, never read (the review's I-3).
    public func read(_ id: String) -> StoredTranscript? {
        guard let source = url(id), let open = Self.readSealed(id: id, at: source, sealer: sealer),
              let json = JSON.parse(open), let transcript = StoredTranscript(json: json), transcript.id == id else { return nil }
        if let end = transcript.endsAt, end <= now() {
            // At its end, no removal: another device may have kept it (on-device-ai.md 22.3)
            tellEnd(of: transcript)
            delete(id)
            return nil
        }
        return transcript
    }

    /// At its end: where the person had turned its keep off (or its summary's, which goes with it), a tombstone
    /// says so. The vault may have it as kept still, and nothing else says otherwise once it is gone here.
    /// One whose disappearing time came is gone for good, as one removed: this device may be the only one
    /// that knows it.
    private func tellEnd(of transcript: StoredTranscript) {
        let vault = transcript.vault
        var tombs: [String] = []
        func over(_ cap: Double?) -> Bool { cap.map { $0 <= now() } ?? false }
        if over(transcript.disappearsAt), vault.sv > 0 || vaultState.known {
            tombs.append(transcript.id)
        } else if !transcript.pinned, vault.keptAt > 0, vault.sv > 0 || vaultState.known {
            tombs.append(NotesCatalogue.endName(transcript.id, keptAt: vault.keptAt))
        }
        if let summary = transcript.summary, let mark = vault.summary, over(mark.cap), mark.sv > 0 || vaultState.known {
            tombs.append(mark.id ?? summary.id)
        } else if let summary = transcript.summary, let mark = vault.summary, !mark.kept, mark.keptAt > 0, mark.sv > 0 || vaultState.known {
            tombs.append(NotesCatalogue.endName(mark.id ?? summary.id, keptAt: mark.keptAt))
        }
        vaultState.tomb(tombs)
    }

    /// Every transcript still in its time, newest first; those whose time ended are deleted first.
    public func list() -> [StoredTranscript] {
        sweep()
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".sealed") }
            .compactMap { Self.id(ofFile: String($0.dropLast(".sealed".count))).flatMap(read) }
            .sorted { $0.call.startedAt > $1.call.startedAt }
    }

    /// The person removed it here. `vaultOn`: the person's backup is on. Where the vault may hold it (it
    /// was put or taken, or the backup is on), a tombstone stays until the vault dropped it too; its
    /// summary goes with it, and the vault's copy of the summary too unless another device kept it.
    public func remove(_ id: String, vaultOn: Bool = false) {
        guard Self.fileName(id) != nil else { return }
        if let transcript = read(id) {
            var tombs: [String] = []
            if transcript.vault.sv > 0 || vaultOn { tombs.append(id) }
            if let summary = transcript.summary, let mark = transcript.vault.summary, !mark.kept, mark.sv > 0 || vaultOn {
                tombs.append(mark.id ?? summary.id)
            }
            vaultState.tomb(tombs)
        }
        delete(id)
    }

    /// Gone from this device, without a tombstone (its end; the vault dropped it).
    func delete(_ id: String) {
        guard let target = url(id) else { return }
        try? files.removeItem(at: target)
    }

    /// Kept by the person (no 30-day end), or not; the later keep wins on every device.
    public func pin(_ id: String, _ on: Bool) throws {
        guard var transcript = read(id) else { return }
        transcript.pinned = on
        transcript.vault.keptAt = now()
        try write(transcript)
    }

    /// The conversation's disappearing time reaches it: it goes then, if that is earlier (its summary too).
    public func limit(_ id: String, until: Double) throws {
        guard var transcript = read(id) else { return }
        transcript.disappearsAt = min(transcript.disappearsAt ?? until, until)
        if var mark = transcript.vault.summary {
            mark.cap = min(mark.cap ?? until, until)
            transcript.vault.summary = mark
        }
        try write(transcript)
    }

    /// Its summary, made here (a new content for the vault) or taken away. A summary that replaces
    /// another leaves the one before in the vault as the web does (another device may keep it; it ends
    /// by its own time, or with the transcript while that is kept): the phone holds the newest only.
    public func setSummary(_ id: String, _ summary: Summary?) throws {
        guard var transcript = read(id) else { return }
        if let summary {
            if transcript.summary?.id == summary.id, var mark = transcript.vault.summary {
                mark.cv += 1
                transcript.vault.summary = mark
            } else {
                transcript.vault.summary = .init(made: now(), cap: transcript.disappearsAt)
            }
        } else {
            transcript.vault.summary = nil
        }
        transcript.summary = summary
        try write(transcript)
    }

    /// Deletes those whose time ended, and any file this device cannot open.
    public func sweep() {
        let names = (try? files.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasSuffix(".sealed") {
            if Self.id(ofFile: String(name.dropLast(".sealed".count))).flatMap(read) == nil {
                try? files.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    /// Everything goes: sign-out, "remove this device" (9.2), the vault's state with it.
    public func removeAll() {
        try? files.removeItem(at: folder)
        vaultState.cleared()
        sealer.forget()
    }
}

/// The vault's state beside the transcripts (sealed under their key, in `vault.state`): the notes the
/// person removed here that the vault has still to drop (sync.js's tombstones), what this device saw
/// of each vault name (vault.js `seen`: the numbers only rise), what it heard of the directory
/// (`heard`), what the list last said was removed (notes.js `wereGone`), the blobs of
/// notes that went which the vault has still (`leftBlobs`), and which backup key it was
/// for: another key (the person's keys were reset: a new generation, a vault of its own) starts it
/// afresh, as nothing crosses generations (on-device-ai.md 22.3, "Start fresh").
public final class NotesVaultState: VaultMemory {
    private let folder: URL
    private let sealer: AISealer
    private let lock = NSLock()
    private var loaded = false
    private var tombs: [String: Double] = [:]
    private var names: [String: VaultSeen] = [:]
    private var word = VaultHeard()
    private var gone: [String: Double] = [:]
    private var left: [String: Int] = [:]
    private var key: String?
    private static let id = "vault-state"

    init(folder: URL, sealer: AISealer) {
        self.folder = folder
        self.sealer = sealer
    }

    private var url: URL { folder.appendingPathComponent("vault.state") }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = TranscriptStore.readSealed(id: NotesVaultState.id, at: url, sealer: sealer), let json = JSON.parse(data) else { return }
        tombs = (json["tombs"]?.object ?? [:]).compactMapValues { $0.number }
        names = (json["seen"]?.object ?? [:]).compactMapValues { item in
            NoteHead.whole(item["rev"], in: 0...NoteHead.safeInteger).map { VaultSeen(rev: $0, bound: item["bound"]?.bool ?? false) }
        }
        key = json["key"]?.string
        word = VaultHeard(to: json["to"]?.bool ?? false, restored: NoteHead.whole(json["restored"], in: 0...NoteHead.safeInteger) ?? 0,
                          joined: NoteHead.whole(json["joined"], in: 0...NoteHead.safeInteger) ?? 0)
        gone = (json["gone"]?.object ?? [:]).compactMapValues { $0.number }
        left = (json["left"]?.object ?? [:]).compactMapValues { NoteHead.whole($0, in: 0...NoteHead.safeInteger) }
    }

    private func save() {
        let json = JSON.fields([
            ("tombs", .object(tombs.mapValues(JSON.number))),
            ("seen", .object(names.mapValues { .object(["rev": .number(Double($0.rev)), "bound": .bool($0.bound)]) })),
            ("key", key.map(JSON.string)), ("to", .bool(word.to)), ("restored", .number(Double(word.restored))),
            ("joined", .number(Double(word.joined))), ("gone", .object(gone.mapValues(JSON.number))),
            ("left", .object(left.mapValues { .number(Double($0)) }))
        ])
        try? TranscriptStore.writeSealed(Data(json.serialized().utf8), id: NotesVaultState.id, to: url, folder: folder, sealer: sealer)
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        load()
        return work()
    }

    func tomb(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        locked {
            let at = Date().timeIntervalSince1970 * 1000
            for id in ids { tombs[id] = tombs[id] ?? at }
            save()
        }
    }

    /// Whether it is for a backup key: the backup was on here, and the vault may hold what this device put.
    var known: Bool { locked { key != nil } }

    /// What the vault's list has still to be told: the ids of notes removed here, the names of ends
    /// (`NotesCatalogue.endName`).
    public func tombIds() -> [String] { locked { tombs.keys.sorted() } }

    public func buried(_ ids: [String]) {
        locked {
            guard ids.contains(where: { tombs[$0] != nil }) else { return }
            for id in ids { tombs[id] = nil }
            save()
        }
    }

    /// Whether the backup key's mark (a hash) is another than the one this state was for (none yet: no).
    public func keyDiffers(_ mark: String) -> Bool { locked { key != nil && key != mark } }

    /// The state is for this key from now on: where it was for another, what it saw of the old vault
    /// (its names and its tombstones) is forgotten. Called once the transcripts' marks were set back.
    public func adopt(_ mark: String) {
        locked {
            guard key != mark else { return }
            if key != nil {
                names = [:]
                tombs = [:]
                gone = [:]
                left = [:]
            }
            key = mark
            save()
        }
    }

    func cleared() {
        locked {
            tombs = [:]
            names = [:]
            word = VaultHeard()
            gone = [:]
            left = [:]
            key = nil
            loaded = false
        }
    }

    /// What the vault's list last said was removed, and when: an older list brings none of it back.
    public func wereGone() -> [String: Double] { locked { gone } }

    public func keepGone(_ list: [String: Double]) {
        locked {
            guard gone != list else { return }
            gone = list
            save()
        }
    }

    /// Blobs of notes that went, by their names, with their numbers: the vault has them still.
    public func leftBlobs() -> [String: Int] { locked { left } }

    public func keepLeftBlobs(_ blobs: [String: Int]) {
        locked {
            guard left != blobs else { return }
            left = blobs
            save()
        }
    }

    // MARK: - VaultMemory

    public func heard() -> VaultHeard { locked { word } }

    public func hear(_ heard: VaultHeard) {
        locked {
            guard word != heard else { return }
            word = heard
            save()
        }
    }

    public func seen(_ name: String) -> VaultSeen { locked { names[name] ?? VaultSeen(rev: 0, bound: false) } }

    public func remember(_ name: String, _ seen: VaultSeen) {
        locked {
            guard names[name] != seen else { return }
            names[name] = seen
            save()
        }
    }

    public func forget(_ list: [String]) {
        locked {
            guard list.contains(where: { names[$0] != nil }) else { return }
            for name in list { names[name] = nil }
            save()
        }
    }
}

/// A transcript being kept during a call (the engine's `CallTranscriptSink`): written sealed every
/// few lines and when it closes, so that a call cut short keeps what was said.
public final class TranscriptRecorder: CallTranscriptSink {
    public private(set) var transcript: StoredTranscript
    private let store: TranscriptStore
    private let now: () -> Double
    private var unsaved = 0
    private var consentLines: [String: Int] = [:]
    private static let saveEvery = 20
    static let maxConsentEntries = 60
    /// Lines kept at most (the notes store's 5,000 of 500 characters).
    static let maxLines = 5_000

    public init(id: String, call: TranscriptCall, store: TranscriptStore, now: @escaping () -> Double, disappearsAt: Double? = nil) {
        transcript = StoredTranscript(id: id, call: call)
        transcript.disappearsAt = disappearsAt
        self.store = store
        self.now = now
    }

    /// A consent change: into the record (the latest 60, each person's first and last kept past it), and
    /// as a line of the transcript as it happens (lang `zxx`, `consent:<event>`), at most 20 a person.
    public func consent(_ entry: ConsentEntry) {
        transcript.consent.append(entry)
        while transcript.consent.count > TranscriptRecorder.maxConsentEntries {
            let list = transcript.consent
            guard let drop = list.indices.first(where: { index in
                list.firstIndex(where: { $0.person == list[index].person }) != index
                    && list.lastIndex(where: { $0.person == list[index].person }) != index
            }) else { break }
            transcript.consent.remove(at: drop)
        }
        let key = entry.person ?? ""
        if consentLines[key, default: 0] < AILine.maxConsentLines, transcript.lines.count < TranscriptRecorder.maxLines {
            consentLines[key, default: 0] += 1
            let name = entry.person == nil ? "" : transcript.call.peerName
            transcript.lines.append(TranscriptLine(at: entry.at, person: entry.person, name: name,
                                                   text: AILine.consentPrefix + entry.what.rawValue, lang: AILine.consentLang))
        }
        save()
    }

    public func line(_ line: TranscriptLine) {
        guard transcript.lines.count < TranscriptRecorder.maxLines else { return }
        var kept = line
        kept.text = AILine.clean(line.text)
        // A spoken line never takes the consent lines' language
        if kept.lang == AILine.consentLang { kept.lang = "und" }
        guard !kept.text.isEmpty else { return }
        transcript.lines.append(kept)
        unsaved += 1
        if unsaved >= TranscriptRecorder.saveEvery { save() }
    }

    public func close() {
        transcript.endedAt = now()
        save()
    }

    private func save() {
        unsaved = 0
        // Each write here changes its content: a new version for the vault
        transcript.vault.cv += 1
        try? store.write(transcript)
    }
}
