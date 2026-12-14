import Foundation

/// A long conversation cut into pieces that fit the model's context (on-device-ai.md 7.2): at line
/// ends only, never inside a line; a single line longer than a piece is cut to fit and marked.
public enum Chunker {
    /// Tokens kept for the instructions' own words beyond what they measure, and for the answer.
    public static let answerTokens = 500
    public static let margin = 64

    public static func pieces(_ lines: [NumberedLine], budget: Int, count: (String) -> Int) -> [[NumberedLine]] {
        guard budget > 0 else { return [] }
        var pieces: [[NumberedLine]] = []
        var piece: [NumberedLine] = []
        var used = 0
        for var line in lines {
            var cost = count(line.rendered) + 1
            if cost > budget {
                // One line too long for a piece: its start, marked as cut
                var characters = line.text.count
                while cost > budget, characters > 1 {
                    characters /= 2
                    line.text = String(line.text.prefix(characters)) + " […]"
                    cost = count(line.rendered) + 1
                }
            }
            if used + cost > budget, !piece.isEmpty {
                pieces.append(piece)
                piece = []
                used = 0
            }
            piece.append(line)
            used += cost
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
    }

    /// A model's own counter where it has one, else one token for three characters.
    public static func estimate(_ text: String) -> Int { max(1, (text.count + 2) / 3) }
}

/// What the text model does on the device: summaries in pieces (7), "Ask this conversation" and "Draft
/// a reply" (the owner's answer 15), and translation (5.5). All on the runner's own queue; nothing
/// leaves the device.
public final class TextTasks {
    public typealias Progress = (Double) -> Void
    private let model: TextModel
    private let runnerName: String
    private let modelId: String
    private let suffix: String?
    private let now: () -> Double

    public init(model: TextModel, runner: String, modelId: String, userSuffix: String?, now: @escaping () -> Double) {
        self.model = model
        runnerName = runner
        self.modelId = modelId
        suffix = userSuffix
        self.now = now
    }

    private func budget(for system: String) -> Int {
        model.contextSize - model.tokenCount(system) - Chunker.answerTokens - Chunker.margin
    }

    private func ask(system: String, user: String, abort: @escaping () -> Bool) throws -> String {
        let answer = try model.generate(system: system, user: user, maxTokens: Chunker.answerTokens, abort: abort) { _ in }
        if abort() { throw RunnerError.aborted }
        return answer
    }

    /// A summary of numbered lines (a kept transcript's, or messages the page opened), for `of`.
    public func summarize(_ lines: [NumberedLine], of: (kind: Summary.Kind, id: String), purpose: Summary.Purpose,
                          language: String, abort: @escaping () -> Bool, progress: Progress) throws -> Summary {
        let final = Instructions.summary(language: language, purpose: purpose)
        let notes = Instructions.notes(language: language, purpose: purpose)
        var partial = false
        var source = lines
        var level = 0
        // Pieces into notes, the notes into fewer notes, until they fit one last call (two levels at most)
        while Chunker.pieces(source, budget: budget(for: final), count: model.tokenCount).count > 1 && level < 2 {
            let pieces = Chunker.pieces(source, budget: budget(for: notes), count: model.tokenCount)
            var gathered: [NumberedLine] = []
            for (index, piece) in pieces.enumerated() {
                progress(Double(index) / Double(pieces.count + 1) * (level == 0 ? 0.8 : 0.9))
                let lineCount = lines.count
                guard let answer = try? ask(system: notes, user: Instructions.user(piece, suffix: suffix), abort: abort) else {
                    if abort() { throw RunnerError.aborted }
                    partial = true
                    continue
                }
                let parsed = AnswerParser.parse(answer, lineCount: lineCount, language: language)
                // A note keeps the numbers of the original lines it rests on
                for point in parsed.points + parsed.next {
                    let who = point.who.map { " (\($0))" } ?? ""
                    gathered.append(NumberedLine(number: point.lines.first ?? 1, speaker: "note \(point.lines.map(String.init).joined(separator: ","))\(who)",
                                                 text: point.text))
                }
            }
            source = gathered
            level += 1
        }
        let piece = Chunker.pieces(source, budget: budget(for: final), count: model.tokenCount).first ?? []
        if piece.count < source.count { partial = true }
        progress(0.9)
        let answer = try ask(system: final, user: Instructions.user(piece, suffix: suffix), abort: abort)
        let parsed = AnswerParser.parse(answer, lineCount: lines.count, language: language)
        if parsed.summary.isEmpty && parsed.points.isEmpty { partial = true }
        progress(1)
        return Summary(id: UUID().uuidString.lowercased(), of: of, language: language, purpose: purpose, summary: parsed.summary,
                       points: parsed.points, next: parsed.next, partial: partial, runner: runnerName, model: modelId, at: now())
    }

    /// "Ask this conversation": the answer and the lines it rests on, or nil when the conversation does
    /// not say. The question is the person's own words, at most 300 characters.
    public func ask(_ question: String, over lines: [NumberedLine], language: String, abort: @escaping () -> Bool) throws -> Summary.Point? {
        let system = Instructions.ask(language: language)
        let asked = "Question: " + String(question.replacingOccurrences(of: "\n", with: " ").prefix(300))
        let fitted = recent(lines, budget: budget(for: system) - model.tokenCount(asked))
        let answer = try ask(system: system, user: Instructions.user(fitted, then: asked, suffix: suffix), abort: abort)
        let parsed = AnswerParser.parse(answer, lineCount: lines.count, language: language)
        return parsed.none ? nil : parsed.answer
    }

    /// "Draft a reply": a message `me` could send next, or nil; the person's wish for it (at most 200
    /// characters) is theirs.
    public func draftReply(over lines: [NumberedLine], me: String, wish: String?, language: String, abort: @escaping () -> Bool) throws -> String? {
        let system = Instructions.reply(language: language, me: String(me.prefix(80)))
        let asked = wish.map { "The wish of \(me) for the reply: " + String($0.replacingOccurrences(of: "\n", with: " ").prefix(200)) }
        let fitted = recent(lines, budget: budget(for: system) - (asked.map(model.tokenCount) ?? 0))
        let answer = try ask(system: system, user: Instructions.user(fitted, then: asked, suffix: suffix), abort: abort)
        return AnswerParser.parse(answer, lineCount: lines.count, language: language).reply
    }

    /// A text in another language, or nil.
    public func translate(_ text: String, from: String, to: String, abort: @escaping () -> Bool) throws -> String? {
        let system = Instructions.translate(from: from, to: to)
        let user = [Instructions.open, String(text.prefix(2_000)), Instructions.close].joined(separator: "\n") + (suffix ?? "")
        let answer = AnswerParser.withoutThinking(try ask(system: system, user: user, abort: abort))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return answer.isEmpty ? nil : answer
    }

    /// The last lines that fit (a question or a reply is about what was said last).
    private func recent(_ lines: [NumberedLine], budget: Int) -> [NumberedLine] {
        var kept: [NumberedLine] = []
        var used = 0
        for line in lines.reversed() {
            let cost = model.tokenCount(line.rendered) + 1
            guard used + cost <= budget else { break }
            kept.append(line)
            used += cost
        }
        return kept.reversed()
    }
}
