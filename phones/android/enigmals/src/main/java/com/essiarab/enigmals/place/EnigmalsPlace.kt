package com.essiarab.enigmals.place

import android.content.Context
import android.os.Build
import android.util.Log
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.PushStore
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.SecureRandom

/** The app's own way to find the phone. Called on a worker thread, with the app closed. */
interface PlaceFinder {
    /** Why the app may not find the phone while it is closed ("Allow all the time" not given, location off), or null: it may. */
    fun trouble(context: Context): PlaceTrouble?

    /**
     * Where the phone is now: one fix, [limitMs] at most (an ask: as good as it gets; a beat: about 100 m will do). A fix
     * under a minute old will do for either, with its true age.
     */
    fun find(context: Context, why: PlaceWhy, limitMs: Long): PlaceFound
}

/** What an app gives to have a person's place given while it is closed (EnigmalsConfig.place; docs/design/away-places.md). */
class PlaceConfig(
    val finder: PlaceFinder,
    /** Where the service takes such a place (`POST`): the messaging service's door. Null: `/api/msg/v1/places` at the configuration's `restBase`. */
    val door: String? = null,
    /** What its keys and files are called. Never changed once an app has shipped with it. */
    val name: String = "enigmals-place",
    /** The job's id, another than those the app gives its own jobs. */
    val workId: Int = 0x504C4143,
    /**
     * Called on the worker's thread after a post of which the service took a place ([EnigmalsPlace.last] says when): what
     * the app shows of it on the phone itself. Never for a refusal; what it throws is logged and changes nothing.
     */
    val given: ((Context) -> Unit)? = null,
)

/** Why the page's bridge gets no keys: its `code` is what the web kit says (`LocationState.away.error`). */
class PlaceException(val code: String) : Exception(code)

/**
 * A place given while the app is closed: what the app's bridge to its page calls (the web kit's `LocationPort.away`), and
 * what a push starts. The page certifies the phone's keys and hands over what a place is sealed with; from then on
 * the kit gives one when the service wakes it, by itself, and never starts the page. On a worker thread.
 */
object EnigmalsPlace {
    /** The kind of the push that wakes it (the service's WAKE_KIND). */
    const val PUSH_KIND = "enigmals-place"
    private const val PATH = "/api/msg/v1/places"
    private const val ASK_MS = 15_000L
    private const val BEAT_MS = 10_000L
    private const val TIMEOUT_MS = 8000
    private const val MOST_ANSWER = 64 * 1024
    private val random = SecureRandom()

    @Volatile
    private var kept: Pair<PlaceStore, PlaceKeys>? = null

    private fun config(context: Context): PlaceConfig? = Enigmals.config(context).place

    private fun parts(context: Context, config: PlaceConfig): Pair<PlaceStore, PlaceKeys> = kept ?: synchronized(this) {
        kept ?: context.applicationContext.noBackupFilesDir.let { PlaceStore(config.name, it) to PlaceKeys(config.name, it) }.also { kept = it }
    }

    // ---- the bridge ----

    /** `keys()`: the public halves, the push address, the app's version and the last number given. Throws [PlaceException]. */
    @JvmStatic
    fun keys(context: Context): JSONObject {
        val config = config(context) ?: throw PlaceException("unavailable")
        config.finder.trouble(context)?.let { throw PlaceException(it.wire) }
        val token = PushStore.token(context) ?: throw PlaceException("unavailable")
        val (store, keys) = parts(context, config)
        val (key, agree) = keys.publicKeys()
        return JSONObject().put("key", key).put("agree", agree).put("push", JSONObject().put("kind", "fcm").put("token", token))
            .put("platform", "android").put("app", version(context)).put("sent", store.read().sent)
    }

    /** `hold(material)`: what places are sealed with from now on, in place of what was held. */
    @JvmStatic
    fun hold(context: Context, material: JSONObject) {
        val config = config(context) ?: throw PlaceException("unavailable")
        val held = try {
            PlaceHeld.of(material)
        } catch (e: JSONException) {
            throw PlaceException("invalid")
        } catch (e: IllegalArgumentException) {
            throw PlaceException("invalid")
        }
        parts(context, config).first.change { it.copy(held = held, sent = maxOf(it.sent, material.optLong("sent")), refused = 0) }
    }

    /** `drop()`: nothing is held any more, and its keys are gone. Also what an app calls as its person signs out. */
    @JvmStatic
    fun drop(context: Context) {
        val config = config(context) ?: return
        val (store, keys) = parts(context, config)
        store.change(PlaceState::forgotten)
        keys.forget()
    }

    /** Whether the page handed over what a place is sealed with. */
    @JvmStatic
    fun holds(context: Context): Boolean = config(context)?.let { parts(context, it).first.read().held } != null

    /** When the service last took a place given here, with the app closed (ms since 1970); null: never yet. Outlives [drop]. */
    @JvmStatic
    fun last(context: Context): Long? = config(context)?.let { parts(context, it).first.read().given }

    // ---- the push ----

    /** false: not a push for a place. [late]: FCM held it back (its priority is under the one it was sent with). */
    internal fun onPush(context: Context, data: Map<String, String>, late: Boolean): Boolean {
        if (data["kind"] != PUSH_KIND) return false
        val config = config(context) ?: return true
        if (!PlaceWork.onScreen()) PlaceWork.start(context.applicationContext, config.workId, if (data["why"] == PlaceWhy.BEAT.wire) PlaceWhy.BEAT else PlaceWhy.ASK, late)
        return true
    }

    internal fun give(context: Context, why: PlaceWhy, late: Boolean): PlaceDone {
        val config = config(context) ?: return PlaceDone.NOTHING_HELD
        val (store, keys) = parts(context, config)
        val url = config.door ?: (Enigmals.config(context).service.restBase + PATH)
        return PlaceGiver(
            store, keys,
            finder = { config.finder.trouble(context)?.let(PlaceFound::Not) ?: config.finder.find(context, it, if (it == PlaceWhy.ASK) ASK_MS else BEAT_MS) },
            door = { body, sig -> post(url, body, sig) },
            now = System::currentTimeMillis, pause = Thread::sleep, random = { size -> ByteArray(size).also(random::nextBytes) },
            given = { told(context, config)?.let { Log.w("EnigmaLS", "place: the app's given threw ${it.javaClass.simpleName}") } },
        ).give(why, late)
    }

    /** The app hears of it, and whatever it does with that, the wake goes on: what it threw, or null. */
    internal fun told(context: Context, config: PlaceConfig): Exception? = try {
        config.given?.invoke(context)
        null
    } catch (e: Exception) {
        e
    }

    /** One post over HTTPS: no redirect followed, no cookie, no cache; of the answer 64 KB at most. */
    @Throws(IOException::class)
    internal fun post(url: String, body: ByteArray, sig: String): PlaceAnswer {
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("x-place-sig", sig)
            connection.outputStream.use { it.write(body) }
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            return PlaceAnswer(status, stream?.use { it.readAtMost(MOST_ANSWER) }.orEmpty())
        } finally {
            connection.disconnect()
        }
    }

    private fun java.io.InputStream.readAtMost(most: Int): String {
        val out = java.io.ByteArrayOutputStream()
        val part = ByteArray(8192)
        while (out.size() < most) {
            val size = read(part, 0, minOf(part.size, most - out.size()))
            if (size < 0) break
            out.write(part, 0, size)
        }
        return out.toString("UTF-8")
    }

    private fun version(context: Context): String {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        @Suppress("DEPRECATION")
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
        return "${info.versionName} ($code)".take(40)
    }
}
