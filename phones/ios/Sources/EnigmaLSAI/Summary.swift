import Foundation
import EnigmaLSCore

/// A summary made on the device (on-device-ai.md 7.4): every point names the lines it rests on, and it
/// says it was made by a model.
public struct Summary: Equatable, Sendable {
    public enum Kind: String, Sendable { case call, room, chat }
    public enum Purpose: String, Sendable, CaseIterable { case meeting, chat, interview }

    public struct Point: Equatable, Sendable {
        public var text: String
        public var lines: [Int]
        /// For a next step: who agreed to it, as the conversation names them.
        public var who: String?

        public init(text: String, lines: [Int], who: String?) {
            self.text = text
            self.lines = lines
            self.who = who
        }
    }

    public var id: String
    public var of: (kind: Kind, id: String)
    public var language: String
    public var purpose: Purpose
    /// At most 1,200 characters.
    public var summary: String
    public var points: [Point]
    /// What was agreed to do.
    public var next: [Point]
    /// A piece failed (a limit, an answer that could not be read): said to the person.
    public var partial: Bool
    public var runner: String
    public var model: String
    public var at: Double

    public static func == (a: Summary, b: Summary) -> Bool {
        a.id == b.id && a.of.kind == b.of.kind && a.of.id == b.of.id && a.language == b.language && a.purpose == b.purpose
            && a.summary == b.summary && a.points == b.points && a.next == b.next && a.partial == b.partial
            && a.runner == b.runner && a.model == b.model && a.at == b.at
    }

    public init(id: String, of: (kind: Kind, id: String), language: String, purpose: Purpose, summary: String, points: [Point],
                next: [Point], partial: Bool, runner: String, model: String, at: Double) {
        self.id = id
        self.of = of
        self.language = language
        self.purpose = purpose
        self.summary = summary
        self.points = points
        self.next = next
        self.partial = partial
        self.runner = runner
        self.model = model
        self.at = at
    }

    public var json: JSON {
        func point(_ p: Point) -> JSON {
            .fields([("text", .string(p.text)), ("lines", .array(p.lines.map { .number(Double($0)) })), ("who", p.who.map(JSON.string))])
        }
        return .fields([
            ("id", .string(id)), ("of", ["kind": .string(of.kind.rawValue), "id": .string(of.id)]), ("language", .string(language)),
            ("purpose", .string(purpose.rawValue)), ("summary", .string(summary)), ("points", .array(points.map(point))),
            ("next", .array(next.map(point))), ("partial", .bool(partial)),
            ("made", ["runner": .string(runner), "model": .string(model), "at": .number(at), "ai": true])
        ])
    }

    public init?(json: JSON) {
        guard let id = json["id"]?.string, let kind = json["of"]?["kind"]?.string.flatMap(Kind.init(rawValue:)),
              let ofId = json["of"]?["id"]?.string, let language = json["language"]?.string,
              let purpose = json["purpose"]?.string.flatMap(Purpose.init(rawValue:)), let text = json["summary"]?.string else { return nil }
        func points(_ list: JSON?) -> [Point] {
            (list?.array ?? []).compactMap { item in
                guard let text = item["text"]?.string else { return nil }
                return Point(text: text, lines: (item["lines"]?.array ?? []).compactMap { $0.number.map { Int($0) } }, who: item["who"]?.string)
            }
        }
        let made = json["made"]
        self.init(id: id, of: (kind, ofId), language: language, purpose: purpose, summary: text, points: points(json["points"]),
                  next: points(json["next"]), partial: json["partial"]?.bool ?? false, runner: made?["runner"]?.string ?? "",
                  model: made?["model"]?.string ?? "", at: made?["at"]?.number ?? 0)
    }
}

/// A line of a conversation as the model reads it: numbered from 1, its speaker, its text.
public struct NumberedLine: Equatable, Sendable {
    public var number: Int
    public var speaker: String
    public var text: String

    public init(number: Int, speaker: String, text: String) {
        self.number = number
        self.speaker = speaker
        self.text = text
    }

    /// `[12] Ana: text`, one line (new lines inside a message become spaces).
    public var rendered: String {
        "[\(number)] \(speaker): \(text.replacingOccurrences(of: "\n", with: " "))"
    }
}

/// The model's answers read in their fixed layout (7.3, 7.4): plain lines `SUMMARY:`, `POINT [n, m]:`,
/// `NEXT [n] (who):`, `ANSWER [n]:`, `NONE`, `REPLY:`. A point whose line numbers do not exist, or
/// that judges a person (`Forbidden`), is dropped; the rest is kept as written.
public enum AnswerParser {
    public struct Parsed: Equatable {
        public var summary = ""
        public var points: [Summary.Point] = []
        public var next: [Summary.Point] = []
        public var answer: Summary.Point?
        public var none = false
        public var reply: String?
        /// Something the layout did not allow, or a judgement, was dropped.
        public var dropped = 0
    }

    /// A model's thinking, when it shows it, is not part of the answer.
    public static func withoutThinking(_ text: String) -> String {
        var out = text
        while let open = out.range(of: "<think>") {
            if let close = out.range(of: "</think>", range: open.upperBound..<out.endIndex) {
                out.removeSubrange(open.lowerBound..<close.upperBound)
            } else {
                out.removeSubrange(open.lowerBound..<out.endIndex)
            }
        }
        return out
    }

