import Foundation
import UIKit
import AVFoundation
import CallKit
import PushKit
import UserNotifications
import EnigmaLSCore

/// Calls that ring and run like a phone call (docs/design/app-shell-calls.md): a VoIP push (PushKit)
/// wakes the app, even killed or with the phone locked, and CallKit shows the system's call screen.
/// Started at launch with the app's configuration (a VoIP push may launch the app with no window), and
/// again as the host attaches (idempotent).
///
/// - Every push reports a call to CallKit at once, as iOS requires, with the call's id as its UUID (a
///   second push of the same call cannot show a second call). The push carries the call's id, the
///   caller's name, audio or video and the Decline ticket, nothing else.
/// - **Native** (this iPhone paired for calls, and the service's `nativeCalls` setting lets it): the
///   ticket opens a native session (`/api/calls/native/session`, signed by the device key), the app's
///   own Socket.IO connection rings and the call runs here for its whole length: WebRTC under CallKit,
///   audio from CallKit's session, answered on the lock screen, going on locked or with the app in the
///   background (NativeCall, EnigmaLSCore's engine). Answer is fulfilled once the service took it
///   (`answer-call`'s acknowledgement). Mute, hold (a GSM call) and the end go through CallKit both
///   ways. Calls placed from the host's page (`startCall`) and from the phone's Recents go out the same
///   way, and show in Recents.
/// - **The host's web call** (not paired for calls, the setting off, this build older than the
///   service's minimum (the host is told `updateRequired`), an older service, the session refused or the
///   service not reached): while it rings the app asks the service every few seconds whether it still
///   rings (`POST /api/calls/ring`); Answer hands the ring's call id and locator to the host
///   (`EnigmaLSHost.answerOnTheWeb`) once the app is in front and ends the CallKit call: the call runs
///   in the host's page. Decline posts the ticket.
final class CallCenter: NSObject, PKPushRegistryDelegate, CXProviderDelegate {
    static let shared = CallCenter()

    /// How often a ringing call asks whether it still rings, and how long it rings at most
    private let pollEvery: TimeInterval = 3
    private let ringAtMost: TimeInterval = 75
    /// Whether the app's calls show in the phone's Recents (the configuration's `recentsDefaultsKey`):
    /// on once the service let this phone's calls run natively (a Recents entry of a web call could
    /// not be called back), off when the setting is off again

    private final class Ring {
        enum Mode { case asking, native, web }
        let uuid: UUID
        let callId: String
        let ticket: String
        let video: Bool
        var mode: Mode = .web
        var answered = false
        /// CallKit's answer, while the native session is still asked
        var waitingAnswer: CXAnswerCallAction?
        var poll: Timer?
        var deadline: Timer?
        init(uuid: UUID, callId: String, ticket: String, video: Bool) {
            self.uuid = uuid
            self.callId = callId
            self.ticket = ticket
            self.video = video
        }
    }

    private var started = false
    private var registry: PKPushRegistry?
    private var provider: CXProvider?
    private let controller = CXCallController()
    private var rings: [UUID: Ring] = [:]
    /// A web call's answer (its call id and the ring's locator), until the host is there and the app in front
    private var pendingAnswer: (uuid: UUID, callId: String, locator: String?)?
    private weak var host: EnigmaLSHost?
    /// The PushKit token, in hexadecimal: paired with the host's push token
    private(set) var voipToken: String?

    /// The engine the call screens hold (attached at start).
    let engine = NativeCallEngine()
    /// The native call held now (or the last one, ended).
    private var native: NativeCall?
    /// A call placed from the page or Recents, until CallKit's start action takes it
    private var placing: (call: NativeCall, media: CallMedia)?
    /// Calls whose end CallKit itself asked for (nothing to report back), and ends that were failures
    private var endedByAction: Set<UUID> = []
    private var failedEnds: Set<UUID> = []
    private var reportedConnecting = false
    private var reportedConnected = false
    private var announcedMeeting = false

