# Quick start: iPhone

The iPhone kit lets your app ring like a phone call: a VoIP push wakes the app, CallKit shows the
ring on the lock screen and the call in the Phone app's Recents, and the call engine runs on the
phone. It is a Swift package your app takes; your app keeps its own pages, words and icons.

| Product of the Swift package `EnigmaLS` | What | Taken by |
| :--- | :--- | :--- |
| `EnigmaLSShell` | the call engine (WebRTC), PushKit and CallKit, the socket, the configuration `EnigmaLSConfiguration` | your app (required) |
| `EnigmaLSCallScreen` | the default call screen | your app (optional; or your own `EnigmaLSScreens`) |
| `EnigmaLSNotify` | the other person's photo and name on message and missed-call notifications | your notification service extension (optional) |
| `EnigmaLSBroadcast` | the screen share's body (`BroadcastSampleHandler`) | your broadcast upload extension (optional) |
| `EnigmaLSCore` | the call engine's pure logic, which the shell and the call screen use | through those two |
| `EnigmaLSKeys` | the end-to-end encryption's keys of the phone: the device key in the Secure Enclave, the storage key and the page's secrets in the Keychain, under your names | your app, when its page encrypts (optional) |
| `EnigmaLSCapacitor` | the keys plugin and the calls' plugin your Capacitor plugins subclass (needs Capacitor 8) | your plugin package, when your page runs in Capacitor's web view (optional) |

The package needs Xcode 26 or later and iOS 15 or later.

## 1. Your tenant knows your app

