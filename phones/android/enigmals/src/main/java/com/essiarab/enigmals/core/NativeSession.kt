package com.essiarab.enigmals.core

import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.URI
import java.security.SecureRandom

/** Signs with the phone's device key (P-256, ECDSA with SHA-256, DER), which never leaves the hardware. */
fun interface DeviceSigner {
    fun sign(data: ByteArray): ByteArray
}

/** One ICE server of the call (`RTCIceServer`). */
data class IceServer(val urls: List<String>, val username: String?, val credential: String?) {
    /** A relay (TURN) with its credentials. */
    val isRelay: Boolean get() = credential != null && urls.any { it.startsWith("turn:") || it.startsWith("turns:") }
}

/** The call a session names (`call` of the answer, call-protocol.md 1.1). */
data class SessionCall(
    val callId: String?,
    /** The other person; empty for a meeting. */
    val peerId: String,
    val name: String,
    val media: Media,
    /** The call's context as the host checked it (its own flat object), or null. */
    val context: JSONObject? = null,
    /** The host's locator for the conversation (its `peerPath`), or null: the app opens by kind. */
    val path: String? = null,
    val handle: String? = null,
    /** The call's relay limit, the host's numbers, or null: none. */
    val relayLimit: RelayLimit? = null,
    /** The session is for a meeting (`meeting: true`, its `callId` the meeting's own). */
    val meeting: Boolean = false,
    /** The class the other person told last (`peerReach`, the reach sensor's), for a call this phone places. */
    val peerReach: Reach? = null,
)

/** The answer of `POST /api/calls/native/session` (app-shell-calls.md 3.2). */
data class SessionAnswer(
    val token: String,
    val expiresInS: Long,
    val iceServers: List<IceServer>,
    val videoCodec: String?,
    val language: String?,
    val call: SessionCall?,
    /** The kept ring of an incoming call: the `incoming-call` payload. */
    val ring: JSONObject?,
    /** Where the call's socket opens (`signal.url`: the call service's own host), or null: the site's own `/socket.io/`. */
    val signal: String? = null,
    /** The person signed in on this phone, as the service names them (`user`), for signed calls; null: an older service. */
    val user: String? = null,
)

/** What the session route said. */
sealed interface SessionOutcome {
    data class Ok(val answer: SessionAnswer) : SessionOutcome

    /**
     * 426 APP_TOO_OLD, 409 NATIVE_CALLS_OFF, or an answer that does not say `v: 2` (an older service,
     * after a rollback): the shell opens the call in the page. [updateRequired]: the 426's `min`, this
     * build being older than the service's minimum (the app says an update is needed); else null.
     */
    data class WebInstead(val status: Int, val updateRequired: Int? = null) : SessionOutcome

    /** Refused or offline; nothing to do but the web call. */
    data class Failed(val status: Int?) : SessionOutcome
}

/**
 * The shell's session for one call (app-shell-calls.md 3.2), in the format the lead fixed on
 * 2026-11-30 for the server and both phones: the body `{ token, v, ts, nonce, <kind>: <value>, sig }`
 * where `kind` is `ticket` (a ring), `code` (a start code from the page), `handle` (Recents) or
 * `callId` (a renewal during the call), and `sig` the base64url DER ECDSA P-256 SHA-256 signature
 * of `<prefix>|<kind>|<value>|<token>|<ts>|<nonce>`, the prefix the tenant's (`<name>-native-session.v1`).
 * The server keeps nonces two minutes and refuses one twice. No cookie, no redirect, 8 s.
 */
