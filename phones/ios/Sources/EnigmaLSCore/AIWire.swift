import Foundation

// What a call's devices say about AI on the device (docs/design/on-device-ai.md 5.3, 6.3, 16): the
// messages of the call's own data channel `<tenant>-data` (negotiated, id 8), which never pass the
// service, and the two relayed events of the transcript's question. The web kit's contract is
// contracts/fixtures/v2/ai/ (its builder's); these are the same shapes, field for field.

/// A language as the call names it: the base of a BCP 47 tag, lower case (`fi` of `fi-FI`).
public enum AILanguage {
    /// The base language of a tag, or nil for a tag that has none (2 or 3 letters a-z).
    public static func base(_ tag: String?) -> String? {
        guard let tag else { return nil }
        let first = tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? ""
        guard (2...3).contains(first.count), first.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) }) else { return nil }
        return first
    }
}

/// What a device can do for one use now, as the call needs it: `ready`, `downloadable` (a tap on a
/// download would make it ready) or `off` with the reason's code (on-device-ai.md 4.1's `OffReason`).
public enum AIAbility: Equatable, Sendable {
    case ready
    case downloadable
    case off(String)

    /// The hello's word: `ready`, `downloadable` or `off`.
    public var wire: String {
        switch self {
        case .ready: return "ready"
        case .downloadable: return "downloadable"
        case .off: return "off"
        }
    }

    public var isReady: Bool { self == .ready }
}

/// A device's hello on the data channel, at its opening and at each change:
/// `{ t: 'ai', v: 1, lang, own, need, refused?, allow? }` (contracts/fixtures/v2/ai/data-channel.json).
/// `lang`: the language its person speaks (a BCP 47 tag); `own`: whether it can caption its own
/// microphone; `need`: its person reads captions (or keeps a transcript the other allowed) and it cannot
/// recognise the other person, so it asks for their own lines (5.1, the second choice); `refused`: its
/// person refuses captions of their speech; `allow`: its answer to the reader's transcript (`null`:
/// none yet). The last two say again on this link what the service relays; a reader takes the stricter.
public struct AIHello: Equatable, Sendable {
    /// `allow` as the wire may carry it: left out, `null`, or an answer.
    public enum Answer: Equatable, Sendable { case absent, unanswered, given(Bool) }

    public var lang: String
    public var own: String
    public var need: Bool
    public var refused: Bool?
    public var allow: Answer

    public init(lang: String, own: AIAbility, need: Bool, refused: Bool? = nil, allow: Answer = .absent) {
        self.lang = lang
        self.own = own.wire
        self.need = need
        self.refused = refused
        self.allow = allow
    }

    public var ownReady: Bool { own == "ready" }
}

/// One line of a person's own speech on the data channel: `{ t: 'caption', id, text, final, lang }`;
/// a partial line is replaced by the next one of the same id.
public struct AICaptionLine: Equatable, Sendable {
    public var id: String
    public var text: String
    public var final: Bool
    public var lang: String

    public init(id: String, text: String, final: Bool, lang: String) {
        self.id = id
        self.text = text
        self.final = final
        self.lang = lang
    }
}

/// The data channel's messages: JSON of at most 4,096 bytes (5.3), read and written as the web kit's
/// `readData` and `writeData` do (web/calls/engine/src/data.ts): the same fields in the same order, so
/// that both write the same bytes.
public enum AIChannelMessage: Equatable, Sendable {
    case hello(AIHello)
    case caption(AICaptionLine)

    public static let maxBytes = 4096
    /// A line's text, at most, in UTF-16 code units as the web counts them.
    public static let maxText = 500
    public static let maxId = 40

