package com.essiarab.enigmals.core

import org.json.JSONObject

/** One logged call: whom to call back (the server's sealed handle), their name, voice or video. */
data class RecentsEntry(val handle: String, val name: String, val media: Media, val at: Long)

/**
 * The app's table of call id → Recents entry (app-shell-calls.md 8): Android 16.1's call log gives
 * the app only the call's id (`EXTRA_UUID`) when the person taps an entry in the dialer, so the app
 * keeps whom it was with. Pruned against the ids the system log still has for the app and capped;
 * cleared when the person turns the app's call history off (Android 17). Never an account id, an
 * email or a job: the handle is sealed by the server and works only with this phone's key. Kept as
 * one JSON string by the service (private preferences, never backed up).
 */
class RecentsBook(stored: String?) {
    private val entries = LinkedHashMap<String, RecentsEntry>()

    init {
        val json = runCatching { JSONObject(stored ?: "{}") }.getOrDefault(JSONObject())
        for (id in json.keys()) {
            val one = json.optJSONObject(id) ?: continue
            val handle = one.optString("h").takeIf { it.isNotEmpty() } ?: continue
            entries[id] = RecentsEntry(handle, one.optString("n"), Media.of(one.optString("m")), one.optLong("t"))
        }
    }

    /** Keeps a call's entry (the newest last); the oldest go past [MAX]. */
    fun put(callId: String, entry: RecentsEntry) {
        entries.remove(callId)
        entries[callId] = entry
        while (entries.size > MAX) entries.remove(entries.keys.first())
    }

    fun get(callId: String?): RecentsEntry? = callId?.let { entries[it] }

    /** Only the calls the system's log still holds stay. */
    fun prune(logged: Set<String>) {
        entries.keys.retainAll(logged)
    }

    fun clear() = entries.clear()

    val size get() = entries.size

    /** The table as the service stores it. */
    fun serialise(): String {
        val json = JSONObject()
        for ((id, e) in entries) json.put(id, JSONObject().put("h", e.handle).put("n", e.name).put("m", e.media.wire).put("t", e.at))
        return json.toString()
    }

    companion object {
        /** More entries than a dialer shows of one app. */
        const val MAX = 200
    }
}
