import Foundation
import EnigmaLSCore

/// The notes' names and formats in the person's vault, the web's byte for byte where a byte is read by
/// another device (docs/design/on-device-ai.md 22.3; web/keys/engine/notes/sync.js, notes.js):
///
///     ai/list         the catalogue: { v: 1, notes: { <id>: head }, gone: { <id>: when it was removed,
///                     end/<id>/<keptAt>: when it ended } }
///     ai/<id>/<k>     a transcript's chunk k: { lines: [{ at, who, text, lang?, n }] } of 200 lines,
///                     chunk 0 with the transcript's `meta`
///     ai/<id>/b       a summary's body (the object of 7.4)
///
/// Every blob's value is `{ v, pad }`, its JSON's UTF-8 bytes a multiple of 4 KiB, so that its size
/// says little; the vault's sealing is the core's (the backup key, the name, the revision).
public enum NotesVaultFormat {
    public static let list = "ai/list"
    /// The notes' share of the vault (50 MB and 5,000 blobs for everything a person keeps there).
    public static let notesMax = 300
    public static let notesBytes = 16 * 1024 * 1024
    /// Blobs put or got by one sync, at most, and those it deletes (the directory allows 120 vault calls a minute).
    public static let vaultCalls = 40
    /// How long a removal is remembered in the catalogue, and how many at most.
    public static let goneMs: Double = 60 * 24 * 3_600_000
    public static let goneMax = 2000
    /// A blob's bytes are padded to a step of this.
    public static let padStep = 4096
    /// The wait after a change before a sync (a removal: none), its random spread, and the wait before
    /// the rest of a sync cut short by its budget.
    public static let syncSoonMs: Double = 2000
    public static let syncSpreadMs: Double = 30_000
    public static let syncAgainMs: Double = 60_000
    /// A transcript's lines a chunk.
    public static let chunkLines = 200
    /// A transcript's lines at most, and a summary's parts at most a head may say (the notes store's limits).
    public static let maxLines = 5000
    public static let maxParts = 10_000
    /// A note lasts 30 days unless kept (the owner's answer 8).
    public static let keepMs: Double = 30 * 24 * 3_600_000
    /// An open transcript not written for this long is ended (its call went away).
    public static let staleMs: Double = 3_600_000

    public static func chunkName(_ id: String, _ k: Int) -> String { "ai/\(id)/\(k)" }
    public static func bodyName(_ id: String) -> String { "ai/\(id)/b" }

    /// The UTF-8 bytes of a value's JSON (sizes are counted so on every device).
    public static func size(_ value: JSON) -> Int { value.serialized().utf8.count }

    /// A blob's value padded: `{ v, pad }`, its JSON a multiple of `padStep` bytes.
    public static func padded(_ value: JSON) -> JSON {
        let bare = size(.object(["v": value, "pad": ""]))
        let pad = (bare + padStep - 1) / padStep * padStep - bare
        return .object(["v": value, "pad": .string(String(repeating: " ", count: pad))])
    }
}

/// A note as the web's notes store and the vault's catalogue hold its head (notes.js `Head`): a
/// transcript or a summary, what it is of, when it was made, whether the person keeps it and since
/// when, its cap (a disappearing time's end), its content version `cv`; this device's marks `sv` (the
/// `cv` the vault holds, 0: not there) and `sq` (past the vault's share, kept here only), which the
/// catalogue never holds; `size` in the catalogue only. Fields it does not know are kept as they came.
public struct NoteHead: Equatable, Sendable {
    public enum Kind: String, Sendable { case transcript, summary }

    public var id: String
    public var kind: Kind
    /// `{ kind: 'call' | 'room' | 'chat', id, conv? }`, as it came.
    public var of: JSON
    public var from: String?
    public var made: Double
    public var kept: Bool
    public var keptAt: Double
    public var cap: Double?
    public var lines: Int
    public var parts: Int
    public var open: Bool
    public var last: Double
    public var cv: Int
    public var sv: Int = 0
    public var sq: Bool = false
    public var size: Int = 0
    /// What a newer device wrote that this one does not know, kept in the catalogue as it is.
    public var extra: [String: JSON] = [:]