    public static func parse(_ raw: String, lineCount: Int, language: String) -> Parsed {
        var parsed = Parsed()
        for row in withoutThinking(raw).split(whereSeparator: \.isNewline) {
            let line = row.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.uppercased() == "NONE" {
                parsed.none = true
            } else if let text = value(line, label: "SUMMARY") {
                guard !Forbidden.judges(text, language: language) else { parsed.dropped += 1; continue }
                parsed.summary = parsed.summary.isEmpty ? text : parsed.summary + " " + text
            } else if let text = value(line, label: "REPLY") {
                guard !Forbidden.judges(text, language: language) else { parsed.dropped += 1; continue }
                parsed.reply = text
            } else if let point = point(line, label: "POINT", lineCount: lineCount) {
                guard !Forbidden.judges(point.text, language: language) else { parsed.dropped += 1; continue }
                parsed.points.append(point)
            } else if let point = point(line, label: "NEXT", lineCount: lineCount) {
                guard !Forbidden.judges(point.text, language: language) else { parsed.dropped += 1; continue }
                parsed.next.append(point)
            } else if let point = point(line, label: "ANSWER", lineCount: lineCount) {
                guard !Forbidden.judges(point.text, language: language) else { parsed.dropped += 1; continue }
                parsed.answer = point
            } else {
                parsed.dropped += 1
            }
        }
        parsed.summary = String(parsed.summary.prefix(1_200))
        return parsed
    }

    private static func value(_ line: String, label: String) -> String? {
        guard line.uppercased().hasPrefix(label + ":") else { return nil }
        let text = line.dropFirst(label.count + 1).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// `LABEL [3, 5] (who): text`; nil when a number is outside 1...lineCount or none is given.
    private static func point(_ line: String, label: String, lineCount: Int) -> Summary.Point? {
        guard line.uppercased().hasPrefix(label), let open = line.firstIndex(of: "["),
              let close = line[open...].firstIndex(of: "]"),
              line[line.startIndex..<open].trimmingCharacters(in: .whitespaces).uppercased() == label else { return nil }
        let numbers = line[line.index(after: open)..<close].split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ (1...lineCount).contains($0) }) else { return nil }
        var rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
        var who: String?
        if rest.hasPrefix("("), let end = rest.firstIndex(of: ")") {
            who = String(rest[rest.index(after: rest.startIndex)..<end]).trimmingCharacters(in: .whitespaces)
            rest = String(rest[rest.index(after: end)...]).trimmingCharacters(in: .whitespaces)
        }
        guard rest.hasPrefix(":") else { return nil }
        let text = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return Summary.Point(text: text, lines: Array(Set(numbers)).sorted(), who: who.flatMap { $0.isEmpty ? nil : $0 })
    }
}

/// What every purpose forbids (7.3), in the parser too: words that judge, score, rank or recommend a
/// person, or that read a mood or an emotion. A guard, not a proof: the instructions say it first.
public enum Forbidden {
    static let phrases: [String: [String]] = [
        "en": ["score", "scored", "rating", "rated", "ranked", "ranking", "recommend", "recommended", "recommendation",
               "suitable", "unsuitable", "good fit", "poor fit", "strong candidate", "weak candidate", "best candidate",
               "excellent candidate", "personality", "nervous", "confident", "anxious", "emotional", "emotion", "mood", "tone of voice",
               "enthusiastic"],
        "de": ["bewertung", "bewertet", "punktzahl", "rangfolge", "empfehle", "empfehlen", "empfehlung", "geeignet", "ungeeignet",
               "starker kandidat", "starke kandidatin", "schwacher kandidat", "persönlichkeit", "nervös", "selbstbewusst", "ängstlich",
               "emotional", "emotion", "stimmung", "tonfall", "begeistert"],
        "fr": ["noté", "notée", "classement", "classé", "recommande", "recommandé", "recommandation", "adapté", "inadapté",
               "bon candidat", "bonne candidate", "excellent candidat", "personnalité", "nerveux", "nerveuse", "confiant",
               "confiante", "anxieux", "émotion", "émotionnel", "humeur", "ton de la voix", "enthousiaste"],
        "nl": ["score", "beoordeling", "beoordeeld", "rangschikking", "aanbevolen", "aanbeveling", "raad aan", "geschikt",
               "ongeschikt", "sterke kandidaat", "zwakke kandidaat", "persoonlijkheid", "nerveus", "zelfverzekerd", "angstig",
               "emotioneel", "emotie", "stemming", "enthousiast"],
        "fi": ["pisteet", "arvosana", "arvioin", "arvioitu", "paremmuusjärjestys", "suosittelen", "suositus", "sopiva", "sopimaton",
               "vahva ehdokas", "heikko ehdokas", "persoonallisuus", "hermostunut", "itsevarma", "ahdistunut", "tunne", "tunteet",
               "mieliala", "äänensävy", "innostunut"],
        "ar": ["تقييم", "ترتيب", "أوصي", "توصية", "مناسب", "غير مناسب", "مرشح قوي", "مرشح ضعيف", "الشخصية", "متوتر",
               "واثق", "قلق", "عاطفي", "مشاعر", "المزاج", "نبرة", "متحمس"]
    ]

    /// Whether a text holds a judging word of its language (or of English, which a model may slip into).
    public static func judges(_ text: String, language: String) -> Bool {
        let folded = " " + Quality.words(text).joined(separator: " ") + " "
        let lists = [phrases[language] ?? [], language == "en" ? [] : phrases["en"] ?? []]
        return lists.joined().contains { phrase in folded.contains(" " + Quality.words(phrase).joined(separator: " ") + " ") }
    }
}
