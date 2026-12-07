import Foundation

/// How the kit's sentences are put together (Foundation only, tested on Linux); the table they come
/// from is `CallStrings`'.
public enum CallWords {
    /// A sentence with the person's name as its first argument and the app's name as its second:
    /// `%@` for the first alone, `%1$@` and `%2$@` for both, in whatever order a language puts them.
    public static func format(_ format: String, name: String, appName: String, locale: Locale) -> String {
        String(format: format, locale: locale, name, appName)
    }

    /// The locale of the screen's numbers for the app's language: Arabic writes its own digits (٠-٩)
    /// whatever the region says.
    public static func numberLocale(language: String) -> Locale {
        language.hasPrefix("ar") ? Locale(identifier: "ar@numbers=arab") : Locale(identifier: language)
    }

    /// A number in the language's digits.
    public static func number(_ value: Int, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
