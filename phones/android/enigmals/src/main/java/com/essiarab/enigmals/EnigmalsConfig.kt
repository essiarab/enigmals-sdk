package com.essiarab.enigmals

import android.content.Context
import android.content.Intent
import androidx.annotation.DrawableRes
import com.essiarab.enigmals.core.OpenTarget

/**
 * Everything EnigmaLS's kit knows of the app that takes it (docs/design/phone-kits.md 2.3, the
 * EnigmaLS plan 3.6). Named once in the app's manifest:
 *
 *   <meta-data android:name="com.essiarab.enigmals.config" android:value="<the provider's class>" />
 *
 * and made by the kit at its first use in a process (a push, Telecom's call-back and a
 * notification's button each start the process with no screen): the provider needs a constructor
 * without arguments. Words and colours are not here: they are resources an app overrides by name.
 */
fun interface EnigmalsConfigProvider {
    fun enigmalsConfig(context: Context): EnigmalsConfig
}

data class EnigmalsConfig(
    val service: Service,
    val brand: Brand,
    val host: HostBridge,
    /** The screens the kit opens; :enigmals-callscreen has the default ones (DefaultCallScreens). */
    val screens: CallScreens = CallScreens.None,
    val ids: StableIds = StableIds(),
    /**
     * AI on the phone in the app's own calls (docs/design/on-device-ai.md 10.3): captions, their
     * translation and transcripts made here, from the optional module :enigmals-ai
     * (`EnigmalsAi.calls(...)`). Null: none (captions are not offered; there is no server path).
     */
    val ai: com.essiarab.enigmals.core.CallAiFactory? = null,
    /**
     * A person's place given while the app is closed (docs/design/away-places.md), where the host says so of them. Null:
     * never. The app's manifest declares the location permissions itself, the one for the background too.
     */
    val place: com.essiarab.enigmals.place.PlaceConfig? = null,
)

/** The call service, as this app's tenant reaches it. */
class Service(
    /**
     * Where the phone's routes answer: /api/calls/native/session, /api/calls/decline and
     * /api/calls/speech/:peerId. The service's own address, or the host's site when its load
     * balancer passes them on. The socket's address is not here: each session's answer carries it.
     */
    restBase: String,
    /** The tenant's CALLS_TENANT_<ID>_SIGNING_PREFIX (`<name>-native-session.v1`). */
    val signingPrefix: String,
    /**
     * The app's tenant id on the service (2 to 20 lower-case letters and digits, a letter first): the
     * names the calls put on the wire are made from it ([TenantNames]).
     */
    val tenant: String,
) {
    /** [restBase] without a trailing slash: a route is appended to it. */
    val restBase: String = restBase.trimEnd('/')

    /** The names the tenant's calls use on the wire. */
    val names: TenantNames = TenantNames(tenant)

    override fun equals(other: Any?) = other is Service && other.restBase == restBase && other.signingPrefix == signingPrefix && other.tenant == tenant
    override fun hashCode() = (restBase.hashCode() * 31 + signingPrefix.hashCode()) * 31 + tenant.hashCode()
    override fun toString() = "Service(restBase=$restBase, signingPrefix=$signingPrefix, tenant=$tenant)"
}

data class Brand(
    /** The app's name as its words say it: the last argument of each sentence that names it. */
    val appName: String,
    /** The notifications' small icon (monochrome). */
    @DrawableRes val smallIcon: Int,
)

/** The app around the calls: its pages and its server. Called on any thread. */
interface HostBridge {
    /** The host's own server: it keeps the phone's row (the pairing, the call checklist). */
    val api: HostApi

    /**
     * Opens a target in the host's own pages or screens (call-protocol.md 6, `open(target)`): a
     * conversation by the host's locator (a missed call's Message, the page a call that could not
     * start falls back to; null: none was given, the app chooses, its home for one), the meeting a
     * call grew into by its id, a call by its peer, the running call handed to the page with Add
     * someone open. The kit makes no path: the app decides where each is.
     */
    fun openIntent(context: Context, target: OpenTarget): Intent

    /**
     * The app as the person left it, for "Open chats" on the call screen: the running call is small
     * over it. The launcher's own intent by default, which brings the app's task to the front without
     * loading a page anew. null: the app has no page to show, and the call screen only goes back.
     */
    fun appIntent(context: Context): Intent? = context.packageManager.getLaunchIntentForPackage(context.packageName)

    /**
     * A ring the kit cannot take as a call of its own (Android 7, not paired with a key, something
     * required missing, the service refused this build): its Answer opens the host's own web call for
     * the ring's call id and locator (the push's `url`, or null). null: the host has none, and such a
     * ring is not shown.
     */
    fun webCallIntent(context: Context, callId: String, locator: String?): Intent? = null

    /**
     * The service refused this build's protocol (a session answered 426 with `min`, call-protocol.md
     * 1.1): the call opens in the page meanwhile, and the app says that an update is needed (its card,
     * its store's link). Called on any thread, at each refused session.
     */
    fun updateRequired(context: Context, min: Int)
}

interface HostApi {
    /** The pairing: the host's server learns the phone's push token, its call key and what is missing. */
    fun confirmPairing(pairing: Pairing): HostAnswer

