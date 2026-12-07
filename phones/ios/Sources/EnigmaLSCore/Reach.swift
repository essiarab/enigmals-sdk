import Foundation

/// How reachable a device's network is before a call (docs/design/reach-sensor.md section 1): the
/// only thing about it that leaves the device.
public enum ReachClass: String, Equatable, Sendable {
    /// Its NAT maps one local socket to the same public address whatever the destination, or it has
    /// a public address of its own.
    case direct
    /// The mapping differs per destination (a symmetric NAT, most carriers' CGNAT).
    case restricted
    /// No STUN answer while there is a network: only a relay over TCP or TLS gets out.
    case blocked

    /// The wire's word, or nil for anything that is not one of the three (an optional field ignored).
    public init?(wire: JSON?) {
        guard let text = wire?.string, let known = ReachClass(rawValue: text) else { return nil }
        self = known
    }
}

/// The network's kind, as the platform tells it cheaply.
public enum NetKind: String, Equatable, Sendable { case wifi, cellular, wired, other }

/// A gathered ICE candidate, as the sensor reads it (never sent anywhere).
public struct ReachCandidate: Equatable, Sendable {
    public var type: String
    public var proto: String
    public var component: Int
    public var address: String
    public var port: Int
    public var relatedAddress: String?
    public var relatedPort: Int?

    public init(type: String, proto: String = "udp", component: Int = 1, address: String, port: Int,
                relatedAddress: String? = nil, relatedPort: Int? = nil) {
        self.type = type
        self.proto = proto
        self.component = component
        self.address = address
        self.port = port
        self.relatedAddress = relatedAddress
        self.relatedPort = relatedPort
    }

    /// An `a=candidate` line as WebRTC gives it (`candidate:<foundation> <component> <protocol>
    /// <priority> <address> <port> typ <type> [raddr <a> rport <p>] …`), or nil when it is not one.
    public init?(sdp: String) {
        var words = sdp.split(separator: " ").map(String.init)
        guard let first = words.first else { return nil }
        if first.hasPrefix("a=") { words[0] = String(first.dropFirst(2)) }
        guard words.count >= 8, words[0].hasPrefix("candidate:"), let component = Int(words[1]),
              let port = Int(words[5]), words[6] == "typ" else { return nil }
        var relatedAddress: String?
        var relatedPort: Int?
        var at = 8
        while at + 1 < words.count {
            switch words[at] {
            case "raddr": relatedAddress = words[at + 1]
            case "rport": relatedPort = Int(words[at + 1])
            default: break
            }
            at += 2
        }
        self.init(type: words[7], proto: words[2].lowercased(), component: component, address: words[4], port: port,
                  relatedAddress: relatedAddress, relatedPort: relatedPort)
    }
}

/// The local network as the sensor compares it: its kind and a hash of its interfaces' addresses
/// (read on the device, never sent; only the hash is kept).
public struct ReachNetwork: Equatable, Sendable {
    public var kind: NetKind
    public var fingerprint: String

    public init(kind: NetKind, fingerprint: String) {
        self.kind = kind
        self.fingerprint = fingerprint
    }

    /// The kind and the addresses, in any order, as one FNV-1a 64-bit hash in hexadecimal.
    public init(kind: NetKind, addresses: [String]) {
        let text = kind.rawValue + "|" + Set(addresses).sorted().joined(separator: ",")
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        self.init(kind: kind, fingerprint: String(hash, radix: 16))
    }
}

/// How a call's first connection starts (reach-sensor.md section 1, "The start rule").
public enum StartPolicy: Equatable, Sendable {
    /// The relay alone first; every path once it is up.
    case relayFirst
    /// Every path from the start.
    case all
    /// As before the sensor: on a phone, every path.
    case standard
}

/// The sensor's pure rules: classify, the start rule, the predicted path, the STUN servers it asks.
public enum Reach {
    // docs/design/reach-sensor.md section 3
    public static let waitMs: Double = 3_000
    public static let freshMs: Double = 15 * 60_000
    public static let skipMs: Double = 30 * 60_000
    public static let everyMs: Double = 10 * 60_000
    public static let jitterMs: Double = 2 * 60_000
    public static let settleMs: Double = 2_000
    public static let tellMs: Double = 24 * 3_600_000