    /// The app's configuration (EnigmaLS.configure), from the start on
    private var configuration: EnigmaLSConfiguration?
    /// The device key and the paired token, in the keychain under the configuration's names
    private var pairing: CallPairing?
    private var backend: CallBackend?

    /// Starts PushKit, CallKit and the screens' engine, once, with the app's configuration (at
    /// launch; again as the host attaches). Nothing starts before the app configured the kit.
    static func start() {
        DispatchQueue.main.async { shared.startOnce() }
    }

    private func startOnce() {
        guard !started, let configuration = EnigmaLS.configuration else { return }
        started = true
        self.configuration = configuration
        let pairing = CallPairing(ids: configuration.ids)
        self.pairing = pairing
        backend = CallBackend(service: configuration.service, pairing: pairing)
        let provider = CXProvider(configuration: providerConfiguration())
        provider.setDelegate(self, queue: nil)
        self.provider = provider
        let registry = PKPushRegistry(queue: DispatchQueue.main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        self.registry = registry
        engine.changed = { [weak self] state in self?.stateChanged(state) }
        engine.event = { [weak self] event in self?.callEvent(event) }
        engine.requestMute = { [weak self] muted in self?.requestMute(muted) }
        engine.requestEnd = { [weak self] in self?.requestEnd() }
        engine.placeCallBack = { [weak self] handle, media, done in
            guard let self else { return done(.failed) }
            self.place(.handle, handle, media: media, done: done)
        }
        configuration.screens?.attach(engine: engine)
        // The reach sensor: this phone's network class before a call (docs/design/reach-sensor.md)
        ReachProbe.shared.start()
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    private func providerConfiguration() -> CXProviderConfiguration {
        let settings = CXProviderConfiguration()
        settings.supportsVideo = true
        settings.maximumCallGroups = 1
        settings.maximumCallsPerCallGroup = 1
        settings.supportedHandleTypes = [.generic]
        settings.includesCallsInRecents = configuration.map { UserDefaults.standard.bool(forKey: $0.ids.recentsDefaultsKey) } ?? false
        if let icon = configuration?.brand.callKitIcon.flatMap({ UIImage(named: $0) })?.pngData() {
            settings.iconTemplateImageData = icon
        }
        return settings
    }

    private func setRecents(_ on: Bool) {
        guard let key = configuration?.ids.recentsDefaultsKey, UserDefaults.standard.bool(forKey: key) != on else { return }
        UserDefaults.standard.set(on, forKey: key)
        provider?.configuration = providerConfiguration()
    }

    /// The host: a web call's answer and the pages a native call opens go there; a new PushKit token
    /// is told to it.
    func attach(host: EnigmaLSHost) {
        DispatchQueue.main.async {
            self.startOnce()
            self.host = host
            self.deliverAnswer()
        }
    }

    /// The pairing's extra fields for calls (`callKey`, `calls`), the host's push token remembered for
    /// the sessions; nil before the start or without a device key.
    func pairingFields(token: String) -> [String: Any]? {
        pairing?.pairFields(token: token)
    }

    /// The call key's public half, for the page's signed device list; nil until this iPhone is paired for calls.
    var callKey: String? {
        guard let pairing, pairing.ready else { return nil }
        return pairing.publicKey
    }

    /// The host asks for the running call's screen.
    func showCall() {
        DispatchQueue.main.async { self.configuration?.screens?.show() }
    }

    // MARK: - PushKit

    public func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        voipToken = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        host?.voipTokenChanged(voipToken)
    }

    public func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        voipToken = nil
        host?.voipTokenChanged(nil)
    }

