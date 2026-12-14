import Foundation
import EnigmaLSCore
import EnigmaLSAI

/// The rules of the page's AI plugin (EnigmaLSAiPlugin) that need no Apple framework, tested on Linux:
/// its methods, what their arguments must look like, and its answers' shapes (on-device-ai.md 10.2).
/// The page in the app's web view runs no model: it asks the native kit through the bridge.
public enum AIPluginRules {
    public static let methods: [String] = [
        "aiCapability", "aiPrepare", "aiRemove",
        "aiCaptionsStart", "aiCaptionsAudio", "aiCaptionsStop",
        "aiTranslate", "aiSummarize", "aiAsk", "aiDraft", "aiTranscriptsShow"
    ]
    /// The listeners' events: a download's or a summary's progress, a caption line, a stop by itself.
    public static let progressEvent = "aiProgress"
    public static let captionEvent = "aiCaption"
    public static let stoppedEvent = "aiStopped"
    /// The one transcript the person opened in the phone's own screen (the page never lists them).
    public static let openedEvent = "aiTranscriptOpened"

    /// The bridge has no binary type: the page sends 16 kHz 16-bit little-endian mono PCM as base64 in
    /// pieces of 200 ms (43 KB a second); a piece of more than a second is refused.
    public static let audioRate = 16_000.0
    public static let maxAudioBytes = 32_000
    public static let maxLines = 4_000
    public static let maxLineCharacters = 4_000
    public static let maxQuestion = 300
    public static let maxWish = 200

    /// A size's digits in the app's language: Arabic writes its own (٠-٩).
    public static func digits(_ text: String, language: String) -> String {
        guard language.hasPrefix("ar") else { return text }
        let arabic: [Character] = ["٠", "١", "٢", "٣", "٤", "٥", "٦", "٧", "٨", "٩"]
        return String(text.map { character in character.wholeNumberValue.map { arabic[$0] } ?? character })
    }

    public static func capability(_ value: String?) -> AICapability? { value.flatMap(AICapability.init(rawValue:)) }

    public static func source(_ value: String?) -> CaptionSource? { value.flatMap(CaptionSource.init(rawValue:)) }

    public static func purpose(_ value: String?) -> Summary.Purpose? { value.flatMap(Summary.Purpose.init(rawValue:)) }

    public static func kind(_ value: String?) -> Summary.Kind? { value.flatMap(Summary.Kind.init(rawValue:)) }

    /// A transcript's id, or an `of` id: the store's file names' rule.
    public static func isId(_ value: String?) -> Bool { value.map(ModelAddress.validName) ?? false }

    /// A piece of the page's audio as samples, or nil (not base64, odd, empty or too long).
    public static func samples(base64: String?) -> [Float]? {
        guard let base64, let data = Data(base64Encoded: base64), !data.isEmpty, data.count % 2 == 0,
              data.count <= maxAudioBytes else { return nil }
        return data.withUnsafeBytes { raw in
            (0..<data.count / 2).map { index in
                let value = Int16(littleEndian: raw.load(fromByteOffset: index * 2, as: Int16.self))
                return Float(value) / 32_768
            }
        }
    }

    /// The page's lines (`[{ speaker, text }]`, oldest first), numbered from 1; nil when too many or
    /// not lines.
    public static func lines(_ value: [Any]?) -> [NumberedLine]? {
        guard let value, value.count <= maxLines else { return nil }
        var lines: [NumberedLine] = []
        for (index, item) in value.enumerated() {
            guard let object = item as? [String: Any], let text = object["text"] as? String else { return nil }
            let speaker = (object["speaker"] as? String) ?? ""
            lines.append(NumberedLine(number: index + 1, speaker: String(speaker.prefix(80)), text: String(text.prefix(maxLineCharacters))))
        }
        return lines
    }

    /// A capability's state as the page reads it (4.1's shape).
    public static func object(_ state: AICapabilityState) -> [String: Any] {
        var out: [String: Any] = ["state": state.state.rawValue, "languages": state.languages]
        if let reason = state.reason { out["reason"] = reason.rawValue }
        if let runner = state.runner { out["runner"] = runner; out["builtIn"] = false }
        if let bytes = state.downloadBytes { out["download"] = ["bytes": bytes, "by": "kit"] as [String: Any] }
        if let progress = state.progress { out["progress"] = progress }
        return out
    }

    /// A JSON value as Capacitor's objects take it.
    public static func plain(_ json: JSON) -> Any {
        switch json {
        case .null: return NSNull()
        case .bool(let value): return value
        case .number(let value): return value
        case .string(let value): return value
        case .array(let values): return values.map(plain)
        case .object(let fields): return fields.mapValues(plain)
        }
    }

    /// A summary's point as the page reads it.
    public static func object(_ point: Summary.Point) -> [String: Any] {
        var out: [String: Any] = ["text": point.text, "lines": point.lines]
        if let who = point.who { out["who"] = who }
        return out
    }
}
