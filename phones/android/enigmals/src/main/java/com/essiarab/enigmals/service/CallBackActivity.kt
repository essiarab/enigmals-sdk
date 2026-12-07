package com.essiarab.enigmals.service

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.telecom.TelecomManager
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.OpenTarget

/**
 * A call-back from outside the app's own screens (app-shell-calls.md 8, 11), shown nothing and
 * closed at once:
 *  - `android.telecom.action.CALL_BACK` from the phone's call history (Android 16.1+): only the
 *    call's id comes (`EXTRA_UUID`); the kit's own table (CallLogBook) names whom to call back.
 *  - the missed-call notification's Call back, which carries this install's own random key.
 * Exported for these only; nothing else it is given is used. A call-back that cannot be placed
 * opens the app where it chooses (HostBridge.openIntent with a conversation of no locator).
 */
class CallBackActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val intent = intent
        when {
            intent.action == TelecomManager.ACTION_CALL_BACK -> {
                val entry = CallLogBook.find(this, intent.getStringExtra(TelecomManager.EXTRA_UUID))
                if (entry != null && CallService.available(this)) {
                    CallService.callBack(this, entry.handle, entry.media)
                    CallService.showCall(this)
                } else {
                    // A guest's call, a forgotten entry, a phone not paired: the app opens
                    startActivity(CallNotices.openIntent(this, OpenTarget.Conversation(null)))
                }
            }
            // The missed-call notification's Call back: only with this install's own key (an exported activity)
            intent.action == missedCallBackAction(packageName) && NativePairing.ownKey(this, intent.getStringExtra(EXTRA_KEY)) -> {
                val handle = intent.getStringExtra(EXTRA_HANDLE)
                if (handle != null && CallService.available(this)) {
                    CallService.callBack(this, handle, Media.of(intent.getStringExtra(EXTRA_MEDIA)))
                    CallService.showCall(this)
                }
            }
        }
        finish()
    }

    companion object {
        /**
         * The missed-call notification's action: the app's package and `.calls.MISSED_CALL_BACK`. A
         * notification left on screen holds it for days, through an update of the app: it is made
         * from the package so that it never changes (an app that shipped before the kit keeps its own).
         */
        @JvmStatic
        fun missedCallBackAction(packageName: String): String = "$packageName.calls.MISSED_CALL_BACK"

        private const val EXTRA_HANDLE = "handle"
        private const val EXTRA_MEDIA = "media"
        private const val EXTRA_KEY = "key"

        /** The missed-call notification's Call back (CallNotices), with this install's key. */
        fun callBackIntent(context: Context, handle: String, media: Media): Intent =
            Intent(context, CallBackActivity::class.java).setAction(missedCallBackAction(context.packageName)).putExtra(EXTRA_HANDLE, handle)
                .putExtra(EXTRA_MEDIA, media.wire).putExtra(EXTRA_KEY, NativePairing.installKey(context))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
