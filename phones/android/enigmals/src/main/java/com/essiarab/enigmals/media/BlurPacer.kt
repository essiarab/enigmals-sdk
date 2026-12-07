package com.essiarab.enigmals.media

/**
 * When the background blur asks the selfie model for a new mask, and when it gives up on masks.
 * The camera sends up to 30 frames a second; a mask is made 12 to 15 times a second and reused in
 * between (app-shell-calls.md 9.4), never two at once. A phone whose model cannot keep 15 masks a
 * second (its typical run over [MAX_RUN_MS]) blurs the whole frame instead, the web's own fallback,
 * for the rest of the call. Until the first mask comes the whole frame is blurred too: the
 * background is never sent sharp while the blur is on. Pure, for the JVM tests.
 */
class BlurPacer {
    private var busy = false
    private var lastAskAt = Long.MIN_VALUE / 2
    private val runs = ArrayDeque<Long>()

    /** The phone is too slow for masks: the whole frame is blurred from now on. */
    var wholeFrame = false
        private set

    /** Whether to ask the model for a mask of the frame captured at [nowMs]. */
    fun shouldAsk(nowMs: Long): Boolean {
        if (wholeFrame || busy || nowMs - lastAskAt < MIN_GAP_MS) return false
        busy = true
        lastAskAt = nowMs
        return true
    }

    /** A mask came, after [runMs] in the model. Returns true when this run made the phone "too slow". */
    fun done(runMs: Long): Boolean {
        busy = false
        runs.addLast(runMs)
        if (runs.size > WINDOW) runs.removeFirst()
        if (wholeFrame || runs.size < WINDOW) return false
        val typical = runs.sorted()[WINDOW / 2]
        wholeFrame = typical > MAX_RUN_MS
        return wholeFrame
    }

    /** The model failed: the whole frame from now on. */
    fun failed() {
        busy = false
        wholeFrame = true
    }

    companion object {
        /** At most 15 masks a second. */
        const val MIN_GAP_MS = 66L

        /** A mask in more than this cannot keep 15 a second. */
        const val MAX_RUN_MS = 66L

        /** The runs judged together (the first ones warm the model up and are slower). */
        const val WINDOW = 9
    }
}
