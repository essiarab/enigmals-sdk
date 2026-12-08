import Foundation
import Capacitor
import EnigmaLSKeys

/// The end-to-end encryption's keys for the page, through Capacitor's bridge, by the name the host's
/// page gives the web kit (`iosKeys(<name>)`, web/keys/engine/platform/ios.js). With it, the app's page
/// is the iPhone's own device, whose keys live in the Secure Enclave and the Keychain (SecureKeyStore),
/// not in the web view's IndexedDB:
///
/// - `deviceKey() → { key }`: the device key's public half, SPKI, base64url;
/// - `storageKey() → { key }`: the storage key, 32 bytes, base64url;
/// - `sign({ text }) → { sig }`: the device key's ECDSA P-256 SHA-256 signature over the UTF-8 text,
///   P1363, base64url;
/// - `secretGet({ name }) → { value }`, `secretPut({ name, value })`, `secretDelete({ name })`: the page's
///   identity record and backup key (`identity`, `backup`: no other name), as it sealed them under the
///   storage key (base64url), kept in the Keychain beside its store.
///
/// The host subclasses it in its own plugin package, so that Capacitor's CLI finds the class and the
/// host's names stay its own (docs/quickstart/iphone.md, "The page's keys"):
///
/// ```swift
/// @objc(AcmeKeysPlugin)
/// public final class AcmeKeysPlugin: EnigmaLSKeysPlugin, CAPBridgedPlugin {
///     public let identifier = "AcmeKeysPlugin"
///     public let jsName = "AcmeKeys"
///     public let pluginMethods = EnigmaLSKeysPlugin.keysMethods
///     override public class var keys: EnigmaLSKeysConfiguration? { AcmeNames.keys }
/// }
/// ```
///
/// Each call is answered only while the web view shows the site of Capacitor's server address (https,
/// its host and its port); the host's bridge guard should pass the plugin from that site's main frame
/// alone. The keys' work runs off the main queue, one call at a time (KeysCore).
open class EnigmaLSKeysPlugin: CAPPlugin {
    /// The methods the page calls (PluginRules.keysMethods), for the subclass's `pluginMethods`.
    public static let keysMethods: [CAPPluginMethod] = PluginRules.keysMethods.map {
        CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise)
    }

    /// The names the host's phones keep the keys under: its subclass gives them, exactly as its
    /// installed phones made them. nil (the kit's own class) answers every call `NOT_CONFIGURED`.
    open class var keys: EnigmaLSKeysConfiguration? { nil }

    /// The rejection's code for a page that is not the site's.
    open var notHereCode: String { PluginRules.notHereCode }

    private lazy var core: KeysCore? = type(of: self).keys.map { KeysCore(configuration: $0, store: SecureKeyStore(configuration: $0)) }
    private let work = DispatchQueue(label: "enigmals.keys", qos: .userInitiated)

    @objc public func deviceKey(_ call: CAPPluginCall) {
        answer(call) { ["key": try $0.deviceKey()] }
    }

    @objc public func storageKey(_ call: CAPPluginCall) {
        answer(call) { ["key": try $0.storageKey()] }
    }

    @objc public func sign(_ call: CAPPluginCall) {
        let text = call.getString("text")
        answer(call) { ["sig": try $0.sign(text: text)] }
    }

    @objc public func secretGet(_ call: CAPPluginCall) {
        let name = call.getString("name")
        answer(call) { core in
            let value: Any? = try core.secretGet(name: name)
            return ["value": value ?? NSNull()]
        }
    }

    @objc public func secretPut(_ call: CAPPluginCall) {
        let name = call.getString("name"), value = call.getString("value")
        answer(call) {
            try $0.secretPut(name: name, value: value)
            return [:]
        }
    }

    @objc public func secretDelete(_ call: CAPPluginCall) {
        let name = call.getString("name")
        answer(call) {
            try $0.secretDelete(name: name)
            return [:]
        }
    }

    /// Answers the site's own page (the web view's address read on the main queue), the work done on `work`.
    private func answer(_ call: CAPPluginCall, _ run: @escaping (KeysCore) throws -> [String: Any]) {
        DispatchQueue.main.async { [weak self] in
            guard let self, PluginRules.onSite(self.bridge?.webView?.url, site: self.bridge?.config.serverURL) else {
                return call.reject("Not available here", self?.notHereCode ?? PluginRules.notHereCode)
            }
            guard let core = self.core else { return call.reject("No keys configured", "NOT_CONFIGURED") }
            self.work.async {
                do {
                    call.resolve(try run(core))
                } catch let failure as KeysFailure {
                    call.reject("The keys did not answer", failure.code)
                } catch {
                    call.reject("The keys did not answer", "FAILED")
                }
            }
        }
    }
}