    public init(id: String, kind: Kind, of: JSON, from: String? = nil, made: Double, kept: Bool, keptAt: Double, cap: Double?,
                lines: Int, parts: Int, open: Bool, last: Double, cv: Int, sv: Int = 0, sq: Bool = false) {
        self.id = id
        self.kind = kind
        self.of = of
        self.from = from
        self.made = made
        self.kept = kept
        self.keptAt = keptAt
        self.cap = cap
        self.lines = lines
        self.parts = parts
        self.open = open
        self.last = last
        self.cv = cv
        self.sv = sv
        self.sq = sq
    }

    private static let known: Set<String> = ["id", "kind", "of", "from", "made", "kept", "keptAt", "cap", "lines", "parts", "open",
                                             "last", "cv", "sv", "sq", "size"]

    /// A head of the catalogue; nil for one this device cannot read (it is left as it is): a number
    /// that is not a whole one within the store's limits (`lines` at most 5,000), a time that is not finite.
    public init?(listed json: JSON, id: String) {
        guard let fields = json.object, json["id"]?.string == id, let kind = json["kind"]?.string.flatMap(Kind.init(rawValue:)),
              let of = json["of"], of.object != nil, let made = json["made"]?.number, made.isFinite,
              let cv = NoteHead.whole(json["cv"], in: 0...NoteHead.safeInteger),
              let lines = NoteHead.whole(json["lines"] ?? 0, in: 0...NotesVaultFormat.maxLines),
              let parts = NoteHead.whole(json["parts"] ?? 0, in: 0...NotesVaultFormat.maxParts),
              let size = NoteHead.whole(json["size"] ?? 0, in: 0...NotesVaultFormat.notesBytes * 4) else { return nil }
        let keptAt = json["keptAt"]?.number ?? 0, last = json["last"]?.number ?? made, cap = json["cap"]?.number
        guard keptAt.isFinite, last.isFinite, cap?.isFinite ?? true else { return nil }
        self.init(id: id, kind: kind, of: of, from: json["from"]?.string, made: made, kept: json["kept"]?.bool ?? false,
                  keptAt: keptAt, cap: cap, lines: lines, parts: parts, open: json["open"]?.bool ?? false, last: last, cv: cv)
        self.size = size
        extra = fields.filter { !NoteHead.known.contains($0.key) }
    }

    /// The largest whole number JSON carries exactly (2^53 - 1).
    static let safeInteger = 9_007_199_254_740_991

    /// A JSON number that is a whole one within `range`, else nil (never a trap: 1e300, NaN, 1.5, -1).
    static func whole(_ value: JSON?, in range: ClosedRange<Int>) -> Int? {
        guard let number = value?.number, number.isFinite, let whole = Int(exactly: number), range.contains(whole) else { return nil }
        return whole
    }

    /// The head as the catalogue lists it (notes.js `Listed`): without this device's marks, with its size.
    public func listed(size: Int) -> JSON {
        var fields = extra
        let pairs: [(String, JSON?)] = [
            ("id", .string(id)), ("kind", .string(kind.rawValue)), ("of", of), ("from", from.map(JSON.string)), ("made", .number(made)),
            ("kept", .bool(kept)), ("keptAt", .number(keptAt)), ("cap", cap.map(JSON.number) ?? .null), ("lines", .number(Double(lines))),
            ("parts", .number(Double(parts))), ("open", .bool(open)), ("last", .number(last)), ("cv", .number(Double(cv))),
            ("size", .number(Double(size)))
        ]
        for (key, value) in pairs { if let value { fields[key] = value } }
        return .object(fields)
    }

    /// When it goes (ms), or nil: kept, and no cap.
    public var until: Double? {
        let ends = (kept ? [] : [made + NotesVaultFormat.keepMs]) + (cap.map { [$0] } ?? [])
        return ends.min()
    }

    /// When it goes, its transcript known (notes.js `endOf`): a summary the person does not keep on its
    /// own stays as long as the transcript they keep, and no longer than its own cap.
    func until(beside transcript: NoteHead?) -> Double? {
        guard !kept, let transcript, transcript.kept else { return until }
        return [cap, transcript.cap].compactMap { $0 }.min()
    }

