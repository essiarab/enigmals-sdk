package com.essiarab.enigmals.place

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.security.PublicKey

/** Why the phone was woken: somebody asked, or it is time for the regular place. */
enum class PlaceWhy(internal val wire: String) { ASK("ask"), BEAT("beat") }

/** Why the phone cannot say where it is. */
enum class PlaceTrouble(internal val wire: String) {
    /** The app may not know the place while it is closed. */
    DENIED("denied"),

    /** The phone's location is off. */
    OFF("off"),

    /** Allowed and on, and not found in time. */
    LOST("lost"),
}

/** What the app's finder found. */
sealed interface PlaceFound {
    data class At(val fix: PlaceFix) : PlaceFound
    data class Not(val trouble: PlaceTrouble) : PlaceFound
}

/** The service's answer to a post: its HTTP status (0: no connection) and its body. */
internal data class PlaceAnswer(val status: Int, val body: String)

/** The phone's two keys for places; neither leaves it. */
internal interface PlaceSigner {
    /** A text signed by `key` (P1363). */
    fun sign(text: String): ByteArray

    /** The secret `agree` shares with another key. */
    fun agree(other: PublicKey): ByteArray
}

internal interface PlaceBook {
    fun read(): PlaceState

    /** Changes what is kept, one at a time, and answers it as it is then. */
    fun change(how: (PlaceState) -> PlaceState): PlaceState
}

/** How a wake ended (the log's word; nothing is shown). */
internal enum class PlaceDone { NOTHING_HELD, TOO_SOON, GIVEN, TROUBLE, WAITS, NOT_TAKEN, OFFLINE, FORGOTTEN }

/**
 * One wake of a closed phone (docs/design/away-places.md 3 and 4): one fix, sealed for each conversation the page handed
 * over, one post; where the group moved on meanwhile the new base is taken from the answer and the same fix given again.
 * A few seconds at most, on the caller's thread, and never the page.
 */
