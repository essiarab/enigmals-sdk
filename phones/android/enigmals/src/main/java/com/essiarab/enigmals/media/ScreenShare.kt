package com.essiarab.enigmals.media

import android.content.Context
import android.content.Intent
import android.media.projection.MediaProjection
import org.webrtc.CapturerObserver
import org.webrtc.ScreenCapturerAndroid
import org.webrtc.SurfaceTextureHelper

/**
 * Sending the phone's screen in a call (app-shell-calls.md 9.3): WebRTC's ScreenCapturerAndroid on
 * Android's consent, feeding the call's video source in place of the camera (a `replaceTrack` or the
 * same source, and `call-media { screen: true }`: the engine's part). The order Android sets is the
 * engine's to keep: the call screen asks (CallActivity, `createScreenCaptureIntent`, every share),
 * then the call service adds its `mediaProjection` type, then [start]. A consent works for one share
 * only (Android 14). Android ends the share itself when the screen locks (15 QPR1 and later), from
 * its status-bar chip, or when another app takes the projection: [onStopped] then tells the engine,
 * which says `screen: false` and puts the camera back.
 */
class ScreenShare(consent: Intent, private val onStopped: () -> Unit) {
    private val capturer = ScreenCapturerAndroid(consent, object : MediaProjection.Callback() {
        override fun onStop() = onStopped()
    })

    fun start(context: Context, helper: SurfaceTextureHelper, observer: CapturerObserver, widthPx: Int, heightPx: Int) {
        val (w, h) = size(widthPx, heightPx)
        capturer.initialize(helper, context.applicationContext, observer)
        capturer.startCapture(w, h, FPS)
    }

    fun stop() {
        capturer.stopCapture()
        capturer.dispose()
    }

    companion object {
        /** Enough for text that is read, light on the phone and the line. */
        const val FPS = 15
        private const val MAX_SHORT_SIDE = 720

        /** The shared picture's size: the display's shape, its short side at most 720 px, even numbers. */
        fun size(widthPx: Int, heightPx: Int): Pair<Int, Int> {
            val short = minOf(widthPx, heightPx).coerceAtLeast(2)
            val scale = minOf(1.0, MAX_SHORT_SIDE.toDouble() / short)
            fun even(v: Double) = (Math.round(v).toInt() / 2 * 2).coerceAtLeast(2)
            return even(widthPx * scale) to even(heightPx * scale)
        }
    }
}
