package com.essiarab.enigmals.core

import org.json.JSONException
import org.json.JSONObject

/**
 * The pins in one small file ([load], [save]: the phone's sealed one, service/CallPins.kt), a line a person. What cannot
 * be read as pins is started anew: the next key seen is then trusted as the first one was. [load] answers null where
 * nothing is kept, and throws [PinsAway] where something is that cannot be opened now: that is not started anew, nor
 * written over. Called on the keys' own thread.
 */
internal class KeyPins(private val load: () -> ByteArray?, private val save: (ByteArray) -> Unit) : PinStore {
    private var kept: LinkedHashMap<String, KeyPin>? = null

    private fun all(): LinkedHashMap<String, KeyPin> = kept ?: read().also { kept = it }

    private fun read(): LinkedHashMap<String, KeyPin> = LinkedHashMap<String, KeyPin>().also { pins ->
        val text = load()?.toString(Charsets.UTF_8) ?: return@also
        for (line in text.lineSequence().filter { it.isNotEmpty() }) {
            try {
                val pin = JSONObject(line)
                pins[pin.getString("of")] = KeyPin(pin.getString("ak"), pin.getLong("gen"), pin.getLong("rev"), pin.getString("head"), pin.optBoolean("changed"))
            } catch (e: JSONException) {
                // Not a pin of this kit's: left out
                continue
            }
        }
    }

    /** All of them, `<me>|<user>` and the pin, the first ones first; [PinsAway] as [get]. */
    fun every(): List<Pair<String, KeyPin>> = all().toList()

    override fun get(me: String, user: String): KeyPin? = all()["$me|$user"]

    override fun put(me: String, user: String, pin: KeyPin): Boolean {
        val pins = all()
        if ("$me|$user" !in pins && pins.size >= MAX) return false
        pins["$me|$user"] = pin
        save(pins.entries.joinToString("\n") { (of, one) ->
            JSONObject().put("of", of).put("ak", one.ak).put("gen", one.gen).put("rev", one.rev).put("head", one.head).put("changed", one.changed).toString()
        }.toByteArray(Charsets.UTF_8))
        return true
    }

    companion object {
        const val MAX = 1_000
    }
}
