package com.essiarab.enigmals.callscreen

/**
 * When the call screen's controls show (CallActivity), worked out apart from the views so the JVM
 * tests pin it, as WhatsApp's (owner, 2026-12-02: "they should appear only when i touch the
 * screen"): during a video call the name, the clock and the buttons go after [hideAfterMs] without
 * a touch and the other side's picture fills the screen; a tap on the picture brings them back (and
 * starts the wait again); they only ever go by themselves (owner, 2026-12-02: a tap that sent them
 * away read as a tap that did nothing). They stay while anything holds them
 * ([mayHide] false): no picture of the other side, the call not running (ringing, connecting,
 * reconnecting), the More sheet, the path's explanation or a dialog open, a screen reader on, the
 * focus on a control.
 *
 * Times are the caller's clock in ms (SystemClock.uptimeMillis on the phone, made up in tests).
 */
class ControlsAutoHide(private val hideAfterMs: Long = HIDE_AFTER_MS) {
    /** The controls show. */
    var shown = true
        private set

    /** When they go unless touched before; null while they stay. */
    var hideAt: Long? = null
        private set

    private var mayHide = false

    /** Whether they may go now (see [mayHide]); true when [shown] changed. */
    fun hold(mayHide: Boolean, now: Long): Boolean {
        if (mayHide == this.mayHide) return false
        this.mayHide = mayHide
        val was = shown
        shown = true
        hideAt = if (mayHide) now + hideAfterMs else null
        return !was
    }

    /** Brings them back for a while, or starts their wait again (a touch, a key); true when [shown] changed. */
    fun show(now: Long): Boolean {
        if (!mayHide) return false
        val was = shown
        shown = true
        hideAt = now + hideAfterMs
        return !was
    }

    /** The wait is over: they go. True when [shown] changed. */
    fun due(now: Long): Boolean {
        val at = hideAt ?: return false
        if (!shown || now < at) return false
        shown = false
        hideAt = null
        return true
    }

    companion object {
        /** WhatsApp's wait, about four seconds; a longer one where the phone asks for more time to act. */
        const val HIDE_AFTER_MS = 4_000L

        /**
         * The controls may go: the call lets them ([CallScreenSpec.controlsMayHide]) and nothing on the
         * screen holds them: the More sheet, the path badge's explanation ([pathSheetOpen]), a dialog
         * or a system sheet over the screen ([covered]), a screen reader ([screenReader]: TalkBack's
         * touch exploration), the focus of a keyboard or a switch on a control ([focused]), picture in
         * picture (no controls there).
         */
        fun mayHide(callLets: Boolean, sheetOpen: Boolean, covered: Boolean, screenReader: Boolean, focused: Boolean, inPip: Boolean, pathSheetOpen: Boolean = false): Boolean =
            callLets && !sheetOpen && !pathSheetOpen && !covered && !screenReader && !focused && !inPip
    }
}
