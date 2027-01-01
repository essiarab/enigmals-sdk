package com.essiarab.enigmals.twa

import android.content.Context
import com.essiarab.enigmals.core.CallKeys
import com.essiarab.enigmals.service.NativePairing

/**
 * The phone's call key, told to the page this app launches (docs/design/e2ee.md 4.1.2): the page puts it on the person's
 * signed device list, and the calls this phone takes are then signed and checked. The app adds it to its launch address's
 * fragment, which no server is sent, beside the pairing nonce ([PairNonce]):
 * `https://<site>/…#calldev=<the key>`. The page takes it only from the app that launched it (its referrer,
 * `android-app://<package>`), and only where it is the key this phone paired with, as the status answer says it
 * (`callKey`): a link puts no key of anybody's there, nor does another app, which can claim that referrer.
 */
object CallKeyLink {
    /** `calldev=<the public half of the call key>`; null on a phone that is not paired for calls in the app (no key is made here). */
    @JvmStatic
    fun fragment(context: Context): String? =
        if (NativePairing.paired(context)) NativePairing.callKey(context)?.let { "calldev=${CallKeys.keyOf(it)}" } else null
}
