import Foundation
import EnigmaLSCore

/// Everything EnigmaLS's kit knows of the app that takes it (phone-kits.md 2.4, the EnigmaLS plan
/// 3.6): given once, at launch (`EnigmaLS.start`), before anything else, for a VoIP push may start
/// the app with no window and no page, and iOS ends an app that does not report that push to CallKit
/// at once. The kit holds no address, tenant, product name or stored name of its own beyond the
/// defaults below; words are its six languages' table, which the app's own `Calls.strings` overrides
/// key by key (`CallStrings`).
public struct EnigmaLSConfiguration {
    public var service: Service
    public var brand: Brand
    public var ids: StableIds
    /// The device's AI for the app's own calls (docs/design/on-device-ai.md 10.2): EnigmaLSAI's kit
    /// (`EnigmaLSAIKit`) when the app takes it, else nil: captions of the app's own calls then go the
    /// old way (the speech route) until the service removes it.
    public var ai: CallAI?
    #if canImport(UIKit)
    /// The screens the kit shows a call in. EnigmaLSCallScreen has the default one
    /// (`DefaultCallScreen.shared`); nil: the app shows none of its own (CallKit's screen only).
    public var screens: EnigmaLSScreens?
    #endif

    public init(service: Service, brand: Brand, ids: StableIds) {
        self.service = service
        self.brand = brand
        self.ids = ids
    }

    /// The call service, as this app's tenant reaches it.
    public struct Service: Equatable {
        /// Where the phone's routes answer: api/calls/native/session, api/calls/ring,
        /// api/calls/decline and api/calls/speech/<peer>. The service's own address, or the host's site
        /// when its load balancer passes them on. The socket's address comes with each session's answer.
        public let restBase: URL
        /// The tenant's CALLS_TENANT_<ID>_SIGNING_PREFIX (`<name>-native-session.v1`): what the device
        /// key signs each session request behind.
        public let signingPrefix: String
        /// The names the tenant's calls put on the wire, made from its id (`TenantNames`).
        public let names: TenantNames
        /// The app's tenant id on the service.
        public var tenant: String { names.tenant }

        /// nil for an address that is not https with a host, an empty prefix, or a tenant id that is
        /// not one (2 to 20 lower-case letters and digits, a letter first).
        public init?(restBase: URL, signingPrefix: String, tenant: String) {
            guard restBase.scheme == "https", restBase.host?.isEmpty == false, !signingPrefix.isEmpty,
                  !signingPrefix.contains("|"), let names = TenantNames(tenant: tenant) else { return nil }
            self.restBase = restBase
            self.signingPrefix = signingPrefix
            self.names = names
        }
    }

    /// The app as the person sees it around the call.
    public struct Brand: Equatable {
        /// The app's name as its words say it: the second argument of the sentences that name it, and
        /// the caller's name of a push that carries none.
        public var appName: String
        /// CallKit's icon: the name of a template image (40 pt) in the app's asset catalogue; nil: none.
        public var callKitIcon: String?

        public init(appName: String, callKitIcon: String? = nil) {
            self.appName = appName
            self.callKitIcon = callKitIcon
        }
    }

    /// The names an installed app holds between versions: a changed one is a phone that pairs again,
    /// forgets a choice, or a notification that no longer groups. `StableIds(bundleId:)` makes a new
    /// app's; an app that ran calls before the kit gives the names it already used.
    public struct StableIds: Equatable {
        /// The keychain tag of the calls' device key (P-256, in the Secure Enclave).
        public var deviceKeyTag: String
        /// The keychain account of the push token the pairing posted.
        public var pairedTokenAccount: String
        /// UserDefaults: whether the app's calls show in the Phone app's Recents.
        public var recentsDefaultsKey: String
        /// UserDefaults: whether the phone's calls start blurred (the person's last choice).
        public var blurDefaultsKey: String
        /// The App Group shared with the broadcast extension; nil: the app's Info.plist
        /// `EnigmaLSAppGroup` (the extension reads its own the same way).
        public var appGroup: String?
        /// The broadcast upload extension's bundle id, preselected in the system's picker.
        public var broadcastExtension: String
        /// What the app's scene delegate posts for a user activity that is not a web page (a call-back
        /// from the Phone app's Recents); the activity is the notification's object.
        public var userActivityNotification: String
        /// The thread of the kit's notifications (the call grown into a group, on a locked phone).
        public var notificationThread: String
        /// The start of that notification's id; the call's id follows.
        public var meetingNotificationPrefix: String
        /// The launch argument that plays a scripted call on the fake engine (debug builds).
        public var fakeCallArgument: String

        public init(deviceKeyTag: String, pairedTokenAccount: String, recentsDefaultsKey: String, blurDefaultsKey: String,
                    appGroup: String? = nil, broadcastExtension: String, userActivityNotification: String,
                    notificationThread: String, meetingNotificationPrefix: String, fakeCallArgument: String) {
            self.deviceKeyTag = deviceKeyTag
            self.pairedTokenAccount = pairedTokenAccount
            self.recentsDefaultsKey = recentsDefaultsKey
            self.blurDefaultsKey = blurDefaultsKey
            self.appGroup = appGroup
            self.broadcastExtension = broadcastExtension
            self.userActivityNotification = userActivityNotification
            self.notificationThread = notificationThread
            self.meetingNotificationPrefix = meetingNotificationPrefix
            self.fakeCallArgument = fakeCallArgument
        }

        /// A new app's names: the keychain's and the extension's made from its bundle id, the rest the
        /// kit's own.
        public init(bundleId: String) {
            self.init(deviceKeyTag: "\(bundleId).calls.device-key",
                      pairedTokenAccount: "\(bundleId).calls.paired-token",
                      recentsDefaultsKey: "enigmals.calls.recents",
                      blurDefaultsKey: "enigmals.call.blur",
                      broadcastExtension: "\(bundleId).broadcast",
                      userActivityNotification: "EnigmaLSUserActivity",
                      notificationThread: "enigmals-call",
                      meetingNotificationPrefix: "enigmals-meeting-",
                      fakeCallArgument: "-EnigmaLSFakeCall")
        }
    }
}

/// The app around the calls: its pages. Held weakly by the kit; attached once the app's page or first
/// screen exists (a ring answered before waits for it). Called on the main thread.
public protocol EnigmaLSHost: AnyObject {
    /// Opens a target of the call in the app (call-protocol.md section 6, `open(target)`): the meeting a
    /// call grew into by its id, the conversation by the host's own locator (nil: none given, the app
    /// chooses), the call by its peer, or the call handed over with Add someone open. The kit makes no
    /// path: the app decides where each opens.
    func open(_ target: OpenTarget)
    /// A ring the kit could not take as a call of its own (not paired for calls, the service's setting
    /// off, an older service, the session refused) was answered: the host's own web call for that ring
    /// (its call id, and the ring's locator when the service gave one: `Locator`), with the app in
    /// front. CallKit's call ends right after: the call runs in the host's page.
    func answerOnTheWeb(callId: String, locator: String?)
    /// The service refused this build's protocol (a session answered 426 `APP_TOO_OLD`; `min` is the
    /// version it takes): the call goes to the host's web call, and the app says an update is needed.
    func updateRequired(min: Int)
    /// PushKit gave this phone a new VoIP token, or took it away (nil): the host pairs again with it.
    func voipTokenChanged(_ token: String?)
}
