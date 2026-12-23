import Foundation
import CoreLocation
import os

/// The location push extension's body (docs/design/away-places.md 2): the service wakes it because
/// somebody who may asked where the phone is, or because it is time for the regular place; it takes one
/// fix, seals it for the groups the page handed over, posts it, and ends. An app's extension is a subclass
/// and nothing else (`final class LocationPushService: EnigmaLSLocationPushService {}`), its Info.plist
/// naming the App Group (`EnigmaLSAppGroup`) and the extension point `com.apple.location.push.service`;
/// the app has the entitlement `com.apple.developer.location.push`.
///
/// iOS starts it with the app closed too, in a process of its own: it links only EnigmaLSPlace (no WebRTC,
/// no page). It cannot see whether the app is on the screen, whose page answers by itself: at worst the
/// phone is found twice in a minute.
open class EnigmaLSLocationPushService: NSObject, CLLocationPushServiceExtension {
    /// The kind of the push that wakes it (the service's WAKE_KIND)
    public static let pushKind = "enigmals-place"
    private static let log = Logger(subsystem: "enigmals", category: "place")

    private let lock = NSLock()
    private var completion: (() -> Void)?
    private var session: AnyObject?

    public func didReceiveLocationPushPayload(_ payload: [String: Any], completion: @escaping () -> Void) {
        lock.lock()
        self.completion = completion
        lock.unlock()
        guard payload["kind"] as? String == Self.pushKind, let parts = PlaceParts.ofThisApp() else { return end() }
        // Apple's advice since iOS 18: said for as long as the extension runs, on "Always" given before
        if #available(iOS 18.0, *) { session = CLServiceSession(authorization: .always) }
        let why = PlaceWhy(rawValue: payload["why"] as? String ?? "") ?? .ask
        DispatchQueue.global(qos: .userInitiated).async {
            let phone = PlacePhone()
            let giver = PlaceGiver(
                book: parts.store, sealer: parts.keys.sealer, finder: phone.find, door: PlaceDoor.shared.post,
                now: { Int64(Date().timeIntervalSince1970 * 1000) },
                pause: { Thread.sleep(forTimeInterval: Double($0) / 1000) },
                newShare: { (0..<12).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined() })
            do {
                let done = try giver.give(why)
                Self.log.info("place: \(done.rawValue, privacy: .public)")
            } catch {
                // A phone not unlocked since its start, a full disk: the next wake, or the next opening, puts it right
                Self.log.error("place: not given")
            }
            self.end()
        }
    }

    /// It took too long: this wake is over, the next one gives.
    public func serviceExtensionWillTerminate() { end() }

    private func end() {
        lock.lock()
        let completion = self.completion
        self.completion = nil
        lock.unlock()
        completion?()
    }
}
