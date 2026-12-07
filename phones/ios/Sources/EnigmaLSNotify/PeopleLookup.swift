import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where the host answers who a reference is, and the token only this phone holds for it (docs/design/
/// phone-notification-avatars.md 5). The app gives both (`EnigmaLSNotify.setSource`), never the push.
public struct NotifySource: Codable, Equatable {
    /// `GET <lookup>/<reference>`, https only
    public let lookup: URL
    public let token: String

    public init?(lookup: URL, token: String) {
        guard lookup.scheme == "https", lookup.host != nil, !token.isEmpty, token.count <= 512,
              !token.contains(where: { $0.isNewline || $0 == " " }) else { return nil }
        self.lookup = lookup
        self.token = token
    }
}

/// What the host's lookup said of a reference.
public enum LookupAnswer: Equatable {
    /// Its name and, when it has one, its picture as the host sent it (a JPEG, PNG or WebP)
    case found(name: String, picture: Data?)
    /// 404: not shown to this phone, whatever the reason; the phone forgets what it kept
    case gone
    /// Anything else: no answer in time, a 5xx, a 429, a redirect, an answer that is not one
    case failed
}

/// One request to the host's lookup, made by the transport the app runs on (URLSession on a phone:
/// no cookie, no cache, no redirect followed). `done` is called once.
public protocol LookupTransport {
    func get(_ request: URLRequest, done: @escaping (_ status: Int?, _ body: Data?) -> Void)
}

/// The host's lookup: the request (the phone's token as a bearer, no cookie, 2 s) and how its answer
/// reads (`200 { v: 1, name, avatar }` of at most 64 KB, the avatar base64 of at most 48 KB or null;
/// `404`; anything else a failure).
public struct PeopleLookup {
    public static let timeout: TimeInterval = 2
    public static let maxBody = 64 * 1024
    public static let maxPicture = 48 * 1024
    public static let maxName = 80

    public let source: NotifySource
    let transport: LookupTransport

    public init(source: NotifySource, transport: LookupTransport) {
        self.source = source
        self.transport = transport
    }

    /// The request for one reference.
    public func request(_ reference: String) -> URLRequest {
        var request = URLRequest(url: source.lookup.appendingPathComponent(reference), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: PeopleLookup.timeout)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue("Bearer \(source.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// Asks the host who a reference is; `done` once.
    public func ask(_ reference: String, done: @escaping (LookupAnswer) -> Void) {
        guard NotifyPush.isReference(reference) else { return done(.failed) }
        transport.get(request(reference)) { status, body in done(PeopleLookup.answer(status: status, body: body)) }
    }

    /// How an answer reads.
    public static func answer(status: Int?, body: Data?) -> LookupAnswer {
        if status == 404 { return .gone }
        guard status == 200, let body, body.count <= maxBody,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              (json["v"] as? NSNumber)?.intValue == 1,
              let name = json["name"] as? String else { return .failed }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxName else { return .failed }
        switch json["avatar"] {
        case nil, is NSNull:
            return .found(name: trimmed, picture: nil)
        case let encoded as String:
            guard let picture = Data(base64Encoded: encoded), !picture.isEmpty, picture.count <= maxPicture, isPicture(picture) else { return .failed }
            return .found(name: trimmed, picture: picture)
        default:
            return .failed
        }
    }

    /// A JPEG, a PNG or a WebP, by its first bytes
    static func isPicture(_ data: Data) -> Bool {
        let head = [UInt8](data.prefix(12))
        if head.starts(with: [0xFF, 0xD8, 0xFF]) { return true }
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return true }
        return head.count == 12 && head[0..<4].elementsEqual([0x52, 0x49, 0x46, 0x46]) && head[8..<12].elementsEqual([0x57, 0x45, 0x42, 0x50])
    }
}
