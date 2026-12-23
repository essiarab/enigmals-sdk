import UIKit
import Intents
import EnigmaLSCore
import EnigmaLSShell

/// EnigmaLS's default call screen (EnigmaLSCallScreen; an app may leave it out and give its own
/// `EnigmaLSScreens`). Shows the native call screen while the engine has a call (app-shell-calls.md 5):
/// a window of its own over the app, full screen by default and again whenever the app comes to the
/// front (unless the person made it small), and then a tile over the app, in a window of the tile's own
/// size (CallWindow), so that the app is used beside it. It also runs what belongs to the screen
/// around the call: the screen share's socket (ScreenShareReceiver) for the call's length, the blur the
/// phone remembers, the proximity sensor at the ear, the phone kept awake while a picture shows, and
/// the call-back from the phone's Recents (an `INStartCallIntent`, handed on by the scene delegate).
///
/// Started by the app at launch, after `EnigmaLS.start` (the configuration's `screens` is
/// `DefaultCallScreen.shared`), so that a call-back from Recents is caught on a cold start. The kit's
/// engine attaches itself (`attach(engine:)`); the host's `EnigmaLS.showCall` calls `show()`. The app's
/// scene delegate posts a user activity that is not a web page (a call from the phone's Recents,
/// `INStartCallIntent`) under the configuration's `userActivityNotification`.
public final class DefaultCallScreen: NSObject, EnigmaLSScreens {
    public static let shared = DefaultCallScreen()

    private weak var engine: CallScreenEngine?
    private var window: CallWindow?
    private var controller: CallViewController?
    private var lastState = CallState()
    private var minimisedByPerson = false
    private var keptAwake = false
    private var hideWork: DispatchWorkItem?
    private var pendingCallBack: (handle: String, media: CallMedia)?
    private var started = false
    private let receiver = ScreenShareReceiver()
    #if DEBUG
    private var fake: FakeCallEngine?
    #endif

    /// Listens for call-backs and the app's return to the front, once (at once on the main thread: the
    /// app delegate calls it before the scene connects with a Recents call-back).
    public static func start() {
        if Thread.isMainThread {
            shared.startOnce()
        } else {
            DispatchQueue.main.async { shared.startOnce() }
        }
    }

