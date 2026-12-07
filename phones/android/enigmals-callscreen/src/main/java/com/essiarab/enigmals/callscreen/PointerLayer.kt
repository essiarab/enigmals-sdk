package com.essiarab.enigmals.callscreen

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import com.essiarab.enigmals.callscreen.R

/**
 * Pointing on the other side's shared screen with a finger, once they allowed it: a drag moves the
 * pointer (at most 20 places a second, call-protocol.md section 5), a tap shows the spot. The place is
 * sent as 0…1 of the picture, which the engine's renderer shows whole over this layer's bounds. The
 * dot drawn here is this side's own, so the person sees where they point.
 */
class PointerLayer @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    /** Where a place goes: x and y in 0…1, and whether it was a tap. */
    var onPoint: ((Double, Double, Boolean) -> Unit)? = null

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = context.getColor(R.color.enigmals_callPointer) }
    private var spot: Pair<Float, Float>? = null
    private var lastSentAt = 0L
    private var downAt = 0L

    @SuppressLint("ClickableViewAccessibility") // pointing is a drag on the picture; the screen's buttons say what it does
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (width == 0 || height == 0) return false
        val x = PointerMath.fraction(event.x, width)
        val y = PointerMath.fraction(event.y, height)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downAt = event.eventTime
                send(x, y, tap = false, at = event.eventTime, force = true)
            }
            MotionEvent.ACTION_MOVE -> send(x, y, tap = false, at = event.eventTime, force = false)
            MotionEvent.ACTION_UP -> send(x, y, tap = PointerMath.isTap(event.eventTime - downAt), at = event.eventTime, force = true)
            else -> return false
        }
        spot = event.x to event.y
        invalidate()
        return true
    }

    private fun send(x: Double, y: Double, tap: Boolean, at: Long, force: Boolean) {
        if (!force && at - lastSentAt < PointerMath.MIN_GAP_MS) return
        lastSentAt = at
        onPoint?.invoke(x, y, tap)
    }

    fun clear() {
        spot = null
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val (x, y) = spot ?: return
        canvas.drawCircle(x, y, resources.displayMetrics.density * 10, paint)
    }
}

/** The pointer's arithmetic, apart for the JVM tests. */
object PointerMath {
    /** At most 20 places a second. */
    const val MIN_GAP_MS = 50L
    private const val TAP_MS = 250L

    /** A place on a side of [size] pixels as 0…1, rounded to 1/10,000 as the web does. */
    fun fraction(at: Float, size: Int): Double = Math.round((at / size).coerceIn(0f, 1f) * 10_000.0) / 10_000.0

    fun isTap(heldMs: Long): Boolean = heldMs < TAP_MS
}
