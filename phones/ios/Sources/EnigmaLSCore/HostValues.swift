import Foundation

// The values of call protocol 2 that are a host's own (docs/design/protocol-v2.md 2, shared/values.js):
// a call's context, a locator, the relay's time limit, a standing notice, and what the app is asked to
// open. The kit reads none of them for meaning: it checks their shape, keeps them and hands them back.

/// The relay's time limit of a call, the host's numbers (`relayLimit`): warned at `warnS` (0: no
/// warning), ended at `limitS`, both counted on a relayed path only.
public struct RelayLimit: Equatable, Sendable {
    public static let minS = 60
    public static let maxS = 86_400

    public let warnS: Int
    public let limitS: Int

    public init?(warnS: Int, limitS: Int) {
        guard (RelayLimit.minS...RelayLimit.maxS).contains(limitS), (0...limitS).contains(warnS) else { return nil }
        self.warnS = warnS
        self.limitS = limitS
    }

    /// `{ warnS, limitS }` of whole seconds within the bounds, or nil (none, `null`, or not one).
    public init?(json: JSON?) {
        guard let warn = json?["warnS"]?.number, let limit = json?["limitS"]?.number,
              warn == warn.rounded(), limit == limit.rounded(), abs(warn) <= Double(RelayLimit.maxS),
              abs(limit) <= Double(RelayLimit.maxS) else { return nil }
        self.init(warnS: Int(warn), limitS: Int(limit))
    }
}

/// A call's context: the host's own flat object, opaque to the kit, given back as the host checked it.
public enum HostContext {
    public static let maxEntries = 8
    public static let maxValue = 200
    public static let maxBytes = 512

    /// The context itself when it is one (at most 8 names of a letter and up to 31 letters, digits or
    /// `_`, each a string of at most 200 characters or null, at most 512 bytes as JSON), else nil.
    public static func checked(_ value: JSON?) -> JSON? {
        guard let value, let fields = value.object, fields.count <= maxEntries else { return nil }
        for (name, item) in fields {
            guard name.range(of: #"^[A-Za-z][A-Za-z0-9_]{0,31}$"#, options: .regularExpression) != nil else { return nil }
            switch item {
            case .null: continue
            case .string(let text) where text.count <= maxValue: continue
            default: return nil
            }
        }
        return value.serialized().utf8.count <= maxBytes ? value : nil
    }
}

/// A host's locator: a path of its site, a deep link, a screen's name. 1 to 500 characters with no
/// control character; the kit hands it to its app unchanged and makes none.
public enum Locator {
    public static let max = 500

    public static func checked(_ text: String?) -> String? {
        guard let text, (1...max).contains(text.count),
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return text
    }
}

/// What the kit asks its app to open (call-protocol.md section 6, `open(target)`): the app decides where
/// each is. The kit makes no path.
public enum OpenTarget: Equatable, Sendable {
    /// The conversation of the call, by the host's locator; nil: the host gave none, the app chooses.
    case conversation(String?)
    /// The meeting a call grew into, by its id.
    case meeting(String)
    /// The call, by the other person's id (no locator was given).
    case call(String)
    /// The call handed to the app's page with its Add someone open, continued with this media.
    case addSomeone(locator: String?, peerId: String, media: CallMedia)
}

/// A standing notice of the host's about the other side (`call-notice`, `call-state`'s `notices`).
public enum StandingNotices {
    /// The one code the protocol words itself: the kit's own sentence, in its six languages.
    public static let assistant = "assistant"
    /// At most this many at once.
    public static let max = 4
    public static let maxText = 200

    /// The notice of `{ from, code, text? }`, or nil: a code of the wrong shape, or one the protocol does
    /// not word that comes without its text. The text is kept as plain text.
    public static func read(from: String?, code: String?, text: String?) -> CallNotice? {
        guard let from, !from.isEmpty, let code, code.range(of: #"^[a-z0-9-]{1,40}$"#, options: .regularExpression) != nil else { return nil }
        let plain = text.map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : String($0.prefix(maxText)) }
        guard code == assistant || plain != nil else { return nil }
        return .standing(from: from, code: code, text: plain)
    }
}
