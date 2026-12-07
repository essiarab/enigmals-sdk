import Foundation

/// Where the sensor keeps its few values on the device (UserDefaults in the app, a dictionary in
/// the tests), under the keys of `ReachSensor.Keys`.
public protocol ReachStorage: AnyObject {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
}

/// What the sensor asks of the platform (the app's probe on WebRTC, the tests' fake).
public protocol ReachProbing: AnyObject {
    /// The network the device is on now, or nil: none (offline).
    func network() -> ReachNetwork?
    /// One throwaway gathering toward these two STUN servers, its candidates when it completes or
    /// after `waitMs` (call back on the sensor's queue).
    func gather(stun: [String], waitMs: Double, done: @escaping ([ReachCandidate]) -> Void)
}

/// What the call engine reads of the sensor: this device's class for a call, and what to tell.
public protocol CallReach: AnyObject {
    /// This device's class while fresh (measured or confirmed within 15 minutes on this network).
    func mine() -> ReachClass?
    /// The `call-reach` to send now on a call socket that just connected (`{ reach, net }`), or nil:
    /// nothing changed since the last one told within a day. Kept as told.
    func tellNow() -> JSON?
}

/// The reach sensor's schedule and its kept result (docs/design/reach-sensor.md section 3): runs at
/// start, back in front, after a network change and every 10 minutes and a jitter; never in a call,
/// never in the background, never twice at once. Pure: time is the `CallScheduler`, the platform
/// is a `ReachProbing`, the jitter's random number is given.
public final class ReachSensor: CallReach {
    /// The kept result: never an address (`fp` is a hash of the fingerprint).
    public struct Result: Equatable, Sendable {
        public var reach: ReachClass
        /// When it was measured, and when last measured or confirmed (ms since 1970).
        public var at: Double
        public var seen: Double
        public var net: NetKind
        public var fp: String

        var json: JSON {
            ["reach": .string(reach.rawValue), "at": .number(at), "seen": .number(seen), "net": .string(net.rawValue), "fp": .string(fp)]
        }

        init(reach: ReachClass, at: Double, seen: Double, net: NetKind, fp: String) {
            self.reach = reach
            self.at = at
            self.seen = seen
            self.net = net
            self.fp = fp
        }

        init?(json: JSON?) {
            guard let reach = ReachClass(wire: json?["reach"]), let at = json?["at"]?.number, let seen = json?["seen"]?.number,
                  let net = json?["net"]?.string.flatMap(NetKind.init(rawValue:)), let fp = json?["fp"]?.string else { return nil }
            self.init(reach: reach, at: at, seen: seen, net: net, fp: fp)
        }
    }

    public enum Trigger: Equatable, Sendable { case start, foreground, networkChange, timer }

    /// The stored keys, with the kit's prefix.
    public enum Keys {
        public static let result = "enigmals.reach.result"
        public static let told = "enigmals.reach.told"
        public static let stun = "enigmals.reach.stun"
    }

    private let scheduler: CallScheduler
    private let storage: ReachStorage
    private let probe: ReachProbing
    private let random: () -> Double
    /// The STUN servers of the host app's configuration, for a device no session answered yet.
    private let defaultStun: [String]

    private var foreground = false
    private var inCall = false
    private var running = false
    private var timer: CallTimer?
    private var settle: CallTimer?

    /// `random`: a number in 0..<1 for the timer's jitter.
    public init(scheduler: CallScheduler, storage: ReachStorage, probe: ReachProbing, defaultStun: [String],
                random: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.scheduler = scheduler
        self.storage = storage
        self.probe = probe
        self.defaultStun = defaultStun
        self.random = random
    }

    /// The kept result, if any.
    public var result: Result? {
        storage.string(forKey: Keys.result).flatMap(JSON.parse).flatMap(Result.init(json:))
    }

    // MARK: - What the app says

