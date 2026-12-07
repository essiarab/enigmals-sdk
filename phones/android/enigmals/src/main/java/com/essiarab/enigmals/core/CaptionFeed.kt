package com.essiarab.enigmals.core

import kotlin.math.sqrt

/**
 * The microphone's audio for captions (app-shell-calls.md 9.1, call-protocol.md 3.5): the call's
 * own recorded samples (WebRTC's `SamplesReadyCallback`, never a second capture) made 16 kHz 16-bit
 * mono and cut into pieces of [PIECE_MS]. Runs on the audio thread and only while [active]; a whole
 * piece is handed to the engine, which keeps the rest of the rule (never muted, held or silent, at
 * most [PER_MINUTE] a minute). Nothing is kept beyond the piece being filled.
 */
class CaptionFeed {
    /** The engine turns it on while captions run and the microphone is sent. */
    @Volatile
    var active: Boolean = false
        set(value) {
            if (!value) synchronized(this) { filled = 0 }
            field = value
        }

    private val piece = ShortArray(PIECE_SAMPLES)
    private var filled = 0

    /** The source's position between its samples, for resampling across calls. */
    private var phase = 0.0

    /**
     * Adds recorded 16-bit PCM (`channels` interleaved, little-endian bytes, at `rate` Hz). Returns
     * a whole piece (16 kHz mono, little-endian bytes) when this filled one, else null.
     */
    fun push(pcm: ByteArray, rate: Int, channels: Int): ByteArray? {
        if (!active || rate <= 0 || channels <= 0) return null
        val frames = pcm.size / (2 * channels)
        if (frames == 0) return null
        synchronized(this) {
            val step = rate.toDouble() / RATE
            var out: ByteArray? = null
            while (phase < frames) {
                val frame = phase.toInt()
                var sum = 0
                for (c in 0 until channels) {
                    val i = (frame * channels + c) * 2
                    sum += (pcm[i].toInt() and 0xff) or (pcm[i + 1].toInt() shl 8)
                }
                piece[filled++] = (sum / channels).toShort()
                if (filled == PIECE_SAMPLES) {
                    out = bytesOf(piece)
                    filled = 0
                }
                phase += step
            }
            phase -= frames
            return out
        }
    }

    companion object {
        /** `SPEECH_PIECE_MS`: a piece of about six seconds. */
        const val PIECE_MS = 6000L
        const val RATE = 16000
        const val PIECE_SAMPLES = (RATE * PIECE_MS / 1000).toInt()

        /** The speech route's pace: at most this many pieces a minute. */
        const val PER_MINUTE = 14

        /** `SILENCE_RMS`: a piece quieter than this (of full scale) is silence and is not sent. */
        const val SILENCE_RMS = 0.01

        /** The piece's samples as little-endian bytes. */
        fun bytesOf(samples: ShortArray): ByteArray {
            val bytes = ByteArray(samples.size * 2)
            for (i in samples.indices) {
                bytes[2 * i] = samples[i].toInt().toByte()
                bytes[2 * i + 1] = (samples[i].toInt() shr 8).toByte()
            }
            return bytes
        }

        /** The loudness of a piece of 16-bit little-endian PCM, 0…1 of full scale. */
        fun rms(pcm: ByteArray): Double {
            val n = pcm.size / 2
            if (n == 0) return 0.0
            var sum = 0.0
            for (i in 0 until n) {
                val v = ((pcm[2 * i].toInt() and 0xff) or (pcm[2 * i + 1].toInt() shl 8)).toShort() / 32768.0
                sum += v * v
            }
            return sqrt(sum / n)
        }
    }
}
