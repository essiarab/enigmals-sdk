import Foundation

/// One audio source as the connection's stats measure it: the microphone sent (`media-source`) or a
/// voice received (`inbound-rtp`). Energy is summed over time, on the scale of 0 to 1.
public struct VoiceStat: Equatable, Sendable {
    public var id: String
    /// The own microphone, not a received voice.
    public var mine: Bool
    public var energy: Double?
    public var duration: Double?
    /// The level now, where no energy is said.
    public var level: Double?
    /// The measurer itself says a voice is active.
    public var active: Bool

    public init(id: String, mine: Bool, energy: Double? = nil, duration: Double? = nil, level: Double? = nil, active: Bool = false) {
        self.id = id
        self.mine = mine
        self.energy = energy
        self.duration = duration
        self.level = level
        self.active = active
    }

    /// A stat of the library's report, or nil when it is not the audio of a source.
    public init?(id: String, type: String, values: [String: Any]) {
        guard values["kind"] as? String == "audio", type == "media-source" || type == "inbound-rtp" else { return nil }
        func number(_ key: String) -> Double? { (values[key] as? NSNumber)?.doubleValue ?? values[key] as? Double }
        self.init(id: id, mine: type == "media-source", energy: number("totalAudioEnergy"), duration: number("totalSamplesDuration"),
                  level: number("audioLevel"), active: (values["voiceActivityFlag"] as? NSNumber)?.boolValue ?? values["voiceActivityFlag"] as? Bool ?? false)
    }
}

/// Whether anyone speaks in the call, for its rule of five silent minutes (call-protocol.md 4): the
/// web engine's rule (`web/calls/engine/src/voices.ts`), kept equal by
/// `contracts/fixtures/v2/kits/call-voices.json`. Nothing is recorded or sent.
///
/// The energy added since the last reading gives the mean level of that whole stretch, so that a word
/// between two readings is heard all the same. A level is a voice when it is at least `least` and
/// either `loud` or `overFloor` times its source's own noise floor: the lowest level it had lately,
/// rising by `floorRise` a reading, so that a fan that starts is soon its floor.
public struct Voices: Sendable {
    /// Quieter than this (-40 dBov) is never a voice.
    public static let least = 0.01
    /// This loud (-20 dBov) is a voice whatever the noise around it.
    public static let loud = 0.1
    public static let overFloor = 2.0
    /// A floor is never lower: digital silence (a muted stretch) leaves one that can rise.
    public static let floorLeast = 0.001
    public static let floorRise = 1.02
    /// How often the connection's stats are read for it.
    public static let everyMs: Double = 5_000

    public struct Reading: Equatable, Sendable {
        /// The own microphone was measured; a received voice was.
        public var local = false
        public var remote = false
        /// Someone spoke (one's own microphone only while it is on).
        public var voice = false

        /// The call is kept: someone spoke, or a microphone that is on was not measured, which is
        /// never taken as silence. A microphone that is off needs no measure.
        public func keeps(micOn: Bool, theirMicOn: Bool) -> Bool {
            voice || (micOn && !local) || (theirMicOn && !remote)
        }
    }

    private struct Source { var energy: Double?; var duration: Double?; var floor: Double? }
    private var sources: [String: Source] = [:]

    public init() {}

    public mutating func read(_ stats: [VoiceStat], micOn: Bool) -> Reading {
        var reading = Reading()
        for stat in stats {
            let before = sources[stat.id]
            var source = Source(energy: stat.energy, duration: stat.duration, floor: before?.floor)
            defer { sources[stat.id] = source }
            guard let level = Voices.level(stat, since: before) else { continue }
            if stat.mine { reading.local = true } else { reading.remote = true }
            if stat.mine, !micOn { continue }
            if Voices.isVoice(level, floor: &source.floor) || stat.active { reading.voice = true }
        }
        return reading
    }

    /// The mean level since the source's previous reading, or its level now where no energy is said.
    private static func level(_ stat: VoiceStat, since before: Source?) -> Double? {
        if let energy = stat.energy, let duration = stat.duration {
            var from = (energy: 0.0, duration: 0.0)
            if let known = before?.energy, let then = before?.duration { from = (known, then) }
            if duration > from.duration { return (max(0, energy - from.energy) / (duration - from.duration)).squareRoot() }
        }
        return stat.level
    }

    /// Whether a level is a voice by its source's floor, which it then moves.
    static func isVoice(_ level: Double, floor: inout Double?) -> Bool {
        let voice = level >= least && (level >= loud || floor.map { level >= $0 * overFloor } ?? true)
        floor = max(floorLeast, floor.map { min(level, $0 * floorRise) } ?? level)
        return voice
    }
}
