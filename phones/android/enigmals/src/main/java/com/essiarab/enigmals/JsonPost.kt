package com.essiarab.enigmals

import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * The kit's own small requests (a ring's Decline, the host's pairing and checklist): a JSON body
 * POSTed over HTTPS, no redirect followed, no cookie, no cache, 8 s. The answer's body is not read.
 */
internal object JsonPost {
    private const val TIMEOUT_MS = 8000

    /** POSTs `body` to `url`: the answer's HTTP status. Throws when the network fails. */
    @JvmStatic
    @Throws(IOException::class)
    fun post(url: String, body: JSONObject): Int {
        // HTTPS by the app's network security config (cleartext off; a debug build may allow a local stack)
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            return connection.responseCode
        } finally {
            connection.disconnect()
        }
    }
}
