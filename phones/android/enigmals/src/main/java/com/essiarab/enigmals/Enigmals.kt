package com.essiarab.enigmals

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import com.essiarab.enigmals.checks.CallChecklist
import com.essiarab.enigmals.core.NativeSession
import com.essiarab.enigmals.place.EnigmalsPlace
import com.essiarab.enigmals.ring.CallInvite
import com.essiarab.enigmals.ring.CallNotifications
import com.essiarab.enigmals.service.CallNotices
import com.essiarab.enigmals.service.CallService
import com.essiarab.enigmals.service.NativePairing
import com.essiarab.enigmals.service.ReachKit

/**
 * EnigmaLS's kit in the app's process: its configuration, made from the provider the app's manifest
 * names (EnigmalsConfigProvider) the first time anything asks, from any entry (a push, a notification's
 * button, Telecom's call-back, a screen).
 */
object Enigmals {
    /** The manifest's `<meta-data>` that names the app's provider. */
    const val CONFIG_META_DATA = "com.essiarab.enigmals.config"

    @Volatile
    private var installed: EnigmalsConfig? = null

    /** The app's configuration. */
    @JvmStatic
    fun config(context: Context): EnigmalsConfig = installed ?: synchronized(this) {
        installed ?: load(context.applicationContext).also { installed = it }
    }

    /** A configuration given in code instead of the manifest's provider: tests and a sample only. */
    @JvmStatic
    fun install(config: EnigmalsConfig) {
        installed = config
    }

    // ---- What the app calls ----

    /**
     * A push message the app's FirebaseMessagingService received: a ring, its end, or a missed
     * call. false: not a call's message (the app's own). A ring that cannot show is not taken: the
     * kit's call would open its session and quiet the person's page, and then nothing on the phone
     * rang (notifications off, 2026-12-02); left alone, the page rings it when it is open. Something
     * else required missing (full-screen notifications off: a heads-up that slides away): not the
     * kit's call either, but the plain ring, whose Answer opens the host's web call. Also the wake-up for a
     * place given with the app closed (EnigmalsPlace); [late]: the message's `getPriority()` is under its
     * `getOriginalPriority()`, Android held it back, which whoever asked is told.
     */
    @JvmStatic
    @JvmOverloads
    fun onPushMessage(context: Context, data: Map<String, String>, late: Boolean = false): Boolean {
        if (EnigmalsPlace.onPush(context, data, late)) return true
        val ring = CallInvite.parse(data, System.currentTimeMillis())
        if (ring != null) {
            val missing = CallChecklist.missing(context)
            // The host learns of a change the person made while the app was closed
            CallChecklist.report(context, missing)
            if (missing.contains(CallChecklist.NOTIFICATIONS) || missing.contains(CallChecklist.CHANNEL)) return true
            if (CallService.available(context) && CallChecklist.ready(missing)) CallService.ring(context, ring) else CallNotifications.ring(context, ring)
            return true
        }
        val ended = CallInvite.endedCallId(data)
        if (ended != null) {
            CallNotifications.end(context, ended)
            CallService.ringEnded(context, ended)
            return true
        }
        val missed = CallInvite.missed(data) ?: return false
        // The kit's own "Missed calls" notification: the app's icon, Call back, a tap that opens the ring's conversation
        CallNotices.missed(context, missed.callId, missed.name, missed.video, missed.handle, missed.locator)
        return true
    }

    /** The app's push token, new or at a launch: kept, sent with each session and pairing. */
    @JvmStatic
    fun onPushToken(context: Context, token: String?) = PushStore.saveToken(context, token)

    /** The push token the kit has, or null. */
    @JvmStatic
    fun pushToken(context: Context): String? = PushStore.token(context)

    /** The app opened on a ring's web call (its Answer): that ring goes off the screen. */
    @JvmStatic
    fun endRing(context: Context, callId: String?) {
        if (CallInvite.isCallId(callId)) CallNotifications.end(context, callId)
    }

    /** The call channels exist before any notification the system shows on them (an FCM message's default channel). */
    @JvmStatic
    fun ensureChannels(context: Context) = CallNotices.ensureChannels(context)

    /** Reads the call checklist and tells the host what changed since it last had it. */
    @JvmStatic
    fun reportChecks(context: Context) = CallChecklist.report(context)

    /** The app came to the front (`start`: it was launched): the reach sensor may measure. */
    @JvmStatic
    fun foreground(context: Context, start: Boolean) = ReachKit.foreground(context, start)

    /** The app left the front: the reach sensor stops until it is back. */
    @JvmStatic
    fun background(context: Context) = ReachKit.background(context)

    /**
     * Pairs this phone with the host's one-time code (on a worker thread): the push token, and on
     * Android 8 or later the public half of the device key for calls in the app (`callKey`, the
     * protocol's version). Rings come native only once the host took the key, and only while
     * nothing required is missing (`missing`: the host is told again whenever it changes).
     */
    @JvmStatic
    fun pair(context: Context, code: String, pushToken: String): HostAnswer {
        val missing = CallChecklist.missing(context)
        val callKey = NativePairing.callKey(context)
        val answer = config(context).host.api.confirmPairing(Pairing(code, pushToken, "android", callKey, NativeSession.PROTOCOL, missing))
        if (answer == HostAnswer.OK) {
            NativePairing.setPaired(context, callKey != null)
            PushStore.saveChecksSent(context, CallChecklist.encode(missing))
            // The call setup may have changed something while the pairing was on its way
            CallChecklist.report(context)
        }
        return answer
    }

    private fun load(app: Context): EnigmalsConfig {
        val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            app.packageManager.getApplicationInfo(app.packageName, PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong()))
        } else {
            @Suppress("DEPRECATION")
            app.packageManager.getApplicationInfo(app.packageName, PackageManager.GET_META_DATA)
        }
        val name = info.metaData?.getString(CONFIG_META_DATA)
            ?: error("the app's manifest names no $CONFIG_META_DATA (EnigmalsConfigProvider)")
        val provider = Class.forName(name).getDeclaredConstructor().newInstance() as EnigmalsConfigProvider
        return provider.enigmalsConfig(app)
    }
}
