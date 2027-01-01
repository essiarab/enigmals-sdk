package com.essiarab.enigmals.core

/**
 * The keys this phone relied on for the calls it took, as marks for the page this app opens (docs/design/key-log.md 5.6):
 * the page holds them against the keys it checked, and warns its person where a service showed the app another one. The
 * text goes in an address, which a browser may keep, so it names nobody: `who` and `mark` are hashes made with this
 * phone's call key. The page's half is web/keys/engine/identity/callPins.js; the shared example is
 * contracts/fixtures/e2ee/call-pins.json.
 */
internal object CallPinMarks {
    /** People in one text for each person signed in: the newest, and as many of the others in turn. */
    private const val EACH = 10

    /** Persons signed in on this phone, the last ones first. */
    private const val PERSONS = 2

    /**
     * `<who of the person>,<who>.<generation>.<mark>…`, a `;` between two persons; null where nothing is pinned.
     * [turn] picks which of the older ones go along: another number, others.
     */
    fun text(key: String, pins: List<Pair<String, KeyPin>>, turn: Long): String? =
        pins.groupBy({ it.first.substringBefore('|') }, { it.first.substringAfter('|') to it.second }).entries.toList().takeLast(PERSONS).asReversed()
            .joinToString(";") { (me, people) -> (listOf(who(key, me)) + picked(people, turn).map { (user, pin) -> "${who(key, user)}.${pin.gen}.${mark(key, user, pin)}" }).joinToString(",") }
            .ifEmpty { null }

    private fun <T> picked(all: List<T>, turn: Long): List<T> {
        val older = all.dropLast(EACH)
        val from = if (older.isEmpty()) 0 else (turn % older.size * EACH % older.size).toInt()
        return all.takeLast(EACH) + (older.drop(from) + older.take(from)).take(EACH)
    }

    fun who(key: String, user: String): String = SignedTexts.short("comms-callpin-who.v1|$key|$user", 8)

    fun mark(key: String, user: String, pin: KeyPin): String = SignedTexts.short("comms-callpin-key.v1|$key|$user|${pin.gen}|${pin.ak}", 16)
}
