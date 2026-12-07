package com.essiarab.enigmals.service

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import com.essiarab.enigmals.core.IceServer
import com.essiarab.enigmals.core.NetKind
import com.essiarab.enigmals.core.NetSnapshot
import com.essiarab.enigmals.core.ReachCandidate
import com.essiarab.enigmals.core.ReachFingerprint
import com.essiarab.enigmals.core.ReachPort
import com.essiarab.enigmals.core.ReachProbePort
import com.essiarab.enigmals.core.ReachResult
import com.essiarab.enigmals.core.ReachSensor
import com.essiarab.enigmals.core.ReachStore
import com.essiarab.enigmals.core.ReachTold
import com.essiarab.enigmals.core.ReachTrigger
import com.essiarab.enigmals.service.HandlerClock
import com.essiarab.enigmals.R
import kotlin.random.Random
import org.json.JSONObject
import org.webrtc.DataChannel
import org.webrtc.IceCandidate
import org.webrtc.MediaConstraints
import org.webrtc.MediaStream
import org.webrtc.MediaStreamTrack
import org.webrtc.PeerConnection
import org.webrtc.PeerConnectionFactory
import org.webrtc.RtpReceiver
import org.webrtc.RtpTransceiver
import org.webrtc.SdpObserver
import org.webrtc.SessionDescription
import org.webrtc.audio.JavaAudioDeviceModule

/**
 * One probe of the reach sensor (docs/design/reach-sensor.md 2) on WebRTC: a throwaway peer
 * connection with the two STUN servers only (never a relay: no credential is used, nothing is
 * allocated), one receive-only audio transceiver (one ICE component), its offer set as the local
 * description and no remote one; its candidates gathered until gathering completes or
 * [ReachSensor.REACH_WAIT_MS], then everything closed. Only STUN Binding Requests leave the phone.
 * `done` runs on [handler]'s thread.
 */
class ReachProbe(private val context: Context, private val handler: Handler) : ReachProbePort {
    override fun probe(stun: List<String>, done: (List<ReachCandidate>) -> Unit) {
        val made = runCatching { Probe(stun, done) }.getOrNull()
        if (made == null) done(emptyList())
    }

    private inner class Probe(stun: List<String>, private val done: (List<ReachCandidate>) -> Unit) {
        private val found = ArrayList<ReachCandidate>()
        private var over = false
        private val adm: JavaAudioDeviceModule
        private val factory: PeerConnectionFactory
        private val pc: PeerConnection

        init {
            PeerConnectionFactory.initialize(PeerConnectionFactory.InitializationOptions.builder(context.applicationContext).createInitializationOptions())
            // Never started: nothing is recorded or played, the factory only needs one
            adm = JavaAudioDeviceModule.builder(context.applicationContext).createAudioDeviceModule() as JavaAudioDeviceModule
            factory = PeerConnectionFactory.builder().setAudioDeviceModule(adm).createPeerConnectionFactory()
            val config = PeerConnection.RTCConfiguration(stun.map { PeerConnection.IceServer.builder(it).createIceServer() }).apply {
                sdpSemantics = PeerConnection.SdpSemantics.UNIFIED_PLAN
                continualGatheringPolicy = PeerConnection.ContinualGatheringPolicy.GATHER_ONCE
            }
            pc = factory.createPeerConnection(config, object : PeerConnection.Observer {
                override fun onIceCandidate(candidate: IceCandidate) {
                    handler.post { ReachCandidate.parse(candidate.sdp)?.let { if (!over) found.add(it) } }
                }

                override fun onIceGatheringChange(state: PeerConnection.IceGatheringState) {
                    if (state == PeerConnection.IceGatheringState.COMPLETE) handler.post { finish() }
                }
                override fun onSignalingChange(state: PeerConnection.SignalingState) = Unit
                override fun onIceConnectionChange(state: PeerConnection.IceConnectionState) = Unit
                override fun onIceConnectionReceivingChange(receiving: Boolean) = Unit
                override fun onIceCandidatesRemoved(candidates: Array<out IceCandidate>) = Unit
                override fun onAddStream(stream: MediaStream) = Unit
                override fun onRemoveStream(stream: MediaStream) = Unit
                override fun onDataChannel(channel: DataChannel) = Unit
                override fun onRenegotiationNeeded() = Unit
                override fun onAddTrack(receiver: RtpReceiver, streams: Array<out MediaStream>) = Unit
            }) ?: run {
                factory.dispose()
                adm.release()
                error("no peer connection")
            }
            pc.addTransceiver(MediaStreamTrack.MediaType.MEDIA_TYPE_AUDIO, RtpTransceiver.RtpTransceiverInit(RtpTransceiver.RtpTransceiverDirection.RECV_ONLY))
            handler.postDelayed({ finish() }, ReachSensor.REACH_WAIT_MS)
            pc.createOffer(object : Observer() {
                override fun onCreateSuccess(description: SessionDescription) {
                    handler.post { if (!over) pc.setLocalDescription(Observer(), description) }
                }

                override fun onCreateFailure(error: String?) {
                    handler.post { finish() }
                }
            }, MediaConstraints())
        }

        /** Gathering is complete or the wait is over: closed, its candidates read once. */
        fun finish() {
            if (over) return
            over = true
            runCatching {
                pc.close()
                pc.dispose()
                factory.dispose()
                adm.release()
            }
            done(found.toList())
        }
    }

