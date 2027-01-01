import AVFoundation
import Foundation
import UIKit
import UserNotifications
import Capacitor
import EnigmaLSNotify
import EnigmaLSShell

/// The calls' side of an app whose page runs in Capacitor's web view: the methods the web kit's shell
/// (web/client/src/shell.ts, `ios: { plugin: <name> }`) and the host's page call on the host's plugin.
/// The host's own plugin subclasses it and adds its own methods (docs/quickstart/iphone.md, "A page in
/// Capacitor's web view"):
///
/// ```swift
/// @objc(AcmeAppPlugin)
/// public final class AcmeAppPlugin: EnigmaLSShellPlugin, CAPBridgedPlugin {
///     public let identifier = "AcmeAppPlugin"
///     public let jsName = "AcmeApp"
///     public let pluginMethods = [CAPPluginMethod(name: "info", returnType: CAPPluginReturnPromise)] + EnigmaLSShellPlugin.shellMethods
///     override public func pairPushToken(_ done: @escaping (String?) -> Void) { pushes.token(done) }
/// }
/// ```
///
/// The pairing and the people's lookup are the service's by default (a tenant whose phones the service
/// keeps: `PluginRules.servicePairPath`, `servicePeoplePath`); a host that keeps its phones itself
/// names its own routes (`override public var pairPath: String? { "api/phones/pair/confirm" }`, and
/// `peopleLookup(site:)`).
///
/// - `voipToken() → { voipToken }`: this iPhone's PushKit token, or null.
/// - `callKey() → { callKey }`: the public half of this iPhone's call key (SPKI, base64url), or null until
///   it is paired for calls: the page puts it on the person's signed device list.
/// - `callPins() → { callPins }`: the keys this iPhone relied on for the calls it took, as marks that name
///   nobody, or null: the page holds them against its own (docs/design/key-log.md 5.6).
/// - `pair({ code }) → { registered }`: posts the one-time code the signed-in page got from the host's
///   server, with the host's push token (`pairPushToken`), the PushKit token and the kit's pairing
///   fields (`EnigmaLS.pairingFields`), to `pairPath` on the site, from here: no cookie of the page's,
///   no redirect followed. 201 is `true`, 401 `false` (the code expired, was used, or of a session that
///   ended); rejected `BAD_CODE`, `NO_TOKEN`, `UNAVAILABLE` (no `pairPath`), `OFFLINE`, `REFUSED`.
/// - `startCall({ code }) → { started }`: places the call the page asked for (its one-time start code)
///   under CallKit, so that it goes on when the phone locks; rejected `FALLBACK` when it cannot be (the
///   page then places it itself), `BAD_CODE`.
/// - `showCall()`: the call screen, full screen.
/// - `callChecks() → { notifications, microphone, camera }`: what a call on this iPhone needs, each
///   "granted", "denied" or "prompt". Asks nothing.
/// - `openCallSetting({ item })`: an item iOS never asked for is asked now; one refused opens the app's
///   page in Settings (its notifications' page from iOS 16). `BAD_ITEM` for another item.
/// - `notifyPeople({ token })`: the phone's lookup token for its notifications' people, kept by
///   EnigmaLSNotify with the host's lookup address on the site (`peopleLookup`); `token: null` (sign-out)
///   forgets them. `BAD_TOKEN` when there is no lookup or the token is refused.
/// - `notifyPrefetch({ refs })`: the people the page lists, fetched now when the phone does not keep
///   them fresh.
///
/// Each answers only while the web view shows the site of Capacitor's server address (https, its host
/// and its port): `notHereCode` otherwise. The host's bridge guard should pass its plugin from that
/// site's main frame alone.
open class EnigmaLSShellPlugin: CAPPlugin {
    /// The call methods (PluginRules.shellMethods), for the subclass's `pluginMethods`.
    public static let shellMethods: [CAPPluginMethod] = PluginRules.shellMethods.map {
        CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise)
    }

    /// How long the pairing's request may take
    private static let pairTimeout: TimeInterval = 8

    /// The rejection's code for a page that is not the site's.
    open var notHereCode: String { PluginRules.notHereCode }

    /// The pairing route, relative to the site: the service's (`PluginRules.servicePairPath`), or the
    /// host's own where it keeps its phones itself; nil: `pair` is rejected `UNAVAILABLE`.
    open var pairPath: String? { PluginRules.servicePairPath }

    /// The host's push token of this iPhone (its own notifications' service), or nil: `pair` is then
    /// rejected `NO_TOKEN`. The kit's own: the PushKit token.
    open func pairPushToken(_ done: @escaping (String?) -> Void) {
        DispatchQueue.main.async { done(EnigmaLS.voipToken) }
    }

    /// The lookup address of the notifications' people on the site: the service's
    /// (`PluginRules.servicePeoplePath`), or the host's own; nil: no such lookup.
    open func peopleLookup(site: URL) -> URL? { site.appendingPathComponent(PluginRules.servicePeoplePath) }

    /// The site the app shows: the server's address, https only.
    public var siteURL: URL? { PluginRules.site(bridge?.config.serverURL) }

    /// Whether the web view shows the site now.
    public func onOwnPage() -> Bool {
        PluginRules.onSite(bridge?.webView?.url, site: bridge?.config.serverURL)
    }

    private lazy var pairSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = EnigmaLSShellPlugin.pairTimeout
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    // MARK: - The methods

    @objc public func voipToken(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        DispatchQueue.main.async {
            if let token = EnigmaLS.voipToken {
                call.resolve(["voipToken": token])
            } else {
                call.resolve(["voipToken": NSNull()])
            }
        }
    }

    @objc public func callKey(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        DispatchQueue.main.async {
            if let key = EnigmaLS.callKey {
                call.resolve(["callKey": key])
            } else {
                call.resolve(["callKey": NSNull()])
            }
        }
    }

    @objc public func callPins(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        DispatchQueue.main.async {
            EnigmaLS.callPins { marks in
                if let marks {
                    call.resolve(["callPins": marks])
                } else {
                    call.resolve(["callPins": NSNull()])
                }
            }
        }
    }

    @objc public func pair(_ call: CAPPluginCall) {
        guard onOwnPage(), let site = siteURL else { return call.reject("Not available here", notHereCode) }
        let code = call.getString("code")
        guard PluginRules.isPairCode(code), let code else { return call.reject("Invalid code", "BAD_CODE") }
        guard let path = pairPath else { return call.reject("No pairing in this app", "UNAVAILABLE") }
        pairPushToken { [weak self] token in
            guard let self else { return }
            guard let token else { return call.reject("No notifications on this iPhone", "NO_TOKEN") }
            var request = URLRequest(url: site.appendingPathComponent(path))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpShouldHandleCookies = false
            var body: [String: Any] = ["code": code, "token": token, "platform": "ios"]
            // Its PushKit token too, when it has one: its calls ring like a phone call
            if let voip = EnigmaLS.voipToken { body["voipToken"] = voip }
            // And its call key (the device key's public half, made in the Secure Enclave): its calls
            // can then run in the app
            EnigmaLS.pairingFields(pushToken: token)?.forEach { body[$0.key] = $0.value }
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
            self.pairSession.dataTask(with: request) { _, response, error in
                guard error == nil, let status = (response as? HTTPURLResponse)?.statusCode else {
                    return call.reject("The server could not be reached", "OFFLINE")
                }
                guard let registered = PluginRules.paired(status: status) else {
                    return call.reject("The server answered \(status)", "REFUSED")
                }
                call.resolve(["registered": registered])
            }.resume()
        }
    }

    @objc public func startCall(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        let code = call.getString("code")
        guard PluginRules.isStartCode(code), let code else { return call.reject("Invalid code", "BAD_CODE") }
        EnigmaLS.startCall(code: code) { started in
            if started { call.resolve(["started": true]) } else { call.reject("The call could not be placed here", "FALLBACK") }
        }
    }

    @objc public func showCall(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        EnigmaLS.showCall()
        call.resolve()
    }

    @objc public func callChecks(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            call.resolve([
                "notifications": EnigmaLSShellPlugin.answer(settings.authorizationStatus),
                "microphone": EnigmaLSShellPlugin.answer(AVCaptureDevice.authorizationStatus(for: .audio)),
                "camera": EnigmaLSShellPlugin.answer(AVCaptureDevice.authorizationStatus(for: .video))
            ])
        }
    }

    @objc public func openCallSetting(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        guard let item = call.getString("item"), PluginRules.settingItems.contains(item) else {
            return call.reject("Invalid item", "BAD_ITEM")
        }
        if item == "notifications" {
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                if settings.authorizationStatus == .notDetermined {
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in call.resolve() }
                } else {
                    EnigmaLSShellPlugin.openSettings(item, call)
                }
            }
            return
        }
        let media: AVMediaType = item == "microphone" ? .audio : .video
        if AVCaptureDevice.authorizationStatus(for: media) == .notDetermined {
            AVCaptureDevice.requestAccess(for: media) { _ in call.resolve() }
        } else {
            EnigmaLSShellPlugin.openSettings(item, call)
        }
    }

    @objc public func notifyPeople(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        guard let token = call.getString("token") else {
            EnigmaLSNotify.clear()
            return call.resolve()
        }
        guard let site = siteURL, let lookup = peopleLookup(site: site),
              EnigmaLSNotify.setSource(lookup: lookup, token: token) else { return call.reject("Invalid token", "BAD_TOKEN") }
        call.resolve()
    }

    @objc public func notifyPrefetch(_ call: CAPPluginCall) {
        guard onOwnPage() else { return call.reject("Not available here", notHereCode) }
        let refs = (call.getArray("refs") ?? []).compactMap { $0 as? String }.filter(NotifyPush.isReference)
        EnigmaLSNotify.prefetch(refs: Array(refs.prefix(PeopleResolver.prefetchAtMost)))
        call.resolve()
    }

    // MARK: - iOS's answers

    /// iOS's answer for the camera or the microphone, as the page reads it: "granted", "denied"
    /// (refused, or restricted by Screen Time or a profile) or "prompt" (never asked).
    public static func answer(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "granted"
        case .notDetermined: return "prompt"
        default: return "denied"
        }
    }

    /// iOS's answer for the app's notifications, as the page reads it.
    public static func answer(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .authorized, .provisional, .ephemeral: return "granted"
        case .denied: return "denied"
        default: return "prompt"
        }
    }

    /// The app's page in Settings (its notifications' page for "notifications", iOS 16 and later).
    private static func openSettings(_ item: String, _ call: CAPPluginCall) {
        DispatchQueue.main.async {
            var address = UIApplication.openSettingsURLString
            if item == "notifications", #available(iOS 16.0, *) { address = UIApplication.openNotificationSettingsURLString }
            guard let url = URL(string: address) else { return call.reject("No Settings page", "FAILED") }
            UIApplication.shared.open(url) { _ in call.resolve() }
        }
    }
}

/// The pairing's request follows no redirect: the host's server answers it itself, or not at all.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
