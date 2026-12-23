package com.essiarab.enigmals.place

import java.math.BigDecimal
import java.security.KeyFactory
import java.security.MessageDigest
import java.security.PublicKey
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.io.encoding.Base64
import kotlin.math.ceil
import kotlin.math.floor

/** Where the phone is: degrees, `acc` metres, `ageMs` how old it was as it was given. */
data class PlaceFix(val lat: Double, val lon: Double, val acc: Double? = null, val ageMs: Double? = null) {
    /** Whether it is one: what is not would be shown to nobody. */
    val valid: Boolean
        get() = lat in -90.0..90.0 && lon in -180.0..180.0 && (acc == null || acc in 0.0..1e7) && (ageMs == null || ageMs in 0.0..WEEK_MS)

    private companion object {
        const val WEEK_MS = 7.0 * 24 * 3600 * 1000
    }
}

/**
 * How a place given with the app closed is sealed, signed and posted, and how the base of a group's
 * new epoch is taken (docs/design/away-places.md 3), byte for byte as the web kit and the iPhone kit do it: the three
 * replay contracts/fixtures/v2/places/crypto.json. Pure Java cryptography; the two private keys are the
 * caller's ([PlaceKeys]).
 */
internal object PlaceSeal {
    private val base64 = Base64.UrlSafe.withPadding(Base64.PaddingOption.ABSENT)
    private const val NONCE = 12
    private const val TAG_BITS = 128
    private const val KEY = 32
    private const val HALF = 32

    /** A sealed place is 525 bytes: the nonce, the signature, the filled-up place, the tag. */
    private const val BODY = 433

    /** What every P-256 public key begins with as SPKI: the algorithm, the curve, an uncompressed point. */
    private val SPKI_HEAD = base64.decode("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE")

    fun b64(bytes: ByteArray): String = base64.encode(bytes)

    fun unb64(text: String): ByteArray = base64.decode(text)

    private fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    // ---- the texts ----

    /** What a place is sealed and signed for. */
    fun bound(tenant: String, conv: String, user: String, device: String, share: String, epoch: Long): String =
        listOf("enigmals-location.v1", tenant, conv, user, device, share, epoch).joinToString("|")

    /** What a wrapped base is for: the epoch, this phone, and who wrapped it. */
    fun wrapInfo(tenant: String, conv: String, epoch: Long, to: String, byUser: String, byDevice: String): String =
        listOf("enigmals-place-base.v1", tenant, conv, epoch, to, byUser, byDevice).joinToString("|")

    /** What the place key signs of a post: its number, and the hash of its very bytes. */
    fun postText(n: Long, body: ByteArray): String = "enigmals-place-put.v1|$n|${b64(sha256(body))}"

    /** The place as it is sealed, before it is filled up: five decimals, about a metre. */
    fun placeText(n: Long, fix: PlaceFix): String = buildString {
        append("{\"v\":1,\"n\":").append(n).append(",\"lat\":").append(degrees(fix.lat)).append(",\"lon\":").append(degrees(fix.lon))
        fix.acc?.let { append(",\"acc\":").append(ceil(it).toLong()) }
        fix.ageMs?.let { append(",\"age\":").append(floor(it + 0.5).toLong()) }
        append('}')
    }

    private fun degrees(value: Double): String {
        val rounded = BigDecimal.valueOf(floor(value * 1e5 + 0.5).toLong(), 5)
        return if (rounded.signum() == 0) "0" else rounded.stripTrailingZeros().toPlainString()
    }

    // ---- sealing ----

    /** HKDF-SHA-256, the salt 32 zeros, one block. */
    private fun subkey(secret: ByteArray, info: String): SecretKeySpec {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(ByteArray(KEY), "HmacSHA256"))
        val extracted = mac.doFinal(secret)
        mac.init(SecretKeySpec(extracted, "HmacSHA256"))
        mac.update(info.toByteArray(Charsets.UTF_8))
        return SecretKeySpec(mac.doFinal(byteArrayOf(1)), "AES")
    }

    private fun gcm(mode: Int, key: SecretKeySpec, nonce: ByteArray, aad: String): Cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
        init(mode, key, GCMParameterSpec(TAG_BITS, nonce))
        updateAAD(aad.toByteArray(Charsets.UTF_8))
    }

    /** A place sealed for one share in one epoch: [sign] signs a text with the place key (P1363). */
    fun seal(base: ByteArray, bound: String, place: String, nonce: ByteArray, sign: (String) -> ByteArray): String {
        val body = place.toByteArray(Charsets.UTF_8).copyOf(BODY).also { it.fill(' '.code.toByte(), place.length, BODY) }
        val sealed = gcm(Cipher.ENCRYPT_MODE, subkey(base, bound), nonce, bound).doFinal(sign("$bound|${b64(body)}") + body)
        return b64(nonce + sealed)
    }

    /**
     * The base a wrap holds: null unless its signature is of the key given (a device's the page handed over) and it was
     * wrapped for this phone, this epoch and by whom it says. [agree] is the phone's own half of the shared secret.
     */
    fun openWrap(info: String, wrap: PlaceWrap, key: String, agree: (PublicKey) -> ByteArray): ByteArray? = try {
        val moment = publicKey(wrap.eph)
        val box = unb64(wrap.box)
        if (!verify(publicKey(key), "$info|${wrap.eph}|${wrap.box}", unb64(wrap.sig))) {
            null
        } else {
            gcm(Cipher.DECRYPT_MODE, subkey(agree(moment), info), box.copyOf(NONCE), info).doFinal(box, NONCE, box.size - NONCE).takeIf { it.size == KEY }
        }
    } catch (e: java.security.GeneralSecurityException) {
        null
    } catch (e: RuntimeException) {
        // Not base64url, too short, a provider's own refusal of a key: no wrap of ours
        null
    }

    // ---- keys and signatures ----

    /** A P-256 public key of its SPKI, base64url; nothing else is one here. */
    fun publicKey(spki: String): PublicKey {
        val bytes = unb64(spki)
        require(bytes.size == SPKI_HEAD.size + 2 * HALF && bytes.copyOf(SPKI_HEAD.size).contentEquals(SPKI_HEAD)) { "not a P-256 key" }
        return KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(bytes))
    }

    private fun verify(key: PublicKey, text: String, sig: ByteArray): Boolean = Signature.getInstance("SHA256withECDSA").run {
        initVerify(key)
        update(text.toByteArray(Charsets.UTF_8))
        verify(toDer(sig))
    }

    /** Java signs and checks in DER; the wire has the two numbers side by side (P1363, 64 bytes). */
    fun fromDer(der: ByteArray): ByteArray {
        // 30 <length> 02 <length> r 02 <length> s, every length under 128 for P-256
        val sizeR = der[3].toInt()
        val r = der.copyOfRange(4, 4 + sizeR)
        val s = der.copyOfRange(6 + sizeR, 6 + sizeR + der[5 + sizeR])
        return half(r) + half(s)
    }

    private fun half(number: ByteArray): ByteArray {
        val digits = number.dropWhile { it == 0.toByte() }.toByteArray()
        return ByteArray(HALF - digits.size) + digits
    }

    private fun toDer(sig: ByteArray): ByteArray {
        require(sig.size == 2 * HALF) { "not a P1363 signature" }
        fun number(half: ByteArray): ByteArray {
            val bytes = java.math.BigInteger(1, half).toByteArray()
            return byteArrayOf(2, bytes.size.toByte()) + bytes
        }
        val both = number(sig.copyOf(HALF)) + number(sig.copyOfRange(HALF, 2 * HALF))
        return byteArrayOf(0x30, both.size.toByte()) + both
    }
}
