import Foundation

/// What the kit reads of the device to decide what it may run (on-device-ai.md 4.2, 4.4). The app's
/// is the system's (`SystemDeviceFacts`); the tests' a fake.
public protocol DeviceFacts: AnyObject {
    /// The device's memory, bytes.
    var memory: Int64 { get }
    /// Free space where the models go, bytes, or nil when not known.
    func freeBytes(at folder: URL) -> Int64?
    /// Serious or worse (`ProcessInfo.thermalState`): captions stop with `thermal`.
    var tooWarm: Bool { get }
    /// Low Power Mode: a summary is not started without a second tap.
    var lowPower: Bool { get }
    /// The system is at least this version (`16.4`): the runners' libraries' lowest.
    func systemAtLeast(_ version: String) -> Bool
}

/// Where the speed test's results are kept (a number per model and kit version; no content: 9.2).
public protocol AIChecksStore: AnyObject {
    func result(_ key: String) -> Double?
    func setResult(_ key: String, _ value: Double?)
}

/// The speed test after a model first loads (4.3): a 5 s sample in under 2.5 s for captions, 8 tokens a
/// second for a text model. A model that fails is `off`, `device` on this device (a desktop's larger
/// tier failing falls to the next tier: the facade tries them in order).
public enum DeviceCheck {
    public static let sampleSeconds = 5.0
    public static let captionsMaxRatio = 0.5
    public static let textMinTokensPerSecond = 8.0

    /// The key of a model's result for this kit version.
    public static func key(model: String, kit: String) -> String { "\(model)@\(kit)" }

    /// The kit's sample: 5 s of speech-like sound (a voiced tone that rises and falls in syllables),
    /// made in code so that the kit ships no recording. The time Whisper takes is mostly its encoder's,
    /// which does not depend on the words.
    public static func speechSample() -> [Float] {
        let rate = 16_000.0
        return (0..<Int(sampleSeconds * rate)).map { index in
            let t = Double(index) / rate
            let syllable = max(0, sin(2 * Double.pi * 3.5 * t))
            let pitch = 140 + 30 * sin(2 * Double.pi * 0.7 * t)
            let voice = sin(2 * Double.pi * pitch * t) + 0.5 * sin(4 * Double.pi * pitch * t) + 0.25 * sin(6 * Double.pi * pitch * t)
            return Float(0.2 * syllable * voice)
        }
    }

    /// Captions pass when the sample took at most half its length.
    public static func speechPasses(seconds: Double) -> Bool { seconds <= sampleSeconds * captionsMaxRatio }

    /// A text model passes at 8 tokens a second or more.
    public static func textPasses(tokens: Int, seconds: Double) -> Bool {
        seconds > 0 && Double(tokens) / seconds >= textMinTokensPerSecond
    }
}

/// The results in UserDefaults, under the tenant's prefix.
public final class DefaultsChecksStore: AIChecksStore {
    private let defaults: UserDefaults
    private let prefix: String

    public init(defaults: UserDefaults = .standard, tenant: String) {
        self.defaults = defaults
        prefix = "\(tenant)-ai-check."
    }

    public func result(_ key: String) -> Double? {
        defaults.object(forKey: prefix + key) as? Double
    }

    public func setResult(_ key: String, _ value: Double?) {
        if let value { defaults.set(value, forKey: prefix + key) } else { defaults.removeObject(forKey: prefix + key) }
    }
}
