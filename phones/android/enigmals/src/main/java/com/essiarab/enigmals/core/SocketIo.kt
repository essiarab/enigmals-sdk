package com.essiarab.enigmals.core

import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.concurrent.Executor

/**
 * Engine.IO 4 / Socket.IO 5 packets over one WebSocket, the few the calls need
 * (https://socket.io/docs/v4/socket-io-protocol/): the open, ping and pong, the namespace's
 * connect (with `auth`), its refusal, events, and acknowledgements both ways. No polling, no
 * binary, the main namespace only. Written by hand (app-shell-calls.md 12): the official Java
 * client is pinned to OkHttp 3.
 */
object SocketIoPacket {
    /** A packet the server sent, as the client acts on it. */
    sealed interface Incoming {
        /** Engine.IO's open: how often the server pings, and how long to wait for one. */
        data class Open(val pingInterval: Long, val pingTimeout: Long) : Incoming

        data object Ping : Incoming

        data object Close : Incoming

        /** The namespace accepted the connection: the socket's id. */
        data class Connected(val sid: String) : Incoming

        /** The namespace refused it (`connect_error`), with the server's message. */
        data class Refused(val message: String) : Incoming

        data object Disconnected : Incoming

        /** An event; `ackId` when the server asks for an acknowledgement. */
        data class Event(val name: String, val data: JSONObject, val ackId: Long?) : Incoming

        /** The server's acknowledgement of one of ours. */
        data class Ack(val id: Long, val data: JSONObject?) : Incoming
    }

    const val PONG = "3"

    fun connect(auth: JSONObject): String = "40$auth"

    fun event(name: String, data: JSONObject, ackId: Long?): String = "42${ackId ?: ""}${JSONArray().put(name).put(data)}"

    fun ack(id: Long): String = "43$id[]"

    /** A text frame read, or null for one the calls do not use (or a malformed one). */
    fun parse(frame: String): Incoming? = runCatching { parseOrThrow(frame) }.getOrNull()

    private fun parseOrThrow(frame: String): Incoming? {
        if (frame.isEmpty()) return null
        return when (frame[0]) {
            '0' -> JSONObject(frame.substring(1)).let { Incoming.Open(it.optLong("pingInterval", 25_000), it.optLong("pingTimeout", 20_000)) }
            '1' -> Incoming.Close
            '2' -> Incoming.Ping
            '4' -> socketIo(frame.substring(1))
            else -> null
        }
    }

    private fun socketIo(packet: String): Incoming? {
        if (packet.isEmpty()) return null
        var rest = packet.substring(1)
        // A namespace other than the main one is not ours
        if (rest.startsWith("/")) return null
        return when (packet[0]) {
            '0' -> Incoming.Connected(JSONObject(rest).getString("sid"))
            '1' -> Incoming.Disconnected
            '4' -> Incoming.Refused(runCatching { JSONObject(rest).optString("message") }.getOrDefault(rest))
            '2', '3' -> {
                val digits = rest.takeWhile { it.isDigit() }
                rest = rest.substring(digits.length)
                val id = digits.toLongOrNull()
                val args = JSONArray(rest)
                if (packet[0] == '3') {
                    Incoming.Ack(id ?: return null, args.optJSONObject(0))
                } else {
                    Incoming.Event(args.getString(0), args.optJSONObject(1) ?: JSONObject(), id)
                }
            }
            else -> null
        }
    }
}

/**
 * The shell's own Socket.IO connection to the site (app-shell-calls.md 3.1): opened with
 * `auth: { nativeCall: <token> }` (asked of [auth] at every connection, so a renewed token is used),
 * kept with Engine.IO's ping, and connected again after any drop (0.5 s, doubling to 5 s; the
 * server holds the call 10 s). Everything it tells its [Listener] and every timer runs on
 * [executor] (the engine's thread). It is the engine's [Signal].
 */
