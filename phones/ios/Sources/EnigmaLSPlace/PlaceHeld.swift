import Foundation

/// A device in a group, by its key: whom a later base is taken from.
struct PlaceDevice: Codable, Equatable {
    var user: String
    var device: String
    var key: String
}

/// A conversation the phone gives its person's place in: the share under way (nil: the phone begins
/// one), and the group's base of an epoch.
struct PlaceConv: Codable, Equatable {
    var conv: String
    var share: String?
    var epoch: Int64
    var base: String
    var devices: [PlaceDevice]
}

/// A base wrapped for this phone by a member's device, as the service hands it on.
struct PlaceWrap: Equatable {
    var byUser: String
    var byDevice: String
    var eph: String
    var box: String
    var sig: String
}

/// What the page handed over (the web kit's `AwayMaterial`, web/client/src/away.ts).
struct PlaceHeld: Codable, Equatable {
    var v: Int
    var tenant: String
    var user: String
    var device: String
    var notAfter: Int64
    /// The highest number of the page's own places; beside it, `PlaceState.sent` counts on.
    var sent: Int64?
    var convs: [PlaceConv]

    /// nil for what is no material of this version.
    init?(material: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(material),
              let data = try? JSONSerialization.data(withJSONObject: material),
              let held = try? JSONDecoder().decode(PlaceHeld.self, from: data),
              held.v == 1, held.convs.allSatisfy({ PlaceTexts.unb64($0.base)?.count == 32 }) else { return nil }
        self = held
    }
}

/// The phone's own limits, whatever wakes it (docs/design/away-places.md 6): one fix a minute, and a
/// bucket of asks that refills one at a time. The service keeps the same ones; a service that does not
/// empties no battery.
struct PlacePace: Codable, Equatable {
    static let everyMs: Int64 = 60_000
    static let bucket = 20
    static let refillMs: Int64 = 360_000

    var last: Int64
    var left: Int
    var since: Int64

    /// The pace after this wake, or nil: not now. A clock that went back begins it anew.
    static func take(_ before: PlacePace?, now: Int64, ask: Bool) -> PlacePace? {
        let known = before.flatMap { $0.last <= now ? $0 : nil }
        if let known, now - known.last < everyMs { return nil }
        let pace = known ?? PlacePace(last: now, left: bucket, since: now)
        guard ask else { return PlacePace(last: now, left: pace.left, since: pace.since) }
        let more = (now - pace.since) / refillMs
        let has = Int(min(Int64(bucket), Int64(pace.left) + more))
        guard has >= 1 else { return nil }
        return PlacePace(last: now, left: has - 1, since: has == bucket ? now : pace.since + more * refillMs)
    }
}

/// All the phone keeps of it, in one sealed file (PlaceStore).
struct PlaceState: Codable, Equatable {
    var held: PlaceHeld?
    /// Where the service takes a place, as the app gave it with what is held.
    var door: URL?
    /// The highest number of a place or a post of this phone, the page's included.
    var sent: Int64 = 0
    var pace: PlacePace?
    /// How often in a row the service did not know the phone.
    var refused = 0
    /// When the service last took a place given here (ms since 1970)
    var given: Int64?

    /// Nothing held any more; numbers, limits and when the last place was given outlive it.
    var forgotten: PlaceState { PlaceState(sent: sent, pace: pace, given: given) }
}
