# Quick start: Android

The Android kit lets your app ring like a phone call: a full-screen ring on the lock screen, the
call in Android's Telecom (Bluetooth, the car, the call log), the call engine on the phone, and the
call screens if you want ours. It is a library your app takes; your app keeps its own pages,
words and icons.

| Module (Maven `com.essiarab.enigmals:…`) | What | |
| :--- | :--- | :--- |
| `enigmals` | the call engine, the socket, the media, the call service with Telecom, the ring's notifications, the call checklist, the configuration | required |
| `enigmals-callscreen` | the default screens: the full-screen ring, the call screen, the setup | optional |
| `enigmals-twa` | the `intent://` entries a Trusted Web Activity needs (pair, a checklist setting, the Call button) | optional |
| `enigmals-core` | the Rust core (the encryption's formats) for arm64-v8a, armeabi-v7a and x86_64 | optional |

The kit runs from Android 7 (API 24); calls in the app need Android 8.

## 1. Your tenant knows your app

Whoever runs the service adds your app to your tenant ([your server, step 1](host-server.md#1-your-tenant)):

```sh
CALLS_TENANT_ACME_APPS=[{"platform":"android","id":"com.example.acme","fcmProject":"acme-app","credentials":"ACME_FCM"}]
CALLS_TENANT_ACME_SIGNING_PREFIX=acme-native-session.v1
ACME_FCM_JSON=<the Firebase service account of acme-app, as JSON>      # or ACME_FCM_FILE=<its path>
```

The service rings your app's phones through Firebase Cloud Messaging with that service account. The
signing prefix is what your app's device key signs its session requests behind; your app gives the
same one (below).

## 2. Take the kit

The artifacts are on Maven Central, open source under the Apache-2.0 licence, each with its
sources and its signature; no token is needed. In `settings.gradle.kts`:

```kotlin
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}
```

In `app/build.gradle.kts`, every module at one version. Maven Central has the minor releases (x.y.0)
alone: beside a web kit and a host kit of 1.4.2, for example, take 1.4.0 here:

```kotlin
dependencies {
    implementation("com.essiarab.enigmals:enigmals") { version { strictly("<version>") } }
    implementation("com.essiarab.enigmals:enigmals-callscreen") { version { strictly("<version>") } }   // optional
}
```

## 3. Your configuration

The kit asks your app for its configuration the first time anything needs it, from any entry (a
push, a notification's button, Telecom's call-back), often with no screen open. Name a provider in
your manifest:

```xml
<application ...>
    <meta-data android:name="com.essiarab.enigmals.config" android:value="com.example.acme.AcmeCalls" />
</application>
```

```kotlin
class AcmeCalls : EnigmalsConfigProvider {
    override fun enigmalsConfig(context: Context) = EnigmalsConfig(
        service = Service(
            restBase = BuildConfig.ENIGMALS_URL,                 // your build's setting, never a constant
            signingPrefix = BuildConfig.ENIGMALS_SIGNING_PREFIX, // the tenant's _SIGNING_PREFIX
            tenant = "acme",
        ),
        brand = Brand(appName = context.getString(R.string.app_name), smallIcon = R.drawable.ic_notification),
        host = object : HostBridge {
            // The pairing and the checklist: the service's routes by default (a tenant whose record says
            // phones 'service'); a server that keeps its phones itself names its own (pairPath, checksPath)
            override val api = HttpHostApi(BuildConfig.SITE_URL)
            // What the kit asks to open; it makes no path: your app decides where each is
            override fun openIntent(context: Context, target: OpenTarget): Intent {
                val intent = Intent(context, MainActivity::class.java)
                return when (target) {
                    is OpenTarget.Conversation -> intent.putExtra("locator", target.locator)   // your locator, or null: your choice
                    is OpenTarget.Meeting -> intent.putExtra("meeting", target.callId)
                    is OpenTarget.Call -> intent.putExtra("person", target.peerId)
                    is OpenTarget.AddSomeone -> intent.putExtra("locator", target.locator).putExtra("person", target.peerId)
                        .putExtra("continue", target.media.wire)                                // your page continues the call, Add someone open
                }
            }
            // Your app beside a running call ("Open chats"): the launcher's intent by default; name another screen here
            // override fun appIntent(context: Context) = Intent(context, ChatsActivity::class.java)
            // The service refused this build's protocol: say an update is needed (its calls open in your page meanwhile)
            override fun updateRequired(context: Context, min: Int) = UpdateCard.show(context)
        },
        screens = DefaultCallScreens,                            // or your own CallScreens, or CallScreens.None
    )
}
```

`HttpHostApi` posts the pairing and the checklist to the service's two routes under the address you
give it (`/api/calls/native/pair` and `/api/calls/native/checks`, which your site sends on to the
service), or to the two routes you name on your own server (`pairPath`, `checksPath`); or write your
own `HostApi`. The names the phone keeps between versions (notification channels, preference
files, the key's alias) are `StableIds`, with defaults for a new app.

The kit speaks call protocol 2 ([call-protocol.md](../reference/call-protocol.md)): ids are your
own opaque strings, a call's `context` is your own flat object, and a locator (your `authorize`
answer's `path` and `peerPath`, a push's `url`) is yours, handed back to `openIntent` as it is. A
session the service answers `426` (this build is older than the service's minimum) opens the call in
your page and calls `updateRequired`; a `webCallIntent(context, callId, locator)` of your own takes
such rings in your page.

Words, colours and drawables of the default screens are Android resources: override them by name in
your app.

## 4. Push

Hand the kit every push and every new token from your `FirebaseMessagingService`:

```kotlin
class AcmeMessaging : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        if (Enigmals.onPushMessage(this, message.data)) return   // a ring, its end, or a missed call
        // your own messages
    }
    override fun onNewToken(token: String) = Enigmals.onPushToken(this, token)
}
```

### A place with the app closed (optional, 0.27.0)

Where your server says `away` of a person, their phone gives its place with your app closed, when somebody who
may asks and at the pace you state. It is off until you give `EnigmalsConfig.place`:

```kotlin
EnigmalsConfig(..., place = PlaceConfig(
    finder = AcmeFinder,                                   // PlaceFinder: trouble(context), find(context, why, limitMs)
    given = { context -> updateMySign(context, EnigmalsPlace.last(context)) }))  // optional: a place was taken just now
```

- Tell the kit when Android held a push back: `Enigmals.onPushMessage(this, message.data, message.priority < message.originalPriority)`.
- Your bridge gives the page `LocationPort.away`: `EnigmalsPlace.keys(context)`, `.hold(context, material)` and
  `.drop(context)`, on a worker thread; a `PlaceException`'s `code` is the rejection's. Call `drop` as the person signs out, too.
- Yours: `ACCESS_FINE_LOCATION` and `ACCESS_BACKGROUND_LOCATION` in your manifest, asked for where the person turns
  it on and after you said why (Google Play asks for a declaration and a video), and a sign in your app that the place is given.

## 5. Pair the phone with the person

A one-time pairing code is made for the signed-in person, on your page or screen: by the service
where it keeps your tenant's phones (calls 2.5: your page asks `client.native.pair()`), by your
server otherwise. Your app pairs with it, on a worker thread:

```kotlin
val answer = Enigmals.pair(context, code, pushToken)   // HostAnswer.OK, FORGOTTEN or FAILED
```

Where your server keeps its phones, it receives `{ code, token, platform, missing, callKey?, calls? }`
(`calls`: the protocol the kit speaks, 2), keeps the phone as a
device of that person, and from then on lists it in `authorize`'s `devices` and answers `device`
for its token ([call-host.md](../reference/call-host.md#callbacks)). Where the service keeps them,
it takes the same body at its own route and your server does neither
([your server, step 6](host-server.md#6-tell-the-service-what-changes-on-your-side)). The phone rings natively once
your server has its `callKey` and nothing required is missing (`missing`: the call checklist, sent
again whenever it changes).

## 6. Try it

Call the person from a browser (your pages with the web kit): the phone rings full screen, answers
in the call screen, and the call shows in Android's call log. Your page, when it runs inside your
app (a Trusted Web Activity or a web view), can hand its calls to the phone's engine with the web
kit's `createShell` ([web](web.md#5-call-links-meetings-phones)).

**Signed calls** (0.34.0). The phone signs its calls and checks the other side's once your page put the phone's
key on the person's device list. In a Trusted Web Activity, add the key to the address you launch, in its fragment:
`CallKeyLink.fragment(context)` (`enigmals-twa`) answers `calldev=<key>`, or null where the phone is not paired for calls;
from 0.35.0 `&callpins=<marks>` follows, the keys the app relied on for its calls, which your page checks. Take the web kit of 0.35.0 to your site before the app.
The web kit takes it out of the address, and uses it only where the page's referrer is your app **and** it is the key this phone
paired with: the `callKey` of the status answer your page gives its shell (`shell.noteStatus(await client.native.status({ token }), 'android')`).
Where your server keeps its phones, its own status answer has to say that `callKey`. After a first pairing the key is used from the next start of the app on.
An app with a web view of its own puts nothing in an address: its page asks the app over your bridge, and gives the key to the web kit
with `createShell({ callKey: () => <the key> })`. The key is `NativePairing.callKey(context)` in the form `CallKeys.keyOf` writes, given only while `NativePairing.paired(context)`. From 0.35.0 give `callPins: () => <NativePairing.callPins(context)>` the same way, read anew at each call. Until then, and
with a service from before 0.34.0, calls go on as before. `CallState.security` says `VERIFIED` or `UNCHECKED`; say nothing special of an unchecked one.

## Its sources

Each artifact's sources jar is on Maven Central beside it, and the kit's sources are in the public
SDK repository, https://github.com/essiarab/enigmals-sdk (`phones/android/<module>/src/main`).
