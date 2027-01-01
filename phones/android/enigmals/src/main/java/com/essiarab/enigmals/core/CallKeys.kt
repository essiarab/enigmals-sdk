package com.essiarab.enigmals.core

import com.essiarab.enigmals.place.PlaceSeal
import okhttp3.Call
import okhttp3.Callback
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import org.json.JSONObject
import java.io.IOException
import java.net.URI
import java.net.URLEncoder
import java.util.concurrent.Executor

/** Reads a person's entry of the key directory (`GET /v1/keys/users/:id`, its `person`); null: it could not be read. */
fun interface KeyReader {
    fun read(user: String, done: (JSONObject?) -> Unit)
}

/** A person's keys as this phone last saw them (docs/design/e2ee.md 2.5). [changed]: another account key than the first one seen. */
data class KeyPin(val ak: String, val gen: Long, val rev: Long, val head: String, val changed: Boolean = false)

/**
 * The pins this phone keeps, of the person signed in ([me]) about others. Called on the keys' own thread. Both throw
 * [PinsAway] while what is kept cannot be read.
 */
interface PinStore {
    fun get(me: String, user: String): KeyPin?

    /** False: there is no room for one more person. No pin ever goes for another's: who made room could push one out. */
    fun put(me: String, user: String, pin: KeyPin): Boolean
}

/** The pins are there and cannot be read now (the Keystore, the file): nothing is known of anybody, and nothing is written. */
class PinsAway(cause: Throwable?) : Exception(cause)

/**
 * The phone's half of signed calls (docs/design/e2ee.md 4.1.2): the phone's call key, which the person's page put on their
 * signed device list as a device of the kind `call`, signs the fingerprints of every offer and answer; and the other
 * side's signature is checked with the device keys of their list, as this phone pinned it.
 *
 * Nothing here takes the service's word: an entry counts only with the account key's signature over it, and that key only
 * while it is the one pinned (the first seen is trusted, as on the web). Somebody is pinned only once a signature by a
 * device of their list held: an entry alone is the service's to send, for as many made-up rings as it likes. A key of a
 * newer generation leaves the call unchecked, since only the service says whose it is; an older list, or another key of
 * the same generation, is refused.
 *
 * Cryptography runs on [work], every answer comes by [post] (the engine's thread), where this is called too.
 */
