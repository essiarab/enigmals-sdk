import Foundation
import CoreLocation

/// Core Location as the kit needs it: whether the app may know the place while it is closed, the token its
/// location pushes go to, and one fix. Managers are made on the main thread, whose run loop their
/// answers come on.
final class PlacePhone: NSObject, CLLocationManagerDelegate {
    /// As good as it gets for somebody who asked; about 100 m for the regular place.
    private static let limits: [PlaceWhy: TimeInterval] = [.ask: 15, .beat: 10]
    /// A fix this young will do for either, with its true age.
    private static let young: TimeInterval = 60

    private var manager: CLLocationManager?
    private var found: ((PlaceFound) -> Void)?

    /// Why the app may not find the phone while it is closed, or nil: it may. Not on the main thread: iOS
    /// warns that `locationServicesEnabled` may keep it waiting.
    static func trouble() -> PlaceTrouble? {
        guard CLLocationManager.locationServicesEnabled() else { return .off }
        return DispatchQueue.main.sync { CLLocationManager().authorizationStatus } == .authorizedAlways ? nil : .denied
    }

    /// One fix, on a worker's thread, which waits for it.
    func find(_ why: PlaceWhy) -> PlaceFound {
        if let trouble = Self.trouble() { return .not(trouble) }
        let done = DispatchSemaphore(value: 0)
        var answer = PlaceFound.not(.lost)
        DispatchQueue.main.async {
            self.found = { found in
                answer = found
                done.signal()
            }
            let manager = CLLocationManager()
            self.manager = manager
            manager.desiredAccuracy = why == .ask ? kCLLocationAccuracyBest : kCLLocationAccuracyHundredMeters
            if let last = manager.location, -last.timestamp.timeIntervalSinceNow < Self.young, last.horizontalAccuracy >= 0,
               last.horizontalAccuracy <= kCLLocationAccuracyHundredMeters {
                return self.end(.at(Self.fix(last)))
            }
            manager.delegate = self
            manager.requestLocation()
            DispatchQueue.main.asyncAfter(deadline: .now() + (Self.limits[why] ?? 10)) {
                // The best it has, as old as it is: a place of a minute ago is better than none
                self.end(self.manager?.location.map { .at(Self.fix($0)) } ?? .not(.lost))
            }
        }
        done.wait()
        return answer
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last, last.horizontalAccuracy >= 0 else { return }
        end(.at(Self.fix(last)))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let denied = (error as? CLError)?.code == .denied
        end(.not(denied ? .denied : .lost))
    }

    /// On the main thread; the first end counts.
    private func end(_ how: PlaceFound) {
        let found = self.found
        self.found = nil
        manager?.delegate = nil
        manager = nil
        found?(how)
    }

    private static func fix(_ location: CLLocation) -> PlaceFix {
        PlaceFix(lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                 acc: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                 ageMs: max(0, -location.timestamp.timeIntervalSinceNow * 1000))
    }
}
