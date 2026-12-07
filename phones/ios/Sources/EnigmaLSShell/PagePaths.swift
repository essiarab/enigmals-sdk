import Foundation

/// What the kit takes from the service and the system as text, trusted for nothing more than its
/// shape. Foundation only (tested on Linux). A host's locator (a ring's `url`, a session's `path`) is
/// EnigmaLSCore's `Locator`: opaque, handed to the app unchanged.
public enum PagePaths {
    /// A call's handle as CallKit keeps it for the Phone app's Recents: the service's sealed value,
    /// URL-safe characters only, 1 to 1,024 of them.
    public static func isHandle(_ value: String) -> Bool {
        (1...1024).contains(value.count)
            && value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._~:-".unicodeScalars.contains($0)) }
    }
}

/// What a VoIP push of the service holds, trusted for nothing more: a call id and a ticket of the
/// service's shape, the name as plain text (no control or format characters, 80 characters at most),
/// audio or video. Anything else is no invite.
public struct CallInvite: Equatable {
    public let callId: String
    public let name: String
    public let video: Bool
    public let ticket: String

    public init?(_ payload: [AnyHashable: Any]) {
        guard let callId = payload["callId"] as? String, callId.range(of: #"^[A-Za-z0-9_.:-]{1,100}$"#, options: .regularExpression) != nil,
              let ticket = payload["ticket"] as? String, ticket.range(of: #"^[A-Za-z0-9_-]{1,300}\.[A-Za-z0-9_-]{1,100}$"#, options: .regularExpression) != nil,
              let rawName = payload["name"] as? String else { return nil }
        let plain = String(String.UnicodeScalarView(rawName.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return nil }
        self.callId = callId
        self.name = String(plain.prefix(80))
        self.video = (payload["media"] as? String) == "video"
        self.ticket = ticket
    }
}
