import Foundation

/// The rules of the kit's two Capacitor plugins (EnigmaLSShellPlugin, EnigmaLSKeysPlugin) that need no
/// Apple framework, so that they are tested on Linux too: the methods each offers the page, what a
/// call's arguments must look like, the pairing's answers, and whose page may call.
public enum PluginRules {
    /// The call methods of EnigmaLSShellPlugin, as the page's shell (web/client/src/shell.ts) and the
    /// host's page call them on the host's plugin.
    public static let shellMethods: [String] = [
        "voipToken", "callKey", "callPins", "pair", "startCall", "showCall", "callChecks", "openCallSetting", "notifyPeople", "notifyPrefetch"
    ]
    /// The methods of EnigmaLSKeysPlugin (web/keys/engine/platform/ios.js).
    public static let keysMethods: [String] = ["deviceKey", "storageKey", "sign", "secretGet", "secretPut", "secretDelete"]
    /// The items `openCallSetting` takes.
    public static let settingItems: Set<String> = ["notifications", "microphone", "camera"]
    /// A rejection's code for a page that is not the host's own (the host may give its own).
    public static let notHereCode = "NOT_HERE"
    /// The service's pairing route on the site (docs/design/host-completeness.md S1: a tenant whose
    /// phones the service keeps; the host's load balancer sends `/api/calls/` to the service): the
    /// plugin's `pairPath` unless the host names its own.
    public static let servicePairPath = "api/calls/native/pair"
    /// The service's lookup of a notification's people on the site (`GET <it>/<ref>`): the plugin's
    /// `peopleLookup` unless the host names its own.
    public static let servicePeoplePath = "api/calls/native/people"

    /// A call's one-time start code (`startCall`), as the service makes them.
    public static func isStartCode(_ code: String?) -> Bool {
        guard let code else { return false }
        return code.range(of: #"\A[A-Za-z0-9_-]{16,200}\z"#, options: .regularExpression) != nil
    }

    /// A pairing's one-time code (`pair`): 1 to 64 ASCII letters, digits, `-` and `_`.
    public static func isPairCode(_ code: String?) -> Bool {
        guard let code, !code.isEmpty, code.count <= 64 else { return false }
        return code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// The host's server's answer to a pairing: `registered` true (201), false (401: the code expired,
    /// was used, or its session ended), or nil for any other (the call is rejected `REFUSED`).
    public static func paired(status: Int) -> Bool? {
        switch status {
        case 201: return true
        case 401: return false
        default: return nil
        }
    }

    /// The site the app shows: Capacitor's server address, over https with a host; nil otherwise (an
    /// http development server has no site to guard, and no plugin answers there).
    public static func site(_ serverURL: URL?) -> URL? {
        guard let url = serverURL, url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    /// Whether the web view shows the site now: https, its host and its port.
    public static func onSite(_ shown: URL?, site: URL?) -> Bool {
        guard let site = Self.site(site), let shown else { return false }
        return shown.scheme == "https" && shown.host == site.host && shown.port == site.port
    }
}
