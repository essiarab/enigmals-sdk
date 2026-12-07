package com.essiarab.enigmals.core

/**
 * The picture's cap (bit/s) the call's sender gets, as the web's tuneSenders (chat/callTuning.js):
 * a relayed path at RELAY_VIDEO_BPS (the TURN link carries both sides' pictures; an uncapped one from
 * the app lost packets on it and the web side went voice only, the owner's call of 2026-12-02), the
 * other side's watchdog's lower step at LOWERED_VIDEO_BPS, the lower of the two; null: no cap.
 */
object VideoCap {
    const val RELAY_VIDEO_BPS = 300_000
    const val LOWERED_VIDEO_BPS = 500_000

    fun bps(relayed: Boolean, lowered: Boolean): Int? = when {
        relayed -> RELAY_VIDEO_BPS
        lowered -> LOWERED_VIDEO_BPS
        else -> null
    }
}
