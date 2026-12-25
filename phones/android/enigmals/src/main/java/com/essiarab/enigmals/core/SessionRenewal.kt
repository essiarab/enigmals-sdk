package com.essiarab.enigmals.core

/**
 * When a call's session is renewed: ahead of its end after each success, and again within a minute
 * after a failure (no network for a moment, the service away), until the call ends. Without that one
 * failed try left the call with a token and relay credentials that ran out.
 *
 * @param random From 0 to 1: a service that comes back is not asked by every phone at once.
 * @param renew Asks for the new session; its end is told by [renewed] or [failed].
 */
internal class SessionRenewal(private val clock: Clock, private val random: () -> Double = Math::random, private val renew: () -> Unit) {
    private var next: Cancellable? = null
    private var over = false

    /** The session is good: the next one in `afterMs`. */
    fun renewed(afterMs: Long) = plan(afterMs.coerceAtLeast(SOONEST_MS))

    /** It could not be renewed: again in 30 to 60 seconds. */
    fun failed() = plan(SOONEST_MS + (random() * SPREAD_MS).toLong())

    /** The call is over: nothing more, whatever a late answer says. */
    fun stop() {
        over = true
        next?.cancel()
    }

    private fun plan(ms: Long) {
        next?.cancel()
        if (!over) next = clock.schedule(ms, renew)
    }

    private companion object {
        const val SOONEST_MS = 30_000L
        const val SPREAD_MS = 30_000L
    }
}