    /// The app is in front (true) or left it: in front it runs when stale and keeps the schedule;
    /// away, nothing runs.
    public func setForeground(_ on: Bool, trigger: Trigger = .foreground) {
        foreground = on
        guard on else { return stop() }
        consider(trigger)
        arm()
    }

    /// A call runs (the engine's phase is not idle or ended): nothing runs until it is over.
    public func setInCall(_ on: Bool) {
        guard on != inCall else { return }
        inCall = on
        if on { stop() } else if foreground { arm() }
    }

    /// The network changed: a run once it has been quiet for `settleMs`.
    public func networkChanged() {
        settle?.cancel()
        guard foreground, !inCall else { return }
        settle = scheduler.after(Reach.settleMs) { [weak self] in
            self?.settle = nil
            self?.consider(.networkChange)
        }
    }

    /// The servers of a session's answer: their `stun:` addresses kept for the next runs.
    public func remember(_ servers: [IceServer]) {
        let urls = Reach.stunURLs(servers)
        guard !urls.isEmpty else { return }
        storage.set(JSON.array(urls.map(JSON.string)).serialized(), forKey: Keys.stun)
    }

    // MARK: - CallReach

    public func mine() -> ReachClass? {
        guard let result, scheduler.now() - result.seen <= Reach.freshMs, probe.network()?.fingerprint == result.fp else { return nil }
        return result.reach
    }

    public func tellNow() -> JSON? {
        guard let reach = mine(), let net = result?.net else { return nil }
        let now = scheduler.now()
        let told = storage.string(forKey: Keys.told).flatMap(JSON.parse)
        if told?["reach"]?.string == reach.rawValue, told?["net"]?.string == net.rawValue,
           let at = told?["at"]?.number, now - at < Reach.tellMs { return nil }
        storage.set(JSON.object(["reach": .string(reach.rawValue), "net": .string(net.rawValue), "at": .number(now)]).serialized(),
                    forKey: Keys.told)
        return ["reach": .string(reach.rawValue), "net": .string(net.rawValue)]
    }

    // MARK: - The schedule

    private func stop() {
        timer?.cancel()
        settle?.cancel()
        timer = nil
        settle = nil
    }

    /// The next scheduled run, 10 minutes and a jitter from now.
    private func arm() {
        timer?.cancel()
        timer = nil
        guard foreground, !inCall else { return }
        timer = scheduler.after(Reach.everyMs + max(0, min(1, random())) * Reach.jitterMs) { [weak self] in
            self?.timer = nil
            self?.consider(.timer)
            self?.arm()
        }
    }

    /// Runs, skips (a timer's skip confirms the result) or does nothing, as the trigger's rule says.
    private func consider(_ trigger: Trigger) {
        guard foreground, !inCall, !running, let network = probe.network() else { return }
        let now = scheduler.now()
        let kept = result
        let changed = kept?.fp != network.fingerprint
        switch trigger {
        case .networkChange:
            break
        case .start, .foreground:
            guard let kept, !changed, now - kept.seen <= Reach.freshMs else { break }
            return
        case .timer:
            guard var kept, !changed, now - kept.at < Reach.skipMs else { break }
            kept.seen = now
            return save(kept)
        }
        run(on: network)
    }

    private func run(on network: ReachNetwork) {
        let kept = storage.string(forKey: Keys.stun).flatMap(JSON.parse)?.array?.compactMap(\.string) ?? []
        let stun = Reach.stunPair(kept.isEmpty ? defaultStun : kept)
        guard !stun.isEmpty else { return }
        running = true
        probe.gather(stun: stun, waitMs: Reach.waitMs) { [weak self] candidates in
            guard let self else { return }
            self.running = false
            // Offline: nothing is kept
            guard let reach = Reach.classify(candidates) else { return }
            let now = self.scheduler.now()
            self.save(Result(reach: reach, at: now, seen: now, net: network.kind, fp: network.fingerprint))
        }
    }

    private func save(_ result: Result) {
        storage.set(result.json.serialized(), forKey: Keys.result)
    }
}
