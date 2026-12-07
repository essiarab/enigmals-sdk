package com.essiarab.enigmals.service

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.os.Build
import android.telecom.DisconnectCause
import androidx.annotation.RequiresApi
import androidx.core.telecom.CallAttributesCompat
import androidx.core.telecom.CallControlResult
import androidx.core.telecom.CallControlScope
import androidx.core.telecom.CallEndpointCompat
import androidx.core.telecom.CallsManager
import com.essiarab.enigmals.Enigmals
import com.essiarab.enigmals.core.EndReason
import com.essiarab.enigmals.core.Route
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** What the system asks of the call (a headset's button, a car, a watch, a GSM call). */
interface TelecomListener {
    fun onAnswer()
    fun onDisconnect()
    fun onHold(held: Boolean)
    fun onMuted(muted: Boolean)
    fun onRoutes(current: Route?, available: List<Route>)

    /** Telecom refused the call (another call is being set up): the call goes on without it. */
    fun onRefused()

    /** Telecom's id of the call (the call log's `EXTRA_UUID`). */
    fun onCallId(uuid: String)
}

/**
 * The call registered with the system as a self-managed call through Core-Telecom 1.1
 * (app-shell-calls.md 7, 8): the audio routes are Telecom's (earpiece, speaker, Bluetooth, wired;
 * never `AudioManager.setCommunicationDevice` beside it), a headset's or a car's buttons answer
 * and hang up, a GSM call holds it, and on Android 16.1 and later the call is logged in the
 * system's call log (CallLogBook). Android 8 and later; earlier phones keep the web call.
 */
@RequiresApi(Build.VERSION_CODES.O)
class TelecomCall(context: Context, private val scope: CoroutineScope, private val listener: TelecomListener) {
    /** The scheme of the call's address (the call log keeps it): the configuration's StableIds.telecomScheme. */
    private val scheme = Enigmals.config(context).ids.telecomScheme
    private val manager = CallsManager(context)
    private var control: CallControlScope? = null
    private var job: Job? = null
    private var endpoints: List<CallEndpointCompat> = emptyList()
    private var ended = false

    init {
        registered(context)
    }

    /** Adds the call: incoming (ringing) or outgoing; the display name is what the call log keeps. */
    @SuppressLint("MissingPermission")
    fun add(incoming: Boolean, name: String, address: String, video: Boolean, logExcluded: Boolean) {
        val attributes = CallAttributesCompat(
            displayName = name,
            address = Uri.fromParts(scheme, address, null),
            direction = if (incoming) CallAttributesCompat.DIRECTION_INCOMING else CallAttributesCompat.DIRECTION_OUTGOING,
            callType = if (video) CallAttributesCompat.CALL_TYPE_VIDEO_CALL else CallAttributesCompat.CALL_TYPE_AUDIO_CALL,
            callCapabilities = CallAttributesCompat.SUPPORTS_SET_INACTIVE,
            // A call link's guest is left out of the call log (it cannot be called back)
            isLogExcluded = if (CallLogBook.supported()) logExcluded else null,
        )
        job = scope.launch {
            try {
                manager.addCall(
                    attributes,
                    onAnswer = { listener.onAnswer() },
                    onDisconnect = { listener.onDisconnect() },
                    onSetActive = { listener.onHold(false) },
                    onSetInactive = { listener.onHold(true) },
                ) {
                    control = this
                    listener.onCallId(getCallId().uuid.toString())
                    launch { isMuted.collect { listener.onMuted(it) } }
                    launch {
                        availableEndpoints.collect { list ->
                            endpoints = list
                            listener.onRoutes(null, list.mapNotNull { routeOf(it) })
                        }
                    }
                    launch { currentCallEndpoint.collect { listener.onRoutes(routeOf(it), endpoints.mapNotNull { e -> routeOf(e) }) } }
                    if (ended) launch { disconnect(DisconnectCause(DisconnectCause.LOCAL)) }
                }
            } catch (e: kotlinx.coroutines.CancellationException) {
                // The service ended: the call goes with it
                throw e
            } catch (e: Exception) {
                // CallException (another call being set up, the platform's limit) or an old build
                android.util.Log.w("EnigmalsCall", "telecom refused the call: ${e.javaClass.simpleName}")
                listener.onRefused()
            }
        }
    }

    /** The person answered here: the system's call becomes active. */
    fun answered(video: Boolean) {
        val call = control ?: return
        call.launch {
            val result = call.answer(if (video) CallAttributesCompat.CALL_TYPE_VIDEO_CALL else CallAttributesCompat.CALL_TYPE_AUDIO_CALL)
            android.util.Log.i("EnigmalsCall", "telecom answer: $result")
        }
    }

    /** An outgoing call was answered, or a held call taken back by the app. */
    fun active() {
        val call = control ?: return
        call.launch { call.setActive() }
    }

    fun route(route: Route) {
        val call = control ?: return
        val endpoint = endpoints.firstOrNull { routeOf(it) == route } ?: return
        call.launch { call.requestEndpointChange(endpoint) }
    }

    /** The call is over, with the system's own reason (answered elsewhere is not "missed"). */
    fun end(reason: EndReason, incomingUnanswered: Boolean) {
        ended = true
        val call = control ?: return android.util.Log.i("EnigmalsCall", "telecom end before the call was added").let { }
        val cause = causeOf(reason, incomingUnanswered)
        call.launch {
            // Core-Telecom documents LOCAL, REMOTE, REJECTED and MISSED; a platform that refuses
            // ANSWERED_ELSEWHERE still ends the call, as LOCAL
            if (call.disconnect(DisconnectCause(cause)) is CallControlResult.Error && cause != DisconnectCause.LOCAL) {
                call.disconnect(DisconnectCause(DisconnectCause.LOCAL))
            }
        }
    }

    companion object {
        /** Registers once per process (the library unregisters an older registration itself). */
        @Volatile
        private var done = false

        @SuppressLint("MissingPermission")
        private fun registered(context: Context) {
            if (done) return
            CallsManager(context).registerAppWithTelecom(CallsManager.CAPABILITY_BASELINE or CallsManager.CAPABILITY_SUPPORTS_VIDEO_CALLING)
            done = true
        }

        fun routeOf(endpoint: CallEndpointCompat): Route? = when (endpoint.type) {
            CallEndpointCompat.TYPE_EARPIECE -> Route.EARPIECE
            CallEndpointCompat.TYPE_SPEAKER -> Route.SPEAKER
            CallEndpointCompat.TYPE_BLUETOOTH -> Route.BLUETOOTH
            CallEndpointCompat.TYPE_WIRED_HEADSET -> Route.WIRED
            else -> null
        }

        /**
         * The system's reason: a ring taken on another device is ANSWERED_ELSEWHERE (Android 10+;
         * not shown as missed), one that ran out or was given up MISSED, one declined here REJECTED,
         * one the other side ended REMOTE, the rest LOCAL.
         */
        fun causeOf(reason: EndReason, incomingUnanswered: Boolean): Int = when {
            reason == EndReason.ANSWERED_ELSEWHERE || reason == EndReason.MOVED ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) DisconnectCause.ANSWERED_ELSEWHERE else DisconnectCause.LOCAL
            reason == EndReason.DECLINED && incomingUnanswered -> DisconnectCause.REJECTED
            incomingUnanswered -> DisconnectCause.MISSED
            reason == EndReason.HUNG_UP || reason == EndReason.DECLINED || reason == EndReason.BUSY || reason == EndReason.REFUSED -> DisconnectCause.REMOTE
            else -> DisconnectCause.LOCAL
        }
    }
}
