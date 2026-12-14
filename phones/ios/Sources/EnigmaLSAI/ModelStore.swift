import Foundation

/// The one network request of the AI code (on-device-ai.md 2.3): a `GET` of a model file, from a
/// byte on (a download that resumes). The app's is URLSession's (`URLSessionModelFetcher`); the
/// tests' a fake.
public protocol ModelFetcher: AnyObject {
    /// Hands the file's bytes from `offset` on to `chunk`, in order (false from `chunk` cancels), then
    /// calls `done` once: nil at the file's end, or the error. Returns what cancels it.
    func fetch(_ url: URL, from offset: Int64, chunk: @escaping (Data) -> Bool, done: @escaping (Error?) -> Void) -> () -> Void
}

public enum ModelStoreError: Error, Equatable {
    /// No models' address in the configuration, or a file the manifest does not name.
    case noAddress
    /// Not enough free space for the files and a margin.
    case storage
    /// A part did not match its hash: the file is deleted (3.6).
    case integrity(file: String)
    /// The server's answer was not the file (a size that differs).
    case size(file: String)
    case cancelled
}

/// The kit-shipped models on this device: files downloaded once from the configured address, checked
/// against the manifest's hashes part by part as they arrive, kept in the app's support folder outside
/// its backups, deleted on `remove` (4.3). A file that does not match is deleted, never kept.
public final class ModelStore {
    public let folder: URL
    private let manifest: ModelManifest
    private let base: URL?
    private let fetcher: ModelFetcher
    private let freeBytes: () -> Int64?
    private let files = FileManager.default
    /// Room kept free beside a model, so that a download never fills the phone.
    public static let margin: Int64 = 1_000_000_000

    public init(folder: URL, manifest: ModelManifest, base: URL?, fetcher: ModelFetcher, freeBytes: @escaping () -> Int64?) {
        self.folder = folder
        self.manifest = manifest
        self.base = base
        self.fetcher = fetcher
        self.freeBytes = freeBytes
    }

    /// A file on the phone, by its hash (two models that share a file share it).
    public func path(_ file: ModelManifest.File) -> URL { folder.appendingPathComponent(file.sha256) }
    private func partial(_ file: ModelManifest.File) -> URL { folder.appendingPathComponent(file.sha256 + ".part") }

    /// Every file of the model is here, whole (checked as it arrived; its size checked now).
    public func isReady(_ model: ModelManifest.Model) -> Bool {
        model.files.allSatisfy(isHere)
    }

    private func isHere(_ file: ModelManifest.File) -> Bool {
        (try? files.attributesOfItem(atPath: path(file).path)[.size] as? NSNumber)?.int64Value == file.bytes
    }

    /// The bytes still to download for a model (0 when it is here).
    public func missingBytes(_ model: ModelManifest.Model) -> Int64 {
        model.files.reduce(0) { sum, file in isHere(file) ? sum : sum + file.bytes - partialBytes(file) }
    }

