package com.essiarab.enigmals.place

import org.json.JSONObject

/** One place of a post: a newer one of the share that stands (`put`), or the first of one the phone begins (`share`). */
internal data class PlaceGive(val conv: String, val event: String, val share: String, val epoch: Long)

/**
 * What a phone does with the service's answer to its post (docs/design/away-places.md 4.3), decided without keys, clock
 * or network: this kit's and the iPhone kit's replay the same turns (contracts/fixtures/v2/places/turns.json).
 */
internal data class PlaceTurn(
    val convs: List<PlaceConv>,
    /** Given again at once: with a newer base, or for another share. */
    val again: List<String> = emptyList(),
    /** Given again after a while: nobody has wrapped the base yet, or a removal waits for its commit. */
    val wait: List<String> = emptyList(),
    val drop: Drop? = null,
) {
    /** What is held is forgotten: at once, or once the service did not know the phone so often in a row. */
    enum class Drop { NOW, REFUSED }

    companion object {
        /** So many refusals in a row, each at a wake of its own: the phone is not the service's any more. */
        const val REFUSALS = 3

        /** @param open the base a wrap holds for this conversation and epoch, or null. */
        fun next(convs: List<PlaceConv>, gives: List<PlaceGive>, status: Int, answer: JSONObject?, open: (PlaceConv, Long, PlaceWrap) -> String?): PlaceTurn {
            if (status == 401) return PlaceTurn(convs, drop = Drop.REFUSED)
            if (status == 403) return PlaceTurn(convs, drop = Drop.NOW)
            val results = if (status == 200) answer?.optJSONArray("results")?.objects().orEmpty() else emptyList()
            val again = mutableListOf<String>()
            val wait = mutableListOf<String>()
            val after = convs.map { held ->
                val result = results.find { it.optString("conv") == held.conv } ?: return@map held
                val give = gives.find { it.conv == held.conv } ?: return@map held
                if (result.optBoolean("ok")) return@map held.copy(share = give.share)
                when (result.optString("code")) {
                    "not_found" -> held.copy(share = result.optString("share").ifEmpty { null }).also { again += held.conv }
                    "stale_epoch" -> newer(held, result, open)?.also { again += held.conv } ?: held.also { wait += held.conv }
                    "commit_needed" -> held.also { wait += held.conv }
                    // One place sent on purpose stands, the host lets it no more, or too much was asked
                    else -> held
                }
            }
            return PlaceTurn(after, again, wait)
        }

        /**
         * Only forward: whoever was removed knows the bases of before, and a wrap of one, offered again, would have the
         * phone seal for them.
         */
        private fun newer(held: PlaceConv, result: JSONObject, open: (PlaceConv, Long, PlaceWrap) -> String?): PlaceConv? {
            val epoch = result.optLong("epoch", -1)
            if (epoch <= held.epoch) return null
            return result.optJSONArray("wraps")?.objects().orEmpty().firstNotNullOfOrNull { wrap ->
                val by = wrap.getJSONObject("by")
                open(held, epoch, PlaceWrap(by.getString("user"), by.getString("device"), wrap.getString("eph"), wrap.getString("box"), wrap.getString("sig")))
            }?.let { held.copy(epoch = epoch, base = it) }
        }
    }
}