    /** The call checklist changed since the host last had it. */
    fun reportChecks(pushToken: String, missing: List<String>): HostAnswer
}

enum class HostAnswer {
    OK,

    /** The host does not know this phone (any more). */
    FORGOTTEN,

    /** Refused, or offline. */
    FAILED,
}

data class Pairing(
    /** The host's one-time pairing code. */
    val code: String,
    val pushToken: String,
    val platform: String = "android",
    /** The public half of the device key (Android 8+), or null: calls stay in the host's page. */
    val callKey: String?,
    /** The call protocol's version the kit speaks, with a call key. */
    val protocol: Int,
    val missing: List<String>,
)

/**
 * The usual host: a JSON POST over HTTPS to its site, no cookie, no redirect followed, 8 s; a 2xx is
 * OK, a 404 FORGOTTEN, anything else (or no network) FAILED. The two routes are the service's by
 * default (a tenant whose phones the service keeps, docs/design/host-completeness.md S1: the host's
 * load balancer sends `/api/calls/` to the service), or the host's own where it keeps its phones itself.
 */
class HttpHostApi(
    base: String,
    /** The pairing route (`{ code, token, platform, missing, callKey?, calls? }`): the service's, or the host's own. */
    private val pairPath: String = SERVICE_PAIR_PATH,
    /** The checklist route (`{ token, missing }`): the service's, or the host's own. */
    private val checksPath: String = SERVICE_CHECKS_PATH,
) : HostApi {
    private val base = base.trimEnd('/')

    override fun confirmPairing(pairing: Pairing): HostAnswer = answer { JsonPost.post(base + pairPath, pairingBody(pairing)) }

    override fun reportChecks(pushToken: String, missing: List<String>): HostAnswer =
        answer { JsonPost.post(base + checksPath, checksBody(pushToken, missing)) }

    companion object {
        /** The service's pairing route on the site (service/calls/src/door.js `POST /api/calls/native/pair`). */
        const val SERVICE_PAIR_PATH = "/api/calls/native/pair"

        /** The service's checklist route on the site (`POST /api/calls/native/checks`). */
        const val SERVICE_CHECKS_PATH = "/api/calls/native/checks"

        /** `{ code, token, platform, missing, callKey?, calls? }` (the host's `device`, `calls` the protocol's version). */
        internal fun pairingBody(pairing: Pairing): org.json.JSONObject {
            val body = org.json.JSONObject().put("code", pairing.code).put("token", pairing.pushToken).put("platform", pairing.platform)
                .put("missing", org.json.JSONArray(pairing.missing))
            if (pairing.callKey != null) body.put("callKey", pairing.callKey).put("calls", pairing.protocol)
            return body
        }

        /** `{ token, missing }`: the checklist's items, the required first, in their fixed order. */
        internal fun checksBody(pushToken: String, missing: List<String>): org.json.JSONObject =
            org.json.JSONObject().put("token", pushToken).put("missing", org.json.JSONArray(missing))
    }

    private fun answer(post: () -> Int): HostAnswer = try {
        val status = post()
        when {
            status in 200..299 -> HostAnswer.OK
            status == 404 -> HostAnswer.FORGOTTEN
            else -> HostAnswer.FAILED
        }
    } catch (e: java.io.IOException) {
        HostAnswer.FAILED
    } catch (e: org.json.JSONException) {
        HostAnswer.FAILED
    }
}

/**
 * The screens the kit opens. An app that takes :enigmals-callscreen gives its DefaultCallScreens;
 * an app with screens of its own gives its activities; null: the kit opens none.
 */
interface CallScreens {
    /** The running call's screen (it reads Enigmals.call). */
    fun call(context: Context): Intent?

    /** A plain ring's full-screen screen: the kit puts the ring's extras on it (CallNotifications.withRing). */
    fun incoming(context: Context): Intent?

    /** What the phone still needs for calls, after a pairing that found something missing. */
    fun setup(context: Context): Intent?

    object None : CallScreens {
        override fun call(context: Context): Intent? = null
        override fun incoming(context: Context): Intent? = null
        override fun setup(context: Context): Intent? = null
    }
}

/**
 * Names the phone keeps between versions. The defaults are for a new app; an app that shipped
 * before the kit gives the names its installed phones hold, and never changes them: a changed
 * channel id loses the person's ringtone, a changed file or alias the pairing.
 */
data class StableIds(
    val ringChannel: String = "calls",
    val ongoingChannel: String = "calls-ongoing",
    val missedChannel: String = "missed",
    /** Paired or not, this install's key, the call log's table. */
    val prefsFile: String = "enigmals-calls",
    /** The push token, the checklist the host last had (and a TWA's pairing nonce). */
    val pushPrefsFile: String = "enigmals-push",
    /** The device key's alias in the Android Keystore. */
    val keyAlias: String = "enigmals-device-key",
    /** The scheme of a call's address in Telecom (and the call log). */
    val telecomScheme: String = "enigmals",
    /** :enigmals-twa: `<linkScheme>-call`, `-pair`, `-check` (its manifest placeholder `enigmalsScheme` says the same). */
    val linkScheme: String? = null,
)