class NativeSession(
    private val http: OkHttpClient,
    private val base: String,
    /** The tenant's signing prefix (its CALLS_TENANT_<ID>_SIGNING_PREFIX, the configuration's `service.signingPrefix`). */
    private val signingPrefix: String,
    private val signer: DeviceSigner,
    private val random: SecureRandom = SecureRandom(),
) {
    /** What names the call. */
    enum class Kind(val field: String) { TICKET("ticket"), CODE("code"), HANDLE("handle"), CALL_ID("callId") }

    /** The request's body for `kind` = `value`, signed; `media`: a call-back's voice or video (Recents). */
    fun body(kind: Kind, value: String, fcmToken: String, now: Long, media: Media? = null): JSONObject {
        val nonce = ByteArray(16).also { random.nextBytes(it) }.let { Base64Url.encode(it) }
        val signed = canonical(signingPrefix, kind, value, fcmToken, now, nonce)
        return JSONObject().put("token", fcmToken).put("v", PROTOCOL).put("ts", now).put("nonce", nonce)
            .put(kind.field, value).put("sig", Base64Url.encode(signer.sign(signed.toByteArray(Charsets.UTF_8))))
            .apply { if (kind == Kind.HANDLE && media != null) put("media", media.wire) }
    }

    /** Asks the session; `done` runs on OkHttp's thread. */
    fun open(kind: Kind, value: String, fcmToken: String, now: Long, media: Media? = null, done: (SessionOutcome) -> Unit) {
        val body = try {
            body(kind, value, fcmToken, now, media)
        } catch (e: Exception) {
            // The key is gone (a restored phone, the keystore wiped): the phone pairs again
            return done(SessionOutcome.Failed(null))
        }
        val request = Request.Builder().url(base.trimEnd('/') + PATH).post(body.toString().toRequestBody(JSON)).build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = done(SessionOutcome.Failed(null))

            override fun onResponse(call: Call, response: Response) = response.use {
                done(outcome(it.code, it.body.string()))
            }
        })
    }

    companion object {
        const val PATH = "/api/calls/native/session"

        /** The protocol version the app speaks (`v`, and `calls` at pairing): version 2 and no other. */
        const val PROTOCOL = 2
        private val JSON = "application/json".toMediaType()

        /** The string the device key signs. */
        fun canonical(prefix: String, kind: Kind, value: String, fcmToken: String, ts: Long, nonce: String): String =
            "$prefix|${kind.field}|$value|$fcmToken|$ts|$nonce"

        /**
         * What the route answered (call-protocol.md 1.1): a 426 says this build is too old (`min`, 2
         * when it names none), a 409 that the host's switch is off, and an answer of another version
         * than this kit's is an older service's: each opens the call in the page.
         */
        fun outcome(status: Int, text: String): SessionOutcome {
            val json = runCatching { JSONObject(text) }.getOrNull()
            return when {
                status == 426 -> SessionOutcome.WebInstead(426, json?.optInt("min", PROTOCOL)?.takeIf { it > 0 } ?: PROTOCOL)
                status == 409 -> SessionOutcome.WebInstead(409)
                status !in 200..299 -> SessionOutcome.Failed(status)
                json != null && json.opt("v") != PROTOCOL -> SessionOutcome.WebInstead(status)
                else -> parse(json)?.let { SessionOutcome.Ok(it) } ?: SessionOutcome.Failed(status)
            }
        }

        /** The answer, or null when it lacks what a call needs. */
        fun parse(json: JSONObject?): SessionAnswer? {
            val token = json?.optString("token")?.takeIf { it.isNotEmpty() } ?: return null
            val call = json.optJSONObject("call")?.let { c ->
                val meeting = c.optBoolean("meeting")
                val peerId = c.optString("peerId")
                if (peerId.isEmpty() && !meeting) return null
                SessionCall(
                    callId = c.optString("callId").takeIf { it.isNotEmpty() && !c.isNull("callId") },
                    peerId = peerId,
                    name = CallNames.plain(c.optString("name")) ?: "",
                    media = Media.of(c.optString("media")),
                    context = CallContexts.of(c.opt("context")),
                    path = Locators.of(c.optString("path").takeIf { !c.isNull("path") }),
                    handle = c.optString("handle").takeIf { it.isNotEmpty() && !c.isNull("handle") },
                    relayLimit = RelayLimit.of(c.opt("relayLimit")),
                    meeting = meeting,
                    peerReach = Reach.of(c.opt("peerReach")),
                )
            }
            return SessionAnswer(
                token = token,
                expiresInS = json.optLong("expiresInS", 900),
                iceServers = iceServers(json.optJSONArray("iceServers")),
                videoCodec = json.optString("videoCodec").takeIf { it == "vp9" || it == "h264" },
                language = json.optString("language").takeIf { it.isNotEmpty() },
                call = call,
                ring = json.optJSONObject("ring"),
                signal = signalUrl(json.optJSONObject("signal")?.optString("url")),
                user = (json.opt("user") as? String)?.takeIf { it.isNotEmpty() },
            )
        }

        private val SIGNAL_SCHEMES = setOf("https", "http", "wss", "ws")

        /** The session's socket address, when it is one: http(s) or ws(s), with a host. Anything else is left out, and the site's own socket is used, as before the field. */
        fun signalUrl(text: String?): String? {
            val uri = text?.let { runCatching { URI(it) }.getOrNull() } ?: return null
            return text.takeIf { uri.scheme?.lowercase() in SIGNAL_SCHEMES && !uri.host.isNullOrEmpty() }
        }

        fun iceServers(list: JSONArray?): List<IceServer> = (0 until (list?.length() ?: 0)).mapNotNull { i ->
            val one = list?.optJSONObject(i) ?: return@mapNotNull null
            val urls = when (val value = one.opt("urls")) {
                is String -> listOf(value)
                is JSONArray -> (0 until value.length()).map { value.optString(it) }.filter { it.isNotEmpty() }
                else -> emptyList()
            }
            if (urls.isEmpty()) null else IceServer(urls, one.optString("username").takeIf { it.isNotEmpty() }, one.optString("credential").takeIf { it.isNotEmpty() })
        }
    }
}

