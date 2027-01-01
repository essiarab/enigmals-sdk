package com.essiarab.enigmals.service

import com.essiarab.enigmals.JsonPost
import org.json.JSONObject
import java.io.IOException

/**
 * A ring declined by its ticket, before the call had a session: said again while the network or the
 * service is away, for as long as the ring lasts, else the caller goes on hearing it ring. Said twice
 * is said once: the service ends the ring at the first.
 */
internal object TicketDecline {
    private const val FIRST_PAUSE_MS = 1000L
    private const val LONGEST_PAUSE_MS = 8000L
    /** A broadcast receiver has ten seconds; the last try begins well before their end. */
    private const val RECEIVER_MS = 6000L
    private const val TOO_MANY = 429
    private const val SERVER_ERROR = 500

    /**
     * Says it with `post` (its answer's HTTP status) until it is answered, or until `until`.
     * Whether it was: a refusal is an answer too (the ring is over, or the ticket is not good).
     */
    fun say(until: Long, now: () -> Long = System::currentTimeMillis, pause: (Long) -> Unit = Thread::sleep, post: () -> Int): Boolean {
        var wait = FIRST_PAUSE_MS
        while (true) {
            val status = try { post() } catch (_: IOException) { null }
            if (status != null && status != TOO_MANY && status < SERVER_ERROR) return true
            if (now() + wait >= until) return false
            pause(wait)
            wait = minOf(wait * 2, LONGEST_PAUSE_MS)
        }
    }

    /** As `say`, no longer than a broadcast receiver may take. */
    fun shortly(until: Long, now: () -> Long = System::currentTimeMillis, pause: (Long) -> Unit = Thread::sleep, post: () -> Int): Boolean =
        say(minOf(until, now() + RECEIVER_MS), now, pause, post)

    /** The Decline of the notification and of the incoming-call screen (`DeclineReceiver`), while the ring lasts. */
    @JvmStatic
    fun post(until: Long, url: String, ticket: String): Boolean = shortly(until) { JsonPost.post(url, JSONObject().put("ticket", ticket)) }
}