class SocketIoClient(
    private val url: String,
    /** Opens the WebSocket (OkHttp's `newWebSocket`; a fake in the tests). */
    private val open: (Request, WebSocketListener) -> WebSocket,
    private val executor: Executor,
    private val clock: Clock,
    private val auth: (done: (JSONObject?) -> Unit) -> Unit,
    private val listener: Listener,
) : Signal {
    interface Listener {
        fun onConnect(sid: String)
        fun onEvent(name: String, data: JSONObject)
        fun onDisconnect()

        /** The server refused the credential (`connect_error`): the token is renewed before the next try. */
        fun onRefused(message: String)
    }

    override var sid: String? = null
        private set

    private var socket: WebSocket? = null
    private var closed = false
    private var attempt = 0
    private var nextAck = 0L
    private val acks = HashMap<Long, (JSONObject?) -> Unit>()
    private var pingDeadline: Cancellable? = null
    private var retry: Cancellable? = null
    private var pingWait = 45_000L

    /** Opens the connection (and keeps it open until [close]). */
    fun connect() {
        closed = false
        dial()
    }

    override fun emit(event: String, data: JSONObject, ack: ((JSONObject?) -> Unit)?) {
        val ws = socket ?: return ack?.invoke(null) ?: Unit
        if (sid == null) return ack?.invoke(null) ?: Unit
        val id = if (ack != null) nextAck++ else null
        if (id != null && ack != null) acks[id] = ack
        if (!ws.send(SocketIoPacket.event(event, data, id)) && id != null) acks.remove(id)?.invoke(null)
    }

    /** Closes for good (the call is over). */
    fun close() {
        closed = true
        retry?.cancel()
        pingDeadline?.cancel()
        socket?.close(1000, null)
        socket = null
        sid = null
        failAcks()
    }

    private fun dial() {
        if (closed) return
        auth { credential ->
            executor.execute {
                if (closed) return@execute
                if (credential == null) return@execute scheduleRetry()
                val request = Request.Builder().url(url).build()
                val mine = arrayOfNulls<WebSocket>(1)
                mine[0] = open(request, object : WebSocketListener() {
                    override fun onMessage(webSocket: WebSocket, text: String) = executor.execute { if (socket === webSocket) frame(webSocket, text, credential) }
                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = executor.execute { if (socket === webSocket) dropped() }
                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) = executor.execute { if (socket === webSocket) dropped() }
                })
                socket = mine[0]
            }
        }
    }

    private fun frame(ws: WebSocket, text: String, credential: JSONObject) {
        when (val packet = SocketIoPacket.parse(text)) {
            is SocketIoPacket.Incoming.Open -> {
                pingWait = packet.pingInterval + packet.pingTimeout
                armPing()
                ws.send(SocketIoPacket.connect(credential))
            }
            SocketIoPacket.Incoming.Ping -> {
                armPing()
                ws.send(SocketIoPacket.PONG)
            }
            is SocketIoPacket.Incoming.Connected -> {
                attempt = 0
                sid = packet.sid
                listener.onConnect(packet.sid)
            }
            is SocketIoPacket.Incoming.Refused -> {
                listener.onRefused(packet.message)
                ws.close(1000, null)
                dropped()
            }
            is SocketIoPacket.Incoming.Event -> {
                if (packet.ackId != null) ws.send(SocketIoPacket.ack(packet.ackId))
                listener.onEvent(packet.name, packet.data)
            }
            is SocketIoPacket.Incoming.Ack -> acks.remove(packet.id)?.invoke(packet.data)
            SocketIoPacket.Incoming.Close, SocketIoPacket.Incoming.Disconnected -> {
                ws.close(1000, null)
                dropped()
            }
            null -> Unit
        }
    }

    /** No ping within the server's interval and timeout: the connection is dead, though no one said so. */
    private fun armPing() {
        pingDeadline?.cancel()
        pingDeadline = clock.schedule(pingWait) {
            socket?.cancel()
            dropped()
        }
    }

    private fun dropped() {
        val had = sid != null
        socket = null
        sid = null
        pingDeadline?.cancel()
        failAcks()
        if (had) listener.onDisconnect()
        scheduleRetry()
    }

    private fun failAcks() {
        val waiting = acks.values.toList()
        acks.clear()
        waiting.forEach { it(null) }
    }

    private fun scheduleRetry() {
        if (closed) return
        retry?.cancel()
        val delay = (RETRY_FIRST_MS shl attempt.coerceAtMost(4)).coerceAtMost(RETRY_MAX_MS)
        attempt += 1
        retry = clock.schedule(delay) { dial() }
    }

    companion object {
        /** OkHttp's WebSocket, for the phone. */
        fun okHttp(http: OkHttpClient): (Request, WebSocketListener) -> WebSocket = { request, listener -> http.newWebSocket(request, listener) }

        const val RETRY_FIRST_MS = 500L
        const val RETRY_MAX_MS = 5_000L

        /**
         * The Socket.IO address for a WebSocket (Engine.IO 4): the session's `signal` (call-protocol.md
         * section 1, the call service's socket: its path kept, ws for http, wss otherwise) when the
         * server named one (NativeSession.signalUrl), else the site's own `/socket.io/`.
         */
        fun urlOf(base: String, signal: String? = null): String {
            if (signal == null) return base.trimEnd('/').replaceFirst("https://", "wss://") + "/socket.io/?EIO=4&transport=websocket"
            val uri = URI(signal)
            val scheme = if (uri.scheme.equals("http", true) || uri.scheme.equals("ws", true)) "ws" else "wss"
            val port = if (uri.port == -1) "" else ":${uri.port}"
            val path = uri.rawPath?.takeIf { it.isNotEmpty() } ?: "/socket.io/"
            return "$scheme://${uri.host}$port$path?EIO=4&transport=websocket"
        }
    }
}
