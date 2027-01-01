package com.essiarab.enigmals.core

import org.json.JSONObject

/**
 * What a description of the other side's is (docs/design/e2ee.md 4.1.1). [VERIFIED]: signed by a device of theirs, as
 * this phone knows their keys. [UNCHECKED]: not signed (an older kit, a call link's guest), or not checked (the
 * directory out of reach, their security code changed). [REFUSED]: signed, and not by them: no connection takes it.
 */
enum class CallSecurity(val wire: String) {
    VERIFIED("verified"),
    UNCHECKED("unchecked"),
    REFUSED("refused"),
}

/** The person's keys, as far as a call needs them ([CallKeys]); each answer comes on the engine's thread. */
interface CallIdentity {
    /** This phone's signature over a description's fingerprints, for the person it goes to; null: none can be made now. */
    fun sign(to: String, type: String, sdp: String, done: (JSONObject?) -> Unit)

    /** The same for a call link's guest, naming nobody (docs/design/e2ee.md 4.1.4); null: none can be made now. */
    fun signForGuest(to: String, type: String, sdp: String, done: (JSONObject?) -> Unit) = done(null)

    /** What the other side's signature is worth. */
    fun check(from: String, type: String, sdp: String, e2e: JSONObject, done: (CallSecurity) -> Unit)
}

/** One description heard: its event, what it is by now, and the call it was heard in ([CallEngine]). */
internal class Heard(val event: String, val data: JSONObject, var security: CallSecurity) {
    var era = 0
}

/**
 * Signed fingerprints (docs/design/e2ee.md 4.1), as the web kit's `signed.ts`: the DTLS fingerprints a call is keyed by
 * travel through the service, so each side signs its own with its device's key and checks the other's before any
 * connection takes them. This stands between the engine and its socket: what the engine sends and hears stays in its
 * order, a signature is waited for at most [SIGN_MS] and a check [CHECK_MS], and while none is under way everything
 * passes at once. A call that ends waits for nothing: what was said to that person before goes first, as it is.
 *
 * A check that took longer, or found nothing out, goes on beside the call and is asked once more ([CHECK_AGAIN_MS]):
 * its answer comes as [late].
 */
internal class SignedCalls(
    private val socket: Signal,
    private val identity: CallIdentity,
    private val clock: Clock,
    /** An event in its turn; with a description, what that is. */
    private val hear: (String, JSONObject, Heard?) -> Unit,
    /** A description that was refused: the engine does not hear its event. */
    private val refused: (String, JSONObject) -> Unit,
    /** What a description turned out to be after its event was heard as unchecked. */
    private val late: (Heard, CallSecurity) -> Unit,
) : Signal {
    override val sid: String? get() = socket.sid

    private class Out(val event: String, val data: JSONObject, val ack: ((JSONObject?) -> Unit)?, var ready: Boolean)

    private class In(var run: (() -> Unit)?)

    private var out = ArrayList<Out>()
    private val heard = ArrayDeque<In>()

    override fun emit(event: String, data: JSONObject, ack: ((JSONObject?) -> Unit)?) {
        val said = SENT[event]?.let { descriptionOf(data, it) }
        val to = data.optString("to")
        val signs = said != null && to.isNotEmpty()
        val next = Out(event, data, ack, ready = !signs)
        out.add(next)
        if (said != null && signs) {
            within<JSONObject?>(SIGN_MS, null, { done -> if (isPerson(to)) identity.sign(to, said.type, said.sdp, done) else identity.signForGuest(to, said.type, said.sdp, done) }) { e2e ->
                if (next.ready) return@within
                if (e2e != null) data.put("e2e", e2e)
                next.ready = true
                send()
            }
        }
        if (event == "meeting-leave") out.forEach { it.ready = true }
        // To this person only, and ahead of the others: what is being signed for them keeps its signature
        if (event == "hang-up") {
            val (theirs, others) = out.partition { it.data.optString("to") == to }
            theirs.forEach { it.ready = true }
            out = ArrayList(theirs + others)
        }
        send()
    }

    private fun send() {
        while (out.isNotEmpty() && out[0].ready) out.removeAt(0).let { socket.emit(it.event, it.data, it.ack) }
    }

    /** One event from the socket: heard at once, or after what is being checked. */
    fun receive(event: String, data: JSONObject) {
        val said = HEARD[event]?.let { descriptionOf(data, it) }
        if (said == null) {
            if (heard.isEmpty()) hear(event, data, null) else heard.addLast(In { hear(event, data, null) })
            return
        }
        val next = In(null)
        heard.addLast(next)
        val description = Heard(event, data, CallSecurity.UNCHECKED)
        check(data.optString("from"), said, data.optJSONObject("e2e"), { late(description, it) }) { security ->
            description.security = security
            next.run = { if (security == CallSecurity.REFUSED) refused(event, data) else hear(event, data, description) }
            while (heard.isNotEmpty() && heard.first().run != null) heard.removeFirst().run?.invoke()
        }
    }

    private fun check(from: String, said: Sdp, e2e: JSONObject?, after: (CallSecurity) -> Unit, done: (CallSecurity) -> Unit) {
        if (e2e == null || !isPerson(from)) return done(CallSecurity.UNCHECKED)
        var told: CallSecurity? = null
        var found = false
        val ask = { answer: (CallSecurity) -> Unit ->
            identity.check(from, said.type, said.sdp, e2e) { security ->
                // After the time was over: told once, whichever of the two asked finds it out
                if (told != null && security != CallSecurity.UNCHECKED && !found) {
                    found = true
                    after(security)
                }
                answer(security)
            }
        }
        within(CHECK_MS, CallSecurity.UNCHECKED, ask) { security ->
            told = security
            if (security == CallSecurity.UNCHECKED) clock.schedule(CHECK_AGAIN_MS) { if (!found) ask {} }
            done(security)
        }
    }

    /** The work's answer, once: or [otherwise] when it took longer. */
    private fun <T> within(ms: Long, otherwise: T, work: ((T) -> Unit) -> Unit, done: (T) -> Unit) {
        var over = false
        var timer: Cancellable? = null
        val once = { value: T ->
            if (!over) {
                over = true
                timer?.cancel()
                done(value)
            }
        }
        work(once)
        if (!over) timer = clock.schedule(ms) { once(otherwise) }
    }

    companion object {
        /** The longest a description waits for its signature: then it goes without one. */
        const val SIGN_MS = 1_500L

        /** The longest a description waits to be checked: then it is unchecked, until its check says more. */
        const val CHECK_MS = 3_000L

        /** One that was not checked is asked for once more after this. */
        const val CHECK_AGAIN_MS = 10_000L

        /** The descriptions this side sends, by event, and the field each is in; and those it hears. */
        private val SENT = mapOf("call-user" to "offer", "answer-call" to "answer", "call-early-answer" to "answer", "renegotiate-call" to "offer", "renegotiate-answer" to "answer")
        private val HEARD = mapOf("incoming-call" to "offer", "call-answered" to "answer", "call-early-answered" to "answer", "call-renegotiate" to "offer", "call-renegotiated" to "answer")

        private fun descriptionOf(data: JSONObject, field: String): Sdp? = Sdp.of(data.optJSONObject(field))?.takeIf { it.type == "offer" || it.type == "answer" }

        /** A call link's guest has no account, and so no keys: they are signed for, and nothing of theirs is checked. */
        private fun isPerson(id: String) = id.isNotEmpty() && !id.startsWith("guest_")
    }
}
