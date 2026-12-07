package com.essiarab.enigmals.twa;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.os.Bundle;

import com.essiarab.enigmals.Enigmals;
import com.essiarab.enigmals.PushStore;
import com.essiarab.enigmals.checks.CallChecklist;

import java.util.regex.Pattern;

/**
 * Registers this phone for the person signed in on the host's page. The page, on "Turn on", asks
 * its server for a one-time code and opens
 * `intent://pair#Intent;scheme=<linkScheme>-pair;package=<the app>;S.code=...;S.nonce=...;end`:
 * Chrome starts this activity of this package only (another app cannot receive it), and the kit
 * sends the code with the app's push token to the host's pairing route (Enigmals.pair,
 * HostApi.confirmPairing); the code says whose phone it is. The nonce is the one the app's last
 * launch put in the page's address (PairNonce): an intent that does not carry it (a web page or an
 * app starting this activity with a code of its own, to have this phone ring for someone else) is
 * ignored. Nothing is shown; the activity closes at once, back to the app, unless the phone cannot
 * ring yet: then the call setup says what is missing (the configuration's CallScreens.setup).
 */
public class PairActivity extends Activity {
    static final String EXTRA_CODE = "code";
    static final String EXTRA_NONCE = "nonce";
    /** 32 random bytes in base64url: the host's pairing code. */
    private static final Pattern CODE = Pattern.compile("[A-Za-z0-9_-]{43}");

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Intent intent = getIntent();
        String code = intent.getStringExtra(EXTRA_CODE);
        String nonce = intent.getStringExtra(EXTRA_NONCE);
        String token = PushStore.token(this);
        if (code != null && CODE.matcher(code).matches() && PushStore.isToken(token)
                && PairNonce.takePairNonce(this, nonce, System.currentTimeMillis())) {
            Context app = getApplicationContext();
            // Offline or refused: the page offers it again at the next launch, with a new nonce
            new Thread(() -> Enigmals.pair(app, code, token), "enigmals-pair").start();
            // The phone can ring only when notifications, the ring's channel and full-screen calls are
            // allowed, and talk only with the microphone: what is missing is said now, in the app's words
            Intent setup = CallChecklist.setupOffers(this) ? Enigmals.config(this).getScreens().setup(this) : null;
            if (setup != null) {
                startActivity(setup);
            }
        }
        finish();
    }
}