    private func partialBytes(_ file: ModelManifest.File) -> Int64 {
        (try? files.attributesOfItem(atPath: partial(file).path)[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// A kept file hashed again whole, part by part (a file that changed on the phone is never loaded:
    /// web 23.5's 17); one that does not match is deleted.
    public func verify(_ file: ModelManifest.File) -> Bool {
        guard let reader = try? FileHandle(forReadingFrom: path(file)) else { return false }
        defer { try? reader.close() }
        for expected in file.parts {
            guard let data = try? reader.read(upToCount: manifest.partBytes), !data.isEmpty, Sha256.hex(data) == expected else {
                try? files.removeItem(at: path(file))
                return false
            }
        }
        return true
    }

    /// Downloads what is missing of a model, from a tap (4.3). `progress` is 0 to 1 over the model.
    public func prepare(_ model: ModelManifest.Model, progress: @escaping (Double) -> Void) async throws {
        guard let base else { throw ModelStoreError.noAddress }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        excludeFromBackup(folder)
        let missing = missingBytes(model)
        if missing > 0, let free = freeBytes(), free < missing + ModelStore.margin { throw ModelStoreError.storage }
        let total = Double(max(1, model.bytes))
        var done: Int64 = 0
        for file in model.files {
            if isHere(file) {
                done += file.bytes
                progress(Double(done) / total)
                continue
            }
            guard let url = ModelAddress.url(base: base, file: file, manifest: manifest) else { throw ModelStoreError.noAddress }
            let before = done
            try await download(file, from: url) { got in progress(Double(before + got) / total) }
            done += file.bytes
        }
        progress(1)
    }

    /// Deletes a model's files (and what was half downloaded).
    public func remove(_ model: ModelManifest.Model) {
        for file in model.files {
            try? files.removeItem(at: path(file))
            try? files.removeItem(at: partial(file))
        }
    }

    // MARK: - One file

    private func download(_ file: ModelManifest.File, from url: URL, progress: @escaping (Int64) -> Void) async throws {
        let target = partial(file)
        let start = try keepGoodPrefix(file, at: target)
        if !files.fileExists(atPath: target.path) { files.createFile(atPath: target.path, contents: nil) }
        let handle = try FileHandle(forWritingTo: target)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(start))
        try handle.seekToEnd()
        let checker = PartChecker(file: file, partBytes: manifest.partBytes, from: start)
        do {
            try await fetch(url, from: start, handle: handle, checker: checker, progress: progress)
        } catch {
            // A part that did not match: nothing of the file is kept (3.6)
            if case ModelStoreError.integrity = error { try? files.removeItem(at: target) }
            throw error
        }
        try handle.close()
        try? files.removeItem(at: path(file))
        try files.moveItem(at: target, to: path(file))
        excludeFromBackup(path(file))
    }

    private func fetch(_ url: URL, from start: Int64, handle: FileHandle, checker: PartChecker,
                       progress: @escaping (Int64) -> Void) async throws {
        let holder = CancelHolder()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var failed: Error?
                holder.cancel = fetcher.fetch(url, from: start, chunk: { data in
                    do {
                        try handle.write(contentsOf: data)
                        try checker.add(data)
                        progress(checker.received)
                        return true
                    } catch {
                        failed = error
                        return false
                    }
                }, done: { error in
                    if let error = failed ?? error { return continuation.resume(throwing: error) }
                    do {
                        try checker.finish()
                        continuation.resume()
                    } catch {
                        continuation.resume(throwing: error)
                    }
                })
            }
        } onCancel: {
            holder.cancel?()
        }
    }

    /// A half-downloaded file's whole parts that match their hashes are kept; the rest is cut off.
    /// A part that does not match deletes the file.
    private func keepGoodPrefix(_ file: ModelManifest.File, at url: URL) throws -> Int64 {
        guard let reader = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? reader.close() }
        var good: Int64 = 0
        for expected in file.parts {
            guard let data = try reader.read(upToCount: manifest.partBytes), data.count == manifest.partBytes else { break }
            guard Sha256.hex(data) == expected else {
                try? files.removeItem(at: url)
                return 0
            }
            good += Int64(data.count)
        }
        return good
    }

    private func excludeFromBackup(_ url: URL) {
        #if canImport(Darwin)
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        #endif
    }
}

/// What cancels a running fetch, reachable from the task's cancellation handler.
private final class CancelHolder: @unchecked Sendable {
    var cancel: (() -> Void)?
}

/// The parts' hashes of a file as its bytes arrive (from a part's boundary on).
final class PartChecker {
    private let file: ModelManifest.File
    private let partBytes: Int
    private var index: Int
    private var inPart = 0
    private var hasher = Sha256()
    private(set) var received: Int64

    init(file: ModelManifest.File, partBytes: Int, from start: Int64) {
        self.file = file
        self.partBytes = partBytes
        index = Int(start / Int64(partBytes))
        received = start
    }

    func add(_ data: Data) throws {
        var rest = data[...]
        while !rest.isEmpty {
            guard index < file.parts.count else { throw ModelStoreError.size(file: file.name) }
            let take = min(partBytes - inPart, rest.count)
            hasher.update(Data(rest.prefix(take)))
            rest = rest.dropFirst(take)
            inPart += take
            received += Int64(take)
            if inPart == partBytes || received == file.bytes { try closePart() }
        }
    }

    private func closePart() throws {
        let made = hasher.finish()
        guard made == file.parts[index] else { throw ModelStoreError.integrity(file: file.name) }
        hasher = Sha256()
        index += 1
        inPart = 0
    }

    func finish() throws {
        guard received == file.bytes, index == file.parts.count else { throw ModelStoreError.size(file: file.name) }
    }
}
