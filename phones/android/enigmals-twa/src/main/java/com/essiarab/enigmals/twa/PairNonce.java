package com.essiarab.enigmals.twa;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Base64;

import com.essiarab.enigmals.Enigmals;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;

/**
 * This launch's pairing nonce (PairActivity), in the file where the kit keeps the push token (the
 * configuration's StableIds.pushPrefsFile). The app puts a new one in its page's address at each
 * launch; the page hands it back with a pairing code, and only then is the code used. Private to the
 * app, and never backed up (the app's backup rules leave the file out).
 */
public final class PairNonce {
    private static final String PAIR_NONCE = "pairNonce";
    private static final String PAIR_NONCE_AT = "pairNonceAt";
    /** A launch's nonce is good for a day (a new launch replaces it at once). */
    static final long PAIR_NONCE_TTL_MS = 24L * 60 * 60 * 1000;
    private static final SecureRandom RANDOM = new SecureRandom();

    private PairNonce() {
    }

    private static SharedPreferences of(Context context) {
        return context.getApplicationContext().getSharedPreferences(Enigmals.config(context).getIds().getPushPrefsFile(), Context.MODE_PRIVATE);
    }

    /**
     * A new pairing nonce for this launch (32 random bytes, base64url), replacing the last one: the
     * page this launch opens hands it back with a pairing code, and only then is the code used.
     */
    public static String newPairNonce(Context context, long now) {
        byte[] bytes = new byte[32];
        RANDOM.nextBytes(bytes);
        String nonce = Base64.encodeToString(bytes, Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
        of(context).edit().putString(PAIR_NONCE, nonce).putLong(PAIR_NONCE_AT, now).apply();
        return nonce;
    }

    /**
     * Whether `given` is this launch's nonce, still good (compared in constant time); it is used up
     * when it is. Anything else (another app's, an old one, none) is not.
     */
    static boolean takePairNonce(Context context, String given, long now) {
        SharedPreferences prefs = of(context);
        String kept = prefs.getString(PAIR_NONCE, null);
        long at = prefs.getLong(PAIR_NONCE_AT, 0L);
        if (kept == null || given == null || now - at > PAIR_NONCE_TTL_MS || now < at) {
            return false;
        }
        if (!MessageDigest.isEqual(kept.getBytes(StandardCharsets.UTF_8), given.getBytes(StandardCharsets.UTF_8))) {
            return false;
        }
        prefs.edit().remove(PAIR_NONCE).remove(PAIR_NONCE_AT).apply();
        return true;
    }
}
