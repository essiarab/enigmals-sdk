import Foundation
import CoreLocation

/// Why the page's bridge gets no keys, or could not hand over: `code` is what the web kit says
/// (`LocationState.away.error`).
public enum EnigmaLSPlaceError: Error, Equatable {
    case trouble(PlaceTrouble)
    /// No App Group, no location push extension, its entitlement missing, or no token from Apple now
    case unavailable
    /// What the page handed over is no material of this version, or the service's address no https one
    case invalid

    public var code: String {
        switch self {
        case .trouble(let trouble): return trouble.rawValue
        case .unavailable: return "unavailable"
        case .invalid: return "invalid"
        }
    }
}

/// A place given while the app is closed (docs/design/away-places.md): what the app's bridge to its page
/// calls (the web kit's `LocationPort.away`). The page certifies the phone's keys and hands over what a
/// place is sealed with; from then on the app's location push extension (EnigmaLSLocationPushService)
/// gives one when the service wakes it, by itself, and never starts the page.
///
/// The app and the extension name their App Group in their Info.plist (`EnigmaLSAppGroup`, as the other
/// extensions do); the app has the location push entitlement and asks for "Always" itself, where its
/// person turns this on: the kit never asks.
public enum EnigmaLSPlace {
    /// The Info.plist key the app and its extensions name their App Group by
    public static let appGroupKey = "EnigmaLSAppGroup"
    private static let queue = DispatchQueue(label: "enigmals-place", qos: .userInitiated)
    private static let tokenTimeout: TimeInterval = 20
    /// Kept while the app runs: Core Location's answers come to a manager that is still there
    private static var pushes: CLLocationManager?

    /// `keys()`: the public halves, the address of the phone's location pushes, the app's version and the
    /// last number given, as the page takes them. Asked at each opening, which is also when iOS wants the
    /// monitoring of location pushes begun. `done` on the main thread.
    public static func keys(_ done: @escaping (Result<[String: Any], EnigmaLSPlaceError>) -> Void) {
        let end = { (result: Result<[String: Any], EnigmaLSPlaceError>) in DispatchQueue.main.async { done(result) } }
        queue.async {
            guard let parts = PlaceParts.ofThisApp() else { return end(.failure(.unavailable)) }
            if let trouble = PlacePhone.trouble() { return end(.failure(.trouble(trouble))) }
            guard let token = pushToken(), let (key, agree) = try? parts.keys.publicKeys() else { return end(.failure(.unavailable)) }
            end(.success(["key": key, "agree": agree, "push": ["kind": "apns-location", "token": token],
                          "platform": "ios", "app": version(), "sent": parts.store.read().sent]))
        }
    }

    /// `hold(material)`: what places are sealed with from now on, in place of what was held. `service` is
    /// the site the service's `/api/msg/v1/places` answers on (https), or the whole address of a door of
    /// the host's own with `door`.
    public static func hold(_ material: [String: Any], service: URL, door: URL? = nil, _ done: @escaping (EnigmaLSPlaceError?) -> Void) {
        let end = { (error: EnigmaLSPlaceError?) in DispatchQueue.main.async { done(error) } }
        let address = door ?? URL(string: PlaceDoor.path, relativeTo: service)?.absoluteURL
        guard let held = PlaceHeld(material: material), let address, address.scheme == "https" else { return end(.invalid) }
        queue.async {
            guard let parts = PlaceParts.ofThisApp() else { return end(.unavailable) }
            do {
                try parts.store.change { state in
                    state.held = held
                    state.door = address
                    state.sent = max(state.sent, held.sent ?? 0)
                    state.refused = 0
                }
                end(nil)
            } catch {
                end(.unavailable)
            }
        }
    }

    /// `drop()`: nothing is held any more, its keys are gone, and iOS wakes the extension no more. Also
    /// what an app calls as its person signs out.
    public static func drop(_ done: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            // Of a phone that never began, or began in an earlier run of the app, too
            (pushes ?? CLLocationManager()).stopMonitoringLocationPushes()
            pushes = nil
        }
        queue.async {
            if let parts = PlaceParts.ofThisApp() {
                _ = try? parts.store.change { $0 = $0.forgotten }
                try? parts.keys.forget()
            }
            if let done { DispatchQueue.main.async(execute: done) }
        }
    }

    /// Whether the page handed over what a place is sealed with.
    public static func holds() -> Bool { PlaceParts.ofThisApp()?.store.read().held != nil }

    /// When the service last took a place given here, with the app closed; nil: never yet. Outlives
    /// `drop`. Read from what the extension keeps in the App Group: nothing calls the app.
    public static func last() -> Date? {
        PlaceParts.ofThisApp()?.store.read().given.map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }

    /// The token this phone's location pushes go to, hexadecimal; nil without the extension, its
    /// entitlement or a connection. Not on the main thread.
    private static func pushToken() -> String? {
        let came = DispatchSemaphore(value: 0)
        var token: String?
        DispatchQueue.main.async {
            let manager = pushes ?? CLLocationManager()
            pushes = manager
            manager.startMonitoringLocationPushes { data, _ in
                token = data?.map { String(format: "%02x", $0) }.joined()
                came.signal()
            }
        }
        guard came.wait(timeout: .now() + tokenTimeout) == .success else { return nil }
        return token
    }

    private static func version() -> String {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        return String("\(name) (\(build))".prefix(40))
    }
}

/// What a running app or extension keeps of it, by the App Group its Info.plist names.
struct PlaceParts {
    var store: PlaceStore
    var keys: PlaceKeys

    static func ofThisApp() -> PlaceParts? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: EnigmaLSPlace.appGroupKey) as? String, !group.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let keys = PlaceKeys(group: group) else { return nil }
        return PlaceParts(store: PlaceStore(folder: container.appendingPathComponent("Library/Application Support/enigmals-place"), key: keys.storageKey), keys: keys)
    }
}
