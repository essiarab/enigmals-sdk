import Foundation
import Security
import CryptoKit
import UIKit

// The AI kit's parts that only Apple's systems have (only a Mac compiles them): the download over
// URLSession, the sealing key in the Keychain, what the system says of the device, and the kit made
// with them.

/// The models' `GET` (on-device-ai.md 2.3): one file from a byte on, nothing sent but the request, no
/// cookies, no cache (the files are checked and kept by the store), never on a Low Data Mode network
/// (4.3: no download on a connection the system marks as saving data).
public final class URLSessionModelFetcher: NSObject, ModelFetcher, URLSessionDataDelegate {
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.allowsConstrainedNetworkAccess = false
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    private var running: [Int: (chunk: (Data) -> Bool, done: (Error?) -> Void, offset: Int64)] = [:]

    public enum FetchError: Error { case status(Int), notResumed }

    public func fetch(_ url: URL, from offset: Int64, chunk: @escaping (Data) -> Bool, done: @escaping (Error?) -> Void) -> () -> Void {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: request)
        queue.addOperation { self.running[task.taskIdentifier] = (chunk, done, offset) }
        task.resume()
        return { task.cancel() }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let offset = running[dataTask.taskIdentifier]?.offset ?? 0
        // A resumed download must be answered with its range, else the bytes would be the file's start
        if status == 200 && offset == 0 || status == 206 && offset > 0 {
            completionHandler(.allow)
        } else {
            let done = running.removeValue(forKey: dataTask.taskIdentifier)?.done
            completionHandler(.cancel)
            done?(status == 200 ? FetchError.notResumed : FetchError.status(status))
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let handlers = running[dataTask.taskIdentifier] else { return }
        if !handlers.chunk(data) { dataTask.cancel() }
    }

    /// No redirect is followed: the file is at its address or nowhere.
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        running.removeValue(forKey: task.taskIdentifier)?.done(error)
    }
}

/// AES-GCM under a 256-bit key made on this phone and kept in the Keychain ("after first unlock, this
/// device only": no backup, no other phone): the transcripts' files (9.1, 9.2).
public final class KeychainSealer: AISealer {
    private let account: String

    /// `tenant`: the item's account is `<tenant>-ai-notes.v1`, the tenant's own (TenantNames' rule).
    public init(tenant: String) {
        account = "\(tenant)-ai-notes.v1"
    }

    public enum Failure: Error { case keychain(OSStatus), sealed }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account]
    }

    private func key() throws -> SymmetricKey {
        var read = query
        read[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data { return SymmetricKey(data: data) }
        // Made only when the Keychain says there is none (a phone not yet unlocked answers otherwise)
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }
        let made = SymmetricKey(size: .bits256)
        var add = query
        add[kSecValueData as String] = made.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        return made
    }

    public func seal(_ data: Data, for id: String) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: try key(), authenticating: Data(id.utf8)).combined else { throw Failure.sealed }
        return combined
    }

    public func open(_ data: Data, for id: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: try key(), authenticating: Data(id.utf8))
    }

    public func forget() {
        SecItemDelete(query as CFDictionary)
    }
}

/// What iOS says of this phone.
public final class SystemDeviceFacts: DeviceFacts {
    public init() {}

    public var memory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    public func freeBytes(at folder: URL) -> Int64? {
        let probe = FileManager.default.fileExists(atPath: folder.path) ? folder : folder.deletingLastPathComponent()
        return (try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }

    public var tooWarm: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }

    public var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    public func systemAtLeast(_ version: String) -> Bool {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        let wanted = OperatingSystemVersion(majorVersion: parts.first ?? 0, minorVersion: parts.count > 1 ? parts[1] : 0,
                                            patchVersion: parts.count > 2 ? parts[2] : 0)
        return ProcessInfo.processInfo.isOperatingSystemAtLeast(wanted)
    }
}

extension ModelManifest {
    /// The kit's own manifest (the package's resource, Resources/models.json).
    public static func bundled() throws -> ModelManifest {
        guard let url = Bundle.module.url(forResource: "models", withExtension: "json") else { throw ManifestError.notJSON }
        return try parse(Data(contentsOf: url))
    }
}

extension EnigmaLSAIKit {
    /// The kit as an app makes it: the bundled manifest, URLSession's download, the system's facts,
    /// UserDefaults for the speed test's results, the Keychain's key, the stores in the app's support
    /// folder (outside its backups). `speech` and `text` are the runner products the app took
    /// (`WhisperRuntime()`, `LlamaRuntime()`), or nil.
    public static func standard(configuration: AIConfiguration, speech: SpeechRuntime?, text: TextRuntime?,
                                vault: AIVaultSync = NoVaultSync()) throws -> EnigmaLSAIKit {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let kit = EnigmaLSAIKit(configuration: configuration, speech: speech, text: text, manifest: try ModelManifest.bundled(),
                                fetcher: URLSessionModelFetcher(), facts: SystemDeviceFacts(),
                                checks: DefaultsChecksStore(tenant: configuration.tenant), sealer: KeychainSealer(tenant: configuration.tenant),
                                vault: vault,
                                folders: (support.appendingPathComponent("\(configuration.tenant)-ai-models", isDirectory: true),
                                          support.appendingPathComponent("\(configuration.tenant)-ai-notes", isDirectory: true)))
        kit.transcripts.sweep()
        return kit
    }
}
