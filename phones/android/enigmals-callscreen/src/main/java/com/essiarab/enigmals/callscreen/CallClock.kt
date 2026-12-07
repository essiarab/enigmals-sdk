package com.essiarab.enigmals.callscreen

import java.util.Locale

/**
 * The call's clock and the screen's numbers, in the phone's language: Arabic with the Middle East's
 * digits ٠-٩ (the rule for Arabic), every other language with 0-9,
 * whatever digits the locale's own formatter would pick.
 */
object CallClock {
    private const val ARABIC_ZERO = '٠'

    fun arabic(locale: Locale): Boolean = locale.language == "ar"

    /** `m:ss`, or `h:mm:ss` from an hour on. */
    fun elapsed(ms: Long, locale: Locale): String {
        val seconds = (ms.coerceAtLeast(0L)) / 1000
        val h = seconds / 3600
        val m = (seconds / 60) % 60
        val s = seconds % 60
        val text = if (h > 0) "%d:%02d:%02d".format(Locale.ROOT, h, m, s) else "%d:%02d".format(Locale.ROOT, m, s)
        return digits(text, locale)
    }

    /** A number for a text's `%1$s`. */
    fun number(value: Int, locale: Locale): String = digits(value.toString(), locale)

    fun digits(text: String, locale: Locale): String =
        if (!arabic(locale)) text else buildString(text.length) {
            for (c in text) append(if (c in '0'..'9') ARABIC_ZERO + (c - '0') else c)
        }
}
