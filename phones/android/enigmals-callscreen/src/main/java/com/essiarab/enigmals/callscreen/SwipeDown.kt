package com.essiarab.enigmals.callscreen

import kotlin.math.abs

/**
 * A finger that pulls the call screen down makes the call small (CallActivity), as the button does:
 * far enough, or fast enough, and more down than across. Worked out apart from the views so the JVM
 * tests pin it; the same rule as the iPhone's. Pixels and milliseconds.
 */
class SwipeDown(private val density: Float) {
    private var x = 0f
    private var y = 0f
    private var at = 0L
    private var following = false

    /** The finger lands; [allowed]: it may pull (not on the small picture, a sheet, or while it points). */
    fun down(x: Float, y: Float, at: Long, allowed: Boolean) {
        this.x = x
        this.y = y
        this.at = at
        following = allowed
    }

    /** A second finger, or the system took the touch: no pull. */
    fun cancel() {
        following = false
    }

    /** The finger lifts, on a screen of [height]: whether the call goes small. */
    fun up(x: Float, y: Float, at: Long, height: Int): Boolean {
        if (!following) return false
        following = false
        val down = y - this.y
        if (down <= abs(x - this.x)) return false
        val speed = down * 1000 / (at - this.at).coerceAtLeast(1)
        return down >= height / 5f || (down >= FLING_DP * density && speed >= FLING_SPEED_DP * density)
    }

    companion object {
        const val FLING_DP = 40f
        const val FLING_SPEED_DP = 800f
    }
}