    private func startOnce() {
        guard !started, let ids = EnigmaLS.configuration?.ids else { return }
        started = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(userActivity(_:)), name: Notification.Name(ids.userActivityNotification), object: nil)
        center.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneActivated), name: UIScene.didActivateNotification, object: nil)
        BackgroundBlur.shared.onWholePicture = { [weak self] in
            DispatchQueue.main.async { self?.controller?.showHint(CallStrings.text("blur.whole")) }
        }
        #if DEBUG
        // The screen on the fake engine, before the engine lands (FakeCallEngine)
        if ProcessInfo.processInfo.arguments.contains(ids.fakeCallArgument) {
            let fake = FakeCallEngine()
            self.fake = fake
            attach(engine: fake)
            fake.playDemo()
        }
        #endif
    }

    /// The engine hands itself to the screen (once it runs). The screen observes it beside the
    /// engine's own observer, which keeps being called first.
    public func attach(engine: CallScreenEngine) {
        startOnce()
        self.engine = engine
        let before = engine.onChange
        engine.onChange = { [weak self] state in
            before?(state)
            self?.changed(state)
        }
        if let pending = pendingCallBack {
            pendingCallBack = nil
            callBack(handle: pending.handle, media: pending.media)
        }
        changed(engine.state)
    }

    /// The host's `showCall` (its "Call on this phone" bar): the call screen, full screen.
    public func show() {
        DispatchQueue.main.async {
            guard CallScreenModel.onScreen(self.lastState.phase) else { return }
            self.ensureWindow()
            self.setMode(.full)
        }
    }

    // MARK: The call's state

    private func changed(_ state: CallState) {
        let previous = lastState
        lastState = state
        if CallScreenModel.onScreen(state.phase) {
            hideWork?.cancel()
            hideWork = nil
            if !CallScreenModel.onScreen(previous.phase) {
                // A new call: full screen, the phone's remembered blur, the slow-phone test afresh
                minimisedByPerson = false
                BackgroundBlur.shared.reset()
                if BackgroundBlur.remembered && !state.blur { engine?.setBlur(true) }
            }
            if let engine { receiver.listen(engine: engine) }
            if previous.screen && !state.screen && receiver.connected {
                // The engine left the share by itself: the broadcast goes too
                receiver.stopSharing()
            }
            ensureWindow()
            controller?.render(state)
            // Asked in the tile, nobody would see it before the call ends
            if CallScreenModel.asksNow(previous, state) { setMode(.full) }
        } else if state.phase == .ended, controller != nil {
            receiver.end()
            controller?.render(state)
            let quiet = CallScreenModel.endText(state.endReason, peerName: state.peer?.name) == nil
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (quiet ? 0 : 2.5), execute: work)
        } else {
            receiver.end()
            if state.phase == .idle { hide() }
        }
        updateDevice()
    }

    private func ensureWindow() {
        guard window == nil, let engine else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // No scene yet (answered on a locked phone, the app launched in the background): when one
        // becomes active (sceneActivated)
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let controller = CallViewController(engine: engine)
        controller.broadcastExtension = EnigmaLS.configuration?.ids.broadcastExtension
        controller.onMode = { [weak self] mode in self?.setMode(mode, byPerson: true) }
        controller.onStopSharing = { [weak self] in self?.receiver.stopSharing() }
        controller.onBlur = { [weak self] on in
            BackgroundBlur.remembered = on
            self?.engine?.setBlur(on)
        }
        controller.underlyingStatusBarStyle = { [weak scene, weak self] in
            let main = scene?.windows.first { $0 !== self?.window && $0.isKeyWindow }
            return main?.rootViewController?.preferredStatusBarStyle ?? .default
        }
        let window = CallWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.backgroundColor = .clear
        window.rootViewController = controller
        window.touched = { [weak self] in self?.engine?.activity() }
        window.isHidden = false
        self.window = window
        self.controller = controller
        controller.apply(mode: minimisedByPerson ? .tile : .full)
    }

    private func setMode(_ mode: CallViewController.Mode, byPerson: Bool = false) {
        if byPerson { minimisedByPerson = mode == .tile }
        controller?.apply(mode: mode, animated: byPerson)
        updateDevice()
    }

    private func hide() {
        hideWork = nil
        window?.isHidden = true
        window = nil
        controller = nil
        updateDevice()
    }

    /// The proximity sensor for a voice call at the ear, only with the full screen up, and the phone
    /// kept awake while a picture shows, in the tile too: asleep, the phone would stop the camera.
    private func updateDevice() {
        let full = window != nil && controller?.mode == .full
        UIDevice.current.isProximityMonitoringEnabled = CallScreenModel.proximity(lastState, fullScreen: full)
        let awake = window != nil && CallScreenModel.showsPicture(lastState)
        if awake != keptAwake {
            keptAwake = awake
            UIApplication.shared.isIdleTimerDisabled = awake
        }
    }

    @objc private func becameActive() {
        guard CallScreenModel.onScreen(lastState.phase) else { return }
        ensureWindow()
        if !minimisedByPerson { setMode(.full) }
    }

    @objc private func sceneActivated() {
        guard window == nil, CallScreenModel.onScreen(lastState.phase) else { return }
        changed(lastState)
    }

    // MARK: Recents

    @objc private func userActivity(_ notification: Notification) {
        guard let activity = notification.object as? NSUserActivity,
              let request = DefaultCallScreen.callBackRequest(activity) else { return }
        callBack(handle: request.handle, media: request.media)
    }

    /// The handle and voice or video of a call started from the phone's Recents (app-shell-calls.md
    /// 8): `contacts.first.personHandle.value`, `callCapability` (voice when unknown). The handle is
    /// the server's sealed value, as the app reported it to CallKit: URL-safe characters only.
    static func callBackRequest(_ activity: NSUserActivity) -> (handle: String, media: CallMedia)? {
        guard let intent = activity.interaction?.intent as? INStartCallIntent,
              let handle = intent.contacts?.first?.personHandle?.value,
              PagePaths.isHandle(handle) else { return nil }
        return (handle, intent.callCapability == .videoCall ? .video : .voice)
    }

    private func callBack(handle: String, media: CallMedia) {
        guard let engine else {
            // A cold start: the engine attaches in a moment
            pendingCallBack = (handle, media)
            return
        }
        engine.callBack(handle: handle, media: media) { [weak self] outcome in
            DispatchQueue.main.async {
                switch outcome {
                case .started: break
                case .cannotCallBack: self?.tell(CallStrings.text("callBack.cannot"))
                case .failed: self?.tell(CallStrings.text("callBack.failed"))
                }
            }
        }
    }

    /// A short message over the site (no call screen is up for a call that did not go out).
    private func tell(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard var top = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let alert = UIAlertController(title: nil, message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CallStrings.text("ok"), style: .default))
        top.present(alert, animated: true)
    }
}
