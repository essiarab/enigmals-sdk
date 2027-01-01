import Foundation

/// The keys this iPhone relied on for the calls it took, as marks for the app's page (docs/design/key-log.md
/// 5.6): the page holds them against the keys it checked, and warns its person where a service showed the app
/// another one. The text names nobody, since Android's goes in an address: `who` and `mark` are hashes made
/// with this phone's call key. The page's half is web/keys/engine/identity/callPins.js; the shared example is
/// contracts/fixtures/e2ee/call-pins.json.
public struct CallPinMarks {
    /// People in one text for each person signed in: the newest, and as many of the others in turn.
    static let each = 10
    /// Persons signed in on this phone, the last ones first.
    static let persons = 2

    private let key: String
    private let crypto: CallCrypto

    public init(key: String, crypto: CallCrypto) {
        self.key = key
        self.crypto = crypto
    }

    /// `<who of the person>,<who>.<generation>.<mark>…`, a `;` between two persons; nil where nothing is
    /// pinned. `turn` picks which of the older ones go along: another number, others.
    public func text(_ pins: [(me: String, user: String, pin: KeyPin)], turn: Int) -> String? {
        var persons: [String] = []
        for one in pins where !persons.contains(where: { SignedTexts.same($0, one.me) }) { persons.append(one.me) }
        let parts = persons.suffix(Self.persons).reversed().map { me in
            let people = pins.filter { SignedTexts.same($0.me, me) }
            return ([who(me)] + Self.picked(people, turn: turn).map { "\(who($0.user)).\($0.pin.gen).\(mark($0.user, $0.pin))" }).joined(separator: ",")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ";")
    }

    private static func picked<One>(_ all: [One], turn: Int) -> [One] {
        let older = Array(all.dropLast(each))
        let from = older.isEmpty ? 0 : (turn % older.count) * each % older.count
        return all.suffix(each) + (older[from...] + older[..<from]).prefix(each)
    }

    func who(_ user: String) -> String { short("comms-callpin-who.v1|\(key)|\(user)", 8) }

    func mark(_ user: String, _ pin: KeyPin) -> String { short("comms-callpin-key.v1|\(key)|\(user)|\(pin.gen)|\(pin.ak)", 16) }

    private func short(_ text: String, _ bytes: Int) -> String { SignedTexts.b64(crypto.sha256(Data(text.utf8)).prefix(bytes)) }
}
