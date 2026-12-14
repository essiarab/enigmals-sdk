package com.essiarab.enigmals.core

import org.json.JSONObject

/*
 * AI on the phone in the app's own two-person calls (docs/design/on-device-ai.md 5, 6, 10.3, 23):
 * who recognises whom, the lines on the call's own data channel, and the transcript's consent, by
 * the wire of contracts/fixtures/v2/ai. The models live in the optional module :enigmals-ai, which
 * gives [CallAiFactory] through the app's configuration (EnigmalsConfig.ai). Without it a call has no
 * captions and no transcript: nothing of a call's audio or text ever goes to a server from a kit that
 * has this code.
 */

/** The AI of one call, on this phone. Thread-safe: [audio] comes from the audio threads. */
interface CallAi {
    /** This phone's state for recognising [language] now: `ready`, `downloadable` or `off`. */
    fun captionState(language: String): String

    /** This phone translates [from] into [to] now. */
    fun canTranslate(from: String, to: String): Boolean

    /** The runner's name in `ai-usage`'s fixed list (contracts/fixtures/v2/ai/ai-usage.json `runner`). */
    val usageRunner: String get() = "none"

    /** Starts recognising a voice ([OWN], or the peer's id for what this phone hears) in [language]; null stops it. */
    fun caption(voice: String, language: String?)

    /** 16-bit little-endian PCM of a voice, `channels` interleaved at `rate` Hz (never blocks). */
    fun audio(voice: String, pcm: ByteArray, rate: Int, channels: Int)

    /** A line from [from] into [to]; `done` gets the translation, or null (on the engine's thread). */
    fun translate(text: String, from: String, to: String, done: (String?) -> Unit)

    /** This person keeps a transcript of the call, or stops (the recorder applies [CallConsent]). */
    fun keep(on: Boolean)

    /**
     * A final line to keep, already judged on the engine's thread ([CallConsent.mayKeep] for its
     * speaker when the speech began) and cleaned: the recorder writes it as given, never asks again.
     * [at]: when its speech began (a recogniser's), or when it arrived from another device.
     */
    fun record(speaker: String, name: String, text: String, lang: String, at: Long)

    /** A change of the call's consent, with the record as it stands after it (both immutable). */
    fun consentChanged(event: CallConsent.Event, record: List<CallConsent.Event>) = Unit

    /** The call ended: recognisers stop, the transcript is written and closed. */
    fun close()

    /** What the recognisers say; called on the engine's thread. */
    interface Listener {
        /** A line of [voice]: `final` lines replace the partial of the same id; [spokenAt] when its speech began, or null. */
        fun onLine(voice: String, id: String, text: String, final: Boolean, lang: String, spokenAt: Long?)

        /** A recogniser stopped by itself: `thermal`, `slow` or `failed`. */
        fun onStopped(voice: String, reason: String)

        /** The kept transcript could not be written (a save failed): said, never swallowed. */
        fun onTranscriptError(code: String) = Unit
    }

    companion object {
        /** The voice of this phone's microphone. */
        const val OWN = "own"
    }
}

/**
 * The call's AI of an app without :enigmals-ai: nothing is recognised, translated or kept, but the
 * person can still refuse captions of their voice, answer the other side's transcript question and
 * see who keeps one (the owner's answers 6 and 7; the iPhone kit does the same without its AI).
 */
object NoCallAi : CallAi {
    override fun captionState(language: String) = "off"
    override fun canTranslate(from: String, to: String) = false
    override fun caption(voice: String, language: String?) = Unit
    override fun audio(voice: String, pcm: ByteArray, rate: Int, channels: Int) = Unit
    override fun translate(text: String, from: String, to: String, done: (String?) -> Unit) = done(null)
    override fun keep(on: Boolean) = Unit
    override fun record(speaker: String, name: String, text: String, lang: String, at: Long) = Unit
    override fun close() = Unit
}

/** Opens a call's AI; `post` runs a task on the engine's thread. */
fun interface CallAiFactory {
    fun open(callId: String, me: String, consent: CallConsent, post: (Runnable) -> Unit, listener: CallAi.Listener): CallAi
}