internal class PlaceGiver(
    private val book: PlaceBook,
    private val keys: PlaceSigner,
    private val finder: (PlaceWhy) -> PlaceFound,
    private val door: (ByteArray, String) -> PlaceAnswer,
    private val now: () -> Long,
    private val pause: (Long) -> Unit,
    private val random: (Int) -> ByteArray,
    /** After each post of which the service took a place. */
    private val given: () -> Unit = {},
) {
    fun give(why: PlaceWhy, late: Boolean): PlaceDone {
        val held = book.read().held ?: return PlaceDone.NOTHING_HELD
        if (held.notAfter <= now()) return forget()
        var may = false
        book.change { state -> PlacePace.take(state.pace, now(), why == PlaceWhy.ASK)?.let { may = true; state.copy(pace = it) } ?: state }
        if (!may) return PlaceDone.TOO_SOON
        val foundAt = now()
        val found = finder(why)
        if (found !is PlaceFound.At || !found.fix.valid) {
            val trouble = (found as? PlaceFound.Not)?.trouble ?: PlaceTrouble.LOST
            val (n) = numbers(1)
            return ended(post(head(held, n, why, late).put("cannot", trouble.wire), n), emptyList()).let { if (it == PlaceDone.GIVEN) PlaceDone.TROUBLE else it }
        }
        return giveAll(found.fix, foundAt, why, late)
    }

    private fun giveAll(fix: PlaceFix, foundAt: Long, why: PlaceWhy, late: Boolean): PlaceDone {
        var left: List<String>? = null
        var done = PlaceDone.NOT_TAKEN
        val pauses = PAUSES_MS.iterator()
        repeat(POSTS) {
            // (Handed over anew, or forgotten, by the page meanwhile: what is held now counts)
            val held = book.read().held ?: return PlaceDone.FORGOTTEN
            val convs = held.convs.take(GIVES).filter { left?.contains(it.conv) != false }
            if (convs.isEmpty()) return done
            val numbers = numbers(convs.size + 1)
            val aged = fix.copy(ageMs = (fix.ageMs ?: 0.0) + (now() - foundAt).coerceAtLeast(0))
            val gives = convs.map { one -> PlaceGive(one.conv, if (one.share == null) "share" else "put", one.share ?: newShare(), one.epoch) }
            val sealed = JSONArray(convs.zip(gives).mapIndexed { index, (one, give) ->
                val bound = PlaceSeal.bound(held.tenant, one.conv, held.user, held.device, give.share, one.epoch)
                JSONObject().put("conv", give.conv).put("event", give.event).put("share", give.share).put("epoch", give.epoch)
                    .put("sealed", PlaceSeal.seal(PlaceSeal.unb64(one.base), bound, PlaceSeal.placeText(numbers[index], aged), random(NONCE), keys::sign))
            })
            val n = numbers.last()
            val answer = post(head(held, n, why, late).put("gives", sealed), n)
            var turn: PlaceTurn? = null
            done = ended(answer, gives) { turn = it }
            val next = turn ?: return done
            left = next.again + next.wait
            if (left.isEmpty()) return done
            if (next.wait.isNotEmpty()) {
                // Whoever wraps the base is asked right now: it is mostly there in seconds, and else the phone is woken again
                done = PlaceDone.WAITS
                pause(pauses.next())
            }
        }
        return done
    }

    private fun head(held: PlaceHeld, n: Long, why: PlaceWhy, late: Boolean): JSONObject {
        val post = JSONObject().put("v", 1).put("tenant", held.tenant).put("user", held.user).put("device", held.device).put("n", n).put("why", why.wire)
        return if (late) post.put("late", true) else post
    }

    private fun post(body: JSONObject, n: Long): PlaceAnswer {
        val bytes = body.toString().toByteArray(Charsets.UTF_8)
        return try {
            door(bytes, PlaceSeal.b64(keys.sign(PlaceSeal.postText(n, bytes))))
        } catch (e: IOException) {
            PlaceAnswer(0, "")
        }
    }

    /** What an answer changes of what is held, kept; [then] hears the turn where there may be another post. */
    private fun ended(answer: PlaceAnswer, gives: List<PlaceGive>, then: (PlaceTurn) -> Unit = {}): PlaceDone {
        val body = try {
            JSONObject(answer.body)
        } catch (e: JSONException) {
            null
        }
        val results = if (answer.status == 200) body?.optJSONArray("results")?.objects() else null
        // One place in one conversation is enough: the phone was heard
        val took = gives.isNotEmpty() && results?.any { it.optBoolean("ok") } == true
        var turn: PlaceTurn? = null
        val after = book.change { before ->
            val state = if (took) before.copy(given = now()) else before
            val held = state.held ?: return@change state
            val next = try {
                PlaceTurn.next(held.convs, gives, answer.status, body) { one, epoch, wrap -> base(held, one, epoch, wrap) }
            } catch (e: JSONException) {
                PlaceTurn(held.convs)
            }
            turn = next
            val refused = if (next.drop == PlaceTurn.Drop.REFUSED) state.refused + 1 else if (answer.status == 200) 0 else state.refused
            if (next.drop == PlaceTurn.Drop.NOW || refused >= PlaceTurn.REFUSALS) state.forgotten()
            else state.copy(held = held.copy(convs = next.convs), refused = refused)
        }
        if (took) given()
        if (after.held == null) return PlaceDone.FORGOTTEN
        if (answer.status == 200) turn?.let(then)
        return when {
            answer.status == 0 -> PlaceDone.OFFLINE
            results?.all { it.optBoolean("ok") } == true -> PlaceDone.GIVEN
            else -> PlaceDone.NOT_TAKEN
        }
    }

    /** The base in a wrap: only of a device the page handed over as one of that group's. */
    private fun base(held: PlaceHeld, one: PlaceConv, epoch: Long, wrap: PlaceWrap): String? {
        val by = one.devices.find { it.user == wrap.byUser && it.device == wrap.byDevice } ?: return null
        val info = PlaceSeal.wrapInfo(held.tenant, one.conv, epoch, held.device, by.user, by.device)
        return PlaceSeal.openWrap(info, wrap, by.key, keys::agree)?.let(PlaceSeal::b64)
    }

    /** The next numbers of this phone: above every one before, the page's too, kept before they are used. */
    private fun numbers(count: Int): List<Long> {
        var first = 0L
        book.change { state ->
            first = maxOf(now(), state.sent + 1)
            state.copy(sent = first + count - 1)
        }
        return List(count) { first + it }
    }

    private fun forget(): PlaceDone {
        book.change(PlaceState::forgotten)
        return PlaceDone.FORGOTTEN
    }

    private fun newShare(): String = random(SHARE).joinToString("") { "%02x".format(it) }

    companion object {
        private const val NONCE = 12
        private const val SHARE = 12

        /** The service takes this many places a post, and this many posts a minute of a phone. */
        const val GIVES = 4
        const val POSTS = 4
        val PAUSES_MS = listOf(3_000L, 5_000L, 8_000L, 0L)
    }
}
