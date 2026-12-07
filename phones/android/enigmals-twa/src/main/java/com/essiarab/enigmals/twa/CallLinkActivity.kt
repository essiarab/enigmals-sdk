package com.essiarab.enigmals.twa

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.Locators
import com.essiarab.enigmals.core.OpenTarget
import com.essiarab.enigmals.service.CallNotices
import com.essiarab.enigmals.service.CallService

/**
 * The page's Call button (app-shell-calls.md 6), shown nothing and closed at once:
 * `intent://call#Intent;scheme=<linkScheme>-call;package=<the app>;S.code=…;end`. With a start
 * code, the call goes out natively (the code is single use, 60 s, and works only with this phone's
 * key; `S.path` names the conversation the page falls back to, the host's locator); without one, a running call's
 * screen comes to the front. Exported for Chrome; nothing else it is given is used.
 */
class CallLinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val intent = intent
        if (intent.action == Intent.ACTION_VIEW && intent.data?.scheme == scheme(this)) {
            val code = intent.getStringExtra(EXTRA_CODE)
            val path = Locators.of(intent.getStringExtra(EXTRA_PATH))
            if (code != null && CODE.matches(code) && CallService.available(this)) {
                CallService.start(this, code, path)
                CallService.showCall(this)
            } else if (code != null) {
                // Not a phone that takes calls in the app (any more): the page's own call
                startActivity(CallNotices.openIntent(this, OpenTarget.Conversation(path)))
            } else if (CallService.engine.value != null) {
                CallService.showCall(this)
            }
        }
        finish()
    }

    companion object {
        /** `<linkScheme>-call` (the configuration's StableIds.linkScheme, the manifest's `enigmalsScheme`). */
        fun scheme(context: Context): String = Enigmals.config(context).ids.linkScheme + "-call"

        const val EXTRA_CODE = "code"

        /** The conversation the call is from: opened in the page should the call not start in the app. */
        const val EXTRA_PATH = "path"

        /** A start code's shape (`POST /api/calls/native/start`). */
        private val CODE = Regex("[A-Za-z0-9_-]{16,200}")
    }
}
