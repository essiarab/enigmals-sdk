import Foundation

/// The video codec a call puts first, as the web decides it (`chat/codecChoice.js`): the admin's
/// `h264` or `vp9`, or `auto`: by what the two devices do with each codec. An iPhone's libwebrtc
/// encodes H.264 in hardware and VP9 in software (an Apple device as codecChoice.js takes it).
public enum CodecChoice {
    public struct Ability: Equatable, Sendable {
        public var smooth: Bool
        public var efficient: Bool
        public var decodes: Bool

        var json: JSON { ["smooth": .bool(smooth), "efficient": .bool(efficient), "decodes": .bool(decodes)] }

        init(smooth: Bool, efficient: Bool, decodes: Bool) {
            self.smooth = smooth
            self.efficient = efficient
            self.decodes = decodes
        }

        init?(json: JSON?) {
            guard let smooth = json?["smooth"]?.bool, let efficient = json?["efficient"]?.bool,
                  let decodes = json?["decodes"]?.bool else { return nil }
            self.init(smooth: smooth, efficient: efficient, decodes: decodes)
        }
    }

    static let software = Ability(smooth: true, efficient: false, decodes: true)
    static let hardware = Ability(smooth: true, efficient: true, decodes: true)
    static let appleVP9 = Ability(smooth: false, efficient: false, decodes: true)

    /// This iPhone's profile: Apple, H.264 in hardware, VP9 in software.
    public static func ownProfile(use: String? = nil) -> JSON {
        .fields([("apple", .bool(true)), ("vp9", appleVP9.json), ("h264", hardware.json), ("use", use.map(JSON.string))])
    }

    static func abilities(_ profile: JSON?) -> (vp9: Ability, h264: Ability) {
        if let vp9 = Ability(json: profile?["vp9"]), let h264 = Ability(json: profile?["h264"]) { return (vp9, h264) }
        return profile?["apple"]?.bool == true ? (appleVP9, hardware) : (software, software)
    }

    /// The codec of a call: `mode` the admin's (`auto`, `h264`, `vp9`), `theirs` the other device's
    /// profile, nil when not known.
    public static func choose(mode: String?, theirs: JSON?) -> String {
        if mode == "h264" || mode == "vp9" { return mode! }
        let own = abilities(ownProfile())
        let other = theirs.flatMap { $0["apple"]?.bool == nil ? nil : abilities($0) }
        func score(_ mine: Ability, _ them: Ability?) -> (Int, Int) {
            guard let them else { return (mine.efficient ? 1 : 0, mine.smooth ? 1 : 0) }
            let efficient = (mine.efficient && them.decodes ? 1 : 0) + (them.efficient && mine.decodes ? 1 : 0)
            let smooth = (mine.smooth && them.decodes ? 1 : 0) + (them.smooth && mine.decodes ? 1 : 0)
            return (efficient, smooth)
        }
        let vp9 = score(own.vp9, other?.vp9)
        let h264 = score(own.h264, other?.h264)
        return h264.0 > vp9.0 || (h264.0 == vp9.0 && h264.1 > vp9.1) ? "h264" : "vp9"
    }
}
