package com.essiarab.enigmals.core

import com.essiarab.enigmals.place.PlaceSeal
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/**
 * The identity layer's signed texts and their checks, as far as a call needs them (docs/design/e2ee.md 2 and 4.1): byte
 * for byte the Rust core's `portable/signed.rs`, against the vectors every kit replays (contracts/fixtures/e2ee). The
 * calls' kit carries no core of its own, so they are written here again, in plain Java cryptography.
 */
internal object SignedTexts {
    private const val MAX_SAFE = (1L shl 53) - 1
    private const val DEVICE_BYTES = 16

    private class NotOne(why: String) : IllegalArgumentException(why)

    private fun sha256(bytes: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(bytes)

    private fun hash(text: String): String = PlaceSeal.b64(sha256(text.toByteArray(Charsets.UTF_8)))

    /** The first [bytes] of a text's hash. */
    fun short(text: String, bytes: Int): String = PlaceSeal.b64(sha256(text.toByteArray(Charsets.UTF_8)).copyOf(bytes))

    /** A field of a signed text: a string without "|", or a whole number JavaScript holds exactly. */
    private fun field(value: Any?): String = when (value) {
        is String -> value.also { if ('|' in it) throw NotOne("a field holds no \"|\"") }
        is Number -> whole(value)?.toString() ?: throw NotOne("a whole number")
        else -> throw NotOne("a string or a whole number")
    }

    /** A JSON number that is whole and exact, else null; a text is none. */
    fun whole(value: Any?): Long? {
        val number = value as? Number ?: return null
        val long = if (number is Int || number is Long) number.toLong() else number.toDouble().let { if (it % 1.0 == 0.0 && Math.abs(it) <= MAX_SAFE) it.toLong() else return null }
        return long.takeIf { Math.abs(it) <= MAX_SAFE }
    }

    /** The device id of a key (SPKI, base64url). */
    fun deviceId(key: String): String = PlaceSeal.b64(sha256(PlaceSeal.unb64(key)).copyOf(DEVICE_BYTES))

    private fun certificateText(tenant: String, cert: JSONObject): String {
        val kind = cert.opt("kind")
        if (kind != "full" && kind != "call") throw NotOne("a device is full or call")
        return listOf("comms-cert.v1", field(tenant), field(cert.opt("user")), field(cert.opt("device")), kind, field(cert.opt("key")), field(cert.opt("addedAt"))).joinToString("|")
    }

    fun listText(tenant: String, list: JSONObject): String {
        val devices = objects(list.optJSONArray("devices"))
        val ids = devices.map { field(it.opt("device")) }
        if (ids.toSet().size != ids.size) throw NotOne("a device is listed once")
        // Kotlin orders texts by their UTF-16 units, as JavaScript does
        val entries = devices.mapIndexed { i, cert -> "${ids[i]}:${hash(certificateText(tenant, cert))}" }.sorted()
        val lost = lostOf(list).sorted()
        return listOf(
            "comms-list.v1", field(tenant), field(list.opt("user")), field(list.opt("gen")), field(list.opt("rev")), field(list.opt("prev")), field(list.opt("at")),
            entries.joinToString(","), lost.joinToString(","),
        ).joinToString("|")
    }

    fun lostOf(list: JSONObject): List<String> = list.optJSONArray("lost")?.let { ids -> (0 until ids.length()).map { field(ids.opt(it)) } } ?: throw NotOne("not a device list")

    private fun objects(items: JSONArray?): List<JSONObject> =
        items?.let { all -> (0 until all.length()).map { all.optJSONObject(it) ?: throw NotOne("not a certificate") } } ?: throw NotOne("not a device list")

    /** What the next list's `prev`, and the directory's `head`, is. */
    fun listHash(tenant: String, list: JSONObject): String = hash(listText(tenant, list))

    /** Whether a certificate is the account key's for its device key. Never throws. */
    fun checkCertificate(tenant: String, accountKey: String, cert: JSONObject): Boolean = holds {
        whole(cert.opt("v")) == 1L && cert.opt("device") == deviceId(cert.opt("key") as String) &&
            verify(accountKey, certificateText(tenant, cert), cert.opt("sig") as String)
    }

    /** Whether a device list is the account key's, each of its certificates too. Never throws. */
    fun checkList(tenant: String, accountKey: String, list: JSONObject): Boolean = holds {
        whole(list.opt("v")) == 1L && verify(accountKey, listText(tenant, list), list.opt("sig") as String) &&
            objects(list.optJSONArray("devices")).all { field(it.opt("user")) == field(list.opt("user")) && checkCertificate(tenant, accountKey, it) }
    }

    private inline fun holds(check: () -> Boolean): Boolean = try {
        check()
    } catch (e: java.security.GeneralSecurityException) {
        false
    } catch (e: RuntimeException) {
        // Not base64url, another type than expected, a provider's own refusal of a key
        false
    }

    /** White space as JavaScript's `\s` has it. */
    private fun space(c: Char) = c in '\t'..'\r' || c == ' ' || c == '\u00a0' || c == '\u1680' || c in '\u2000'..'\u200a' || c == '\u2028' || c == '\u2029' || c == '\u202f' || c == '\u205f' || c == '\u3000' || c == '\ufeff'

    private fun hex(c: Char) = c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F'

    private fun isFingerprint(value: String) = value.length >= 5 && value.length % 3 == 2 && value.withIndex().all { (i, c) -> if (i % 3 == 2) c == ':' else hex(c) }

    /** The fingerprints of an SDP, as a call's signed text names them. */
    fun fingerprints(sdp: String): List<String> = sdp.split('\n').mapNotNull { line ->
        val rest = line.removeSuffix("\r").takeIf { it.startsWith(FINGERPRINT) }?.removePrefix(FINGERPRINT) ?: return@mapNotNull null
        // The algorithm runs to the first white space, which must be one plain space
        val end = rest.indexOfFirst(::space)
        if (end <= 0 || rest[end] != ' ') return@mapNotNull null
        val value = rest.substring(end + 1).trimEnd(::space)
        if (isFingerprint(value)) "${rest.substring(0, end).lowercase()} ${value.uppercase()}" else null
    }.distinct().sorted()

    /** Whether a line names a fingerprint the text would leave out, or may hide one: what WebRTC would connect by has to be in it. */
    private fun hides(line: String): Boolean = line.removeSuffix("\r").let { '\r' in it || (it.contains("fingerprint", ignoreCase = true) && fingerprints(it).isEmpty()) }

    /** A call's signed text: an offer's or an answer's fingerprints; null where the description has none, or one the text would leave out. */
    fun callText(from: String, to: String, type: String, sdp: String, ts: Long): String? {
        if ((type != "offer" && type != "answer") || sdp.split('\n').any(::hides)) return null
        val found = fingerprints(sdp)
        if (found.isEmpty()) return null
        val fields = listOf(from, to, type, found.joinToString(","))
        return if (fields.any { '|' in it }) null else (listOf("call-e2e.v1") + fields + ts.toString()).joinToString("|")
    }

    /** What the account key signs for a phone's call key, for a call link's guests (docs/design/e2ee.md 4.1.4). */
    fun guestsText(key: String, until: Long): String = "call-guest.v1|$key|$until"

    /** Whether a signature (P1363 or DER, base64url) over a text is this key's (SPKI, base64url). Never throws. */
    fun verify(key: String, text: String, sig: String): Boolean = holds {
        val bytes = PlaceSeal.unb64(sig)
        val both = if (bytes.size == SIGNATURE) bytes else fromDer(bytes)
        both != null && PlaceSeal.verify(PlaceSeal.publicKey(key), text, both)
    }

    /** A DER signature's two numbers side by side, or null where it is not written the one way DER has. */
    fun fromDer(der: ByteArray): ByteArray? {
        var at = 2
        fun number(): ByteArray? {
            val size = der.getOrNull(at + 1)?.toInt() ?: return null
            if (der[at] != 2.toByte() || size < 1 || at + 2 + size > der.size) return null
            val digits = der.copyOfRange(at + 2, at + 2 + size)
            at += 2 + size
            val padded = digits[0] == 0.toByte()
            if (digits[0] < 0 || (padded && (size == 1 || digits[1] >= 0))) return null
            val bare = if (padded) digits.copyOfRange(1, size) else digits
            return if (bare.size > SIGNATURE / 2) null else ByteArray(SIGNATURE / 2 - bare.size) + bare
        }
        if (der.size < 2 || der[0] != 0x30.toByte() || der[1].toInt() != der.size - 2) return null
        val r = number() ?: return null
        val s = number() ?: return null
        return if (at == der.size) r + s else null
    }

    private const val FINGERPRINT = "a=fingerprint:"
    private const val SIGNATURE = 64
}
