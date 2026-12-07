package com.essiarab.enigmals.service

import android.content.pm.PackageManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.DeviceSigner
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * The phone's device key for calls (app-shell-calls.md 3.2, 11): a P-256 key pair made in the
 * Android Keystore (StrongBox where the phone has one), whose private half never leaves it. Its
 * public half goes to the server at pairing (`callKey`: base64 of the X.509 SubjectPublicKeyInfo);
 * every session request is signed with it (NativeSession). Nothing is backed up (the app's backup
 * rules exclude everything, and a Keystore key cannot be exported): a new phone pairs again. Its
 * alias is the configuration's StableIds.keyAlias: an installed phone's key is found by it.
 */
object DeviceKey {
    private const val STORE = "AndroidKeyStore"

    /** The public half for pairing, making the key at the first call. */
    fun publicKey(context: Context): String {
        val alias = Enigmals.config(context).ids.keyAlias
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        val certificate = store.getCertificate(alias) ?: run {
            make(context, alias)
            store.getCertificate(alias)
        }
        return Base64.encodeToString(certificate.publicKey.encoded, Base64.NO_WRAP)
    }

    /** Signs a session request (ECDSA P-256 SHA-256, DER) with the key of this alias. Throws when the key is gone. */
    fun signer(alias: String) = DeviceSigner { data ->
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        val key = store.getKey(alias, null) as? PrivateKey ?: error("no device key")
        Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(data)
            sign()
        }
    }

    private fun make(context: Context, alias: String) {
        val strongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_STRONGBOX_KEYSTORE)
        try {
            generate(alias, strongBox)
        } catch (e: Exception) {
            // A StrongBox that refuses (StrongBoxUnavailableException, or a maker's quirk): the TEE's keystore
            if (!strongBox) throw e
            generate(alias, false)
        }
    }

    private fun generate(alias: String, strongBox: Boolean) {
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .apply { if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) setIsStrongBoxBacked(true) }
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE).run {
            initialize(spec)
            generateKeyPair()
        }
    }
}
