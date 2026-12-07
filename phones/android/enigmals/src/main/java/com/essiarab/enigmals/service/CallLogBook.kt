package com.essiarab.enigmals.service

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.CallLog
import android.telecom.TelecomManager
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.RecentsBook
import com.essiarab.enigmals.core.RecentsEntry

/**
 * The app's calls in the phone's call history (app-shell-calls.md 8): on Android 16.1 and later Core-
 * Telecom logs the app's calls once an exported activity takes `android.telecom.action.CALL_BACK`
 * (CallLinkActivity). A tap in the dialer brings only the call's id, so the app keeps whom each call
 * was with (RecentsBook: the server's sealed handle, the name, voice or video), pruned against its
 * own rows of the log (`CallLog.Calls.CONTENT_VOIP_URI`, readable with MANAGE_OWN_CALLS) and cleared
 * when the person turns the app's call history off (Android 17). No READ_CALL_LOG or WRITE_CALL_LOG.
 */
object CallLogBook {
    private const val KEY = "recents"

    /** Android 16.1 (API 36.1) or later: the system logs VoIP calls. */
    fun supported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA && Build.VERSION.SDK_INT_FULL >= Build.VERSION_CODES_FULL.BAKLAVA_1

    /** The configuration's StableIds.prefsFile (beside the pairing). */
    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(Enigmals.config(context).ids.prefsFile, Context.MODE_PRIVATE)

    @Synchronized
    fun remember(context: Context, uuid: String, entry: RecentsEntry) {
        if (!supported()) return
        val book = RecentsBook(prefs(context).getString(KEY, null))
        // The calls the log dropped go first: this one is logged only when it ends
        prune(context, book)
        book.put(uuid, entry)
        prefs(context).edit().putString(KEY, book.serialise()).apply()
    }

    @Synchronized
    fun find(context: Context, uuid: String?): RecentsEntry? = RecentsBook(prefs(context).getString(KEY, null)).get(uuid)

    @Synchronized
    fun clear(context: Context) {
        prefs(context).edit().remove(KEY).apply()
    }

    /** Keeps only the calls the system's log still has (a person who cleared their history cleared the app's too). */
    // Only reached when supported() (Android 16.1, which lint cannot tell from SDK_INT)
    @SuppressLint("NewApi")
    private fun prune(context: Context, book: RecentsBook) {
        val logged = runCatching {
            context.contentResolver.query(CallLog.Calls.CONTENT_VOIP_URI, arrayOf(CallLog.Calls.UUID), null, null, null)?.use { cursor ->
                val column = cursor.getColumnIndex(CallLog.Calls.UUID).takeIf { it >= 0 } ?: return@use null
                buildSet<String> { while (cursor.moveToNext()) cursor.getString(column)?.let { add(it) } }
            }
        }.getOrNull() ?: return
        book.prune(logged)
    }

    /** Android 17: the person turned the app's call history off (the system purged its rows): the table goes too. */
    class PreferenceReceiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == TelecomManager.ACTION_VOIP_CALL_LOG_PREFERENCE &&
                !intent.getBooleanExtra(TelecomManager.EXTRA_VOIP_CALL_LOG_PREFERENCE_STATUS, true)
            ) {
                clear(context)
            }
        }
    }
}
