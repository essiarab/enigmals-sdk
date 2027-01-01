package com.essiarab.enigmals.service

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import androidx.annotation.RequiresApi
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.EnigmalsConfig
import com.essiarab.enigmals.JsonPost
import com.essiarab.enigmals.PushStore
import com.essiarab.enigmals.core.CallEngine
import com.essiarab.enigmals.core.CallKeys
import com.essiarab.enigmals.core.CallEngineApi
import com.essiarab.enigmals.core.CaptionFeed
import com.essiarab.enigmals.core.CodecProfile
import com.essiarab.enigmals.core.EndReason
import com.essiarab.enigmals.core.EngineConfig
import com.essiarab.enigmals.core.EngineEvent
import com.essiarab.enigmals.core.Locators
import com.essiarab.enigmals.core.Media
import com.essiarab.enigmals.core.NativeSession
import com.essiarab.enigmals.core.Notice
import com.essiarab.enigmals.core.OpenTarget
import com.essiarab.enigmals.core.Peer
import com.essiarab.enigmals.core.Phase
import com.essiarab.enigmals.core.RecentsEntry
import com.essiarab.enigmals.core.Route
import com.essiarab.enigmals.core.SessionAnswer
import com.essiarab.enigmals.core.SessionOutcome
import com.essiarab.enigmals.core.SessionRenewal
import com.essiarab.enigmals.core.SocketIoClient
import com.essiarab.enigmals.core.SpeechApi
import com.essiarab.enigmals.service.CallMedia
import com.essiarab.enigmals.service.Codecs
import com.essiarab.enigmals.service.EngineHandle
import com.essiarab.enigmals.service.ForegroundTypes
import com.essiarab.enigmals.service.HandlerClock
import com.essiarab.enigmals.ring.CallInvite
import com.essiarab.enigmals.ring.CallNotifications
import com.essiarab.enigmals.R
import java.util.concurrent.Executor
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.android.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import org.json.JSONObject

/**
 * The call in the app (docs/design/app-shell-calls.md; docs/android.md "Calls in the app"): a
 * foreground service of type `phoneCall` from the ring (MANAGE_OWN_CALLS), with `microphone` and
 * `camera` added only while the call screen is visible (Android 14 refuses them from the
 * background) and `mediaProjection` only after the person's consent to a share. It runs one call at
 * a time: the session (NativeSession, signed by DeviceKey), the socket (SocketIoClient), the media
 * (CallMedia on WebRTC), the system's call (TelecomCall), the notifications (CallNotices), and the
 * engine (CallEngine) on one thread of its own. The call screen (calls/ui/CallActivity) reads
 * [engine]; a failure before the ring falls back to the web call, as builds before it did.
 */
class CallService : Service() {
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler
    private lateinit var scope: CoroutineScope
    private lateinit var http: OkHttpClient