/** Names from the server as plain text (CallInvite's rule: no control or format characters, 80 at most). */
object CallNames {
    const val MAX = 80

    fun plain(name: String?): String? {
        if (name == null) return null
        val out = StringBuilder()
        for (c in name) {
            if (out.length >= MAX) break
            if (!Character.isISOControl(c) && Character.getType(c) != Character.FORMAT.toInt()) out.append(c)
        }
        return out.toString().trim().takeIf { it.isNotEmpty() }
    }
}

/**
 * The speech route for captions (`POST /api/calls/speech/:peerId?lang=`), with the session's
 * `native-call` token as a bearer token (the route takes it beside an access token, 3.2). The
 * audio is sent and forgotten: nothing of it is kept on the phone.
 */
class SpeechApi(private val http: OkHttpClient, private val base: String, private val token: () -> String?, private val language: () -> String, private val post: (Runnable) -> Unit) : SpeechPort {
    override fun recognise(peerId: String, pcm: ByteArray, done: (SpeechResult) -> Unit) {
        val bearer = token() ?: return done(SpeechResult.Failed(401))
        val url = "${base.trimEnd('/')}/api/calls/speech/${peerId}?lang=${java.net.URLEncoder.encode(language(), "UTF-8")}"
        val request = Request.Builder().url(url).header("Authorization", "Bearer $bearer")
            .post(pcm.toRequestBody(OCTETS)).build()
        http.newCall(request).enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = post.invoke(Runnable { done(SpeechResult.Failed(0)) })

            override fun onResponse(call: Call, response: Response) {
                val result = response.use {
                    if (it.isSuccessful) SpeechResult.Text(runCatching { JSONObject(it.body.string()).optString("text") }.getOrDefault("")) else SpeechResult.Failed(it.code)
                }
                post.invoke(Runnable { done(result) })
            }
        })
    }

    companion object {
        private val OCTETS = "application/octet-stream".toMediaType()
    }
}

/** base64url without padding (RFC 4648 5): java.util.Base64 needs Android 8, the app runs from 7. */
object Base64Url {
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

    fun encode(bytes: ByteArray): String {
        val out = StringBuilder((bytes.size * 4 + 2) / 3)
        var i = 0
        while (i < bytes.size) {
            val b0 = bytes[i].toInt() and 0xff
            val b1 = if (i + 1 < bytes.size) bytes[i + 1].toInt() and 0xff else 0
            val b2 = if (i + 2 < bytes.size) bytes[i + 2].toInt() and 0xff else 0
            out.append(ALPHABET[b0 shr 2]).append(ALPHABET[((b0 and 3) shl 4) or (b1 shr 4)])
            if (i + 1 < bytes.size) out.append(ALPHABET[((b1 and 15) shl 2) or (b2 shr 6)])
            if (i + 2 < bytes.size) out.append(ALPHABET[b2 and 63])
            i += 3
        }
        return out.toString()
    }
}
