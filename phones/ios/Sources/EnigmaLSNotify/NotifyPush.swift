import Foundation

/// What a notification's push says to the app's notification extension (docs/design/
/// phone-notification-avatars.md 4): what it tells, and how the phone may name the other person. The
/// service puts these beside the page a tap opens in the push's data, which Firebase hands Apple as the
/// payload's own keys. A person is an opaque reference (1 to 64 of `[A-Za-z0-9_-]`), a key into this
/// phone's cache and its host's lookup and nothing else: the push carries no name, no picture and no
/// address, so a push that is not the host's can make the extension ask nowhere but the lookup the app
/// configured.
public struct NotifyPush: Equatable {
    public enum Kind: String {
        case message
        case missedCall = "missed-call"
    }

    public let kind: Kind
    /// The other person: the sender of a message, the caller of a missed call
    public let person: String
    /// The group a message was written in
    public let group: String?
    /// A missed call's: video or voice
    public let video: Bool
    /// A missed call's Recents handle, sealed by the service for this phone (a call-back from the
    /// person's entry goes out as one from Recents)
    public let handle: String?
    /// The notifications of one conversation share it (the push's tag): the intent's conversation
    public let thread: String?

    /// The push's fields, or nil when it names nobody the extension can show (the push then shows as it came).
    public init?(userInfo: [AnyHashable: Any]) {
        guard let raw = userInfo["kind"] as? String, let kind = Kind(rawValue: raw),
              let person = userInfo["person"] as? String, NotifyPush.isReference(person) else { return nil }
        self.kind = kind
        self.person = person
        let group = userInfo["group"] as? String
        self.group = kind == .message && group.map(NotifyPush.isReference) == true ? group : nil
        self.video = kind == .missedCall && (userInfo["media"] as? String) != "audio"
        let handle = userInfo["handle"] as? String
        self.handle = kind == .missedCall && handle.map(NotifyPush.isHandle) == true ? handle : nil
        let tag = userInfo["tag"] as? String
        self.thread = tag.flatMap { $0.isEmpty || $0.count > 64 ? nil : $0 }
    }

    /// 1 to 64 of letters, digits, `_` and `-`
    public static func isReference(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return !bytes.isEmpty && bytes.count <= 64 && bytes.allSatisfy(isReferenceByte)
    }

    /// A sealed handle: base64url of at most 200 characters (the service's handle.js)
    static func isHandle(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        return !bytes.isEmpty && bytes.count <= 200 && bytes.allSatisfy(isReferenceByte)
    }

    private static func isReferenceByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A) || byte == 0x5F || byte == 0x2D
    }
}
