import Foundation
import EnigmaLSShell

/// The screen's own uses of the call's words: a `CallText` of the screen's model, and the call's clock.
extension CallStrings {
    static func text(_ call: CallText) -> String {
        if let literal = call.literal { return literal }
        guard let name = call.name else { return text(call.key) }
        // The name isolated from the sentence's direction (a Latin name in an Arabic sentence)
        return text(call.key, name: "\u{2068}\(name)\u{2069}")
    }

    static func clock(since: Date?, now: Date = Date()) -> String {
        let seconds = since.map { Int(now.timeIntervalSince($0)) } ?? 0
        return CallScreenModel.clock(seconds: seconds, locale: locale)
    }
}
