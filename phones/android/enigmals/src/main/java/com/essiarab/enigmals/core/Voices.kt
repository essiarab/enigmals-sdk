package com.essiarab.enigmals.core

import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * One audio source as the connection's stats measure it: the microphone sent (`media-source`) or a
 * voice received (`inbound-rtp`). Energy is summed over time, on the scale of 0 to 1.
 */
data class VoiceStat(
    val id: String,
    /** The own microphone, not a received voice. */
    val mine: Boolean,
    val energy: Double? = null,
    val duration: Double? = null,
    /** The level now, where no energy is said. */
    val level: Double? = null,
    /** The measurer itself says a voice is active. */
    val active: Boolean = false,
) {
    companion object {
        /** A stat of the library's report, or null when it is not the audio of a source. */
        fun of(id: String, type: String, members: Map<String, Any?>): VoiceStat? {
            if (members["kind"] != "audio" || (type != "media-source" && type != "inbound-rtp")) return null
            fun number(key: String) = (members[key] as? Number)?.toDouble()
            return VoiceStat(id, type == "media-source", number("totalAudioEnergy"), number("totalSamplesDuration"), number("audioLevel"), members["voiceActivityFlag"] == true)
        }
    }
}

/**
 * Whether anyone speaks in the call, for its rule of five silent minutes (call-protocol.md 4): the web
 * engine's rule (`web/calls/engine/src/voices.ts`), kept equal by
 * `contracts/fixtures/v2/kits/call-voices.json`. Nothing is recorded or sent.
 *
 * The energy added since the last reading gives the mean level of that whole stretch, so that a word
 * between two readings is heard all the same. A level is a voice when it is at least [LEAST] and
 * either [LOUD] or [OVER_FLOOR] times its source's own noise floor: the lowest level it had lately,
 * rising by [FLOOR_RISE] a reading, so that a fan that starts is soon its floor and a call forgotten
 * beside one still ends.
 */
class Voices {
    /** What a reading measured, and whether someone spoke (one's own microphone only while it is on). */
    data class Reading(val local: Boolean, val remote: Boolean, val voice: Boolean) {
        /**
         * The call is kept: someone spoke, or a microphone that is on was not measured, which is never
         * taken as silence. A microphone that is off needs no measure.
         */
        fun keeps(micOn: Boolean, theirMicOn: Boolean): Boolean = voice || (micOn && !local) || (theirMicOn && !remote)
    }

    private class Source(val energy: Double?, val duration: Double?, var floor: Double?)

    private val sources = HashMap<String, Source>()

    fun read(stats: List<VoiceStat>, micOn: Boolean): Reading {
        var local = false
        var remote = false
        var voice = false
        for (stat in stats) {
            val before = sources[stat.id]
            val source = Source(stat.energy, stat.duration, before?.floor)
            sources[stat.id] = source
            val level = level(stat, before) ?: continue
            if (stat.mine) local = true else remote = true
            if (stat.mine && !micOn) continue
            if (isVoice(level, source) || stat.active) voice = true
        }
        return Reading(local, remote, voice)
    }

    /** The mean level since the source's previous reading, or its level now where no energy is said. */
    private fun level(stat: VoiceStat, before: Source?): Double? {
        val energy = stat.energy
        val duration = stat.duration
        if (energy != null && duration != null) {
            val known = before?.energy != null && before.duration != null
            val energyBefore = if (known) before.energy else 0.0
            val durationBefore = if (known) before.duration else 0.0
            if (duration > durationBefore) return sqrt(max(0.0, energy - energyBefore) / (duration - durationBefore))
        }
        return stat.level
    }

    /** Whether a level is a voice by its source's floor, which it then moves. */
    private fun isVoice(level: Double, source: Source): Boolean {
        val floor = source.floor
        val voice = level >= LEAST && (level >= LOUD || floor == null || level >= floor * OVER_FLOOR)
        source.floor = max(FLOOR_LEAST, if (floor == null) level else min(level, floor * FLOOR_RISE))
        return voice
    }

    companion object {
        /** Quieter than this (-40 dBov) is never a voice. */
        const val LEAST = 0.01

        /** This loud (-20 dBov) is a voice whatever the noise around it. */
        const val LOUD = 0.1
        const val OVER_FLOOR = 2.0

        /** A floor is never lower: digital silence (a muted stretch) leaves one that can rise. */
        const val FLOOR_LEAST = 0.001
        const val FLOOR_RISE = 1.02
    }
}
