package com.essiarab.enigmals.callscreen

/**
 * Where the small picture of this side sits (CallActivity), worked out apart from the views so the
 * JVM tests pin it: dragged anywhere, it snaps on release to the nearest of four corners of the free
 * area (under the name and the clock, above the captions, the buttons and the More sheet), as
 * WhatsApp's does. A corner is a place on the screen (left or right), whatever the language's
 * direction.
 */
data class PreviewCorner(val right: Boolean, val bottom: Boolean) {
    /** The next corner going round clockwise (TalkBack's "Move to another corner"). */
    fun next(): PreviewCorner = when {
        !right && !bottom -> PreviewCorner(right = true, bottom = false)
        right && !bottom -> PreviewCorner(right = true, bottom = true)
        right && bottom -> PreviewCorner(right = false, bottom = true)
        else -> PreviewCorner(right = false, bottom = false)
    }

    companion object {
        /** Top end: the right in a left-to-right language, the left in Arabic. */
        fun start(rtl: Boolean) = PreviewCorner(right = !rtl, bottom = false)

        /** The corner nearest to a picture left at ([x], [y]) (its top left) in [area]. */
        fun nearest(x: Float, y: Float, area: PreviewArea): PreviewCorner = PreviewCorner(
            right = x > (area.left + area.right) / 2f,
            bottom = area.bottom > area.top && y > (area.top + area.bottom) / 2f,
        )
    }
}

/**
 * The positions the small picture's top left may take: [left]..[right] across, [top]..[bottom] down.
 * Built from the free rectangle and the picture's size; with no room below the top (a phone on its
 * side with the More sheet open), [bottom] equals [top] and [fits] says whether it fits at all.
 */
data class PreviewArea(val left: Float, val top: Float, val right: Float, val bottom: Float, val fits: Boolean) {
    fun position(corner: PreviewCorner): Pair<Float, Float> = (if (corner.right) right else left) to (if (corner.bottom) bottom else top)

    fun clampX(x: Float): Float = x.coerceIn(left, right)

    fun clampY(y: Float): Float = y.coerceIn(top, bottom)

    companion object {
        /**
         * [freeLeft]..[freeRight] and [freeTop]..[freeBottom]: the free rectangle; [width] and
         * [height]: the picture's size; [margin]: kept from each edge.
         */
        fun of(freeLeft: Float, freeTop: Float, freeRight: Float, freeBottom: Float, width: Float, height: Float, margin: Float): PreviewArea {
            val left = freeLeft + margin
            val right = maxOf(left, freeRight - margin - width)
            val top = freeTop
            val lowest = freeBottom - margin - height
            return PreviewArea(left, top, right, maxOf(top, lowest), fits = lowest >= top)
        }
    }
}
