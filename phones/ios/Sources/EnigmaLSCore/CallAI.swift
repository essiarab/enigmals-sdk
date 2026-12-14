import Foundation

/// The audio a device recognises in a call (on-device-ai.md 5.1): what this device's microphone
/// says (`own`, after WebRTC's echo cancelling), or what it plays of the other person (`heard`, the
/// call's far end before it is played: nothing is recognised twice and each line has its speaker).
public enum CaptionSource: String, Equatable, Sendable {
    case own, heard
}

/// The device's AI for the app's own calls (on-device-ai.md 10.2): EnigmaLSAI's kit, given in the
/// app's configuration, or none. Every call comes and goes on the engine's queue (the main queue);
/// the kit does its work elsewhere and hops back. Nothing given here leaves the device.
public protocol CallAI: AnyObject {
    /// Whether this device can recognise speech in a language (`AILanguage.base`) now. Never starts
    /// a download: a model is downloaded only from a tap (`prepare`, the app's own screen).
    func captionAbility(_ language: String) -> AIAbility
    /// Recognises one source's audio in a language until `stopRecognising`: each line as it is made
    /// (`final` false for a line that a later one of the same id replaces) with when its speech began
    /// (`spokenAt`, ms since 1970 on the engine's clock; nil: not known, and the line is never kept),
    /// and the reason's code once it stops by itself (`thermal`, `slow`, `failed`). The audio comes from
    /// the app's media (`CaptionAudio`), never through the engine.
    func recognise(_ source: CaptionSource, language: String,
                   line: @escaping (_ id: String, _ text: String, _ final: Bool, _ spokenAt: Double?) -> Void,
                   stopped: @escaping (_ reason: String) -> Void)
    func stopRecognising(_ source: CaptionSource)
    /// Whether a line can be translated between two languages here now.
    func translateAbility(from: String, to: String) -> AIAbility
    /// A line's translation, or nil (none, or it failed).
    func translate(_ text: String, from: String, to: String, done: @escaping (String?) -> Void)
    /// A transcript kept on this device for this call (6.2), or nil when the device cannot keep one.
    func keepTranscript(_ call: TranscriptCall) -> CallTranscriptSink?
    /// The runner's name for the counts (`ai-usage`): `whisper-small`, `whisper-turbo`.
    func captionRunner(_ language: String) -> String?
    /// Whether a call of the app is live (placed or answered, to its end): while it is, nothing but the call
    /// engine may recognise anything (the page's plugin is refused).
    func callLive(_ live: Bool)
    /// Where the app's media push a source's audio (5.2): this device's microphone after WebRTC's
    /// processing (`own`), the call's far end before it is played (`heard`).
    func audio(for source: CaptionSource) -> CaptionAudio
}

/// Where a recognised source's audio goes: the media's taps push 16-bit-range or `-1...1` float
/// samples here from WebRTC's audio threads; nothing is kept (on-device-ai.md 9.3).
public protocol CaptionAudio: AnyObject {
    /// Whether the source is recognised now: false drops what is pushed at once.
    var listening: Bool { get }
    /// One buffer of mono samples, `-1...1`, at `sampleRate` Hz.
    func push(_ samples: UnsafeBufferPointer<Float>, sampleRate: Double)
}

/// A call whose transcript this device keeps (6.2): what its head names.
public struct TranscriptCall: Equatable, Sendable {
    public var callId: String
    public var peerId: String
    public var peerName: String
    /// The call's context as the host gave it (the kit keeps what it is given)
    public var context: JSON?
    /// When this side started keeping it, ms since 1970.
    public var startedAt: Double

    public init(callId: String, peerId: String, peerName: String, context: JSON? = nil, startedAt: Double) {
        self.callId = callId
        self.peerId = peerId
        self.peerName = peerName
        self.context = context
        self.startedAt = startedAt
    }
}

/// One entry of a transcript's consent record (6.2), as the web names its events (web/ai/src/call.ts):
/// this side keeps or stops, the other allows or denies its words in it, refuses or allows captions
/// of its speech. Recorded only when it changes what holds; written into the transcript as it happens.
public struct ConsentEntry: Equatable, Sendable {
    public enum What: String, Equatable, Sendable {
        case keeps, stops, allowed, denied
        case refusedCaptions = "refused-captions"
        case allowedCaptions = "allowed-captions"
    }
    /// The person: their id, or nil for this side's own person.
    public var person: String?
    public var what: What
    public var at: Double

    public init(person: String?, what: What, at: Double) {
        self.person = person
        self.what = what
        self.at = at
    }
}

/// A finished line of a kept transcript.
public struct TranscriptLine: Equatable, Sendable {
    public var at: Double
    /// The speaker's id, or nil for this side's own person.
    public var person: String?
    public var name: String
    public var text: String
    public var lang: String?

    public init(at: Double, person: String?, name: String, text: String, lang: String?) {
        self.at = at
        self.person = person
        self.name = name
        self.text = text
        self.lang = lang
    }
}

/// Where a kept transcript's head and lines go (EnigmaLSAI's sealed store). Called on the engine's
/// queue; the engine writes a line of another person only while that person's yes stands
/// (`TranscriptGate`).
public protocol CallTranscriptSink: AnyObject {
    func consent(_ entry: ConsentEntry)
    func line(_ line: TranscriptLine)
    /// The call ended, or this side stopped keeping: what was kept is sealed for good.
    func close()
}

/// The transcript's consent rule (6.2), the honest client's half: a person's words go into another
/// person's transcript only while their own last answer, given before their speech began, is yes. No
/// answer is no; an answer can be taken back; it holds for the call.
public struct TranscriptGate: Equatable, Sendable {
    private var answers: [String: [(at: Double, allow: Bool)]] = [:]

    public init() {}

    /// The latest answers kept a person (the web's and Android's 20): an older one never decides a line
    /// spoken after a newer one.
    public static let maxAnswers = 20

    public mutating func answer(person: String, allow: Bool, at: Double) {
        answers[person, default: []].append((at, allow))
        if let count = answers[person]?.count, count > TranscriptGate.maxAnswers {
            answers[person]?.removeFirst(count - TranscriptGate.maxAnswers)
        }
    }

    /// Whether a line of this person, finished at `at`, may be kept.
    public func mayKeep(person: String, at: Double) -> Bool {
        guard let given = answers[person] else { return false }
        var allowed = false
        for answer in given where answer.at <= at { allowed = answer.allow }
        return allowed
    }

    /// The person's answer standing at a time (the last given at or before it), or nil: none given.
    public func answer(of person: String, at time: Double = .infinity) -> Bool? {
        answers[person]?.last(where: { $0.at <= time })?.allow
    }

    public static func == (a: TranscriptGate, b: TranscriptGate) -> Bool {
        a.answers.keys == b.answers.keys && a.answers.allSatisfy { key, list in
            let other = b.answers[key] ?? []
            return list.count == other.count && zip(list, other).allSatisfy { $0.at == $1.at && $0.allow == $1.allow }
        }
    }
}
