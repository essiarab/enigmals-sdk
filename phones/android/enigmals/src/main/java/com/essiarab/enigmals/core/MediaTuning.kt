package com.essiarab.enigmals.core

/**
 * The voice's and the picture's floors left to congestion control (call-protocol.md addendum "The
 * voice's bitrate, and no silence suppression", 2026-12-02), as the web's chat/callTuning.js:
 * Opus asked with in-band error correction and no discontinuous transmission, no bitrate floor;
 * the voice's encoding first and the picture's last when the line is short.
 */
object OpusSdp {
    private val OPUS = Regex("^a=rtpmap:(\\d+) opus/48000", setOf(RegexOption.IGNORE_CASE, RegexOption.MULTILINE))

    /**
     * This side's own description before it is set: every Opus payload's `a=fmtp` with
     * `useinbandfec=1` (a lost packet rebuilt from the next) and without `usedtx` (the owner,
     * 2026-12-02: "Keep silence suppression off for now, it's too risky"); no `maxaveragebitrate`
     * is added. A payload with no `a=fmtp` gets one after its `a=rtpmap`.
     */
    fun tuneOwn(sdp: String): String = edit(sdp, addIfMissing = true) { params ->
        params.remove("usedtx")
        params["useinbandfec"] = "1"
    }

    /** The other side's description before it is set: a `usedtx` it asks for (an older page's) is dropped. */
    fun withoutDtx(sdp: String): String = edit(sdp, addIfMissing = false) { params -> params.remove("usedtx") }

    private fun edit(sdp: String, addIfMissing: Boolean, change: (LinkedHashMap<String, String?>) -> Unit): String {
        var out = sdp
        for (payload in OPUS.findAll(sdp).map { it.groupValues[1] }.distinct()) {
            val line = Regex("^a=fmtp:$payload (.*)$", RegexOption.MULTILINE)
            val found = line.find(out)
            // A parameter without a value (null) is written back as it was
            val params = LinkedHashMap<String, String?>()
            found?.groupValues?.get(1)?.split(';')?.forEach { part ->
                val key = part.substringBefore('=').trim()
                if (key.isNotEmpty()) params[key] = if ('=' in part) part.substringAfter('=').trim() else null
            }
            val before = LinkedHashMap(params)
            change(params)
            if (params == before) continue
            val fmtp = "a=fmtp:$payload " + params.entries.joinToString(";") { (key, value) -> if (value == null) key else "$key=$value" }
            out = when {
                found != null && params.isEmpty() -> out.removeRange(found.range.first, lineEnd(out, found.range.last))
                found != null -> out.replaceRange(found.range, fmtp)
                !addIfMissing -> out
                else -> Regex("^a=rtpmap:$payload opus/48000[^\\r\\n]*(\\r?\\n)", setOf(RegexOption.IGNORE_CASE, RegexOption.MULTILINE)).find(out)
                    ?.let { rtpmap -> out.replaceRange(rtpmap.range, rtpmap.value + fmtp + rtpmap.groupValues[1]) } ?: out
            }
        }
        return out
    }

    /** Past a line's end of line (`\r\n` or `\n`), for a line that goes whole. */
    private fun lineEnd(text: String, last: Int): Int {
        var end = last + 1
        if (end < text.length && text[end] == '\r') end++
        if (end < text.length && text[end] == '\n') end++
        return end
    }
}

/**
 * Each sender's priorities (the web's `priority` and `networkPriority`): the voice high, the picture
 * low, so that a weak line lowers the picture before the sound. [bitrate] is libwebrtc's share of
 * the bandwidth for each (Chromium's mapping: high 4.0, low 1.0); the network priority (its DSCP
 * marking) is the same level, set by calls/service.
 */
enum class SendPriority(val bitrate: Double) {
    LOW(1.0),
    HIGH(4.0);

    companion object {
        val AUDIO = HIGH
        val VIDEO = LOW
    }
}