    /// The class of what one gathering found (section 2), or nil: no candidate at all (offline).
    public static func classify(_ candidates: [ReachCandidate]) -> ReachClass? {
        let udp = candidates.filter { $0.proto == "udp" && $0.component == 1 }
        let hosts = udp.filter { $0.type == "host" && isAddress($0.address) }.map { bare($0.address) }
        if hosts.contains(where: isPublic) { return .direct }
        let mapped = udp.filter { $0.type == "srflx" }
        guard !mapped.isEmpty else { return candidates.isEmpty ? nil : .blocked }
        if mapped.contains(where: { hosts.contains(bare($0.address)) }) { return .direct }
        let byBase = mapped.allSatisfy { ($0.relatedPort ?? 0) > 0 }
        var groups: [String: Set<String>] = [:]
        for one in mapped {
            let key = byBase ? "\(bare(one.relatedAddress ?? "")):\(one.relatedPort ?? 0)" : bare(one.address)
            groups[key, default: []].insert("\(bare(one.address)):\(one.port)")
        }
        return groups.values.contains { $0.count >= 2 } ? .restricted : .direct
    }

    /// The start rule, the same on every platform: relay first when either side is blocked or both
    /// are restricted; every path when both are known and neither holds; else as before.
    public static func startPolicy(mine: ReachClass?, theirs: ReachClass?) -> StartPolicy {
        if mine == .blocked || theirs == .blocked || (mine == .restricted && theirs == .restricted) { return .relayFirst }
        return mine != nil && theirs != nil ? .all : .standard
    }

    /// The path the start rule predicts (`call-setup`'s `predicted`): `relay`, `direct` or `unknown`.
    public static func predicted(mine: ReachClass?, theirs: ReachClass?) -> String {
        switch startPolicy(mine: mine, theirs: theirs) {
        case .relayFirst: return "relay"
        case .all: return "direct"
        case .standard: return "unknown"
        }
    }

    /// The sensor's two STUN servers: the first two `stun:` addresses of distinct hosts, in order
    /// (never a `turn:` one: no relay is allocated and no credential used).
    public static func stunPair(_ urls: [String]) -> [String] {
        var hosts: Set<String> = []
        var pair: [String] = []
        for url in urls where pair.count < 2 {
            guard let host = stunHost(url), hosts.insert(host).inserted else { continue }
            pair.append(url)
        }
        return pair
    }

    /// The `stun:` addresses of a server list, in order.
    public static func stunURLs(_ servers: [IceServer]) -> [String] {
        servers.flatMap(\.urls).filter { stunHost($0) != nil }
    }

    /// The host of a `stun:host[:port][?query]` address (an IPv6 literal in brackets), lower case.
    static func stunHost(_ url: String) -> String? {
        guard url.lowercased().hasPrefix("stun:") else { return nil }
        var rest = Substring(url.dropFirst(5))
        if let query = rest.firstIndex(of: "?") { rest = rest[..<query] }
        let host: Substring
        if rest.hasPrefix("[") {
            guard let close = rest.firstIndex(of: "]") else { return nil }
            host = rest[rest.index(after: rest.startIndex)..<close]
        } else {
            host = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        }
        return host.isEmpty ? nil : host.lowercased()
    }

    // MARK: - Addresses

    /// An address without its IPv6 zone (`fe80::1%en0`).
    static func bare(_ address: String) -> String {
        String(address.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first ?? "").lowercased()
    }

    /// A host candidate's address counts: not an mDNS name, a loopback or a link-local address.
    static func isAddress(_ address: String) -> Bool {
        let address = bare(address)
        if address.hasSuffix(".local") { return false }
        if let v4 = ipv4(address) { return v4[0] != 127 && !(v4[0] == 169 && v4[1] == 254) }
        guard let first = ipv6First(address) else { return false }
        return address != "::1" && first & 0xffc0 != 0xfe80
    }

    /// A public address: IPv4 outside 10/8, 172.16/12, 192.168/16, 100.64/10, 169.254/16, 127/8 and
    /// 0/8; IPv6 in 2000::/3 (global unicast, which leaves out fc00::/7 and fe80::/10).
    static func isPublic(_ address: String) -> Bool {
        let address = bare(address)
        if let v4 = ipv4(address) {
            let (a, b) = (v4[0], v4[1])
            return !(a == 10 || a == 127 || a == 0 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
                     || (a == 100 && (64...127).contains(b)) || (a == 169 && b == 254))
        }
        guard let first = ipv6First(address) else { return false }
        return first & 0xe000 == 0x2000 && first & 0xfe00 != 0xfc00 && first & 0xffc0 != 0xfe80
    }

    private static func ipv4(_ address: String) -> [Int]? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { $0.count <= 3 ? Int($0) : nil }
        guard numbers.count == 4, numbers.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return numbers
    }

    /// The first 16 bits of an IPv6 address, or nil when it is not one.
    private static func ipv6First(_ address: String) -> Int? {
        guard address.contains(":"), address.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) else { return nil }
        let head = address.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        if head.isEmpty { return 0 }
        guard head.count <= 4 else { return nil }
        return Int(head, radix: 16)
    }
}
