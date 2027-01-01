package com.essiarab.enigmals.service

import android.content.Context
import android.os.Build
import com.essiarab.enigmals.Enigmals

/**
 * Whether this phone paired with a device key (with `calls`, the protocol it speaks), so its rings come native. Set by
 * PairActivity when the server took the key; cleared with the key when it pairs without one.
 */
object NativePairing {
    /** The configuration's StableIds.prefsFile: an installed phone's pairing is found by it. */
    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(Enigmals.config(context).ids.prefsFile, Context.MODE_PRIVATE)
    private const val PAIRED = "paired"
    private const val INSTALL_KEY = "installKey"

    @JvmStatic
    fun paired(context: Context): Boolean = prefs(context).getBoolean(PAIRED, false)

    @JvmStatic
    fun setPaired(context: Context, paired: Boolean) {
        prefs(context).edit().putBoolean(PAIRED, paired).apply()
    }

    /** A random key of this install, for the app's own PendingIntents to an exported activity (CallLinkActivity). */
    @JvmStatic
    fun installKey(context: Context): String {
        val prefs = prefs(context)
        return prefs.getString(INSTALL_KEY, null) ?: ByteArray(24).also { java.security.SecureRandom().nextBytes(it) }
            .let { com.essiarab.enigmals.core.Base64Url.encode(it) }.also { prefs.edit().putString(INSTALL_KEY, it).apply() }
    }

    /** Whether `given` is this install's key (constant time). */
    fun ownKey(context: Context, given: String?): Boolean =
        given != null && java.security.MessageDigest.isEqual(installKey(context).toByteArray(), given.toByteArray())

    /**
     * The keys this phone relied on for the calls it took, as marks for its page, which holds them against its own
     * (docs/design/key-log.md 5.6); null: none. For a page in a web view of the app's: `createShell({ callPins })`. Reads
     * one small file.
     */
    @JvmStatic
    fun callPins(context: Context): String? = callKey(context)?.let { CallPins.marks(context, com.essiarab.enigmals.core.CallKeys.keyOf(it)) }

    /** The public half of the device key for pairing, or null (Android 7: calls stay in the page). */
    @JvmStatic
    fun callKey(context: Context): String? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) runCatching { DeviceKey.publicKey(context) }.getOrNull() else null
}
