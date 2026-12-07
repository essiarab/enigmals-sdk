package com.essiarab.enigmals.core

/** Where the result and the last one told are kept (the phone's preferences; a map in the tests). */
interface ReachStore {
    fun load(): ReachResult?
    fun save(result: ReachResult)
}

/**
 * One probe (calls/service ReachProbe): a throwaway peer connection with these STUN servers only,
 * its candidates gathered until done or [ReachSensor.REACH_WAIT_MS]; `done` on the sensor's thread.
 */
fun interface ReachProbePort {
    fun probe(stun: List<String>, done: (List<ReachCandidate>) -> Unit)
}

/** What makes the sensor look (reach-sensor.md 3). */
enum class ReachTrigger { START, FOREGROUND, NETWORK_CHANGE, TIMER }

/**
 * When the sensor measures (docs/design/reach-sensor.md 3), pure behind its ports: on the app's
 * start or return to the foreground when the result is stale or the network's fingerprint changed;
 * on a network change after [REACH_SETTLE_MS] of quiet; every [REACH_EVERY_MS] plus up to
 * [REACH_JITTER_MS], skipped (and the result confirmed: its `seen` moves on) while the network is the
 * one measured and the measure is younger than [REACH_SKIP_MS]. Never during a call, never in the
 * background, never two at once. Not thread-safe: one thread runs it (calls/service ReachKit).
 *
 * @param random a number from 0 to the bound given, for the schedule's jitter.
 * @param network the network now, or null (offline).
 * @param stun the STUN addresses known (the last session's, else the app's configured ones).
 */
class ReachSensor(
    private val clock: Clock,
    private val random: (Long) -> Long,
    private val store: ReachStore,
    private val probe: ReachProbePort,
    private val network: () -> NetSnapshot?,
    private val stun: () -> List<String>,
) {
    /** The latest result (measured or confirmed), as kept. */
    var result: ReachResult? = store.load()
        private set

    private var foreground = false
    private var inCall = false
    private var running = 0L
    private var runs = 0L
    private var again = false
    private var timer: Cancellable? = null
    private var settle: Cancellable? = null

    fun trigger(trigger: ReachTrigger) {
        when (trigger) {
            ReachTrigger.START, ReachTrigger.FOREGROUND -> {
                foreground = true
                if (!allowed()) return
                if (stale()) run(fromNetwork = false)
                arm()
            }
            ReachTrigger.NETWORK_CHANGE -> {
                if (!allowed()) return
                settle?.cancel()
                settle = clock.schedule(REACH_SETTLE_MS) {
                    settle = null
                    if (allowed()) run(fromNetwork = true)
                }
            }
            ReachTrigger.TIMER -> {
                if (!allowed()) return
                if (unchanged()) confirm() else run(fromNetwork = false)
                arm()
            }
        }
    }

    /** The app left the foreground: nothing more until it is back. */
    fun background() {
        foreground = false
        quiet()
    }

    /** A call runs (or ended): nothing measures during it; after it, as on a return to the foreground. */
    fun call(on: Boolean) {
        if (inCall == on) return
        inCall = on
        if (on) quiet() else if (foreground) trigger(ReachTrigger.FOREGROUND)
    }

    private fun allowed() = foreground && !inCall

    private fun quiet() {
        timer?.cancel()
        timer = null
        settle?.cancel()
        settle = null
    }

    private fun arm() {
        timer?.cancel()
        timer = clock.schedule(REACH_EVERY_MS + random(REACH_JITTER_MS).coerceIn(0, REACH_JITTER_MS)) { trigger(ReachTrigger.TIMER) }
    }

    /** No result, not fresh, or measured on another network. */
    private fun stale(): Boolean {
        val now = network() ?: return false
        return result?.fresh(clock.now(), now.fp) != true
    }

    /** The schedule's skip: the network is the one measured and the measure is younger than [REACH_SKIP_MS]. */
    private fun unchanged(): Boolean {
        val kept = result ?: return false
        val now = network() ?: return false
        return now.fp == kept.fp && clock.now() - kept.at in 0 until REACH_SKIP_MS
    }

    private fun confirm() {
        val kept = result ?: return
        save(kept.copy(seen = clock.now()))
    }

    private fun save(made: ReachResult) {
        result = made
        store.save(made)
    }

    private fun run(fromNetwork: Boolean) {
        if (running != 0L) {
            // One at a time; a network that changed meanwhile is measured once this one is done
            if (fromNetwork) again = true
            return
        }
        val net = network() ?: return
        val servers = ReachStun.pick(stun())
        if (servers.isEmpty()) return
        val run = ++runs
        running = run
        // A probe that never answers does not stop the sensor: its run is over after the wait
        val guard = clock.schedule(REACH_WAIT_MS + GUARD_MS) { if (running == run) finished(run, net, emptyList(), counts = false) }
        probe.probe(servers) { candidates ->
            guard.cancel()
            finished(run, net, candidates, counts = true)
        }
    }

    private fun finished(run: Long, net: NetSnapshot, candidates: List<ReachCandidate>, counts: Boolean) {
        if (running != run) return
        running = 0L
        if (counts) {
            ReachClassify.classify(candidates)?.let { reach ->
                val now = clock.now()
                save(ReachResult(reach, now, now, net.kind, net.fp))
            }
        }
        if (again) {
            again = false
            if (allowed()) run(fromNetwork = false)
        }
    }

    companion object {
        /** How long a probe gathers at most. */
        const val REACH_WAIT_MS = 3_000L

        /** A result is fresh for a call this long after it was seen. */
        const val REACH_FRESH_MS = 15 * 60_000L

        /** The schedule measures again once the measure is this old, even on the same network. */
        const val REACH_SKIP_MS = 30 * 60_000L
        const val REACH_EVERY_MS = 10 * 60_000L
        const val REACH_JITTER_MS = 2 * 60_000L

        /** A network change is measured once the network was quiet this long. */
        const val REACH_SETTLE_MS = 2_000L

        /** A probe's run is over this long after its wait, answered or not. */
        private const val GUARD_MS = 2_000L
    }
}