    public func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
                             completion: @escaping () -> Void) {
        let invite = CallInvite(payload.dictionaryPayload)
        let uuid = invite.map { CallIds.uuid(for: $0.callId) } ?? UUID()
        let update = CXCallUpdate()
        let name = invite?.name ?? configuration?.brand.appName ?? ""
        update.remoteHandle = CXHandle(type: .generic, value: name)
        update.localizedCallerName = name
        update.hasVideo = invite?.video ?? false
        update.supportsHolding = pairing?.ready ?? false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        guard let provider else { return completion() }
        // Reported at once, whatever the push holds: iOS requires it of every VoIP push. A call that
        // rings already has this UUID, and CallKit refuses it as such: nothing more to do
        provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
            defer { completion() }
            guard let self, error == nil else { return }
            guard let invite else {
                // Unreadable: shown, and ended at once
                provider.reportCall(with: uuid, endedAt: nil, reason: .failed)
                return
            }
            let ring = Ring(uuid: uuid, callId: invite.callId, ticket: invite.ticket, video: invite.video)
            self.rings[uuid] = ring
            ring.deadline = Timer.scheduledTimer(withTimeInterval: self.ringAtMost, repeats: false) { [weak self] _ in
                self?.endRing(ring, reason: .unanswered)
            }
            ring.poll = Timer.scheduledTimer(withTimeInterval: self.pollEvery, repeats: true) { [weak self] _ in self?.check(ring) }
            self.askNative(ring)
        }
    }

    // MARK: - A ring, natively

    private var free: Bool {
        native.map { [.idle, .ended].contains($0.core.state.phase) } ?? true
    }

    /// The native session for a ring: its kept offer rings in the engine; any failure leaves the ring
    /// to today's web call.
    private func askNative(_ ring: Ring) {
        guard pairing?.ready == true, let backend, free else { return }
        ring.mode = .asking
        backend.nativeSession(.ticket, ring.ticket) { [weak self] result in
            guard let self, self.rings[ring.uuid] === ring else { return }
            switch result {
            case .success(let grant):
                self.setRecents(true)
                self.ringNatively(ring, grant: grant, backend: backend)
            case .failure(let failure):
                if failure == .nativeCallsOff { self.setRecents(false) }
                if case .appTooOld(let min) = failure { self.host?.updateRequired(min: min) }
                self.ringOnTheWeb(ring)
            }
        }
    }

    private func ringNatively(_ ring: Ring, grant: NativeSession.Grant, backend: CallBackend) {
        guard let kept = grant.ring else { return ringOnTheWeb(ring) }
        let call = NativeCall(uuid: ring.uuid, grant: grant, ticket: ring.ticket, backend: backend)
        adopt(call)
        // Connected at once: the ring's offer may still be checked (whose it is, a moment at the most)
        call.connect()
        call.core.receive("incoming-call", kept) { [weak self, weak call] in
            // Over meanwhile (declined, given up): `forget` closed the call
            guard let self, let call, self.rings[ring.uuid] === ring else { return }
            // Another call took its place meanwhile
            guard call === self.native else { return self.ringOnTheWeb(ring) }
            self.rang(ring, grant: grant, call: call)
        }
    }

    /// The ring's offer was heard: it rings in the engine, or is left to the web call (one that was not its
    /// person's has ended already: `callEvent`).
    private func rang(_ ring: Ring, grant: NativeSession.Grant, call: NativeCall) {
        guard call.core.state.phase == .incomingRinging else {
            endedByAction.insert(call.uuid)
            call.close()
            return ringOnTheWeb(ring)
        }
        ring.mode = .native
        // The entry the phone keeps: the other person's name and the sealed handle (Recents)
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: CallCenter.handle(grant) ?? grant.call.name)
        update.localizedCallerName = grant.call.name.isEmpty ? nil : grant.call.name
        update.hasVideo = grant.call.media == .video
        update.supportsHolding = true
        provider?.reportCall(with: ring.uuid, updated: update)
        if let action = ring.waitingAnswer {
            ring.waitingAnswer = nil
            answerNatively(action, ring: ring, call: call)
        }
    }

    private func ringOnTheWeb(_ ring: Ring) {
        ring.mode = .web
        if let action = ring.waitingAnswer {
            ring.waitingAnswer = nil
            answerOnTheWeb(action, ring: ring)
        }
    }

    /// The handle CallKit keeps for Recents: the server's sealed value, URL-safe characters only.
    private static func handle(_ grant: NativeSession.Grant) -> String? {
        guard let handle = grant.call.handle, PagePaths.isHandle(handle) else { return nil }
        return handle
    }

    /// The call held now from here on.
    private func adopt(_ call: NativeCall) {
        if let old = native, old !== call {
            if ![.idle, .ended].contains(old.core.state.phase) { endedByAction.insert(old.uuid) }
            old.close()
        }
        native = call
        reportedConnecting = false
        reportedConnected = false
        announcedMeeting = false
        call.onLost = { [weak self, weak call] in
            guard let self, let call, call === self.native else { return }
            // The session was signed out: the call cannot go on
            self.failedEnds.insert(call.uuid)
            call.core.hangUp()
        }
        engine.use(call)
    }

    private func answerNatively(_ action: CXAnswerCallAction, ring: Ring, call: NativeCall) {
        ring.answered = true
        ring.poll?.invalidate()
        WebRTCMedia.shared.configureAudio(video: ring.video)
        call.core.onAnswerSettled = { [weak self] outcome in
            // Fulfilled once the service took the answer; the end of a lost answer is the engine's to report
            if outcome == .confirmed { action.fulfill() } else { action.fail() }
            self?.forget(ring)
        }
        call.core.answer()
    }

    // MARK: - Placing a call (the page's Call button, Recents)

    /// Asks the session (`code` from the page, `handle` from Recents) and starts the system's call;
    /// the engine places it when CallKit's start action comes. `media` nil: as the session says.
    func place(_ kind: NativeSession.Kind, _ value: String, media: CallMedia?, done: @escaping (CallBackOutcome) -> Void) {
        DispatchQueue.main.async { [self] in
            startOnce()
            guard free, placing == nil, pairing?.ready == true, let backend else { return done(.failed) }
            backend.nativeSession(kind, value) { [weak self] result in
                guard let self else { return done(.failed) }
                let grant: NativeSession.Grant
                switch result {
                case .success(let granted):
                    grant = granted
                case .failure(.nativeCallsOff):
                    self.setRecents(false)
                    return done(.failed)
                case .failure(.appTooOld(let min)):
                    // This build is older than the service's minimum: the app says an update is needed
                    self.host?.updateRequired(min: min)
                    return done(.failed)
                case .failure(.refused(let status)) where kind == .handle && [400, 403, 404, 410].contains(status):
                    // A guest's entry, a blocked contact, another phone's handle
                    return done(.cannotCallBack)
                case .failure:
                    return done(.failed)
                }
                guard self.free, self.placing == nil else { return done(.failed) }
                self.setRecents(true)
                let call = NativeCall(uuid: UUID(), grant: grant, ticket: nil, backend: backend)
                let chosen = media ?? grant.call.media
                self.placing = (call, chosen)
                let start = CXStartCallAction(call: call.uuid, handle: CXHandle(type: .generic, value: CallCenter.handle(grant) ?? grant.call.name))
                start.isVideo = chosen == .video
                start.contactIdentifier = grant.call.name
                self.controller.request(CXTransaction(action: start)) { error in
                    DispatchQueue.main.async {
                        if error != nil {
                            self.placing = nil
                            done(.failed)
                        } else {
                            done(.started)
                        }
                    }
                }
            }
        }
    }

    // MARK: - The engine's call, as CallKit shows it

    private func stateChanged(_ state: CallState) {
        // The sensor never runs while a call rings or runs
        ReachProbe.shared.sensor.setInCall(![.idle, .ended].contains(state.phase))
        guard let call = native else { return }
        if call.core.placed {
            if state.phase == .outgoingRinging, !reportedConnecting {
                reportedConnecting = true
                provider?.reportOutgoingCall(with: call.uuid, startedConnectingAt: nil)
            }
            if state.phase == .inCall, !reportedConnected {
                reportedConnected = true
                provider?.reportOutgoingCall(with: call.uuid, connectedAt: nil)
            }
        }
        if let meeting = state.meeting, meeting.waitingForPage, !announcedMeeting {
            announcedMeeting = true
            announceMeeting(state, meeting: meeting, uuid: call.uuid)
        }
    }

    /// 9.6 C: the other side added someone while this phone was locked: the system's call says
    /// "Ann +1", and a notification asks to open the app to join everyone (the configuration's thread
    /// and id).
    private func announceMeeting(_ state: CallState, meeting: MeetingState, uuid: UUID) {
        let name = state.peer?.name ?? ""
        let others = max(1, meeting.people.count - 2)
        let update = CXCallUpdate()
        update.localizedCallerName = "\(name) +\(CallStrings.number(others))"
        provider?.reportCall(with: uuid, updated: update)
        let content = UNMutableNotificationContent()
        content.body = CallStrings.text("meeting.waiting", name: name)
        content.sound = .default
        guard let ids = configuration?.ids else { return }
        content.threadIdentifier = ids.notificationThread
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: ids.meetingNotificationPrefix + meeting.callId, content: content, trigger: nil))
    }

    private func callEvent(_ event: CallEvent) {
        guard case .ended(let reason) = event, let call = native else { return }
        if let ring = rings[call.uuid] {
            if ring.mode == .asking {
                // Its offer was not its person's: it never rang in the app, and the system's ring ends as failed.
                // The service is told with the ticket too: the app's socket may not be up yet
                ring.mode = .native
                ring.waitingAnswer?.fail()
                ring.waitingAnswer = nil
                backend?.post("api/calls/decline", ticket: ring.ticket) { _, _ in }
            }
            forget(ring)
        }
        let failed = failedEnds.remove(call.uuid) != nil
        if endedByAction.remove(call.uuid) == nil {
            provider?.reportCall(with: call.uuid, endedAt: nil, reason: failed ? .failed : CallCenter.endedReason(reason))
        }
        call.close()
    }

    /// The system's words for why a call ended: Recents shows a call taken on another device as
    /// such (not missed), and one nobody answered as missed.
    static func endedReason(_ reason: EndReason) -> CXCallEndedReason {
        switch reason {
        case .answeredElsewhere, .moved: return .answeredElsewhere
        case .noAnswer: return .unanswered
        case .connectionLost, .noPath, .connectFailed, .mediaFailed, .noMedia: return .failed
        default: return .remoteEnded
        }
    }

    private func requestMute(_ muted: Bool) {
        guard let call = native else { return }
        controller.request(CXTransaction(action: CXSetMutedCallAction(call: call.uuid, muted: muted))) { error in
            guard error != nil else { return }
            DispatchQueue.main.async { call.core.setMic(!muted) }
        }
    }

    private func requestEnd() {
        guard let call = native else { return }
        controller.request(CXTransaction(action: CXEndCallAction(call: call.uuid))) { error in
            guard error != nil else { return }
            DispatchQueue.main.async { call.core.hangUp() }
        }
    }

    /// The bridge's `startCall({ code })`: the call the page asked to place, natively.
    func startCall(code: String, done: @escaping (Bool) -> Void) {
        place(.code, code, media: nil) { outcome in done(outcome == .started) }
    }

    // MARK: - The host's web call: the ring's state at the service

    private struct RingState {
        let ringing: Bool
        /// The ring's locator (the host's own, `Locator`), or nil: none given (yet).
        let locator: String?
    }

    /// Asks the service whether a ring still rings (and its locator). nil: no answer (offline): unknown.
    private func status(of ring: Ring, done: @escaping (RingState?) -> Void) {
        guard let backend else { return done(nil) }
        backend.post("api/calls/ring", ticket: ring.ticket) { status, data in
            if status == 404 { return done(RingState(ringing: false, locator: nil)) }
            guard status == 200, let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return done(nil) }
            done(RingState(ringing: json["ringing"] as? Bool == true, locator: Locator.checked(json["url"] as? String)))
        }
    }

    /// The ring's state for an answer: asked once more a second later when the service could not be reached or
    /// had no locator yet (it is kept as the pushes go: a fast answer may come first).
    private func statusForAnswer(of ring: Ring, triesLeft: Int, done: @escaping (RingState?) -> Void) {
        status(of: ring) { [weak self] state in
            let complete = state.map { !$0.ringing || $0.locator != nil } ?? false
            guard !complete, triesLeft > 0, let self else { return done(state) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                self.statusForAnswer(of: ring, triesLeft: triesLeft - 1, done: done)
            }
        }
    }

    /// While it rings on the web path, or natively with the app's socket down, the service is asked whether
    /// the ring still rings (no "end" push: it would have to show a call too).
    private func check(_ ring: Ring) {
        guard !ring.answered else { return }
        if ring.mode == .native, native?.uuid == ring.uuid, native?.socketId != nil { return }
        status(of: ring) { [weak self] state in
            guard let self, let state, !state.ringing, self.rings[ring.uuid] != nil, !ring.answered else { return }
            self.endRing(ring, reason: .remoteEnded)
        }
    }

    /// The ring is over at the service (or ran out): the call screen goes.
    private func endRing(_ ring: Ring, reason: CXCallEndedReason) {
        forget(ring)
        if let call = native, call.uuid == ring.uuid, call.core.state.phase == .incomingRinging {
            endedByAction.insert(call.uuid)
            call.close()
        }
        provider?.reportCall(with: ring.uuid, endedAt: nil, reason: reason)
    }

    private func forget(_ ring: Ring) {
        ring.poll?.invalidate()
        ring.deadline?.invalidate()
        rings[ring.uuid] = nil
        // An answer not delivered yet goes with its ring (never a page answering a call long over)
        if pendingAnswer?.uuid == ring.uuid { pendingAnswer = nil }
        // Its offer still being checked: it rings nowhere any more
        if ring.mode == .asking, let call = native, call.uuid == ring.uuid {
            endedByAction.insert(call.uuid)
            call.close()
        }
    }

    // MARK: - CallKit

    public func providerDidReset(_ provider: CXProvider) {
        rings.values.forEach(forget)
        pendingAnswer = nil
        placing = nil
        if let call = native, !free {
            endedByAction.insert(call.uuid)
            call.core.hangUp()
        }
        WebRTCMedia.shared.audioDeactivated(AVAudioSession.sharedInstance())
    }

    public func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        guard let ring = rings[action.callUUID] else { return action.fail() }
        switch ring.mode {
        case .asking:
            ring.waitingAnswer = action
        case .native:
            guard let call = native, call.uuid == ring.uuid else { return answerOnTheWeb(action, ring: ring) }
            answerNatively(action, ring: ring, call: call)
        case .web:
            answerOnTheWeb(action, ring: ring)
        }
    }

    /// The host's answer: its web call for the ring (its id, its locator if any), once the app is in
    /// front; CallKit's call ends there.
    private func answerOnTheWeb(_ action: CXAnswerCallAction, ring: Ring) {
        ring.answered = true
        ring.poll?.invalidate()
        statusForAnswer(of: ring, triesLeft: 1) { [weak self] state in
            guard let self else { return action.fail() }
            guard let state, state.ringing else {
                // Over meanwhile (answered elsewhere, given up), or the service could not be reached
                action.fail()
                self.endRing(ring, reason: state == nil ? .failed : .remoteEnded)
                return
            }
            self.prepareWebAudio(video: ring.video)
            action.fulfill()
            self.pendingAnswer = (ring.uuid, ring.callId, state.locator)
            self.deliverAnswer()
        }
    }

    public func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard let placing, placing.call.uuid == action.callUUID else { return action.fail() }
        self.placing = nil
        let call = placing.call
        adopt(call)
        WebRTCMedia.shared.configureAudio(video: placing.media == .video)
        call.connect()
        let grant = call.grant
        call.core.start(peer: CallPeer(id: grant.call.peerId, name: grant.call.name), media: placing.media, context: grant.call.context)
        let update = CXCallUpdate()
        update.localizedCallerName = grant.call.name.isEmpty ? nil : grant.call.name
        update.hasVideo = placing.media == .video
        update.supportsHolding = true
        provider.reportCall(with: call.uuid, updated: update)
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        if let ring = rings[action.callUUID] {
            // Declined while it rang (or hung up before a web call reached the page): the service is told with
            // the ticket, also when the app's socket is down; the app is not opened. In a background
            // task: the app may be suspended right after
            forget(ring)
            if let call = native, call.uuid == ring.uuid, call.core.state.phase == .incomingRinging {
                endedByAction.insert(call.uuid)
                call.core.decline()
            }
            if let backend {
                var task = UIBackgroundTaskIdentifier.invalid
                task = UIApplication.shared.beginBackgroundTask(withName: "EnigmaLS decline") {
                    UIApplication.shared.endBackgroundTask(task)
                }
                backend.post("api/calls/decline", ticket: ring.ticket) { _, _ in
                    UIApplication.shared.endBackgroundTask(task)
                }
            }
        } else if let call = native, call.uuid == action.callUUID, !free {
            endedByAction.insert(call.uuid)
            call.core.hangUp()
        }
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        guard let call = native, call.uuid == action.callUUID else { return action.fail() }
        call.core.setMic(!action.isMuted)
        action.fulfill()
    }

    /// A GSM call holds the app's (and lets it go on): no audio either way, the connection kept.
    public func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        guard let call = native, call.uuid == action.callUUID else { return action.fail() }
        call.core.setHold(action.isOnHold)
        action.fulfill()
    }

    public func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        // A native call's audio starts only now (RTCAudioSession, manual audio); a web call's is the page's
        guard !free else { return }
        WebRTCMedia.shared.audioActivated(audioSession)
    }

    public func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        WebRTCMedia.shared.audioDeactivated(audioSession)
    }

    /// A web call's audio session as CallKit activates it: play and record, as a call's.
    private func prepareWebAudio(video: Bool) {
        let audio = AVAudioSession.sharedInstance()
        // A video call on the speaker, a voice call at the ear, as the host's web calls are
        try? audio.setCategory(.playAndRecord, mode: video ? .videoChat : .voiceChat,
                               options: video ? [.allowBluetooth, .defaultToSpeaker] : [.allowBluetooth])
    }

    // MARK: - Pages

    /// The engine hands the person's place to the host (9.6): the meeting, the conversation, the call
    /// by its peer, or Add someone. The host decides where each opens.
    func open(_ target: OpenTarget) {
        host?.open(target)
    }

    /// Hands a web call's answer to the host once it is there and the app is in front, then ends the
    /// CallKit call: the call runs in the host's page.
    private func deliverAnswer() {
        guard let pending = pendingAnswer, let host, UIApplication.shared.applicationState == .active else { return }
        pendingAnswer = nil
        host.answerOnTheWeb(callId: pending.callId, locator: pending.locator)
        if let ring = rings[pending.uuid] {
            forget(ring)
            controller.request(CXTransaction(action: CXEndCallAction(call: pending.uuid))) { _ in }
        }
    }

    @objc private func becameActive() {
        deliverAnswer()
    }
}
