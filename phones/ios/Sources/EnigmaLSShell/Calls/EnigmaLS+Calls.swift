import Foundation

/// The kit's calls as the app uses them (phone-kits.md 2.4).
extension EnigmaLS {
    /// At launch, in `application(_:didFinishLaunchingWithOptions:)`, before anything else: the app's
    /// configuration, then PushKit and CallKit, ready for a VoIP push that launched the app with no
    /// window (iOS ends an app that does not report it to CallKit at once). Again later: nothing more.
    public static func start(_ configuration: EnigmaLSConfiguration) {
        configure(configuration)
        CallCenter.start()
    }

    /// The app around the calls, once its page or first screen exists: a ring answered before waits
    /// for it.
    public static func attach(host: EnigmaLSHost) {
        CallCenter.shared.attach(host: host)
    }

    /// This phone's PushKit token, in hexadecimal, or nil: the host pairs with it beside its own push
    /// token. Read on the main thread.
    public static var voipToken: String? {
        CallCenter.shared.voipToken
    }

    /// What the host's pairing adds for calls: the device key's public half (`callKey`) and the
    /// protocol's version (`calls`); the host's push token is kept for the sessions. nil before
    /// `start`, or where no device key can be made (the pairing then goes without calls).
    public static func pairingFields(pushToken: String) -> [String: Any]? {
        CallCenter.shared.pairingFields(token: pushToken)
    }

    /// The public half of this iPhone's call key (SPKI, base64url), or nil until it is paired for calls: the
    /// person's page puts it on their signed device list, and the calls this iPhone takes are then signed
    /// and checked (docs/design/e2ee.md 4.1.2; the web kit's `callKey` asks for it).
    public static var callKey: String? {
        CallCenter.shared.callKey
    }

    /// The keys this iPhone relied on for the calls it took, as marks for the app's page, which holds them
    /// against its own (docs/design/key-log.md 5.6; the web kit's `callPins` asks for it); nil: none. On the main thread.
    public static func callPins(_ done: @escaping (String?) -> Void) {
        guard let key = callKey else { return done(nil) }
        CallSigning.marks(key: key, done: done)
    }

    /// Places the call the host's page asked for (its one-time start code) natively, under CallKit.
    /// `done(false)`: it cannot be (not paired for calls, the service's setting off, the code refused,
    /// offline), and the host places it itself.
    public static func startCall(code: String, done: @escaping (Bool) -> Void) {
        CallCenter.shared.startCall(code: code, done: done)
    }

    /// The running call's screen, full screen (the host's "Call on this phone" bar).
    public static func showCall() {
        CallCenter.shared.showCall()
    }
}