    /** Signing and checking a call's keys, off the call's own thread (the Keystore may take its time); what comes after the service's end is dropped. */
    private val keysThread = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, LinkedBlockingQueue(), ThreadPoolExecutor.DiscardPolicy())
    private val pins by lazy { CallPins.of(this, kitConfig.ids.keyAlias) }
    private var call: Run? = null
    /** The foreground types held (ForegroundTypes): set from the main thread and the call's. */
    @Volatile
    private var types = 0
    private var network: ConnectivityManager.NetworkCallback? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("enigmals-call").apply { start() }
        handler = Handler(thread.looper)
        scope = CoroutineScope(SupervisorJob() + handler.asCoroutineDispatcher())
        http = OkHttpClient.Builder()
            .followRedirects(false)
            .followSslRedirects(false)
            .connectTimeout(TIMEOUT_S, TimeUnit.SECONDS)
            .readTimeout(TIMEOUT_S, TimeUnit.SECONDS)
            .writeTimeout(TIMEOUT_S, TimeUnit.SECONDS)
            .build()
        watchNetwork()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // The promise of startForegroundService is kept at once, whatever the intent says
        foreground(intent)
        // Android 7 never starts it (available()); should anything else, it ends at once
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            stopForegroundAndSelf()
            return START_NOT_STICKY
        }
        handler.post { act(intent) }
        return START_NOT_STICKY
    }

    private fun foreground(intent: Intent?) {
        val notification = when (intent?.action) {
            ACTION_RING -> CallNotifications.ringOf(intent, System.currentTimeMillis())?.let { CallNotices.incoming(this, it.callId, it.name, it.video) }
            else -> null
        } ?: (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) call?.notification() else null) ?: CallNotices.connecting(this)
        val sharing = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && call?.sharing() == true
        promote(notification, ForegroundTypes.next(types, screenLive = false, mic = false, camera = false, sharing = sharing))
    }

    /**
     * Takes the foreground with these types; a type Android refuses now is left out
     * (ForegroundTypes.fallbacks), and a refusal is logged, never thrown: it would end the call.
     */
    private fun promote(notification: Notification, wanted: Int) {
        val all = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) wanted else 0
        for (candidate in ForegroundTypes.fallbacks(all)) {
            try {
                ServiceCompat.startForeground(this, CallNotices.ID, notification, candidate)
                types = candidate
                return
            } catch (e: RuntimeException) {
                // ForegroundServiceTypeException / SecurityException: the type, not who asked
                android.util.Log.w(TAG, "foreground types $candidate refused: ${e.javaClass.simpleName}")
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun act(intent: Intent?) {
        when (intent?.action) {
            ACTION_RING -> CallNotifications.ringOf(intent, System.currentTimeMillis())?.let { ring(it) } ?: finishIfIdle()
            ACTION_RING_ENDED -> intent.getStringExtra(EXTRA_CALL_ID)?.let { id -> call?.ringEnded(id) }
            ACTION_START -> intent.getStringExtra(EXTRA_CODE)?.let { outgoing(NativeSession.Kind.CODE, it, null, Locators.of(intent.getStringExtra(EXTRA_PATH))) } ?: finishIfIdle()
            ACTION_CALL_BACK -> intent.getStringExtra(EXTRA_HANDLE)?.let {
                outgoing(NativeSession.Kind.HANDLE, it, Media.of(intent.getStringExtra(EXTRA_MEDIA)), null)
            } ?: finishIfIdle()
            ACTION_DECLINE -> call?.handle?.decline()
            ACTION_HANG_UP -> call?.handle?.hangUp()
            ACTION_CONSENT -> {
                val data = intentData(intent)
                if (data != null) call?.share(data)
            }
            ACTION_SHOWN -> {
                shown = intent.getBooleanExtra(EXTRA_SHOWN, false)
                call?.screenChanged()
            }
            else -> finishIfIdle()
        }
    }

    @Suppress("DEPRECATION")
    private fun intentData(intent: Intent): Intent? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) intent.getParcelableExtra(EXTRA_CONSENT, Intent::class.java) else intent.getParcelableExtra(EXTRA_CONSENT)

    private fun finishIfIdle() {
        if (call == null) stopForegroundAndSelf()
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun ring(invite: CallInvite) {
        val running = call
        if (running != null) {
            // The service's lock is strict: one call; the same ring again only rings on
            if (running.callId != invite.callId) running.busyRing(invite)
            return
        }
        call = Run(invite = invite).also { it.openIncoming() }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun outgoing(kind: NativeSession.Kind, value: String, media: Media?, locator: String?) {
        if (call != null) return
        call = Run(invite = null, fallbackLocator = locator).also { it.openOutgoing(kind, value, media) }
    }

    /**
     * One call, from its session to its end. Lives on the service's thread.
     */
    @RequiresApi(Build.VERSION_CODES.O)
    private inner class Run(val invite: CallInvite?, private val fallbackLocator: String? = null) {
        val handle = (if (invite == null) takePending() else null)
            ?: EngineHandle(invite?.let { Peer("", it.name, guest = it.guest) }, if (invite?.video == true) Media.VIDEO else Media.VOICE)
        val callId: String? get() = invite?.callId ?: engine?.state?.value?.callId
        private var session: SessionAnswer? = null
        private var token: String? = null
        private var engine: CallEngine? = null
        private var socket: SocketIoClient? = null
        private var media: CallMedia? = null
        private var telecom: TelecomCall? = null
        private var uuid: String? = null
        private var answeredHere = false
        private var ended = false
        private var delivered = false
        private var meetingOpened = false
        private var renewNext = false
        private var lastPhase: Phase? = null
        private var lastScreen = false
        private var asked = false
        private val clock = HandlerClock(handler)
        private val renewal = SessionRenewal(clock) { renew {} }
        private val post = Executor { handler.post(it) }

        init {
            // The reach sensor never measures during a call
            ReachKit.inCall(this@CallService, true)
        }

        fun notification(): Notification {
            val state = handle.state.value
            val name = state.peer?.name.orEmpty()
            return when (state.phase) {
                Phase.INCOMING_RINGING -> CallNotices.incoming(this@CallService, callId ?: "", name, state.media == Media.VIDEO)
                Phase.OUTGOING_OPENING, Phase.OUTGOING_RINGING -> CallNotices.ongoing(this@CallService, name, state.media == Media.VIDEO, null, outgoing = true)
                else -> CallNotices.ongoing(this@CallService, name, state.camera, state.since, outgoing = false)
            }
        }

        // ---- the session ----

        fun openIncoming() {
            val ring = invite ?: return
            running.value = handle
            // On the service's thread; the ring may have reached the engine by then
            handle.onEarly = { answered -> if (!answered && !ended) handler.post { if (handle.early) declineByTicket() else handle.decline() } }
            addTelecom(incoming = true, name = ring.name, address = ring.callId, video = ring.video, guest = ring.guest)
            ask(NativeSession.Kind.TICKET, ring.ticket) { answer ->
                if (answer.ring == null) return@ask fallBack()
                start(answer)
            }
        }

        fun openOutgoing(kind: NativeSession.Kind, value: String, media: Media?) {
            running.value = handle
            // Hung up before it was placed (the session or the socket still on its way): nobody was rung
            handle.onEarly = { answered -> if (!answered && !ended) handler.post { if (handle.early) finish(EndReason.CANCELLED) else handle.hangUp() } }
            ask(kind, value, media) { answer ->
                val info = answer.call ?: return@ask fallBack()
                val peer = Peer(info.peerId, info.name)
                val wanted = media ?: info.media
                handle.preview(peer, wanted)
                addTelecom(incoming = false, name = info.name, address = info.handle ?: info.peerId, video = wanted == Media.VIDEO, guest = info.handle == null)
                start(answer) {
                    if (kind == NativeSession.Kind.HANDLE) it.callBack(value, wanted) else it.start(peer, wanted)
                }
            }
        }

        private fun ask(kind: NativeSession.Kind, value: String, media: Media? = null, then: (SessionAnswer) -> Unit) {
            val fcm = PushStore.token(this@CallService) ?: return fallBack()
            session().open(kind, value, fcm, System.currentTimeMillis(), media) { outcome ->
                handler.post {
                    if (ended) return@post
                    when (outcome) {
                        is SessionOutcome.Ok -> {
                            session = outcome.answer
                            token = outcome.answer.token
                            ReachKit.keepStun(this@CallService, outcome.answer.iceServers)
                            scheduleRenewal(outcome.answer.expiresInS)
                            then(outcome.answer)
                        }
                        // 426 (this build is too old: the app says an update is needed), 409 (the setting
                        // is off), an older service, refused, offline: the web call
                        is SessionOutcome.WebInstead -> {
                            outcome.updateRequired?.let { min -> runCatching { kitConfig.host.updateRequired(this@CallService, min) } }
                            fallBack()
                        }
                        else -> fallBack()
                    }
                }
            }
        }

        /** The token lasts 15 minutes: renewed with the call's id before it runs out (and when the socket was refused). */
        private fun scheduleRenewal(expiresInS: Long) = renewal.renewed(expiresInS * 1000 * 4 / 5)

        /** A new session for the call; none now, and it is asked for again within a minute. */
        private fun renew(then: () -> Unit) {
            val id = engine?.state?.value?.callId
            val fcm = PushStore.token(this@CallService)
            if (id == null || fcm == null) {
                renewal.failed()
                return then()
            }
            session().open(NativeSession.Kind.CALL_ID, id, fcm, System.currentTimeMillis()) { outcome ->
                handler.post {
                    if (outcome is SessionOutcome.Ok) {
                        token = outcome.answer.token
                        engine?.renewServers(outcome.answer.iceServers)
                        scheduleRenewal(outcome.answer.expiresInS)
                    } else {
                        renewal.failed()
                    }
                    then()
                }
            }
        }

        // ---- the engine ----

        private fun start(answer: SessionAnswer, placeCall: ((CallEngine) -> Unit)? = null) {
            val feed = CaptionFeed()
            val ai = kitConfig.ai
            // AI on the phone, when the app has :enigmals-ai: the microphone and the other side's sound go to it, inside the phone
            val aiTap: ((Boolean, ByteArray, Int, Int) -> Unit)? = if (ai == null) null else { own, pcm, rate, channels -> engine?.aiAudio(own, pcm, rate, channels) }
            val callMedia = CallMedia(this@CallService, feed, { piece -> engine?.speechPiece(piece) }, { handler.post(it) }, aiTap)
            media = callMedia
            val config = EngineConfig(
                device = Codecs.profile(answer.videoCodec),
                app = "android",
                language = answer.language ?: "en",
            )
            lateinit var made: CallEngine
            val client = SocketIoClient(SocketIoClient.urlOf(kitConfig.service.restBase, answer.signal), SocketIoClient.okHttp(http), post, clock, auth = { done ->
                if (renewNext) {
                    renewNext = false
                    renew { done(token?.let { JSONObject().put("nativeCall", it) }) }
                } else {
                    done(token?.let { JSONObject().put("nativeCall", it) })
                }
            }, listener = object : SocketIoClient.Listener {
                override fun onConnect(sid: String) {
                    // The lock as the server holds it (a ring answered elsewhere meanwhile ends here),
                    // and a kept ring sent again (`again`: the engine rings it once)
                    socket?.emit("call-state", JSONObject()) { lock: JSONObject? -> lock?.let { made.onEvent("call-state", it) } }
                    if (!delivered) {
                        delivered = true
                        answer.ring?.let { made.onEvent("incoming-call", it) }
                        placeCall?.invoke(made)
                    } else {
                        made.connected()
                    }
                    // After the heartbeat and the resync: this phone's class, when it changed or a day passed
                    made.tellReach()
                }

                override fun onEvent(name: String, data: JSONObject) = made.onEvent(name, data)
                override fun onDisconnect() = Unit
                override fun onRefused(message: String) {
                    renewNext = true
                }
            })
            socket = client
            val speech = SpeechApi(http, kitConfig.service.restBase, { token }, { config.language }) { handler.post(it) }
            made = CallEngine(config, client, callMedia.peers(answer.iceServers), clock, speech, ServiceHost(), feed, ReachKit.port(this@CallService), ai, keysOf(answer))
            answer.call?.let { made.setCallInfo(it) }
            engine = made
            handle.attach(made, callMedia)
            scope.launch { made.events.collect { event(it) } }
            scope.launch { made.state.collect { observe(it) } }
            client.connect()
        }

        /**
         * What signs this call and checks the other side's (docs/design/e2ee.md 4.1.2), both people's lists asked for at
         * once; null from a service that does not name this person yet, or on a phone without its call key.
         */
        private fun keysOf(answer: SessionAnswer): CallKeys? {
            val me = answer.user ?: return null
            val key = NativePairing.callKey(this@CallService) ?: return null
            val reader = CallKeys.reader(http, CallKeys.base(kitConfig.service.restBase, answer.signal), { token }, post)
            return CallKeys(kitConfig.service.tenant, me, CallKeys.keyOf(key), DeviceKey.signer(kitConfig.ids.keyAlias), reader, pins, clock, keysThread, post)
                .also { it.prepare(answer.call?.peerId?.takeIf { invite?.guest != true }) }
        }

        private fun event(event: EngineEvent) {
            when (event) {
                is EngineEvent.Ended -> finish(event.reason)
                else -> Unit
            }
        }

        private fun observe(state: com.essiarab.enigmals.core.CallState) {
            if (ended) return
            if (state.phase != lastPhase) {
                // The phase and nothing else (no name, no id): what a bug report of the call needs
                android.util.Log.i(TAG, "phase ${state.phase.wire}${state.endReason?.let { " ($it)" } ?: ""}")
                lastPhase = state.phase
            }
            // Answered (here or by the other side): the system's call becomes active. A call whose
            // connection came up while it rang goes from ringing to live at once, so any live phase counts
            if (state.phase in LIVE && !answeredHere) {
                answeredHere = true
                if (invite != null) telecom?.answered(state.media == Media.VIDEO) else telecom?.active()
                CallNotifications.end(this@CallService, callId ?: "")
                screenChanged()
            }
            // 9.6 B: the call grew and the app is in front: the page takes the person's place
            if (state.meeting != null && shown && !meetingOpened) {
                meetingOpened = true
                engine?.open()
            } else if (!shown && !meetingOpened && state.meeting?.waitingForPage == true) {
                CallNotices.meetingGrew(this@CallService, state.peer?.name.orEmpty())
            }
            // A share that stopped lets its type go here (Android refuses it once the consent ended).
            // Only then: taking the foreground again posts the phase's notice, and the engine's first
            // phase (idle, before incomingRinging) would replace the ring and cut its ringtone.
            if (lastScreen && !state.screen) {
                promote(notification(), ForegroundTypes.next(types, screenLive = false, mic = false, camera = false, sharing = false))
            }
            lastScreen = state.screen
            val asks = state.notices.any { it is Notice.Inactivity }
            if (asks != asked) {
                asked = asks
                // Behind the app or another one nobody sees the question on the call screen
                if (asks && !shown) CallNotices.stillThere(this@CallService, state.peer?.name.orEmpty()) else CallNotices.answered(this@CallService)
            }
        }

        /** A screen share runs: its type stays while the foreground is taken again. */
        fun sharing(): Boolean = engine?.state?.value?.screen == true

        /** The screen came or went: the microphone and camera types follow it, and the camera. */
        fun screenChanged() {
            val state = engine?.state?.value
            if (shown && state != null && state.phase in LIVE) {
                val camera = cameraAllowed() && (state.camera || state.media == Media.VIDEO)
                promote(notification(), ForegroundTypes.next(types, screenLive = true, mic = micAllowed(), camera = camera, sharing = state.screen))
            }
            engine?.foregroundChanged()
            if (shown && state?.meeting != null && !meetingOpened) {
                meetingOpened = true
                engine?.open()
            }
        }

        /** MediaProjection's consent: the type first, then the projection (Android's order). */
        fun share(consent: Intent) {
            val made = engine ?: return
            val callMedia = media ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) promote(notification(), ForegroundTypes.next(types, screenLive = false, mic = false, camera = false, sharing = true))
            if (callMedia.startScreen(consent) { made.stopScreenShare() }) made.screenStarted()
        }

        // ---- the system's call ----

        private fun addTelecom(incoming: Boolean, name: String, address: String, video: Boolean, guest: Boolean) {
            if (!hasOwnCalls()) return
            telecom = TelecomCall(this@CallService, scope, object : TelecomListener {
                override fun onAnswer() = handler.post { handle.answer() }.let { }
                override fun onDisconnect() = handler.post { handle.hangUp() }.let { }
                override fun onHold(held: Boolean) = handler.post { engine?.hold(held) }.let { }
                override fun onMuted(muted: Boolean) = handler.post {
                    val e = engine ?: return@post
                    if (e.state.value.mic == muted) e.setMic(!muted)
                }.let { }
                override fun onRoutes(current: Route?, available: List<Route>) = handler.post { engine?.routesChanged(current, available) }.let { }
                override fun onRefused() = Unit
                override fun onCallId(uuid: String) = handler.post { this@Run.uuid = uuid }.let { }
            }).also { it.add(incoming, name, address, video, guest) }
        }

        // ---- endings ----

        fun ringEnded(id: String) {
            if (id == callId && handle.state.value.phase == Phase.INCOMING_RINGING && handle.early) finish(EndReason.HUNG_UP)
        }

        /** A second ring while this call runs: the service's lock makes it busy; the plain ring's notification says it rang. */
        fun busyRing(other: CallInvite) {
            CallNotifications.ring(this@CallService, other)
        }

        private fun declineByTicket() {
            val ring = invite ?: return
            val ticket = ring.ticket ?: return
            val url = kitConfig.service.restBase + DECLINE_PATH
            Thread({ runCatching { TicketDecline.say(ring.until) { JsonPost.post(url, JSONObject().put("ticket", ticket)) } } }, "enigmals-decline").start()
            finish(EndReason.DECLINED)
        }

        /**
         * Today's behaviour, whatever failed before the ring: a ring opens the web call (its old
         * notification), an outgoing call the conversation in the page (the app's choice when the
         * page named none), saying so (the page never hears back after its intent).
         */
        private fun fallBack() {
            val ring = invite
            finish(null)
            if (ring != null) {
                CallNotifications.ring(this@CallService, ring)
            } else {
                openTarget(OpenTarget.Conversation(fallbackLocator))
                toast(R.string.enigmals_callStartFailed)
            }
        }

        fun finish(reason: EndReason?) {
            CallNotices.answered(this@CallService)
            if (ended) return
            ended = true
            ReachKit.inCall(this@CallService, false)
            renewal.stop()
            val state = handle.state.value
            val incomingUnanswered = invite != null && !answeredHere
            reason?.let { telecom?.end(it, incomingUnanswered) }
            if (reason != null && invite != null && incomingUnanswered && reason in MISSED) {
                CallNotices.missed(this@CallService, invite.callId, state.peer?.name ?: invite.name, invite.video, session?.call?.handle, session?.call?.path ?: invite.locator)
            }
            val entryHandle = session?.call?.handle
            val id = uuid
            if (reason != null && id != null && entryHandle != null && !(invite?.guest ?: false)) {
                CallLogBook.remember(this@CallService, id, RecentsEntry(entryHandle, state.peer?.name.orEmpty(), state.media, System.currentTimeMillis()))
            }
            socket?.close()
            handle.detach(reason)
            // The screen says why it ended before it goes; then the service ends
            handler.postDelayed({
                media?.release()
                media = null
                if (call === this) call = null
                if (running.value === handle) running.value = null
                stopForegroundAndSelf()
            }, if (reason == null) 0 else END_LINGER_MS)
        }

        /** The engine's view of the app (Host). */
        private inner class ServiceHost : com.essiarab.enigmals.core.Host {
            override val foreground: Boolean get() = shown
            override fun nameOf(peerId: String): String? = session?.call?.takeIf { it.peerId == peerId }?.name ?: invite?.name
            override fun open(target: OpenTarget) = openTarget(target)

            // The call screen asks Android's consent itself and hands it to screenConsent
            override fun askScreenShare() = Unit
            override fun flipCamera() {
                media?.flipCamera()
            }

            override fun setBlur(on: Boolean) {
                // A phone too slow for the mask blurs the whole picture, and says so once (9.4)
                media?.setBlur(on) { toast(R.string.enigmals_callBlurWhole) }
            }

            override fun setRoute(route: Route) {
                telecom?.route(route)
            }

            override fun resolveHandle(handle: String, done: (Peer?) -> Unit) =
                done(session?.call?.let { Peer(it.peerId, it.name) })
        }
    }

    /** A target in the host's pages (the call's conversation, the meeting it grew into): HostBridge.openIntent. */
    private fun openTarget(target: OpenTarget) {
        runCatching { startActivity(kitConfig.host.openIntent(this, target)) }
    }

    /** The app's configuration of the kit. */
    private val kitConfig: EnigmalsConfig get() = Enigmals.config(this)

    /** A session request, signed by this install's device key with the tenant's prefix. */
    private fun session() = NativeSession(http, kitConfig.service.restBase, kitConfig.service.signingPrefix, DeviceKey.signer(kitConfig.ids.keyAlias))

    private fun toast(text: Int) {
        android.os.Handler(android.os.Looper.getMainLooper()).post { android.widget.Toast.makeText(this, text, android.widget.Toast.LENGTH_LONG).show() }
    }

    private fun hasOwnCalls() = ContextCompat.checkSelfPermission(this, Manifest.permission.MANAGE_OWN_CALLS) == PackageManager.PERMISSION_GRANTED

    /** The microphone's and the camera's foreground types are the app's to take (Android 11+ names them). */
    private fun micAllowed() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun cameraAllowed() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    /** A new network during a call: the side that did not place it asks for an ICE restart (network-change). */
    @SuppressLint("MissingPermission")
    private fun watchNetwork() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(ConnectivityManager::class.java) ?: return
        var last: Network? = null
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(available: Network) {
                handler.post {
                    if (last != null && last != available) call?.handle?.networkChanged()
                    last = available
                }
            }
        }
        runCatching { manager.registerDefaultNetworkCallback(callback, handler) }.onSuccess { network = callback }
    }

    private fun stopForegroundAndSelf() {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        types = 0
        stopSelf()
    }

    override fun onDestroy() {
        network?.let { cb -> runCatching { getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(cb) } }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) call?.finish(EndReason.HANG_UP)
        scope.cancel()
        keysThread.shutdown()
        thread.quitSafely()
        super.onDestroy()
    }

    companion object {
        private const val DECLINE_PATH = "/api/calls/decline"
        const val TIMEOUT_S = 8L
        private const val TAG = "EnigmalsCall"

        /** How long an ended call's screen says why before the service goes. */
        const val END_LINGER_MS = 2_000L
        private val LIVE = setOf(Phase.CONNECTING, Phase.IN_CALL, Phase.RECONNECTING)
        private val MISSED = setOf(EndReason.NO_ANSWER, EndReason.HUNG_UP, EndReason.CANCELLED)

        const val EXTRA_ANSWER = "com.essiarab.enigmals.ANSWER"
        const val ACTION_RING = "com.essiarab.enigmals.RING"
        const val ACTION_RING_ENDED = "com.essiarab.enigmals.RING_ENDED"
        const val ACTION_START = "com.essiarab.enigmals.START"
        const val ACTION_CALL_BACK = "com.essiarab.enigmals.CALL_BACK"
        const val ACTION_DECLINE = "com.essiarab.enigmals.DECLINE"
        const val ACTION_HANG_UP = "com.essiarab.enigmals.HANG_UP"
        const val ACTION_CONSENT = "com.essiarab.enigmals.CONSENT"
        const val ACTION_SHOWN = "com.essiarab.enigmals.SHOWN"
        const val EXTRA_CALL_ID = "callId"
        const val EXTRA_CODE = "code"
        const val EXTRA_PATH = "path"
        const val EXTRA_HANDLE = "handle"
        const val EXTRA_MEDIA = "media"
        const val EXTRA_CONSENT = "consent"
        const val EXTRA_SHOWN = "shown"

        private val running = MutableStateFlow<CallEngineApi?>(null)

        /** The running call's engine, for the call screen (null: no call). */
        val engine: StateFlow<CallEngineApi?> = running.asStateFlow()

        @Volatile
        private var shown = false

        /**
         * Whether this phone takes calls natively: Android 8 or later (Core-Telecom), paired with a
         * device key (NativePairing), the microphone allowed (asked in the call setup, never at the
         * ring), and a call screen to show the call on (the configuration's CallScreens).
         */
        @JvmStatic
        fun available(context: Context): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && NativePairing.paired(context) &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED &&
            Enigmals.config(context).screens.call(context) != null

        /** A ring from FCM (FcmService), taken natively. */
        @JvmStatic
        fun ring(context: Context, invite: CallInvite) = send(context, CallNotifications.withRing(Intent(context, CallService::class.java).setAction(ACTION_RING), invite))

        /** FCM's "call-end": a ring whose session never came still stops. */
        @JvmStatic
        fun ringEnded(context: Context, callId: String) {
            if (running.value != null) send(context, Intent(context, CallService::class.java).setAction(ACTION_RING_ENDED).putExtra(EXTRA_CALL_ID, callId))
        }

        /** An outgoing call from the page's start code (CallLinkActivity); `path`: its conversation, for the fallback. */
        fun start(context: Context, code: String, path: String?) {
            showing(Media.VOICE)
            send(context, Intent(context, CallService::class.java).setAction(ACTION_START).putExtra(EXTRA_CODE, code).putExtra(EXTRA_PATH, path))
        }

        /**
         * An outgoing call's engine handle exists at once, so the call screen opened right after
         * finds it (the service makes the call a moment later, on its own thread).
         */
        private fun showing(media: Media) {
            if (running.value != null) return
            EngineHandle(null, media).also {
                pending = it
                running.value = it
            }
        }

        @Volatile
        private var pending: EngineHandle? = null

        private fun takePending(): EngineHandle? = pending.also { pending = null }


        /** A call-back from Recents or the missed-call notification. */
        fun callBack(context: Context, handle: String, media: Media) {
            showing(media)
            send(context, Intent(context, CallService::class.java).setAction(ACTION_CALL_BACK).putExtra(EXTRA_HANDLE, handle).putExtra(EXTRA_MEDIA, media.wire))
        }

        /** MediaProjection's consent from the call screen. */
        fun screenConsent(context: Context, resultCode: Int, data: Intent?) {
            if (resultCode != android.app.Activity.RESULT_OK || data == null || running.value == null) return
            send(context, Intent(context, CallService::class.java).setAction(ACTION_CONSENT).putExtra(EXTRA_CONSENT, data))
        }

        /** The call screen is visible (onStart) or not (onStop). */
        fun screenShown(context: Context, visible: Boolean) {
            shown = visible
            if (running.value != null) send(context, Intent(context, CallService::class.java).setAction(ACTION_SHOWN).putExtra(EXTRA_SHOWN, visible))
        }

        /** The running call's screen comes to the front (the configuration's CallScreens.call). */
        @JvmStatic
        fun showCall(context: Context) {
            Enigmals.config(context).screens.call(context)?.let { context.startActivity(it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }

        /** The notification's Decline and Hang up. */
        fun intentFor(context: Context, action: String): Intent = Intent(context, CallService::class.java).setAction(action)

        private fun send(context: Context, intent: Intent) {
            runCatching { ContextCompat.startForegroundService(context, intent) }
        }
    }
}