    /// A language tag as the wire takes it (BCP 47's shape, at most 35 characters).
    public static func isLang(_ value: String?) -> Bool {
        guard let value, value.utf16.count <= 35 else { return false }
        return value.range(of: #"^[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*$"#, options: .regularExpression) != nil
    }

    /// The message of a text the channel brought, or nil for one the protocol does not have (an unknown
    /// `t`, another `v`, a field out of its bounds): dropped as it comes.
    public init?(text: String) {
        guard text.utf8.count <= AIChannelMessage.maxBytes, let json = JSON.parse(text), let kind = json["t"]?.string else { return nil }
        switch kind {
        case "ai":
            guard json["v"]?.number == 1, let lang = json["lang"]?.string, AIChannelMessage.isLang(lang),
                  let own = json["own"]?.string, ["ready", "downloadable", "off"].contains(own),
                  let need = json["need"]?.bool else { return nil }
            var refused: Bool?
            if let value = json["refused"] {
                guard let flag = value.bool else { return nil }
                refused = flag
            }
            var allow = AIHello.Answer.absent
            if let value = json["allow"] {
                if value == .null { allow = .unanswered } else if let flag = value.bool { allow = .given(flag) } else { return nil }
            }
            var hello = AIHello(lang: lang, own: .off(""), need: need, refused: refused, allow: allow)
            hello.own = own
            self = .hello(hello)
        case "caption":
            guard let id = json["id"]?.string, !id.isEmpty, id.utf16.count <= AIChannelMessage.maxId,
                  let text = json["text"]?.string, !text.isEmpty, text.utf16.count <= AIChannelMessage.maxText,
                  let final = json["final"]?.bool, let lang = json["lang"]?.string, AIChannelMessage.isLang(lang) else { return nil }
            self = .caption(AICaptionLine(id: id, text: text, final: final, lang: lang))
        default:
            return nil
        }
    }

    /// The message as the channel's text (`JSON.stringify` of the web's object, field for field), or
    /// nil when the other side would not read it (writeData's rule).
    public var text: String? {
        var out: String
        switch self {
        case .hello(let hello):
            out = "{\"t\":\"ai\",\"v\":1,\"lang\":\(AIChannelMessage.quote(hello.lang)),\"own\":\(AIChannelMessage.quote(hello.own)),\"need\":\(hello.need)"
            if let refused = hello.refused { out += ",\"refused\":\(refused)" }
            switch hello.allow {
            case .absent: break
            case .unanswered: out += ",\"allow\":null"
            case .given(let flag): out += ",\"allow\":\(flag)"
            }
            out += "}"
        case .caption(let line):
            out = "{\"t\":\"caption\",\"id\":\(AIChannelMessage.quote(line.id)),\"text\":\(AIChannelMessage.quote(line.text)),"
                + "\"final\":\(line.final),\"lang\":\(AIChannelMessage.quote(line.lang))}"
        }
        return AIChannelMessage(text: out) == self ? out : nil
    }

    /// A string as `JSON.stringify` writes it: `"` and `\` escaped, the short escapes of `\b \f \n
    /// \r \t`, other control characters as `\u00xx`; everything else as it is.
    static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 { out += String(format: "\\u%04x", scalar.value) } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out + "\""
    }
}

/// A line of speech as the kit keeps and sends it (web/ai/src/lines.ts `cleanLine`): no control
/// character but tab and line feed, no bidirectional embedding, override or isolate (a line must read
/// as it is), spaces trimmed, at most 500 UTF-16 code units, never a pair cut in two.
public enum AILine {
    public static func clean(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let control = (v <= 0x08) || (0x0B...0x1F).contains(v) || (0x7F...0x9F).contains(v)
            let bidi = (0x202A...0x202E).contains(v) || (0x2066...0x2069).contains(v)
            if !control && !bidi { kept.append(scalar) }
        }
        let trimmed = String(kept).trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16.count > AIChannelMessage.maxText else { return trimmed }
        var out = ""
        var units = 0
        for character in trimmed {
            units += character.utf16.count
            if units > AIChannelMessage.maxText { break }
            out.append(character)
        }
        return out
    }

    /// A caption is one line: cleaned, and its line feeds and tabs made spaces, so that no line of a
    /// transcript or of its text export can be forged inside another (the review's I-8).
    public static func oneLine(_ text: String) -> String {
        clean(text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\t", with: " "))
    }

    /// The consent lines' language (`zxx`: no linguistic content) and their text's start (6.2).
    public static let consentLang = "zxx"
    public static let consentPrefix = "consent:"
    /// A person puts at most this many consent lines into a transcript (the head keeps the rest).
    public static let maxConsentLines = 20
}

