import Foundation

/// A person (or a group) as this phone shows them on a notification: their name and, for a person
/// with one, a small picture (a JPEG of at most 160 px, made small before it is kept).
public struct NotifyPerson: Equatable {
    public let name: String
    public let picture: Data?
    /// When the host's lookup said it
    public let at: Date

    public init(name: String, picture: Data?, at: Date) {
        self.name = name
        self.picture = picture
        self.at = at
    }
}

/// The people this phone was told of, in the app's group container (docs/design/
/// phone-notification-avatars.md 6): one small JSON (the name, when it was said) and one JPEG a
/// reference, each written whole, so the app and its notification extension share it and a hit reads
/// two small files. At most `limit` people (600, about 6 MB: a group of 256 and those who wrote
/// elsewhere, docs/design/large-groups.md 8): the oldest go. Nothing is read of the
/// files' dates and nothing is kept in UserDefaults. A file that cannot be read is no entry.
public final class PeopleCache {
    public static let limit = 600
    /// The folder under the group container's Library/Caches
    public static let folderName = "enigmals-notify"

    let folder: URL
    let limit: Int
    private let fileManager = FileManager.default
    private let lock = NSLock()

    public init(folder: URL, limit: Int = PeopleCache.limit) {
        self.folder = folder
        self.limit = limit
    }

    /// The cache of an App Group's container: `<container>/Library/Caches/enigmals-notify/`.
    public convenience init(container: URL) {
        self.init(folder: container.appendingPathComponent("Library/Caches/\(PeopleCache.folderName)", isDirectory: true))
    }

    private struct Stored: Codable {
        let name: String
        let at: Double
        let picture: Bool
    }

    private func entryFile(_ reference: String) -> URL { folder.appendingPathComponent("\(reference).json") }
    private func pictureFile(_ reference: String) -> URL { folder.appendingPathComponent("\(reference).jpg") }

    /// What this phone keeps of a reference, or nil.
    public func read(_ reference: String) -> NotifyPerson? {
        guard NotifyPush.isReference(reference) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: entryFile(reference)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data), !stored.name.isEmpty else { return nil }
        let picture = stored.picture ? try? Data(contentsOf: pictureFile(reference)) : nil
        if stored.picture && picture == nil { return nil }
        return NotifyPerson(name: stored.name, picture: picture, at: Date(timeIntervalSince1970: stored.at))
    }

    /// Keeps what the host's lookup said of a reference (its picture already made small), and the
    /// newest `limit` people.
    public func put(_ reference: String, _ person: NotifyPerson) {
        guard NotifyPush.isReference(reference) else { return }
        lock.lock()
        defer { lock.unlock() }
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            let stored = Stored(name: person.name, at: person.at.timeIntervalSince1970, picture: person.picture != nil)
            if let picture = person.picture {
                try picture.write(to: pictureFile(reference), options: PeopleCache.writeOptions)
            } else {
                try? fileManager.removeItem(at: pictureFile(reference))
            }
            try JSONEncoder().encode(stored).write(to: entryFile(reference), options: PeopleCache.writeOptions)
        } catch {
            return
        }
        trim()
    }

    /// Forgets a reference (the host's lookup no longer shows it to this phone).
    public func remove(_ reference: String) {
        guard NotifyPush.isReference(reference) else { return }
        lock.lock()
        defer { lock.unlock() }
        try? fileManager.removeItem(at: entryFile(reference))
        try? fileManager.removeItem(at: pictureFile(reference))
    }

    /// Forgets everyone (signing out).
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        try? fileManager.removeItem(at: folder)
    }

    /// The references kept, newest first (by when the lookup said them).
    func references() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return entries().sorted { $0.at > $1.at }.map(\.reference)
    }

    /// Every entry's reference and time; read with the lock held.
    private func entries() -> [(reference: String, at: Double)] {
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.compactMap { name -> (reference: String, at: Double)? in
            guard name.hasSuffix(".json") else { return nil }
            let reference = String(name.dropLast(5))
            guard let data = try? Data(contentsOf: entryFile(reference)),
                  let stored = try? JSONDecoder().decode(Stored.self, from: data) else { return (reference, 0) }
            return (reference, stored.at)
        }
    }

    /// Keeps the newest `limit`; read with the lock held. Only counts the entries when there may be too many.
    private func trim() {
        let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
        guard names.filter({ $0.hasSuffix(".json") }).count > limit else { return }
        for old in entries().sorted(by: { $0.at > $1.at }).dropFirst(limit) {
            try? fileManager.removeItem(at: entryFile(old.reference))
            try? fileManager.removeItem(at: pictureFile(old.reference))
        }
    }

    /// Each file written whole; on an iPhone readable once the phone was unlocked after it started
    /// (the extension runs on a locked phone)
    static var writeOptions: Data.WritingOptions {
        #if os(iOS)
        return [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        return [.atomic]
        #endif
    }
}
