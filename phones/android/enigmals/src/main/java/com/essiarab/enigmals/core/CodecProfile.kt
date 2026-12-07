package com.essiarab.enigmals.core

import org.json.JSONObject

/** What a device does with a codec at 1080p and 30 frames a second (`chat/codecChoice.js`). */
data class CodecAbility(val smooth: Boolean, val efficient: Boolean, val decodes: Boolean) {
    fun toJson(): JSONObject = JSONObject().put("smooth", smooth).put("efficient", efficient).put("decodes", decodes)

    companion object {
        val SOFTWARE = CodecAbility(smooth = true, efficient = false, decodes = true)
        val HARDWARE = CodecAbility(smooth = true, efficient = true, decodes = true)
        val APPLE_VP9 = CodecAbility(smooth = false, efficient = false, decodes = true)

        fun of(json: JSONObject?): CodecAbility? {
            if (json == null || listOf("smooth", "efficient", "decodes").any { json.opt(it) !is Boolean }) return null
            return CodecAbility(json.getBoolean("smooth"), json.getBoolean("efficient"), json.getBoolean("decodes"))
        }
    }
}

/**
 * A device's codec profile, as the web's `codecChoice.js` writes and reads it (call-protocol.md 2):
 * sent with every offer (the device) and answer (the device and `use`). An Android phone is never
 * `apple`; its abilities come from MediaCodecList (calls/service).
 */
data class CodecProfile(val apple: Boolean, val vp9: CodecAbility? = null, val h264: CodecAbility? = null, val use: String? = null) {
    fun toJson(): JSONObject {
        val json = JSONObject().put("apple", apple)
        if (vp9 != null && h264 != null) json.put("vp9", vp9.toJson()).put("h264", h264.toJson())
        if (use != null) json.put("use", use)
        return json
    }

    /** The two abilities, told or as the kind of device does (`abilitiesOf`). */
    private fun abilities(): Pair<CodecAbility, CodecAbility> = when {
        vp9 != null && h264 != null -> vp9 to h264
        apple -> CodecAbility.APPLE_VP9 to CodecAbility.HARDWARE
        else -> CodecAbility.SOFTWARE to CodecAbility.SOFTWARE
    }

    /**
     * The codec a call between this device and `theirs` uses (`chooseCodec` under `auto`): the one
     * more sides encode in hardware for the other to decode, then smoothly; VP9 on a tie.
     */
    fun choose(theirs: CodecProfile?): String {
        val (myVp9, myH264) = abilities()
        val other = theirs?.abilities()
        fun score(a: CodecAbility, b: CodecAbility?): Pair<Int, Int> {
            if (b == null) return (if (a.efficient) 1 else 0) to (if (a.smooth) 1 else 0)
            fun n(x: Boolean) = if (x) 1 else 0
            return (n(a.efficient && b.decodes) + n(b.efficient && a.decodes)) to (n(a.smooth && b.decodes) + n(b.smooth && a.decodes))
        }
        val vp9 = score(myVp9, other?.first)
        val h264 = score(myH264, other?.second)
        return if (h264.first > vp9.first || (h264.first == vp9.first && h264.second > vp9.second)) "h264" else "vp9"
    }

    companion object {
        /** A profile the other side told, its known fields only, or null (`profileOf`). */
        fun of(json: JSONObject?): CodecProfile? {
            if (json == null || json.opt("apple") !is Boolean) return null
            val vp9 = CodecAbility.of(json.optJSONObject("vp9"))
            val h264 = CodecAbility.of(json.optJSONObject("h264"))
            val use = json.optString("use").takeIf { it == "vp9" || it == "h264" }
            return CodecProfile(json.getBoolean("apple"), vp9.takeIf { h264 != null }, h264.takeIf { vp9 != null }, use)
        }
    }
}
