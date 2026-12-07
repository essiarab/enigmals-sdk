package com.essiarab.enigmals.service

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.os.Handler
import com.essiarab.enigmals.core.Cancellable
import com.essiarab.enigmals.core.Clock
import com.essiarab.enigmals.core.CodecAbility
import com.essiarab.enigmals.core.CodecProfile

/** The engine's clock on the service's thread. */
class HandlerClock(private val handler: Handler) : Clock {
    override fun now(): Long = System.currentTimeMillis()

    override fun schedule(delayMs: Long, task: () -> Unit): Cancellable {
        val runnable = Runnable(task)
        handler.postDelayed(runnable, delayMs.coerceAtLeast(0))
        return Cancellable { handler.removeCallbacks(runnable) }
    }
}

/**
 * The phone's codec profile (call-protocol.md 2, the web's codecChoice.js): for VP9 and H.264,
 * whether it encodes 1080p at 30 frames a second in hardware (`efficient`, and then `smooth`) and
 * decodes it. An admin's fixed codec (the session's `videoCodec`) is the call's `use`.
 */
object Codecs {
    private const val W = 1920
    private const val H = 1080
    private const val FPS = 30.0

    fun profile(fixed: String?): CodecProfile {
        val codecs = runCatching { MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.toList() }.getOrDefault(emptyList())
        fun ability(mime: String): CodecAbility {
            val encoders = codecs.filter { it.isEncoder && it.supportedTypes.any { t -> t.equals(mime, true) } }
            val decodes = codecs.any { !it.isEncoder && it.supportedTypes.any { t -> t.equals(mime, true) } && fits(it, mime) }
            val hardware = encoders.any { hardware(it) && fits(it, mime) }
            return CodecAbility(smooth = hardware || encoders.any { fits(it, mime) }, efficient = hardware, decodes = decodes)
        }
        return CodecProfile(apple = false, vp9 = ability("video/x-vnd.on2.vp9"), h264 = ability("video/avc"), use = fixed)
    }

    private fun fits(info: MediaCodecInfo, mime: String): Boolean = runCatching {
        info.getCapabilitiesForType(mime).videoCapabilities?.areSizeAndRateSupported(W, H, FPS) == true
    }.getOrDefault(false)

    private fun hardware(info: MediaCodecInfo): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) info.isHardwareAccelerated else !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
}
