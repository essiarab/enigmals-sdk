import Foundation

/// EnigmaLS's kit as the app starts it.
public enum EnigmaLS {
    /// The app's configuration, from `configure` on; nil before.
    public private(set) static var configuration: EnigmaLSConfiguration?

    /// The app's configuration, given once at launch on the main thread, before anything of the kit
    /// runs (the app delegate's `didFinishLaunching`). A second call changes nothing.
    public static func configure(_ configuration: EnigmaLSConfiguration) {
        guard self.configuration == nil else { return }
        self.configuration = configuration
    }
}
