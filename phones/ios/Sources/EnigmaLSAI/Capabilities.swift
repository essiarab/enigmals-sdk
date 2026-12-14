import Foundation
import EnigmaLSCore

/// What the device's AI can do (docs/design/on-device-ai.md 4.1), and `assist`: "Ask this
/// conversation" and "Draft a reply" on the device (the owner's answer 15 of 13 December 2026),
/// which run on the summaries' model and its languages.
public enum AICapability: String, CaseIterable, Equatable, Sendable {
    case captions, translate, summary, search, assist
}

/// A capability's state on this device for a language (4.1).
public enum AIState: String, Equatable, Sendable {
    case ready, downloadable, downloading, off
}

/// Why a capability is off: a code, never a sentence (the host says it in its own words).
public enum AIOffReason: String, Equatable, Sendable {
    /// No allowed runner on this device (the kit's runners are not in the app, or the system is too old).
    case noRunner = "no-runner"
    /// A runner exists, not for this language: none of the kit's models passed the bar in it.
    case language
    /// Too little memory, or the speed and quality test failed here.
    case device
    /// Not enough free space for the model.
    case storage
    /// The host turned the capability off for its tenant.
    case policy
    /// Stopped while running: too warm, too slow, failed.
    case thermal, slow, failed
}

/// A capability's state as the host draws it (4.1).
public struct AICapabilityState: Equatable, Sendable {
    public var state: AIState
    public var reason: AIOffReason?
    /// The model that would run: `whisper-small`, `qwen3-1-7b`.
    public var runner: String?
    /// The languages this device may use the capability in, now (base codes).
    public var languages: [String]
    /// What a download would take, before the tap: bytes, made by the kit.
    public var downloadBytes: Int64?
    /// 0 to 1 while downloading.
    public var progress: Double?

    public init(state: AIState, reason: AIOffReason? = nil, runner: String? = nil, languages: [String] = [],
                downloadBytes: Int64? = nil, progress: Double? = nil) {
        self.state = state
        self.reason = reason
        self.runner = runner
        self.languages = languages
        self.downloadBytes = downloadBytes
        self.progress = progress
    }

    public static func off(_ reason: AIOffReason) -> AICapabilityState { AICapabilityState(state: .off, reason: reason) }

    /// The call engine's simpler form.
    public var ability: AIAbility {
        switch state {
        case .ready: return .ready
        case .downloadable, .downloading: return .downloadable
        case .off: return .off(reason?.rawValue ?? AIOffReason.noRunner.rawValue)
        }
    }
}

/// What a host allows for its tenant (2.1, rule 4): it may only turn a capability off, never on, and
/// never point the kit at a server.
public struct AIPolicy: Equatable, Sendable {
    public var captions = true
    public var translate = true
    public var summary = true
    public var search = true
    public var assist = true
    public init() {}

    public func allows(_ capability: AICapability) -> Bool {
        switch capability {
        case .captions: return captions
        case .translate: return translate
        case .summary: return summary
        case .search: return search
        case .assist: return assist
        }
    }
}
