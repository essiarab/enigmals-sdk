package com.essiarab.enigmals.core

/**
 * Who may be captioned and whose words a kept transcript may hold, in one call
 * (docs/design/on-device-ai.md 6, 23.5 and 23.6, with the owner's answers 6 and 7 of 13 December
 * 2026), by the same rules as the web kit's `call.ts`:
 *
 * - **Captions** are allowed until refused (answer 6). A refusal counts from either channel: the
 *   service's `call-ai-consent { feature: 'captions', allow: false }` or the person's hello
 *   (`refused: true`); the stricter holds.
 * - **A transcript** holds a person's words only while that person's yes stands, asked of every
 *   person in every call (answer 7). No answer is no. A yes is the latest answer relayed by the
 *   service before the speech began, and only while the person's hello does not say otherwise (its
 *   `allow` false, or null: not answered on this link). One's own words are in one's own transcript.
 * - **The record** (who keeps, who answered what, who refused, when) has only real changes (the same
 *   answer said again is none, 23.6 N2) and at most [MAX_ENTRIES] entries, each person's first and
 *   last always among them. Each change is told to [onEvent] (the recorder writes it as a consent
 *   line).
 *
 * Pure; the call engine feeds it what the wire said. An honest client's rule (6.2).
 */
class CallConsent(val me: String) {
    /** One change, in the web kit's words: `keeps`, `stops`, `allowed`, `denied`, `refused-captions`, `allowed-captions`. */
    data class Event(val person: String, val feature: String, val what: String, val at: Long)

    /** Told of each change as it happens (on the engine's thread). */
    var onEvent: ((Event) -> Unit)? = null

    private val keepers = LinkedHashSet<String>()
    private val answers = HashMap<String, MutableList<Pair<Long, Boolean>>>()
    private val refused = HashSet<String>()

    /** A person's hello: their refusal, and their answer said on the data channel (null: not answered; absent: an older kit's hello). */
    private class Hello(val refused: Boolean, val allow: Boolean?, val hasAllow: Boolean)

    private val hellos = HashMap<String, Hello>()
    private val events = ArrayList<Event>()

    /** [person] (or [me]) keeps a transcript, or stops. */
    fun keeping(person: String, on: Boolean, at: Long) {
        if ((person in keepers) == on) return
        if (on) keepers.add(person) else keepers.remove(person)
        note(Event(person, TRANSCRIPT, if (on) "keeps" else "stops", at))
    }

    /** [person]'s answer to the call's transcripts, relayed by the service (or this person's own). */
    fun answer(person: String, allow: Boolean, at: Long) {
        val said = answers.getOrPut(person) { ArrayList() }
        if (said.lastOrNull()?.second == allow) return
        said.add(at to allow)
        while (said.size > MAX_ANSWERS) said.removeAt(0)
        note(Event(person, TRANSCRIPT, if (allow) "allowed" else "denied", at))
    }

    /** [person] refused captions of their own speech through the service, or took it back. */
    fun refuseCaptions(person: String, refusing: Boolean, at: Long) {
        if ((person in refused) == refusing) return
        if (refusing) refused.add(person) else refused.remove(person)
        note(Event(person, CAPTIONS, if (refusing) "refused-captions" else "allowed-captions", at))
    }

    /** What [person]'s hello said: its refusal and its answer (`hasAllow` false: an older kit's hello without one). */
    fun hello(person: String, refusing: Boolean, allow: Boolean?, hasAllow: Boolean) {
        hellos[person] = Hello(refusing, allow, hasAllow)
    }

    /** Who keeps a transcript now (the standing mark every screen shows). */
    val keptBy: Set<String> get() = keepers.toSet()

    /** This person keeps one. */
    val keepingMine: Boolean get() = me in keepers

    /**
     * [person]'s answer at [at] (the latest relayed before it; null: none yet), with their hello not
     * saying otherwise now. This person's own answer is theirs alone.
     */
    fun answerOf(person: String, at: Long = Long.MAX_VALUE): Boolean? {
        val said = answers[person]?.lastOrNull { it.first <= at } ?: return null
        if (person == me) return said.second
        val hello = hellos[person]
        val contradicted = hello != null && hello.hasAllow && hello.allow != true
        return said.second && !contradicted
    }

    /** Someone else keeps a transcript and this person has not answered: the question is shown. */
    val askedOfMe: Boolean get() = keepers.any { it != me } && answers[me].isNullOrEmpty()

    /** [speaker]'s speech may be captioned (by anyone's device): refused by neither channel. */
    fun mayCaption(speaker: String): Boolean = speaker !in refused && hellos[speaker]?.refused != true

    /** A line of [speaker] whose speech began at [at] may be written into this person's transcript. */
    fun mayKeep(speaker: String, at: Long = Long.MAX_VALUE): Boolean =
        me in keepers && (speaker == me || answerOf(speaker, at) == true)

    /** The record, oldest first. */
    val record: List<Event> get() = events.toList()

    private fun note(event: Event) {
        events.add(event)
        while (events.size > MAX_ENTRIES) {
            // Past its size, the entries that are neither a person's first nor their last go first, oldest first
            val drop = events.indices.firstOrNull { i ->
                val who = events[i].person
                events.indexOfFirst { it.person == who } != i && events.indexOfLast { it.person == who } != i
            } ?: 0
            events.removeAt(drop)
        }
        onEvent?.invoke(event)
    }

    companion object {
        const val TRANSCRIPT = "transcript"
        const val CAPTIONS = "captions"

        /** The record's entries at most (the web's `MAX_CONSENT_ENTRIES`). */
        const val MAX_ENTRIES = 60

        /** A person's relayed answers kept with their times. */
        const val MAX_ANSWERS = 20
    }
}