    private open class Observer : SdpObserver {
        override fun onCreateSuccess(description: SessionDescription) = Unit
        override fun onSetSuccess() = Unit
        override fun onCreateFailure(error: String?) = Unit
        override fun onSetFailure(error: String?) = Unit
    }
}

/** The network the phone is on now (its default network): its kind and fingerprint, read locally. */
object ReachNetwork {
    fun now(manager: ConnectivityManager?): NetSnapshot? {
        val network = manager?.activeNetwork ?: return null
        return of(manager.getNetworkCapabilities(network), manager.getLinkProperties(network))
    }

    fun of(capabilities: NetworkCapabilities?, properties: LinkProperties?): NetSnapshot? {
        val caps = capabilities ?: return null
        val kind = when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> NetKind.WIFI
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> NetKind.CELLULAR
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> NetKind.WIRED
            else -> NetKind.OTHER
        }
        val addresses = properties?.linkAddresses?.mapNotNull { it.address?.hostAddress }.orEmpty()
        return NetSnapshot(kind, ReachFingerprint.of(kind, addresses))
    }
}

/** The sensor's result and the last one told, in the kit's own preferences (`enigmals.reach.*`). */
class ReachPrefs(context: Context) : ReachStore {
    private val prefs = context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    override fun load(): ReachResult? = read(RESULT)?.let { ReachResult.of(it) }

    override fun save(result: ReachResult) {
        prefs.edit().putString(RESULT, result.toJson().toString()).apply()
    }

    fun told(): ReachTold? = read(TOLD)?.let { ReachTold.of(it) }

    fun tell(told: ReachTold) {
        prefs.edit().putString(TOLD, told.toJson().toString()).apply()
    }

    /** The `stun:` addresses the last call's servers named (the service's own list). */
    fun stun(): List<String> = prefs.getString(STUN, null)?.split('\n')?.filter { it.isNotEmpty() }.orEmpty()

    fun keepStun(urls: List<String>) {
        if (urls.isNotEmpty()) prefs.edit().putString(STUN, urls.joinToString("\n")).apply()
    }

    private fun read(key: String): JSONObject? = prefs.getString(key, null)?.let { runCatching { JSONObject(it) }.getOrNull() }

    companion object {
        const val FILE = "enigmals"
        const val RESULT = "enigmals.reach.result"
        const val TOLD = "enigmals.reach.told"
        const val STUN = "enigmals.reach.stun"
    }
}