class CallKeys(
    private val tenant: String,
    /** The person signed in on this phone, as the session named them. */
    private val me: String,
    /** The call key's public half (SPKI, base64url). */
    private val key: String,
    private val signer: DeviceSigner,
    private val reader: KeyReader,
    private val pins: PinStore,
    private val clock: Clock,
    private val work: Executor,
    private val post: Executor,
) : CallIdentity {
    /** A person's list as it was found: [status] says whether it counts, [pin] what is pinned once a signature by it holds. */
    private class Person(val status: Status, val pin: KeyPin? = null, val devices: List<JSONObject> = emptyList(), val at: Long = 0L)

    private enum class Status { READ, NONE, REFUSED, UNREAD }

    private val device = SignedTexts.deviceId(key)
    private val known = HashMap<String, Person>()
    private val asked = HashMap<String, ArrayList<(Person) -> Unit>>()

    /** Reads this person's own list and the other side's before they are needed: a ring then waits for neither. */
    fun prepare(peer: String?) {
        person(me, null) {}
        if (!peer.isNullOrEmpty()) person(peer, null) {}
    }

    override fun sign(to: String, type: String, sdp: String, done: (JSONObject?) -> Unit) = person(me, device, OWN_MS) { own ->
        val cert = certificate(own, device)
        if (cert == null) return@person done(null)
        val ts = clock.now()
        work.execute {
            // The key is gone (a restored phone), or the description has nothing to sign: it goes without
            val e2e = runCatching {
                val sig = signature(me, to, type, sdp, ts) ?: return@runCatching null
                // The word for guests is this person's own to read
                JSONObject().put("v", 1).put("device", device).put("cert", JSONObject(cert.toString()).apply { remove("guests") }).put("ak", own.pin?.ak).put("ts", ts).put("sig", sig)
            }.getOrNull()
            post.execute { done(e2e) }
        }
    }

    /**
     * A guest knows the person as [OWNER], and by the hash of their account key: the account key's word for this phone's
     * key and until when, which a page of the person's put beside the key in the directory, and this key's signature.
     * Without that word, over, or not the account key's (a guest's page would end the call), nothing is signed.
     */
    override fun signForGuest(to: String, type: String, sdp: String, done: (JSONObject?) -> Unit) = person(me, device, OWN_MS) { own ->
        val ts = clock.now()
        val ak = own.pin?.ak
        val word = certificate(own, device)?.optJSONObject("guests")
        val until = SignedTexts.whole(word?.opt("until"))
        val said = word?.opt("sig") as? String
        if (ak == null || until == null || said == null || until <= ts) return@person done(null)
        work.execute {
            val e2e = runCatching {
                if (!SignedTexts.verify(ak, SignedTexts.guestsText(key, until), said)) return@runCatching null
                val sig = signature(OWNER, to, type, sdp, ts) ?: return@runCatching null
                JSONObject().put("v", 2).put("ak", ak).put("key", key).put("until", until).put("word", said).put("ts", ts).put("sig", sig)
            }.getOrNull()
            post.execute { done(e2e) }
        }
    }

    /** This phone's signature over a description, or null where that has nothing to sign. */
    private fun signature(from: String, to: String, type: String, sdp: String, ts: Long): String? =
        SignedTexts.callText(from, to, type, sdp, ts)?.let { PlaceSeal.b64(PlaceSeal.fromDer(signer.sign(it.toByteArray(Charsets.UTF_8)))) }

    override fun check(from: String, type: String, sdp: String, e2e: JSONObject, done: (CallSecurity) -> Unit) {
        // A form of a kit to come
        if (SignedTexts.whole(e2e.opt("v")) != 1L) return done(CallSecurity.UNCHECKED)
        val by = e2e.opt("device") as? String
        val ts = SignedTexts.whole(e2e.opt("ts"))
        val sig = e2e.opt("sig") as? String
        // No text: no fingerprint, or one in a form WebRTC may take and the text would leave out
        val text = if (ts == null) null else SignedTexts.callText(from, me, type, sdp, ts)
        if (by == null || sig == null || text == null) return done(CallSecurity.REFUSED)
        person(from, by) { person ->
            if (person.status == Status.UNREAD) return@person done(CallSecurity.UNCHECKED)
            val cert = certificate(person, by) ?: return@person done(CallSecurity.REFUSED)
            work.execute {
                val said = if (SignedTexts.verify(cert.optString("key"), text, sig)) pinned(from, person.pin!!) else CallSecurity.REFUSED
                post.execute { done(said) }
            }
        }
    }

    private fun certificate(person: Person, device: String): JSONObject? = person.devices.firstOrNull { it.opt("device") == device }

    /**
     * A person as read before, or read now: again where what was read some time ago does not name this device (one linked
     * since), or was read longer than [good] ago.
     */
    private fun person(user: String, device: String?, good: Long = Long.MAX_VALUE, done: (Person) -> Unit) {
        val before = known[user]
        if (before != null && clock.now() - before.at < good && before.status != Status.UNREAD && (device == null || certificate(before, device) != null || clock.now() - before.at < AGAIN_MS)) return done(before)
        asked[user]?.let { it.add(done); return }
        asked[user] = arrayListOf(done)
        reader.read(user) { entry ->
            val now = clock.now()
            work.execute {
                val found = if (entry == null) Person(Status.UNREAD) else runCatching { seen(user, entry, now) }.getOrElse { Person(if (it is PinsAway) Status.UNREAD else Status.REFUSED, at = now) }
                post.execute {
                    known[user] = found
                    asked.remove(user)?.forEach { it(found) }
                }
            }
        }
    }

    /** An entry against this phone's pin. Of the people not pinned yet, only this phone's own is pinned here: their list is what it signs by. */
    private fun seen(user: String, entry: JSONObject, now: Long): Person {
        val refused = Person(Status.REFUSED, at = now)
        if (entry.opt("user") != user) return refused
        val pin = pins.get(me, user)
        if (entry.isNull("ak")) return if (pin == null) Person(Status.NONE, at = now) else refused
        val ak = entry.opt("ak") as? String ?: return refused
        val list = entry.optJSONObject("list") ?: return refused
        val gen = SignedTexts.whole(entry.opt("gen")) ?: return refused
        val rev = SignedTexts.whole(list.opt("rev")) ?: return refused
        val head = SignedTexts.listHash(tenant, list)
        if (list.opt("user") != user || SignedTexts.whole(list.opt("gen")) != gen || entry.opt("head") != head) return refused
        val next = KeyPin(ak, gen, rev, head)
        if (pin != null && (against(pin, next) || rev < pin.rev && gen == pin.gen)) return refused
        if (!SignedTexts.checkList(tenant, ak, list)) return refused
        when {
            user == me -> if (next != pin) pins.put(me, user, next)
            // Signed by the key pinned: from here on, no older list, whatever this call's signature is worth
            pin != null && gen == pin.gen && rev > pin.rev -> pins.put(me, user, next.copy(changed = pin.changed))
        }
        // Neither lost (the list's word) nor suspended (the service's)
        val out = SignedTexts.lostOf(list) + (entry.optJSONArray("suspended")?.let { ids -> (0 until ids.length()).map { ids.optString(it) } } ?: emptyList())
        val devices = list.getJSONArray("devices").let { all -> (0 until all.length()).map { all.getJSONObject(it) } }
        return Person(Status.READ, next, devices.filter { it.optString("device") !in out }, now)
    }

    /** What a pin rules out: an older generation, or another account key in the same one. */
    private fun against(pin: KeyPin, next: KeyPin): Boolean = next.gen < pin.gen || (next.gen == pin.gen && next.ak != pin.ak)

    /**
     * What a signature that held is worth, by the pin as it is now (another call may have pinned since the entry was
     * read), and the person pinned by it. Without room for them, or with the pins away, nothing is known.
     */
    private fun pinned(user: String, seen: KeyPin): CallSecurity = try {
        val pin = pins.get(me, user)
        val next = seen.copy(changed = pin != null && (seen.gen > pin.gen || pin.changed))
        when {
            // Read before they began again: the call goes on, and nothing is said of it
            pin != null && seen.gen < pin.gen -> CallSecurity.UNCHECKED
            pin != null && against(pin, seen) -> CallSecurity.REFUSED
            // What is pinned goes forward only
            (pin == null || seen.gen > pin.gen || seen.rev > pin.rev) && !pins.put(me, user, next) -> CallSecurity.UNCHECKED
            else -> if (next.changed) CallSecurity.UNCHECKED else CallSecurity.VERIFIED
        }
    } catch (e: PinsAway) {
        CallSecurity.UNCHECKED
    }

    companion object {
        /** Whom a call link's guest knows the link's owner as. */
        private const val OWNER = "host"

        /** A list that does not name a device is read again only after this. */
        const val AGAIN_MS = 5_000L

        /**
         * How long this phone signs by its own person's list as it read it: it may be taken off during a call, and a
         * signature after that would end the call where a missing one leaves it unchecked.
         */
        const val OWN_MS = 30_000L

        /** A key as the device list has it, base64url without padding, from the pairing's (standard base64). */
        fun keyOf(callKey: String): String = callKey.trimEnd('=').replace('+', '-').replace('/', '_')

        /** Where the directory answers: the service's own address where the session named one, else the routes'. */
        fun base(restBase: String, signal: String?): String {
            val uri = signal?.let { URI(it) } ?: return restBase
            val plain = uri.scheme.equals("http", true) || uri.scheme.equals("ws", true)
            return "${if (plain) "http" else "https"}://${uri.host}${if (uri.port == -1) "" else ":${uri.port}"}"
        }

        /** The directory's HTTP read, with the session's `native-call` token; [post] takes its answers. */
        fun reader(http: OkHttpClient, base: String, token: () -> String?, post: Executor) = KeyReader { user, done ->
            val bearer = token()
            if (bearer == null) {
                done(null)
            } else {
                val request = Request.Builder().url("$base/v1/keys/users/${URLEncoder.encode(user, "UTF-8")}").header("Authorization", "Bearer $bearer").build()
                http.newCall(request).enqueue(object : Callback {
                    override fun onFailure(call: Call, e: IOException) = post.execute { done(null) }

                    override fun onResponse(call: Call, response: Response) {
                        val person = runCatching {
                            response.use { if (it.code == 200) JSONObject(it.body.string()).takeIf { said -> SignedTexts.whole(said.opt("v")) == 2L }?.optJSONObject("person") else null }
                        }.getOrNull()
                        post.execute { done(person) }
                    }
                })
            }
        }
    }
}
