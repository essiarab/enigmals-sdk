package com.essiarab.enigmals.core

import org.json.JSONObject

/*
 * The values of call protocol 2 that are a host's own (docs/design/protocol-v2.md 2, shared/values.js):
 * a call's context, a locator, the relay's time limit, a standing notice, and what the app is asked to
 * open. The kit reads none of them for meaning: it checks their shape, keeps them and hands them back.
 * The iPhone kit's HostValues.swift says the same.
 */

/**
 * The relay's time limit of a call, the host's numbers (`relayLimit`): warned at [warnS] (0: no
 * warning), ended at [limitS], both counted on a relayed path only.
 */
data class RelayLimit(val warnS: Int, val limitS: Int) {
    companion object {
        const val MIN_S = 60
        const val MAX_S = 86_400

        /** `{ warnS, limitS }` of whole seconds within the bounds, or null (none, `null`, or not one). */
        fun of(value: Any?): RelayLimit? {
            val json = value as? JSONObject ?: return null
            val warn = whole(json.opt("warnS")) ?: return null
            val limit = whole(json.opt("limitS")) ?: return null
            return if (limit in MIN_S..MAX_S && warn in 0..limit) RelayLimit(warn, limit) else null
        }

        private fun whole(value: Any?): Int? {
            val number = (value as? Number)?.toDouble() ?: return null
            return if (number == Math.rint(number) && kotlin.math.abs(number) <= MAX_S) number.toInt() else null
        }
    }
}

/** A call's context: the host's own flat object, opaque to the kit, given back as the host checked it. */
object CallContexts {
    const val MAX_ENTRIES = 8
    const val MAX_VALUE = 200
    const val MAX_BYTES = 512
    private val NAME = Regex("^[A-Za-z][A-Za-z0-9_]{0,31}$")

    /**
     * The context itself when it is one (at most 8 names of a letter and up to 31 letters, digits or
     * `_`, each a string of at most 200 characters or null, at most 512 bytes as JSON), else null.
     */
    fun of(value: Any?): JSONObject? {
        val json = value as? JSONObject ?: return null
        val names = json.keys().asSequence().toList()
        if (names.size > MAX_ENTRIES) return null
        val fits = names.all { name ->
            val item = json.opt(name)
            NAME.matches(name) && (item == JSONObject.NULL || (item is String && item.length <= MAX_VALUE))
        }
        return json.takeIf { fits && it.toString().toByteArray(Charsets.UTF_8).size <= MAX_BYTES }
    }
}

/**
 * A host's locator: a path of its site, a deep link, a screen's name. 1 to 500 characters with no
 * control character; the kit hands it to its app unchanged and makes none.
 */
object Locators {
    const val MAX = 500

    @JvmStatic
    fun of(text: String?): String? = text?.takeIf { it.length in 1..MAX && it.none { c -> Character.isISOControl(c) } }
}

/**
 * What the kit asks its app to open (call-protocol.md section 6, `open(target)`): the app decides where
 * each is. The kit makes no path.
 */
sealed interface OpenTarget {
    /** The conversation of the call, by the host's locator; null: the host gave none, the app chooses. */
    data class Conversation(val locator: String?) : OpenTarget

    /** The meeting a call grew into, by its id. */
    data class Meeting(val callId: String) : OpenTarget

    /** The call, by the other person's id (no locator was given). */
    data class Call(val peerId: String) : OpenTarget

    /** The call handed to the app's page with its Add someone open, continued with this media. */
    data class AddSomeone(val locator: String?, val peerId: String, val media: Media) : OpenTarget
}

/** A standing notice of the host's about the other side (`call-notice`, `call-state`'s `notices`). */
object StandingNotices {
    /** The one code the protocol words itself: the kit's own sentence, in its six languages. */
    const val ASSISTANT = "assistant"

    /** At most this many at once. */
    const val MAX = 4
    const val MAX_TEXT = 200
    private val CODE = Regex("^[a-z0-9-]{1,40}$")

    /**
     * The notice of `{ from, code, text? }`, or null: a code of the wrong shape, or one the protocol
     * does not word that comes without its text. The text is kept as plain text.
     */
    fun read(from: String?, code: String?, text: String?): Notice.Standing? {
        if (from.isNullOrEmpty() || code == null || !CODE.matches(code)) return null
        val plain = text?.filterNot { Character.isISOControl(it) || Character.getType(it) == Character.FORMAT.toInt() }?.trim()
            ?.takeIf { it.isNotEmpty() }?.take(MAX_TEXT)
        if (code != ASSISTANT && plain == null) return null
        return Notice.Standing(from, code, plain)
    }
}