/**
 * The reach sensor in the app's process (docs/design/reach-sensor.md): the schedule (ReachSensor)
 * on a thread of its own, its probe, the network's callbacks while the app is in front, and the
 * engine's view of the result. The host app says when it comes to the front or leaves it
 * ([foreground], [background]); the call service says when a call runs ([inCall]), gives the
 * servers of each call ([keepStun]) and reads the class ([port]). It runs only on a phone that takes
 * calls natively (CallService.available).
 */
object ReachKit {
    private var handler: Handler? = null
    private var sensor: ReachSensor? = null
    private var callback: ConnectivityManager.NetworkCallback? = null
    private var lastNet: NetSnapshot? = null

    /** The app started ([start]) or came back to the front. */
    @JvmStatic
    fun foreground(context: Context, start: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || !CallService.available(context)) return
        run(context) { sensor, app ->
            watch(app)
            sensor.trigger(if (start) ReachTrigger.START else ReachTrigger.FOREGROUND)
        }
    }

    /** The app left the front: no probe, no timer, no network callback until it is back. */
    @JvmStatic
    fun background(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        run(context) { sensor, app ->
            unwatch(app)
            sensor.background()
        }
    }

    /** A call runs here (or ended): nothing is measured during it. */
    fun inCall(context: Context, on: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        run(context) { sensor, _ -> sensor.call(on) }
    }

    /** A call's servers: their `stun:` addresses are the probe's from now on (never a relay's). */
    fun keepStun(context: Context, servers: List<IceServer>) {
        ReachPrefs(context).keepStun(servers.flatMap { it.urls }.filter { it.startsWith("stun:", ignoreCase = true) })
    }

    /** This phone's class as the call engine reads it: the kept result while fresh on the network it is on now. */
    fun port(context: Context): ReachPort {
        val app = context.applicationContext
        val prefs = ReachPrefs(app)
        return object : ReachPort {
            override fun fresh(): ReachResult? {
                val now = ReachNetwork.now(app.getSystemService(ConnectivityManager::class.java)) ?: return null
                return prefs.load()?.takeIf { it.fresh(System.currentTimeMillis(), now.fp) }
            }

            override fun told(): ReachTold? = prefs.told()
            override fun tell(told: ReachTold) = prefs.tell(told)
        }
    }

    /** Runs on the sensor's thread, made at first use. */
    @Synchronized
    private fun run(context: Context, action: (ReachSensor, Context) -> Unit) {
        val app = context.applicationContext
        val on = handler ?: Handler(HandlerThread("reach-sensor").apply { start() }.looper).also { handler = it }
        on.post {
            val made = sensor ?: make(app, on).also { sensor = it }
            action(made, app)
        }
    }

    private fun make(app: Context, on: Handler): ReachSensor {
        val prefs = ReachPrefs(app)
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val defaults = app.resources.getStringArray(R.array.enigmals_reach_stun).toList()
        return ReachSensor(
            clock = HandlerClock(on),
            random = { bound -> Random.nextLong(0, bound + 1) },
            store = prefs,
            probe = ReachProbe(app, on),
            network = { ReachNetwork.now(manager) },
            stun = { prefs.stun().ifEmpty { defaults } },
        )
    }

    /** A network change (a new network, new addresses, another kind) is the sensor's to measure. */
    private fun watch(app: Context) {
        if (callback != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = app.getSystemService(ConnectivityManager::class.java) ?: return
        val on = handler ?: return
        lastNet = ReachNetwork.now(manager)
        val made = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = changed(manager)
            override fun onLost(network: Network) = changed(manager)
            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) = changed(manager)
            override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = changed(manager)
        }
        runCatching { manager.registerDefaultNetworkCallback(made, on) }.onSuccess { callback = made }
    }

    /** Only what the sensor reads counts: a signal's strength changing is no new network. */
    private fun changed(manager: ConnectivityManager) {
        val now = ReachNetwork.now(manager)
        if (now == lastNet) return
        lastNet = now
        sensor?.trigger(ReachTrigger.NETWORK_CHANGE)
    }

    private fun unwatch(app: Context) {
        val made = callback ?: return
        callback = null
        runCatching { app.getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(made) }
    }
}
