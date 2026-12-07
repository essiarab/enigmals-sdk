import Foundation
import Dispatch
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

// The Unix socket between the broadcast extension and the app (BroadcastWire.swift has the frames).
// It lives in the App Group's container, which only the app's own two processes can open, and its
// file is the owner's alone (0600). The app listens while a call runs; the extension connects when
// the person starts a broadcast. Frames are never written to disk. POSIX only, so it runs on Linux
// too.

public enum BroadcastSocket {
    /// The socket's file in the App Group's container (short: a Unix socket's path has 104 bytes)
    static let fileName = "enigmals.sock"
    /// The Info.plist key both targets name their App Group by (and their entitlements the group).
    public static let appGroupKey = "EnigmaLSAppGroup"

    /// The socket's path in the App Group's container; nil without one (an unsigned build).
    public static func path(appGroup: String?) -> String? {
        #if canImport(Darwin)
        guard let appGroup, !appGroup.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { return nil }
        return container.appendingPathComponent(fileName).path
        #else
        return nil
        #endif
    }

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        let room = MemoryLayout.size(ofValue: address.sun_path)
        guard !bytes.isEmpty, bytes.count < room else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        #if canImport(Darwin)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        withUnsafeMutableBytes(of: &address.sun_path) { target in
            target.copyBytes(from: bytes)
            target[bytes.count] = 0
        }
        return address
    }

    static func makeSocket() -> Int32? {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return nil }
        #if canImport(Darwin)
        // A peer gone mid-write is an error to handle, never a signal that ends the process
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    static func withAddress<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var copy = address
        return withUnsafePointer(to: &copy) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Writes all of the bytes (blocking), false when the other side is gone.
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                #if canImport(Darwin)
                let written = send(fd, base + sent, raw.count - sent, 0)
                #else
                let written = send(fd, base + sent, raw.count - sent, Int32(MSG_NOSIGNAL))
                #endif
                if written < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                sent += written
            }
            return true
        }
    }
}

/// The app's side: listens on the socket while a call runs and hands on each frame. One broadcast at
/// a time: a new connection replaces the one before.
public final class BroadcastServer {
    private let path: String
    private let queue = DispatchQueue(label: "enigmals.screen-share")
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var client: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var reader = BroadcastFrameReader()
    /// Each frame, on the server's queue
    public var onFrame: ((BroadcastFrame) -> Void)?
    /// A broadcast connected (true) or went (false), on the server's queue
    public var onConnection: ((Bool) -> Void)?

    public init(path: String) {
        self.path = path
    }

    deinit {
        // Only the sources' own descriptors are left once stop() ran; stop() is the way to end
        acceptSource?.cancel()
        readSource?.cancel()
    }

    /// Listens; false when the socket cannot be made (no App Group, a path too long).
    public func start() -> Bool {
        queue.sync { startOnQueue() }
    }

    private func startOnQueue() -> Bool {
        guard listener < 0 else { return true }
        guard let address = BroadcastSocket.address(path), let fd = BroadcastSocket.makeSocket() else { return false }
        unlink(path)
        let bound = BroadcastSocket.withAddress(address) { bind(fd, $0, $1) } == 0
        guard bound, chmod(path, 0o600) == 0, listen(fd, 2) == 0 else {
            close(fd)
            unlink(path)
            return false
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptClient() }
        source.setCancelHandler { close(fd) }
        source.resume()
        acceptSource = source
        return true
    }

