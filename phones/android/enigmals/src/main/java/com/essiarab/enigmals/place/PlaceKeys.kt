package com.essiarab.enigmals.place

import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.PublicKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.security.spec.PKCS8EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The phone's keys for places (docs/design/away-places.md 3), beside the page's device key and the calls' own: `key` signs
 * a place and a post, `agree` takes a group's new base. Made in the Android Keystore, whose private halves
 * never leave it, and usable with the phone locked: nobody is at it. Before Android 12 the Keystore shares no
 * secret: there `agree` is a key of the app's, sealed by a Keystore key in a file no backup has.
 */
internal class PlaceKeys(private val name: String, private val folder: File) : PlaceSigner {
    private val box = PlaceBox("$name-box")

    private fun store(): KeyStore = KeyStore.getInstance(STORE).apply { load(null) }

    /** The public halves (SPKI, base64url), made at the first call. */
    @Synchronized
    fun publicKeys(): Pair<String, String> = PlaceSeal.b64(signing().encoded) to PlaceSeal.b64(agreeing().encoded)

    override fun sign(text: String): ByteArray {
        val key = store().getKey("$name-sign", null) as? PrivateKey ?: throw GeneralSecurityException("no place key")
        return PlaceSeal.fromDer(Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(text.toByteArray(Charsets.UTF_8))
            sign()
        })
    }

    override fun agree(other: PublicKey): ByteArray {
        val agreement = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) KeyAgreement.getInstance("ECDH", STORE) else KeyAgreement.getInstance("ECDH")
        agreement.init(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) store().getKey("$name-agree", null) else kept().first)
        agreement.doPhase(other, true)
        return agreement.generateSecret()
    }

    /** Both keys gone: what was certified of them is worth nothing. */
    @Synchronized
    fun forget() {
        val store = store()
        for (what in listOf("sign", "agree")) store.deleteEntry("$name-$what")
        file().delete()
    }

    private fun signing(): PublicKey = made("$name-sign", KeyProperties.PURPOSE_SIGN)

    private fun agreeing(): PublicKey = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) made("$name-agree", KeyProperties.PURPOSE_AGREE_KEY) else kept().second

    private fun made(alias: String, purpose: Int): PublicKey {
        store().getCertificate(alias)?.let { return it.publicKey }
        val spec = KeyGenParameterSpec.Builder(alias, purpose).setAlgorithmParameterSpec(ECGenParameterSpec(CURVE))
            .apply { if (purpose == KeyProperties.PURPOSE_SIGN) setDigests(KeyProperties.DIGEST_SHA256) }
            .build()
        return KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, STORE).run {
            initialize(spec)
            generateKeyPair()
        }.public
    }

    private fun file() = AtomicFile(File(folder, "$name-agree"))

    /** Before Android 12: the private half and the public one, `<size of the first><both>`, sealed. */
    private fun kept(): Pair<PrivateKey, PublicKey> {
        val bytes = try {
            box.open(file().readFully())
        } catch (e: IOException) {
            make()
        } catch (e: GeneralSecurityException) {
            make()
        }
        val size = (bytes[0].toInt() and 0xff shl 8) or (bytes[1].toInt() and 0xff)
        val factory = KeyFactory.getInstance("EC")
        return factory.generatePrivate(PKCS8EncodedKeySpec(bytes.copyOfRange(2, 2 + size))) to
            PlaceSeal.publicKey(PlaceSeal.b64(bytes.copyOfRange(2 + size, bytes.size)))
    }

    private fun make(): ByteArray {
        val pair = KeyPairGenerator.getInstance("EC").run {
            initialize(ECGenParameterSpec(CURVE))
            generateKeyPair()
        }
        val own = pair.private.encoded
        val bytes = byteArrayOf((own.size shr 8).toByte(), own.size.toByte()) + own + pair.public.encoded
        file().keep(box.seal(bytes))
        return bytes
    }

    companion object {
        const val STORE = "AndroidKeyStore"
        private const val CURVE = "secp256r1"
    }
}

/** Seals the kit's own files for places by a Keystore key: a copy of them without the phone opens nothing. */
internal class PlaceBox(private val alias: String) {
    private fun key(): SecretKey {
        (KeyStore.getInstance(PlaceKeys.STORE).apply { load(null) }.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PlaceKeys.STORE).run {
            init(
                KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build(),
            )
            generateKey()
        }
    }

    fun seal(plain: ByteArray): ByteArray = Cipher.getInstance(CIPHER).run {
        init(Cipher.ENCRYPT_MODE, key())
        val body = doFinal(plain)
        iv + body
    }

    fun open(sealed: ByteArray): ByteArray {
        if (sealed.size <= NONCE) throw GeneralSecurityException("nothing sealed")
        return Cipher.getInstance(CIPHER).run {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 0, NONCE))
            doFinal(sealed, NONCE, sealed.size - NONCE)
        }
    }

    private companion object {
        const val CIPHER = "AES/GCM/NoPadding"
        const val NONCE = 12
    }
}

/** Written whole or not at all. */
internal fun AtomicFile.keep(bytes: ByteArray) {
    val out = startWrite()
    try {
        out.write(bytes)
        finishWrite(out)
    } catch (e: IOException) {
        failWrite(out)
        throw e
    }
}
