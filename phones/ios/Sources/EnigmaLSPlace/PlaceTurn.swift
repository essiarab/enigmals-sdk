import Foundation

/// One place of a post: a newer one of the share that stands (`put`), or the first of one the phone
/// begins (`share`).
struct PlaceGive: Equatable {
    var conv: String
    var event: String
    var share: String
    var epoch: Int64
}

/// What a phone does with the service's answer to its post (docs/design/away-places.md 4.3), decided
/// without keys, clock or network: this kit's and the Android kit's replay the same turns
/// (contracts/fixtures/v2/places/turns.json).
struct PlaceTurn {
    /// What is held is forgotten: at once, or once the service did not know the phone so often in a row.
    enum Drop: String { case now, refused }

    /// So many refusals in a row, each at a wake of its own: the phone is not the service's any more.
    static let refusals = 3

    var convs: [PlaceConv]
    /// Given again at once: with a newer base, or for another share.
    var again: [String] = []
    /// Given again after a while: nobody has wrapped the base yet, or a removal waits for its commit.
    var wait: [String] = []
    var drop: Drop?

    /// - Parameter open: the base a wrap holds for this conversation and epoch, or nil.
    static func next(convs: [PlaceConv], gives: [PlaceGive], status: Int, answer: [String: Any]?,
                     open: (PlaceConv, Int64, PlaceWrap) -> String?) -> PlaceTurn {
        if status == 401 { return PlaceTurn(convs: convs, drop: .refused) }
        if status == 403 { return PlaceTurn(convs: convs, drop: .now) }
        let results = status == 200 ? answer?["results"] as? [[String: Any]] ?? [] : []
        var turn = PlaceTurn(convs: convs)
        for (index, held) in convs.enumerated() {
            guard let result = results.first(where: { $0["conv"] as? String == held.conv }),
                  let give = gives.first(where: { $0.conv == held.conv }) else { continue }
            if result["ok"] as? Bool == true {
                turn.convs[index].share = give.share
                continue
            }
            switch result["code"] as? String {
            case "not_found":
                turn.convs[index].share = (result["share"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                turn.again.append(held.conv)
            case "stale_epoch":
                if let newer = newer(held, result, open) {
                    turn.convs[index] = newer
                    turn.again.append(held.conv)
                } else {
                    turn.wait.append(held.conv)
                }
            case "commit_needed":
                turn.wait.append(held.conv)
            default:
                // One place sent on purpose stands, the host lets it no more, or too much was asked
                break
            }
        }
        return turn
    }

    /// Only forward: whoever was removed knows the bases of before, and a wrap of one, offered again,
    /// would have the phone seal for them.
    private static func newer(_ held: PlaceConv, _ result: [String: Any], _ open: (PlaceConv, Int64, PlaceWrap) -> String?) -> PlaceConv? {
        guard let epoch = (result["epoch"] as? NSNumber)?.int64Value, epoch > held.epoch else { return nil }
        for one in result["wraps"] as? [[String: Any]] ?? [] {
            guard let by = one["by"] as? [String: Any], let user = by["user"] as? String, let device = by["device"] as? String,
                  let eph = one["eph"] as? String, let box = one["box"] as? String, let sig = one["sig"] as? String,
                  let base = open(held, epoch, PlaceWrap(byUser: user, byDevice: device, eph: eph, box: box, sig: sig)) else { continue }
            var after = held
            after.epoch = epoch
            after.base = base
            return after
        }
        return nil
    }
}