/// What a person's AI switch in a call is about (6.3): a transcript kept on their device, or (the
/// owner's answer 6 of 13 December) the captions of their own voice, which they may refuse.
public enum CallAIFeature: String, Equatable, Sendable {
    case transcript, captions
}

/// `call-ai` and `call-ai-consent` (call protocol 2, additive; 6.3): relayed by the service to the
/// call's people and recorded on the call as the neutral proof that they were asked, nothing else.
public enum CallAIWire {
    /// `call-ai { to, feature: 'transcript', on }`: this person keeps a transcript on their device, or stops.
    public static func switched(to peerId: String, feature: CallAIFeature, on: Bool) -> JSON {
        ["to": .string(peerId), "feature": .string(feature.rawValue), "on": .bool(on)]
    }

    /// `call-ai-consent { to, feature, allow }`: this person's answer (a transcript's question), or
    /// their refusal of captions of their voice (`captions`, `allow: false`).
    public static func consent(to peerId: String, feature: CallAIFeature, allow: Bool) -> JSON {
        ["to": .string(peerId), "feature": .string(feature.rawValue), "allow": .bool(allow)]
    }

    /// A relayed `call-ai`'s feature and switch, or nil (captions are no `call-ai` feature:
    /// `captions-shown` says who reads them).
    public static func readSwitch(_ data: JSON) -> (feature: CallAIFeature, on: Bool)? {
        guard let feature = data["feature"]?.string.flatMap(CallAIFeature.init(rawValue:)), feature == .transcript,
              let on = data["on"]?.bool else { return nil }
        return (feature, on)
    }

    /// A relayed `call-ai-consent`'s feature and answer, or nil.
    public static func readConsent(_ data: JSON) -> (feature: CallAIFeature, allow: Bool)? {
        guard let feature = data["feature"]?.string.flatMap(CallAIFeature.init(rawValue:)), let allow = data["allow"]?.bool else { return nil }
        return (feature, allow)
    }
}

/// `ai-usage` (section 16; contracts/fixtures/v2/ai/ai-usage.json): one small event a use, on the
/// person's socket, that the service only counts. A use in the phone kits' form (no `m`, its
/// `platform`); strings from the fixture's lists and nothing else: no person, call, text or length.
public struct AIUsage: Equatable, Sendable {
    public static let capabilities: Set<String> = ["captions", "translate", "summary", "search"]
    public static let runners: Set<String> = ["whisper-small", "whisper-turbo", "opus-mt", "qwen3-1.7b", "qwen3-4b", "index", "none"]
    public static let kinds: Set<String> = ["pair", "meeting", "room", "chat"]
    public static let events: Set<String> = ["started", "finished", "stopped", "failed"]
    public static let reasons: Set<String> = ["no-runner", "language", "device", "storage", "os-setting", "policy", "background",
                                              "thermal", "slow", "failed", "refused"]
    public static let languages: Set<String> = ["en", "de", "fr", "nl", "fi", "ar"]

    public var capability: String
    public var runner: String
    public var kind: String
    public var event: String
    public var reason: String?
    public var lang: String

    /// nil for a value outside its list (never sent). A runner not on the list is said as `none`.
    public init?(capability: String, runner: String?, kind: String, event: String, reason: String? = nil, lang: String?) {
        guard AIUsage.capabilities.contains(capability), AIUsage.kinds.contains(kind), AIUsage.events.contains(event),
              reason.map(AIUsage.reasons.contains) ?? true else { return nil }
        self.capability = capability
        self.runner = runner.flatMap { AIUsage.runners.contains($0) ? $0 : nil } ?? "none"
        self.kind = kind
        self.event = event
        self.reason = reason
        let base = AILanguage.base(lang) ?? "other"
        self.lang = AIUsage.languages.contains(base) ? base : "other"
    }

    public var json: JSON {
        .fields([("capability", .string(capability)), ("platform", "ios"), ("runner", .string(runner)), ("kind", .string(kind)),
                 ("event", .string(event)), ("reason", reason.map(JSON.string)), ("lang", .string(lang))])
    }
}
