import Foundation

/// The call's words, in the language iOS chose for the app: the app's own `Calls.strings` (its
/// bundle's table) where it has the key, else the kit's six languages (Resources/<lang>.lproj, the
/// same language as the app's). Most are the website's own call texts, so a call reads the same in an
/// app and in a browser.
public enum CallStrings {
    static let table = "Calls"
    /// What a table answers for a key it does not have (never a sentence)
    private static let missing = "\u{0}"

    /// The kit's table in the app's language (English when the kit has not that one).
    private static let kitBundle: Bundle = {
        for name in [language, "en"] {
            if let path = Bundle.module.path(forResource: name, ofType: "lproj"), let bundle = Bundle(path: path) { return bundle }
        }
        return Bundle.module
    }()

    public static func text(_ key: String) -> String {
        let own = Bundle.main.localizedString(forKey: key, value: missing, table: table)
        return own != missing ? own : kitBundle.localizedString(forKey: key, value: nil, table: table)
    }

    /// A sentence with the person's name, and the app's name (the configuration's) where it says it.
    public static func text(_ key: String, name: String) -> String {
        CallWords.format(text(key), name: name, appName: EnigmaLS.configuration?.brand.appName ?? "", locale: locale)
    }

    /// The app's language as iOS chose it from those it has
    public static var language: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    /// The locale of the call's numbers (Arabic's own digits)
    public static var locale: Locale {
        CallWords.numberLocale(language: language)
    }

    public static func number(_ value: Int) -> String {
        CallWords.number(value, locale: locale)
    }
}