    /// Whether its end has not come; for a summary, with the transcript that carries it.
    func lasts(_ at: Double, beside transcript: NoteHead? = nil) -> Bool { until(beside: transcript).map { $0 > at } ?? true }

    /// Two heads of one note joined (sync.js `joinHeads`): the newer content's fields, the later keep,
    /// the earliest end.
    public static func join(_ mine: NoteHead, _ theirs: NoteHead) -> NoteHead {
        var joined = theirs.cv > mine.cv ? theirs : mine
        let keep = theirs.keptAt > mine.keptAt ? theirs : mine
        joined.kept = keep.kept
        joined.keptAt = keep.keptAt
        joined.cap = [mine.cap, theirs.cap].compactMap { $0 }.min()
        return joined
    }
}

/// A note's content as the vault holds it: a transcript's chunks, or a summary's body.
public enum NoteContent: Equatable, Sendable {
    case chunks([JSON])
    case body(JSON)

    /// Its size as the catalogue counts it: the UTF-8 bytes of `{ chunks }` or `{ body }`.
    public var size: Int {
        switch self {
        case .chunks(let chunks): return NotesVaultFormat.size(.object(["chunks": .array(chunks)]))
        case .body(let body): return NotesVaultFormat.size(.object(["body": body]))
        }
    }

    /// Its blobs by name.
    public func blobs(_ id: String) -> [(String, JSON)] {
        switch self {
        case .body(let body): return [(NotesVaultFormat.bodyName(id), body)]
        case .chunks(let chunks): return chunks.enumerated().map { (NotesVaultFormat.chunkName(id, $0.offset), $0.element) }
        }
    }
}

/// The vault's catalogue of notes (`ai/list`).
public struct NotesCatalogue: Equatable, Sendable {
    /// The heads by id, as they came (one this device cannot read is kept as it is).
    public var notes: [String: JSON]
    /// The notes removed, by id, and those whose thirty days were over, as `end/<id>/<keptAt>` (sync.js
    /// `END`), with when.
    public var gone: [String: Double]
    private static let end = "end/"

    public init(_ value: JSON?) {
        notes = value?["notes"]?.object ?? [:]
        gone = (value?["gone"]?.object ?? [:]).compactMapValues { $0.number }
    }

    /// The name in `gone` of a note whose thirty days were over, with the last choice to keep it or not
    /// that was known then (0: none).
    static func endName(_ id: String, keptAt: Double) -> String { "\(end)\(id)/\(JSON.number(keptAt).serialized())" }

    /// The note an end's name is of, and the choice in it; nil for a removal's (an id).
    private static func endOf(_ name: String) -> (id: String, keptAt: Double)? {
        guard isEnd(name) else { return nil }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 3 ? (String(parts[1]), Double(parts[2]) ?? 0) : nil
    }

    static func isEnd(_ name: String) -> Bool { name.hasPrefix(end) }

    /// The ends that `gone` tells of: by the note's id, the last choice to keep it or not that was known then.
    static func ends(_ gone: [String: Double]) -> [String: Double] {
        Dictionary(gone.keys.compactMap(NotesCatalogue.endOf), uniquingKeysWith: max)
    }

    /// A removal outlasts what is told of an end.
    mutating func removalsOutlastEnds() {
        for (name, when) in gone {
            guard let end = NotesCatalogue.endOf(name), let removed = gone[end.id] else { continue }
            gone[end.id] = max(removed, when)
            gone[name] = nil
        }
    }

    /// Whether it says nothing of a note: neither listed nor removed.
    func lacks(_ id: String) -> Bool { notes[id] == nil && gone[id] == nil }

    public func head(_ id: String) -> NoteHead? { notes[id].flatMap { NoteHead(listed: $0, id: id) } }

    public var json: JSON {
        .object(["v": 1, "notes": .object(notes), "gone": .object(gone.mapValues(JSON.number))])
    }
}

/// A summary's parts a search finds (words.js `partsOfBody`): its text, its points', what was agreed.
func partsOfBody(_ body: JSON) -> Int {
    1 + (body["points"]?.array?.count ?? 0) + (body["next"]?.array?.count ?? 0)
}