/**
 * The messages of the call's data channel `<tenant>-data` (id 8; contracts/fixtures/v2/ai/
 * data-channel.json, the source of truth): JSON of at most [MAX_BYTES]. A hello `{ t: 'ai', v: 1,
 * lang, own, need, refused?, allow? }` and a line `{ t: 'caption', id, text, final, lang }`; anything
 * else, or a field of the wrong kind, is dropped.
 */
object AiWire {
    const val MAX_BYTES = 4096
    const val V = 1
    const val TEXT_CHARS = 500
    const val ID_CHARS = 40
    const val LANG_CHARS = 35

    /**
     * What a side can do and says: its language, whether it captions its own speech, whether it needs
     * the other's lines; its refusal of captions of its speech and its answer to the reader's
     * transcript (null: not answered; [hasAllow] false: an older kit's hello without the field).
     */
    data class Ai(val lang: String, val own: String, val need: Boolean, val refused: Boolean = false, val allow: Boolean? = null, val hasAllow: Boolean = false)

    /** A caption line of the sender's own speech. */
    data class Caption(val id: String, val text: String, val final: Boolean, val lang: String)

    fun ai(lang: String, own: String, need: Boolean, refused: Boolean, allow: Boolean?): String =
        JSONObject().put("t", "ai").put("v", V).put("lang", lang).put("own", own).put("need", need)
            .put("refused", refused).put("allow", allow ?: JSONObject.NULL).toString()

    fun caption(c: Caption): String {
        var text = c.text.take(TEXT_CHARS)
        fun json(t: String) = JSONObject().put("t", "caption").put("id", c.id.take(ID_CHARS)).put("text", t).put("final", c.final).put("lang", c.lang).toString()
        // Within the channel's limit whatever the script (a character is up to 4 bytes)
        while (json(text).toByteArray().size > MAX_BYTES) text = text.dropLast(maxOf(1, text.length / 8))
        return json(text)
    }

    /** One message read: an [Ai], a [Caption], or null for anything else (unknown, malformed, too long). */
    fun read(message: String): Any? {
        if (message.toByteArray().size > MAX_BYTES) return null
        val o = runCatching { JSONObject(message) }.getOrNull() ?: return null
        return when (o.opt("t")) {
            "ai" -> {
                if (o.opt("v") != V) return null
                val lang = o.opt("lang") as? String ?: return null
                val own = o.opt("own") as? String ?: return null
                val need = o.opt("need") as? Boolean ?: return null
                if (!lang(lang) || own !in STATES) return null
                val refused = when (val r = o.opt("refused")) {
                    null -> false
                    is Boolean -> r
                    else -> return null
                }
                val hasAllow = o.has("allow")
                val allow = when (val a = o.opt("allow")) {
                    null, JSONObject.NULL -> null
                    is Boolean -> a
                    else -> return null
                }
                Ai(lang, own, need, refused, allow, hasAllow)
            }
            "caption" -> {
                val id = o.opt("id") as? String ?: return null
                val text = o.opt("text") as? String ?: return null
                val final = o.opt("final") as? Boolean ?: return null
                val lang = o.opt("lang") as? String ?: return null
                if (id.isEmpty() || id.length > ID_CHARS || text.isBlank() || text.length > TEXT_CHARS || !lang(lang)) null else Caption(id, text, final, lang)
            }
            else -> null
        }
    }

    private fun lang(tag: String) = tag.length <= LANG_CHARS && LANG.matches(tag)

    /**
     * A line as the kit shows, sends and keeps it (the web's `cleanLine`, 23.5 #10): no control
     * character but tab and line feed, no bidirectional embedding, override or isolate (a line never
     * reads otherwise than it is), no lone surrogate, trimmed, at most [TEXT_CHARS] characters, never
     * cutting a pair.
     */
    fun clean(text: String): String {
        val out = UNWANTED.replace(text, "").trim()
        if (out.length <= TEXT_CHARS) return out
        val cut = out.substring(0, TEXT_CHARS)
        return if (cut.last().isHighSurrogate()) cut.dropLast(1) else cut
    }

