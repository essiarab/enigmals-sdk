import Foundation
import UIKit
import Network
import WebRTC
import EnigmaLSCore

/// The reach sensor on the iPhone (docs/design/reach-sensor.md): the schedule and the rules are the
/// core's `ReachSensor`; here are what it asks of the phone. The network from `NWPathMonitor` (its kind)
/// and `getifaddrs` (the addresses, hashed into its fingerprint, never kept or sent); in front or not
/// from UIApplication; one throwaway WebRTC connection per run, with two STUN servers only (never a
/// relay), one receive-only audio transceiver and no remote description, closed when its gathering
/// completes or after the core's wait. Its STUN servers: those of the last session answer, else the
/// app's `Info.plist` list `EnigmaLSReachStun`. Its values in UserDefaults, under the kit's prefix.
final class ReachProbe: NSObject, ReachProbing {
    static let shared = ReachProbe()
    /// The host app's STUN servers for a phone no session answered yet (an array of `stun:` addresses).
    static let stunKey = "EnigmaLSReachStun"

    private(set) lazy var sensor = ReachSensor(
        scheduler: MainScheduler(), storage: DefaultsStorage(), probe: self,
        defaultStun: Bundle.main.object(forInfoDictionaryKey: ReachProbe.stunKey) as? [String] ?? [])
    private let monitor = NWPathMonitor()
    private var path: NWPath?
    private var started = false
    private var launched = false

    /// Follows the app and the network from now on (once; the call kit's start at launch).
    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(active), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.pathChanged(path) }
        }
        monitor.start(queue: DispatchQueue(label: "enigmals.reach.network"))
        if UIApplication.shared.applicationState == .active { active() }
    }

    @objc private func active() {
        sensor.setForeground(true, trigger: launched ? .foreground : .start)
        launched = true
    }

    @objc private func background() {
        sensor.setForeground(false)
    }

    private func pathChanged(_ next: NWPath) {
        let before = path
        path = next
        if before != nil { sensor.networkChanged() }
    }

    // MARK: - ReachProbing

    func network() -> ReachNetwork? {
        guard let path, path.status == .satisfied else { return nil }
        let kind: NetKind
        if path.usesInterfaceType(.wifi) {
            kind = .wifi
        } else if path.usesInterfaceType(.cellular) {
            kind = .cellular
        } else if path.usesInterfaceType(.wiredEthernet) {
            kind = .wired
        } else {
            kind = .other
        }
        return ReachNetwork(kind: kind, addresses: ReachProbe.addresses())
    }

    /// The addresses of the interfaces that are up (loopback aside), read on the device.
    static func addresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var found: [String] = []
        var next = first
        while let one = next {
            next = one.pointee.ifa_next
            let flags = Int32(truncatingIfNeeded: one.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, let address = one.pointee.ifa_addr else { continue }
            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            let length = socklen_t(family == AF_INET ? MemoryLayout<sockaddr_in>.size : MemoryLayout<sockaddr_in6>.size)
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(cString: host))
            }
        }
        return found
    }

    func gather(stun: [String], waitMs: Double, done: @escaping ([ReachCandidate]) -> Void) {
        let configuration = RTCConfiguration()
        configuration.iceServers = [RTCIceServer(urlStrings: stun)]
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        configuration.rtcpMuxPolicy = .require
        configuration.continualGatheringPolicy = .gatherOnce
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let run = Gathering(done: done)
        guard let connection = WebRTCMedia.shared.factory.peerConnection(with: configuration, constraints: constraints, delegate: run) else {
            return done([])
        }
        run.connection = connection
        let receive = RTCRtpTransceiverInit()
        receive.direction = .recvOnly
        _ = connection.addTransceiver(of: .audio, init: receive)
        connection.offer(for: constraints) { offer, _ in
            guard let offer else { return DispatchQueue.main.async { run.finish() } }
            connection.setLocalDescription(offer) { error in
                if error != nil { DispatchQueue.main.async { run.finish() } }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(waitMs))) { run.finish() }
    }

    /// One run's connection: its candidates until its gathering completes or the wait is over, then
    /// closed, once.
    private final class Gathering: NSObject, RTCPeerConnectionDelegate {
        var connection: RTCPeerConnection?
        private var candidates: [ReachCandidate] = []
        private var done: (([ReachCandidate]) -> Void)?

        init(done: @escaping ([ReachCandidate]) -> Void) {
            self.done = done
        }

        /// On the main queue.
        func finish() {
            guard let done else { return }
            self.done = nil
            connection?.close()
            connection = nil
            done(candidates)
        }

        func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
            let read = ReachCandidate(sdp: candidate.sdp)
            DispatchQueue.main.async { [self] in
                if let read, done != nil { candidates.append(read) }
            }
        }

        func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
            guard newState == .complete else { return }
            DispatchQueue.main.async { [self] in finish() }
        }

        func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
        func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
        func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
        func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
        func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
        func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
        func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    }
}

/// The sensor's few values in UserDefaults (the keys carry the kit's prefix, ReachSensor.Keys).
private final class DefaultsStorage: ReachStorage {
    func string(forKey key: String) -> String? { UserDefaults.standard.string(forKey: key) }
    func set(_ value: String?, forKey key: String) { UserDefaults.standard.set(value, forKey: key) }
}
