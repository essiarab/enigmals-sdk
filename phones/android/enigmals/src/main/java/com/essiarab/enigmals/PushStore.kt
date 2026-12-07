package com.essiarab.enigmals

import android.content.Context
import android.content.SharedPreferences

/**
 * What the kit keeps of the app's push (in StableIds.pushPrefsFile, never backed up: the app's
 * backup rules leave it out): its push token, which the app hands over (Enigmals' onPushToken) and the
 * kit sends with each session and pairing, and the call checklist the host last had.
 */
object PushStore {
    private const val TOKEN = "fcmToken"
    private const val CHECKS_SENT = "checksSent"
    private val TOKEN_SHAPE = Regex("[A-Za-z0-9_:-]{32,4096}")

    private fun of(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(Enigmals.config(context).ids.pushPrefsFile, Context.MODE_PRIVATE)

    /** Whether a token looks like an FCM registration token. */
    @JvmStatic
    fun isToken(token: String?): Boolean = token != null && TOKEN_SHAPE.matches(token)

    @JvmStatic
    fun token(context: Context): String? = of(context).getString(TOKEN, null)

    /** Kept when it has a token's shape, else ignored. */
    @JvmStatic
    fun saveToken(context: Context, token: String?) {
        if (isToken(token)) of(context).edit().putString(TOKEN, token).apply()
    }

    /**
     * The call checklist the host last had of this phone (its items joined by commas), or null: the
     * phone is not paired (or the host forgot it), and nothing is sent.
     */
    @JvmStatic
    fun checksSent(context: Context): String? = of(context).getString(CHECKS_SENT, null)

    /** The host has this list now (null: it does not know the phone). */
    @JvmStatic
    fun saveChecksSent(context: Context, list: String?) {
        if (list == null) of(context).edit().remove(CHECKS_SENT).apply() else of(context).edit().putString(CHECKS_SENT, list).apply()
    }
}