    private val UNWANTED = Regex("[\\u0000-\\u0008\\u000b-\\u001f\\u007f-\\u009f\\u202a-\\u202e\\u2066-\\u2069]|[\\ud800-\\udbff](?![\\udc00-\\udfff])|(?<![\\ud800-\\udbff])[\\udc00-\\udfff]")

    val STATES = setOf("ready", "downloadable", "off")
    private val LANG = Regex("^[a-zA-Z]{2,8}(-[A-Za-z0-9]{1,8})*$")
}

/** The AI part of the call's state, for the call screen. */
data class AiCallState(
    /** The app has AI on the phone (:enigmals-ai). */
    val available: Boolean = false,
    /** Who recognises the other side for this phone's captions: `heard` (this phone), `own` (their phone), `off`. */
    val peerMode: String = "off",
    /** The other side's kit makes captions on its device (it said what it can on the data channel). */
    val peerOnDevice: Boolean = false,
    /** The language the other side announced (a BCP 47 tag), once it did. */
    val peerLanguage: String? = null,
    /** The other side refused captions of their speech (through the service or in their hello). */
    val peerRefused: Boolean = false,
    /** This person refused captions of their own speech. */
    val refusing: Boolean = false,
    /** Who keeps a transcript now: the peer's id, and [CallConsent.me] for this person. */
    val keptBy: Set<String> = emptySet(),
    /** The other side keeps a transcript and this person has not answered: the question is shown. */
    val asked: Boolean = false,
    /** This person's answer (null: none, which is no). */
    val myAnswer: Boolean? = null,
    /** The other side's answer to this person's transcript (null: none, which is no). */
    val peerAnswer: Boolean? = null,
    /** Why recognition stopped by itself: `thermal`, `slow`, `failed`; null while it runs or never ran. */
    val stopped: String? = null,
    /** Translation is on and this phone cannot translate the other side's language into this person's. */
    val translationOff: Boolean = false,
    /** The consent part runs (every call with a peer and an id, with or without :enigmals-ai). */
    val consent: Boolean = false,
    /** The kept transcript could not be written here (`failed`), or null. */
    val transcriptError: String? = null,
)

/**
 * The protocol of AI in a two-person call (5.1 to 5.5, 6.2, 6.3, 23.1, 23.5), apart from the engine
 * so that it is tested on its own; the same rules as the web kit's `call.ts`. The engine forwards the
 * data channel's messages, `call-ai` and `call-ai-consent`, and its captions' switches. Runs on the
 * engine's thread.
 *
 * - **This phone's captions of the other side**: heard first (this phone recognises what it plays,
 *   in the language the other side announced); else, when the other side said it can, its own lines
 *   over the data channel (`need`); else none, and the screen says so (`unsupported`).
 * - **This phone's own speech** is recognised when the other side needs its lines, or for this
 *   person's own transcript; never sent while this person refuses captions of their speech.
 * - **A transcript** holds the other side's lines only while their yes stood when the speech began.
 * - **The other side's data channel** spends a budget (a burst of [DATA_BURST], then
 *   [DATA_PER_SECOND] a second) before anything is worked out for a message.
 */
