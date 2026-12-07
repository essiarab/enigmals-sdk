import Foundation
import Intents
import ImageIO
import Security

/// The app's side of the other person's photo on its notifications (docs/design/
/// phone-notification-avatars.md 5 and 6), shared with its notification extension through the App
/// Group both name in their Info.plist (`EnigmaLSAppGroup`, as the broadcast extension's):
///
/// - `setSource(lookup:token:)`: where the host answers who a reference is, and this phone's own
///   token for it (the host's lookup token: its only power is that lookup). Kept in the group's
///   keychain access group, readable after the phone's first unlock, never leaving this device.
/// - `prefetch(refs:)`: the people the app lists (its conversations), asked of the host when not kept
///   or kept a day or more, so that a known person's notification needs no network.
/// - `clear()`: signing out: the people kept, the source and token, and the interactions donated.
public enum EnigmaLSNotify {
    /// The Info.plist key the app and its extensions name their App Group by
    public static let appGroupKey = "EnigmaLSAppGroup"
    static let keychainService = "enigmals-notify"
    static let keychainAccount = "source"
    static let queue = DispatchQueue(label: "enigmals-notify", qos: .utility)

    /// Sets where the host's lookup answers and this phone's token for it; false for an address that is
    /// not https, an empty token, or no App Group. The page gives the token; the app builds the address.
    @discardableResult
    public static func setSource(lookup: URL, token: String) -> Bool {
        guard let source = NotifySource(lookup: lookup, token: token), let group = appGroup() else { return false }
        return SourceStore.write(source, group: group)
    }

    /// Asks the host of these people when not kept, or kept for a day or more (at most 50, two at a time).
    public static func prefetch(refs: [String]) {
        queue.async { resolver()?.prefetch(refs) }
    }

    /// Forgets everything of the person who signs out: the people kept, the source, the donations.
    public static func clear() {
        if let group = appGroup() {
            SourceStore.write(nil, group: group)
            cache(group: group)?.clear()
        }
        INInteraction.deleteAll { _ in }
    }

    /// The App Group of the running app or extension, from its Info.plist
    static func appGroup() -> String? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: appGroupKey) as? String, !group.isEmpty else { return nil }
        return group
    }

    static func container(group: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static func cache(group: String) -> PeopleCache? {
        container(group: group).map(PeopleCache.init(container:))
    }

    /// The resolver over the group's cache and the host's lookup (none before the app set a source, or
    /// before the phone's first unlock: then only what is kept); nil without an App Group.
    static func resolver() -> PeopleResolver? {
        guard let group = appGroup(), let cache = cache(group: group) else { return nil }
        var ask: PeopleResolver.Ask?
        if let source = SourceStore.read(group: group) {
            let lookup = PeopleLookup(source: source, transport: SessionTransport.shared)
            ask = { reference, done in lookup.ask(reference, done: done) }
        }
        return PeopleResolver(cache: cache, ask: ask, shrink: Picture.small,
                              after: { delay, run in queue.asyncAfter(deadline: .now() + delay) { run() } })
    }
}

/// The lookup's source and token: one keychain item in the App Group's access group
/// (AfterFirstUnlockThisDeviceOnly). Should a phone's keychain refuse the group, a file of the group's
/// container with the same protection holds it instead.
enum SourceStore {
    private static func query(group: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: EnigmaLSNotify.keychainService,
         kSecAttrAccount: EnigmaLSNotify.keychainAccount,
         kSecAttrAccessGroup: group]
    }

    private static func file(group: String) -> URL? {
        EnigmaLSNotify.container(group: group)?.appendingPathComponent("Library/Application Support/\(PeopleCache.folderName)/source.json")
    }

    static func read(group: String) -> NotifySource? {
        var found: CFTypeRef?
        var asked = query(group: group)
        asked[kSecReturnData] = true
        asked[kSecMatchLimit] = kSecMatchLimitOne
        if SecItemCopyMatching(asked as CFDictionary, &found) == errSecSuccess, let data = found as? Data {
            return try? JSONDecoder().decode(NotifySource.self, from: data)
        }
        guard let file = file(group: group), let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(NotifySource.self, from: data)
    }

    /// Keeps the source (nil: forgets it). Whether it is kept.
    @discardableResult
    static func write(_ source: NotifySource?, group: String) -> Bool {
        SecItemDelete(query(group: group) as CFDictionary)
        let file = file(group: group)
        if let file { try? FileManager.default.removeItem(at: file) }
        guard let source, let data = try? JSONEncoder().encode(source) else { return source == nil }
        var item = query(group: group)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { return true }
        guard let file else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: PeopleCache.writeOptions)
            return true
        } catch {
            return false
        }
    }
}

/// The host's lookup over URLSession: no cookie, no cache, no redirect followed, 2 s.
final class SessionTransport: NSObject, LookupTransport, URLSessionTaskDelegate {
    static let shared = SessionTransport()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = PeopleLookup.timeout
        configuration.timeoutIntervalForResource = PeopleLookup.timeout
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    func get(_ request: URLRequest, done: @escaping (Int?, Data?) -> Void) {
        session.dataTask(with: request) { data, response, _ in
            done((response as? HTTPURLResponse)?.statusCode, data)
        }.resume()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never followed: the answer is the redirect itself, which is no answer
        completionHandler(nil)
    }
}

/// A picture as the phone keeps it: ImageIO's thumbnail of at most 160 px, as a JPEG (about 8 KB);
/// nil for data ImageIO cannot read. Never decodes the full picture.
enum Picture {
    static let side = 160

    static func small(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}