    private func acceptClient() {
        let fd = accept(listener, nil, nil)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        dropClient(saying: nil, tell: false)
        client = fd
        reader = BroadcastFrameReader()
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readClient(fd) }
        source.setCancelHandler { close(fd) }
        source.resume()
        readSource = source
        onConnection?(true)
    }

    private func readClient(_ fd: Int32) {
        guard fd == client else { return }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        let count = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return }
        guard count > 0, let frames = reader.feed(Data(chunk[0..<count])) else {
            // Gone, or not our frames: let it go
            dropClient(saying: nil, tell: true)
            return
        }
        frames.forEach { onFrame?($0) }
    }

    /// Ends the broadcast that is connected, saying why; the extension then stops sharing.
    public func disconnect(_ why: BroadcastStop) {
        queue.async { self.dropClient(saying: why, tell: true) }
    }

    private func dropClient(saying why: BroadcastStop?, tell: Bool) {
        guard client >= 0 else { return }
        if let why { _ = BroadcastSocket.writeAll(client, Data([why.rawValue])) }
        shutdown(client, Int32(SHUT_RDWR))
        readSource?.cancel()
        readSource = nil
        client = -1
        if tell { onConnection?(false) }
    }

    /// Stops listening (the call ended): a connected broadcast is told and let go, the file removed.
    public func stop(_ why: BroadcastStop) {
        queue.sync {
            dropClient(saying: why, tell: true)
            acceptSource?.cancel()
            acceptSource = nil
            if listener >= 0 { unlink(path) }
            listener = -1
        }
    }
}

/// The extension's side: connects to the app and writes frames. A frame that arrives while the one
/// before is still being written is dropped (the screen goes on; nothing queues up in the small
/// memory an extension has).
public final class BroadcastClient {
    private let queue = DispatchQueue(label: "enigmals.broadcast.socket")
    private var fd: Int32 = -1
    private var readSource: DispatchSourceRead?
    private var writing = false
    private let lock = NSLock()
    /// The app let go (with its reason, or nil when it just went), on the client's queue; once
    public var onClosed: ((BroadcastStop?) -> Void)?

    public init() {}

    /// Connects to the app's socket; false when no call listens.
    public func connect(path: String) -> Bool {
        guard let address = BroadcastSocket.address(path), let socket = BroadcastSocket.makeSocket() else { return false }
        let connected = BroadcastSocket.withAddress(address) { Glue.connect(socket, $0, $1) } == 0
        guard connected else {
            Glue.close(socket)
            return false
        }
        fd = socket
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: queue)
        source.setEventHandler { [weak self] in self?.readApp() }
        source.setCancelHandler { Glue.close(socket) }
        source.resume()
        readSource = source
        return true
    }

    /// Whether a frame would be written now (none is being written).
    public var ready: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0 && !writing
    }

    /// Writes a frame unless one is still being written; false when it was dropped.
    @discardableResult
    public func send(_ frame: Data) -> Bool {
        lock.lock()
        guard fd >= 0, !writing else {
            lock.unlock()
            return false
        }
        writing = true
        let socket = fd
        lock.unlock()
        queue.async {
            let ok = BroadcastSocket.writeAll(socket, frame)
            self.lock.lock()
            self.writing = false
            self.lock.unlock()
            if !ok { self.closed(nil) }
        }
        return true
    }

    private func readApp() {
        var byte: UInt8 = 0
        let count = recv(fd, &byte, 1, 0)
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return }
        closed(count == 1 ? BroadcastStop(rawValue: byte) : nil)
    }

    private func closed(_ why: BroadcastStop?) {
        guard readSource != nil else { return }
        lock.lock()
        fd = -1
        lock.unlock()
        readSource?.cancel()
        readSource = nil
        let tell = onClosed
        onClosed = nil
        tell?(why)
    }

    /// The broadcast ends from the extension's side (the system's Stop).
    public func end() {
        queue.sync { closed(nil) }
    }
}

/// POSIX's `connect` and `close`, which the client's own methods hide inside it.
private enum Glue {
    static func close(_ fd: Int32) {
        #if canImport(Darwin)
        _ = Darwin.close(fd)
        #else
        _ = Glibc.close(fd)
        #endif
    }

    static func connect(_ fd: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
        #if canImport(Darwin)
        return Darwin.connect(fd, address, length)
        #else
        return Glibc.connect(fd, address, length)
        #endif
    }
}