class CallAiPart(
    private val ai: CallAi,
    private val consent: CallConsent,
    private val peerId: String,
    private val peerName: () -> String,
    private val myLanguage: String,
    private val sendData: (String) -> Unit,
    private val emit: (String, JSONObject) -> Unit,
    private val callId: () -> String?,
    private val now: () -> Long,
    private val onState: (AiCallState) -> Unit,
    private val onLine: (CaptionLine) -> Unit,
    private val onTranslation: (id: String, translation: String) -> Unit,
    /** The call grew into a meeting (the counts' `kind`). */
    private val inMeeting: () -> Boolean = { false },
) {
    private var peerAi: AiWire.Ai? = null
    private var reading = false
    private var peerReading = false
    private var translating = false
    private var live = false
    private var ownOn = false
    private var heardOn = false
    private var sentHello: String? = null
    /** Why each recogniser stopped by itself, by voice; cleared when captions are turned on again. */
    private val stops = HashMap<String, String>()
    private val stopped: String? get() = stops.values.firstOrNull()
    private var mic = true
    private var transcriptError: String? = null
    private var mode = "off"
    private var translationOff = false
    private val budget = TokenBucket(DATA_BURST, DATA_PER_SECOND, now)

    init {
        // Each change of consent goes to the recorder with the record as it stands, both immutable
        consent.onEvent = { event -> ai.consentChanged(event, consent.record) }
    }

    /**
     * The call's captions switches as the engine has them; [mic]: this person's microphone is sent
     * (muted, their voice is never recognised, sent or kept, whatever the capture does).
     */
    fun captions(reading: Boolean, peerReading: Boolean, translating: Boolean, live: Boolean, mic: Boolean = true) {
        // Captions turned on again: a recogniser that stopped (heat, lag) may try again
        if (reading && !this.reading) stops.clear()
        this.mic = mic
        this.reading = reading
        this.peerReading = peerReading
        this.translating = translating
        this.live = live
        decide()
    }

    /** The data channel opened: say what this side can do. */
    fun dataOpen() = announce(force = true)

    fun onData(message: String) {
        // The budget first: a flood costs nothing but this count (the WebRTC thread counts too, before posting)
        val at = now()
        if (!budget.take()) return
        when (val m = AiWire.read(message)) {
            is AiWire.Ai -> {
                // A peer that announces "no linguistic content" is recorded as undetermined (23.6)
                peerAi = if (m.lang == CONSENT_LANG) m.copy(lang = "und") else m
                consent.hello(peerId, m.refused, m.allow, m.hasAllow)
                decide()
            }
            is AiWire.Caption -> if (mode == "own" && consent.mayCaption(peerId)) heardLine(m.id, m.text, m.final, m.lang, at)
        }
    }

    /** `call-ai` and `call-ai-consent` from the other side. */
    fun onEvent(event: String, data: JSONObject) {
        val feature = data.optString("feature")
        when (event) {
            "call-ai" -> if (feature == CallConsent.TRANSCRIPT && data.opt("on") is Boolean) consent.keeping(peerId, data.getBoolean("on"), now()) else return
            "call-ai-consent" -> {
                val allow = data.opt("allow") as? Boolean ?: return
                when (feature) {
                    CallConsent.TRANSCRIPT -> consent.answer(peerId, allow, now())
                    CallConsent.CAPTIONS -> consent.refuseCaptions(peerId, !allow, now())
                    else -> return
                }
            }
            else -> return
        }
        decide()
    }

    /** This person keeps a transcript of the call (on) or stops. */
    fun keep(on: Boolean) {
        if (consent.keepingMine == on) return
        consent.keeping(consent.me, on, now())
        ai.keep(on)
        tell("call-ai", JSONObject().put("feature", CallConsent.TRANSCRIPT).put("on", on))
        decide()
    }

    /** This person's answer to the other side's transcript. */
    fun answer(allow: Boolean) {
        consent.answer(consent.me, allow, now())
        tell("call-ai-consent", JSONObject().put("feature", CallConsent.TRANSCRIPT).put("allow", allow))
        decide()
    }

    /** This person refuses captions of their own speech (or takes it back). */
    fun refuseCaptions(refuse: Boolean) {
        consent.refuseCaptions(consent.me, refuse, now())
        tell("call-ai-consent", JSONObject().put("feature", CallConsent.CAPTIONS).put("allow", !refuse))
        decide()
    }

    /** The other side's window came back (`call-resync`, a rejoin): what it was told of this side's AI, again. */
    fun retell() {
        if (consent.keepingMine) tell("call-ai", JSONObject().put("feature", CallConsent.TRANSCRIPT).put("on", true))
        consent.answerOf(consent.me)?.let { tell("call-ai-consent", JSONObject().put("feature", CallConsent.TRANSCRIPT).put("allow", it)) }
        if (!consent.mayCaption(consent.me)) tell("call-ai-consent", JSONObject().put("feature", CallConsent.CAPTIONS).put("allow", false))
        announce(force = true)
    }

    /** A line a recogniser of this phone made; [spokenAt] when its speech began (null: never kept). */
    fun line(voice: String, id: String, raw: String, final: Boolean, lang: String, spokenAt: Long?) {
        val text = AiWire.clean(raw)
        if (text.isEmpty()) return
        if (voice == CallAi.OWN) {
            // Muted: nothing of this person's voice, whatever was on its way
            if (!mic) return
            // A refusal sends no line of this person's speech, not even one recognised for the transcript
            if (consent.mayCaption(consent.me) && peerAi?.need == true && peerReading) sendData(AiWire.caption(AiWire.Caption(id, text, final, lang)))
            if (final && reading) onLine(CaptionLine(mine = true, from = null, name = "", text = text, id = id, lang = lang))
            if (final) keep(consent.me, "", text, lang, spokenAt)
        } else if (voice == peerId && mode == "heard" && consent.mayCaption(peerId)) {
            heardLine(id, text, final, lang, spokenAt)
        }
    }

    /**
     * A line of the other side relayed by the service (`live-spoken-line`, an older build's): under the
     * same refusal, cleaning and consent as any (23.5 #15), judged by when it arrived.
     */
    fun relayedLine(raw: String): Boolean {
        val text = AiWire.clean(raw)
        if (text.isEmpty() || !consent.mayCaption(peerId)) return false
        heardLine("r-${now()}", text, true, peerAi?.lang ?: "und", now())
        return true
    }

    /** The recorder could not write the transcript: said on the screen, never swallowed. */
    fun transcriptFailed(code: String) {
        transcriptError = code
        decide()
    }

    /** Judged here, on the engine's thread, when the line arrives: kept only if its speaker's yes stood when it was spoken. */
    private fun keep(speaker: String, name: String, text: String, lang: String, spokenAt: Long?) {
        if (spokenAt == null || !consent.mayKeep(speaker, spokenAt)) return
        ai.record(speaker, name, text, if (lang == CONSENT_LANG) "und" else lang, spokenAt)
    }

    /** A recogniser stopped by itself. */
    fun stopped(voice: String, reason: String) {
        stops[if (voice == CallAi.OWN) CallAi.OWN else "heard"] = reason
        usage("stopped", voice, reason)
        // Its resources go now; captions turned on again start a new one
        if (voice == CallAi.OWN) {
            if (ownOn) ai.caption(CallAi.OWN, null)
            ownOn = false
        } else {
            if (heardOn) ai.caption(peerId, null)
            heardOn = false
        }
        decide()
    }

    /** The call ended. */
    fun close() {
        consent.onEvent = null
        if (ownOn) {
            ai.caption(CallAi.OWN, null)
            usage("finished", CallAi.OWN)
        }
        if (heardOn) {
            ai.caption(peerId, null)
            usage("finished", peerId)
        }
        ownOn = false
        heardOn = false
        ai.close()
    }

    private fun heardLine(id: String, raw: String, final: Boolean, lang: String, spokenAt: Long?) {
        // Every line of the other side is cleaned, whichever way it came (data channel, relay, this phone)
        val text = AiWire.clean(raw)
        if (!final || text.isEmpty()) return
        if (reading) {
            onLine(CaptionLine(mine = false, from = peerId, name = peerName(), text = text, id = id, lang = lang))
            if (translating && lang != myLanguage) {
                val can = ai.canTranslate(lang, myLanguage)
                if (can) ai.translate(text, lang, myLanguage) { t -> if (t != null) onTranslation(id, t) }
                if (translationOff == can) {
                    translationOff = !can
                    decide()
                }
            }
        }
        keep(peerId, peerName(), text, lang, spokenAt)
    }

    /** Works out who recognises whom now, starts and stops the recognisers, and tells the other side. */
    private fun decide() {
        val peerLang = peerAi?.lang
        val keepingTheirs = consent.keepingMine && consent.answerOf(peerId) == true
        val wantPeer = live && consent.mayCaption(peerId) && (reading || keepingTheirs)
        val canHear = "heard" !in stops && peerLang != null && ai.captionState(peerLang) == "ready"
        mode = when {
            !wantPeer -> "off"
            canHear -> "heard"
            peerAi?.own == "ready" -> "own"
            else -> "off"
        }
        val hear = mode == "heard"
        if (hear != heardOn) {
            ai.caption(peerId, if (hear) peerLang else null)
            heardOn = hear
            usage(if (hear) "started" else "finished", peerId)
        }
        val wantOwn = live && mic && CallAi.OWN !in stops && ownState() == "ready" &&
            ((peerAi?.need == true && peerReading && consent.mayCaption(consent.me)) || consent.keepingMine)
        if (wantOwn != ownOn) {
            ai.caption(CallAi.OWN, if (wantOwn) myLanguage else null)
            ownOn = wantOwn
            usage(if (wantOwn) "started" else "finished", CallAi.OWN)
        }
        announce(force = false)
        onState(
            AiCallState(
                available = ai !== NoCallAi,
                peerMode = mode,
                peerOnDevice = peerAi != null,
                peerLanguage = peerLang,
                peerRefused = !consent.mayCaption(peerId),
                refusing = !consent.mayCaption(consent.me),
                keptBy = consent.keptBy,
                asked = consent.askedOfMe,
                myAnswer = consent.answerOf(consent.me),
                peerAnswer = consent.answerOf(peerId),
                stopped = stopped,
                translationOff = translating && translationOff,
                consent = true,
                transcriptError = transcriptError,
            ),
        )
    }

    private fun ownState(): String = ai.captionState(myLanguage)

    /** The hello: at the channel's opening and whenever what it says changes (a send that reached nobody is said again then). */
    private fun announce(force: Boolean) {
        val refusing = !consent.mayCaption(consent.me)
        val hello = AiWire.ai(myLanguage, if (CallAi.OWN !in stops && !refusing) ownState() else "off", mode == "own", refusing, consent.answerOf(consent.me))
        if (!force && hello == sentHello) return
        sentHello = hello
        sendData(hello)
    }

    /** One `ai-usage` use of captions (16): fixed labels only, the language as one of six or `other`. */
    private fun usage(event: String, voice: String, reason: String? = null) {
        val lang = if (voice == CallAi.OWN) myLanguage else peerAi?.lang ?: return
        val primary = lang.substringBefore('-').lowercase()
        val data = JSONObject().put("capability", "captions").put("platform", "android").put("runner", ai.usageRunner)
            .put("kind", if (inMeeting()) "meeting" else "pair").put("event", event)
            .put("lang", if (primary in USAGE_LANGS) primary else "other")
        if (reason != null && reason in USAGE_REASONS) data.put("reason", reason)
        emit("ai-usage", data)
    }

    private fun tell(event: String, data: JSONObject) {
        callId()?.let { data.put("callId", it) }
        emit(event, data.put("to", peerId))
    }

    companion object {
        /** A consent line's language, never a peer's announced one (23.6). */
        const val CONSENT_LANG = "zxx"
        const val DATA_BURST = 40
        const val DATA_PER_SECOND = 20
        private val USAGE_LANGS = setOf("en", "de", "fr", "nl", "fi", "ar")
        private val USAGE_REASONS = setOf("no-runner", "language", "device", "storage", "os-setting", "policy", "background", "thermal", "slow", "failed", "refused")
    }
}

/**
 * A budget of messages: a burst, then a rate a second (the data channel's 23.5 #10, counted on the
 * WebRTC thread before anything is posted, and again on the engine's). Thread-safe.
 */
class TokenBucket(private val burst: Int, private val perSecond: Int, private val now: () -> Long) {
    private var tokens = burst.toDouble()
    private var at = now()

    @Synchronized
    fun take(): Boolean {
        val t = now()
        tokens = minOf(burst.toDouble(), tokens + (t - at).coerceAtLeast(0) / 1000.0 * perSecond)
        at = t
        if (tokens < 1) return false
        tokens -= 1
        return true
    }
}
