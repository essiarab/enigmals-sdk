package com.essiarab.enigmals.place

import org.json.JSONArray
import org.json.JSONObject

/** A device in a group, by its key: whom a later base is taken from. */
internal data class PlaceDevice(val user: String, val device: String, val key: String)

/** A conversation the phone gives its person's place in: the share under way (null: the phone begins one), and the group's base of an epoch. */
internal data class PlaceConv(val conv: String, val share: String?, val epoch: Long, val base: String, val devices: List<PlaceDevice>)

/** A base wrapped for this phone by a member's device, as the service hands it on. */
internal data class PlaceWrap(val byUser: String, val byDevice: String, val eph: String, val box: String, val sig: String)

/** What the page handed over (the web kit's `AwayMaterial`, web/client/src/away.ts). */
internal data class PlaceHeld(val tenant: String, val user: String, val device: String, val notAfter: Long, val convs: List<PlaceConv>) {
    fun toJson(): JSONObject = JSONObject().put("v", 1).put("tenant", tenant).put("user", user).put("device", device).put("notAfter", notAfter)
        .put("convs", JSONArray(convs.map { one ->
            JSONObject().put("conv", one.conv).put("share", one.share ?: JSONObject.NULL).put("epoch", one.epoch).put("base", one.base)
                .put("devices", JSONArray(one.devices.map { JSONObject().put("user", it.user).put("device", it.device).put("key", it.key) }))
        }))

    companion object {
        /** Throws (JSONException, IllegalArgumentException) for what is no material of this version. */
        fun of(json: JSONObject): PlaceHeld {
            require(json.getInt("v") == 1) { "another version" }
            return PlaceHeld(
                json.getString("tenant"), json.getString("user"), json.getString("device"), json.getLong("notAfter"),
                json.getJSONArray("convs").objects().map { one ->
                    require(PlaceSeal.unb64(one.getString("base")).size == 32) { "not a base" }
                    PlaceConv(
                        one.getString("conv"), if (one.isNull("share")) null else one.getString("share"), one.getLong("epoch"), one.getString("base"),
                        one.getJSONArray("devices").objects().map { PlaceDevice(it.getString("user"), it.getString("device"), it.getString("key")) },
                    )
                },
            )
        }
    }
}

/**
 * The phone's own limits, whatever wakes it (docs/design/away-places.md 6): one fix a minute, and a bucket of asks
 * that refills one at a time. The service keeps the same ones; a service that does not empties no battery.
 */
internal data class PlacePace(val last: Long, val left: Int, val since: Long) {
    companion object {
        const val EVERY_MS = 60_000L
        const val BUCKET = 20
        const val REFILL_MS = 360_000L

        /** The pace after this wake, or null: not now. A clock that went back begins it anew. */
        fun take(before: PlacePace?, now: Long, ask: Boolean): PlacePace? {
            val pace = before?.takeIf { it.last <= now } ?: PlacePace(Long.MIN_VALUE / 2, BUCKET, now)
            if (now - pace.last < EVERY_MS) return null
            if (!ask) return pace.copy(last = now)
            val more = (now - pace.since) / REFILL_MS
            val has = minOf(BUCKET.toLong(), pace.left + more).toInt()
            if (has < 1) return null
            return PlacePace(now, has - 1, if (has == BUCKET) now else pace.since + more * REFILL_MS)
        }
    }
}

/** All the phone keeps of it, in one sealed file ([PlaceStore]). */
internal data class PlaceState(
    val held: PlaceHeld? = null,
    /** The highest number of a place or a post of this phone, the page's included. */
    val sent: Long = 0,
    val pace: PlacePace? = null,
    /** How often in a row the service did not know the phone. */
    val refused: Int = 0,
    /** When the service last took a place given here (ms since 1970). */
    val given: Long? = null,
) {
    /** Nothing held any more; numbers, limits and when the last place was given outlive it. */
    fun forgotten() = copy(held = null, refused = 0)

    fun toJson(): JSONObject {
        val json = JSONObject().put("sent", sent).put("refused", refused)
        held?.let { json.put("held", it.toJson()) }
        given?.let { json.put("given", it) }
        pace?.let { json.put("last", it.last).put("left", it.left).put("since", it.since) }
        return json
    }

    companion object {
        fun of(json: JSONObject) = PlaceState(
            json.optJSONObject("held")?.let(PlaceHeld::of), json.getLong("sent"),
            if (json.has("last")) PlacePace(json.getLong("last"), json.getInt("left"), json.getLong("since")) else null, json.getInt("refused"),
            if (json.has("given")) json.getLong("given") else null,
        )
    }
}

internal fun JSONArray.objects(): List<JSONObject> = (0 until length()).map(::getJSONObject)