Whoever runs the service adds your app to your tenant ([your server, step 1](host-server.md#1-your-tenant)):

```sh
CALLS_TENANT_ACME_APPS=[{"platform":"ios","id":"com.example.acme","credentials":"ACME_APNS"}]
CALLS_TENANT_ACME_SIGNING_PREFIX=acme-native-session.v1
ACME_APNS_KEY_ID=...  ACME_APNS_TEAM_ID=...  ACME_APNS_PRIVATE_KEY=<the .p8 key>  ACME_APNS_ENVIRONMENT=production
```

The service rings your app's phones with that APNs key: VoIP pushes on the topic
`com.example.acme.voip` (set `topic` to change it), alert pushes for missed calls and messages.

## 2. Take the package

Add the package from the public SDK repository at a release's tag, exactly:

```swift
.package(url: "https://github.com/essiarab/enigmals-sdk.git", exact: "<version>")
```

and the products each target needs (table above). The kit is open source under the Apache-2.0
licence; no token is needed. None of these products needs the Rust core (`E2eeCore`, the encryption's
formats): the package offers it only at a release that carries its binary, an xcframework attached
to that repository's release, which Swift Package Manager downloads and checks against its checksum.
No release so far carries one.

## 3. Start the kit at launch

A VoIP push may launch your app with no window, and iOS ends an app that does not report that push
to CallKit at once: start the kit first thing in `application(_:didFinishLaunchingWithOptions:)`.

```swift
import EnigmaLSShell
import EnigmaLSCallScreen

func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    let settings = Bundle.main.infoDictionary ?? [:]
    guard let service = EnigmaLSConfiguration.Service(
        restBase: URL(string: settings["EnigmaLSURL"] as! String)!,          // your build's setting, never a constant
        signingPrefix: settings["EnigmaLSSigningPrefix"] as! String,       // the tenant's _SIGNING_PREFIX
        tenant: "acme"
    ) else { fatalError("EnigmaLS settings") }
    var configuration = EnigmaLSConfiguration(
        service: service,
        brand: .init(appName: "Acme", callKitIcon: "CallKitIcon"),
        ids: .init(bundleId: Bundle.main.bundleIdentifier!)
    )
    configuration.screens = DefaultCallScreen.shared                      // or your own EnigmaLSScreens
    EnigmaLS.start(configuration)
    DefaultCallScreen.start()
    return true
}
```

`ids` are the names the phone keeps between versions (keychain entries, user defaults, the App
Group, the broadcast extension's id); `StableIds(bundleId:)` gives a new app's. The default
screen's words are the kit's six languages; your app's own `Calls.strings` overrides them key by
key (`button.openChats`, say, where your app has something else than chats beside its calls).

Once your first screen exists, attach your app: the kit asks it to open targets, and makes no path
itself (call protocol 2: ids, a call's `context` and a locator are your own, handed back as they are).

```swift
final class AcmeHost: EnigmaLSHost {
    func open(_ target: OpenTarget) {
        switch target {
        case .conversation(let locator): router.open(locator ?? router.home)      // your locator, or none: your choice
        case .meeting(let callId): router.openMeeting(callId)
        case .call(let peerId): router.openPerson(peerId)
        case .addSomeone(let locator, let peerId, let media): router.continueCall(locator, peerId, media)   // Add someone open
        }
    }
    func answerOnTheWeb(callId: String, locator: String?) { router.answer(callId, locator) }   // a ring the phone could not take itself
    func updateRequired(min: Int) { updateCard.show() }                   // the service refused this build: its calls open in your page
    func voipTokenChanged(_ token: String?) { pairing.again() }           // pair again with the new token
}
EnigmaLS.attach(host: acmeHost)
```

## 4. Pair the phone with the person

When your app pairs the phone with the signed-in person on your server (with its push token), add
what the kit needs for calls:

```swift
var body: [String: Any] = ["code": code, "token": pushToken, "platform": "ios", "voipToken": EnigmaLS.voipToken as Any]
if let calls = EnigmaLS.pairingFields(pushToken: pushToken) { body.merge(calls) { _, new in new } }   // callKey, calls (2)
```

Your server keeps the phone as a device of that person and lists it in `authorize`'s `devices`
(with its `voipToken` and `callKey`), and answers `device` for its token
([call-host.md](../reference/call-host.md#callbacks)). From then on, calls ring it through CallKit.
Where the service keeps your tenant's phones (calls 2.5, from release 0.20.0), the code is the
service's (your page asks `client.native.pair()`), the app sends the same body to the service's
`POST /api/calls/native/pair`, and your server does neither
([your server, step 6](host-server.md#6-tell-the-service-what-changes-on-your-side)).

## 5. The extensions (optional)

- **Screen sharing**: a broadcast upload extension `<your bundle id>.broadcast` whose principal
  class subclasses `BroadcastSampleHandler` (`EnigmaLSBroadcast` alone), sharing an App Group with
  the app (`EnigmaLSAppGroup` in both `Info.plist`s).
- **Photos on notifications**: a notification service extension whose class subclasses
  `EnigmaLSNotificationService` (`EnigmaLSNotify` alone), the Communication Notifications capability
  on your app, and `EnigmaLSNotify.setSource(lookup:token:)` from your app with the lookup of a
  person (your server's, or the service's `GET /api/calls/native/people/<ref>` where it keeps your
  tenant's phones) by the reference you gave in `authorize`'s `callerRef` and `notify`'s `person`.
  Every step:

  | Your app | adds |
  | :--- | :--- |
  | its notification extension | a target of its own (`<app's bundle id>.notify`, iOS 15): `final class NotificationService: EnigmaLSNotificationService {}`, an `Info.plist` with `NSExtensionPointIdentifier` `com.apple.usernotifications.service`, its principal class and `EnigmaLSAppGroup`; entitlements with the App Group; its own App ID with App Groups and App Store profile |
  | its own entitlements | `com.apple.developer.usernotifications.communication` = true (the capability Communication Notifications on the app's App ID; the extension's does not take it) |
  | its own `Info.plist` | `NSUserActivityTypes` with `INSendMessageIntent` and `INStartCallIntent`; `EnigmaLSAppGroup` |
  | its code | `EnigmaLSNotify.setSource(lookup:token:)` (the address built from your own site, the token your page asks your server for, or the service with `client.native.peopleToken(token)` where it keeps your tenant's phones), `EnigmaLSNotify.prefetch(refs:)` (the people your page lists), `EnigmaLSNotify.clear()` at sign-out |
- **A place with the app closed** (0.27.0): where your server says `away` of a person, their phone gives its place
  with your app closed, when somebody who may asks and at the pace you state. A location push service extension
  that takes `EnigmaLSPlace` alone:

  | Your app | adds |
  | :--- | :--- |
  | its location push extension | a target of its own (`<app's bundle id>.place`, iOS 15): `final class LocationPushService: EnigmaLSLocationPushService {}`, an `Info.plist` with `NSExtensionPointIdentifier` `com.apple.location.push.service`, its principal class and `EnigmaLSAppGroup`; entitlements with the App Group; its own App ID and App Store profile |
  | its own entitlements | `com.apple.developer.location.push` = true (the capability Location Push Service Extension on the app's App ID), the App Group |
  | its own `Info.plist` | `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription`, `EnigmaLSAppGroup` |
  | its code | it asks for "Always" where the person turns this on (the kit never asks); its bridge gives the page `LocationPort.away`: `EnigmaLSPlace.keys`, `.hold(_:service:)` (`service`: the https address the service answers at), `.drop` (at sign-out too); an `EnigmaLSPlaceError`'s `code` is the rejection's. `EnigmaLSPlace.last()` says when a place was last given so |

  The service sends these pushes with the same APNs key as the rings.

## 6. A page in Capacitor's web view (optional)

When your app is your site in Capacitor's web view, the kit has the two plugins its page calls; your
own plugin package (the one Capacitor's CLI finds in `node_modules`) subclasses them under names of
its own, and adds what is only your app's. Capacitor's CLI lists a plugin's class by the `@objc` name
in your package's files, so the subclass is where the name is.

**The page's keys.** The web kit's encryption keeps the person's device key in the Secure Enclave and
its storage key and secrets in the Keychain when its page is your app (`iosKeys('<your plugin>')`,
[web](web.md)). The names they are kept under are stored on every phone: choose them once, never
change them.

```swift
import Capacitor
import EnigmaLSCapacitor
import EnigmaLSKeys

@objc(AcmeKeysPlugin)
public final class AcmeKeysPlugin: EnigmaLSKeysPlugin, CAPBridgedPlugin {
    public let identifier = "AcmeKeysPlugin"
    public let jsName = "AcmeKeys"                                  // the page's iosKeys('AcmeKeys')
    public let pluginMethods = EnigmaLSKeysPlugin.keysMethods
    // <prefix>.device-key, .storage-key, .identity, .backup; a keychain service or access group only if you want one
    override public class var keys: EnigmaLSKeysConfiguration? { EnigmaLSKeysConfiguration(prefix: "com.example.acme.e2ee") }
}
```

An app that kept these keys before it took the kit gives its own names one by one
(`EnigmaLSKeysConfiguration(deviceKeyTag:storageKeyAccount:secretAccounts:keychainService:accessGroup:)`),
exactly as its phones hold them, and pins them in a test of its own: a wrong name makes the phone a new
device, and what was sealed for the old one is lost there.

**The calls' methods.** The web kit's shell (`createShell({ ios: { plugin: 'AcmeApp' } })`) calls
`startCall`, `showCall`, `callChecks`, `voipToken` and `openCallSetting` on your app's plugin; `pair`,
`notifyPeople` and `notifyPrefetch` are there for your page too. `callKey` (0.34.0) gives the page the phone's public
call key, which it puts on the person's device list: from then on the phone signs its calls and checks the other side's.
`callPins` (0.35.0) gives it marks of the keys the phone relied on for its calls, which the page holds against its own; a list of methods you wrote
yourself needs it added (`EnigmaLSShellPlugin.shellMethods` has it).
Your page has to hand its shell over for that: to the ready-made screens or `createControllers(client, { shell })`, or, with
neither, to `client.native.signCalls(shell)`:

```swift
@objc(AcmeAppPlugin)
public final class AcmeAppPlugin: EnigmaLSShellPlugin, CAPBridgedPlugin {
    public let identifier = "AcmeAppPlugin"
    public let jsName = "AcmeApp"
    public let pluginMethods = [CAPPluginMethod(name: "info", returnType: CAPPluginReturnPromise)] + EnigmaLSShellPlugin.shellMethods
    override public func pairPushToken(_ done: @escaping (String?) -> Void) { pushes.token(done) }   // your push token
    // The pairing and the people's lookup are the service's routes by default (a tenant whose record
    // says `phones: 'service'`); a server that keeps its phones itself names its own:
    // override public var pairPath: String? { "api/phones/pair/confirm" }
    // override public func peopleLookup(site: URL) -> URL? { site.appendingPathComponent("api/push/people") }
    @objc func info(_ call: CAPPluginCall) { guard onOwnPage() else { return call.reject("Not available here", notHereCode) }; call.resolve([:]) }
}
```

Both answer only while the web view shows the site of Capacitor's server address (https, its host and
its port); refuse the bridge to any other frame or site in your own guard.

**The transcripts on the person's other devices.** With `EnigmaLSAI`, the transcripts your app's
calls keep reach the person's other devices through their own vault, sealed end to end, written by
the kit itself (`EnigmaLSAIVault`, which needs the core, `E2eeCore`). Once the person is signed in:

```swift
import EnigmaLSAIVault
import EnigmaLSKeys
import EnigmaLSShell

let keys = KeysCore(configuration: AcmeKeysPlugin.keys!, store: SecureKeyStore(configuration: AcmeKeysPlugin.keys!))
// https (http only on localhost, for development: the token never travels in the clear)
guard let directory = DirectorySocket(site: serviceURL, tenant: "acme", user: person.id, keys: keys,
                                      makeTransport: { URLSessionTransport() },
                                      // the person's call token, as your page gets it from your server
                                      auth: { done in fetchCallToken { token in done(token.map { ["token": .string($0), "v": 2] }) } }) else { return }
aiKit.vault = EnigmaLSAIVault.sync(kit: aiKit, user: person.id, keys: keys, store: SecureKeyStore(configuration: AcmeKeysPlugin.keys!),
                                   directory: directory)
```

Your app gives the person's **call token** (`{ token, v: 2 }`) as your page has it; the kit adds
`keysOnly: true`, so the service takes the socket for the key directory alone (no presence, no
messaging, closed after five minutes at most). The backup key is the one your page's engine keeps in
the Keychain: with the person's backup off, nothing is synced. Your page then starts its engine with
`notesSync: false` ([web](web.md)). The phone keeps one summary per transcript, the newest; another
device's summary of a transcript the phone no longer holds stays on that device.

## 7. Try it

Call the person from a browser: the phone rings through CallKit, also locked, and the call shows in
the Phone app's Recents. When your site runs inside your app, your page hands its calls to the
phone's engine with the web kit's `createShell` ([web](web.md#5-call-links-meetings-phones)), and
`EnigmaLS.startCall(code:done:)` places them under CallKit.

## Its sources

The kit's Swift sources are in the public SDK repository, https://github.com/essiarab/enigmals-sdk
(`phones/ios/Sources`), beside the `Package.swift` your app takes.
