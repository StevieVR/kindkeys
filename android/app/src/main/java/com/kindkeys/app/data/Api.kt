package com.kindkeys.app.data

import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

class ApiException(val code: Int, message: String) : IOException(message)

/**
 * Cloudflare's "not a robot" check, which the server asks for after a few wrong passwords or codes. The screen in
 * front shows it (IosActivity sets [show]); a request waiting for it is sent again with the answer.
 */
object RobotCheck {
    /** Shows the check for this site key and message, then calls back with the answer, or null if it was cancelled. */
    @Volatile var show: ((siteKey: String, message: String, done: (String?) -> Unit) -> Unit)? = null

    /** Waits (on a background thread) for someone to do the check. Null if nothing can show it, or it was cancelled. */
    fun answer(siteKey: String, message: String): String? {
        val shower = show ?: return null
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        val latch = CountDownLatch(1)
        var answer: String? = null
        Handler(Looper.getMainLooper()).post {
            runCatching { shower(siteKey, message) { answer = it; latch.countDown() } }.onFailure { latch.countDown() }
        }
        latch.await(10, TimeUnit.MINUTES)
        return answer
    }
}

/** Client for the ReThink server (server/src/app.ts). Blocking: call it from a background thread or a Worker. */
class Api(baseUrl: String) {
    val base = normalizeUrl(baseUrl)

    fun get(path: String, token: String? = null) = call("GET", path, token)
    fun post(path: String, token: String? = null, body: JSONObject = JSONObject()) = call("POST", path, token, body)
    fun put(path: String, token: String?, body: JSONObject) = call("PUT", path, token, body)
    fun delete(path: String, token: String?, body: JSONObject? = null) = call("DELETE", path, token, body)
    fun patch(path: String, token: String?, body: JSONObject) = call("PATCH", path, token, body)

    /** A picture or other file, as it is. */
    fun bytes(path: String, token: String?): ByteArray {
        if (base.isEmpty()) throw IOException("ReThink isn't set up on this phone.")
        val conn = (URL(base + path).openConnection() as HttpURLConnection).apply {
            connectTimeout = 10_000
            readTimeout = 15_000
            instanceFollowRedirects = false
            if (token != null) setRequestProperty("Authorization", "Bearer $token")
        }
        try {
            val code = conn.responseCode
            if (code !in 200..299) throw ApiException(code, "The server answered $code.")
            return conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
    }

    fun call(method: String, path: String, token: String? = null, body: JSONObject? = null): JSONObject {
        if (base.isEmpty()) throw IOException("ReThink isn't set up on this phone.")
        val conn = (URL(base + path).openConnection() as HttpURLConnection).apply {
            // HttpURLConnection can't send PATCH: it goes as POST, saying it means PATCH.
            requestMethod = if (method == "PATCH") "POST" else method
            if (method == "PATCH") setRequestProperty("X-HTTP-Method-Override", "PATCH")
            connectTimeout = 10_000
            readTimeout = 15_000
            instanceFollowRedirects = false
            setRequestProperty("Accept", "application/json")
            if (token != null) setRequestProperty("Authorization", "Bearer $token")
        }
        try {
            if (body != null) {
                conn.doOutput = true
                conn.setRequestProperty("Content-Type", "application/json")
                conn.outputStream.use { it.write(body.toString().toByteArray()) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            val json = runCatching { if (text.isBlank()) JSONObject() else JSONObject(text) }.getOrElse { JSONObject() }
            if (code == 428 && body != null && json.optString("captcha").isNotEmpty()) {
                val answer = RobotCheck.answer(json.getString("captcha"), json.optString("error"))
                if (answer != null) return call(method, path, token, JSONObject(body.toString()).put("captcha", answer))
            }
            if (code !in 200..299) throw ApiException(code, json.optString("error").ifEmpty { "The server answered $code." })
            return json
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        /** A server on this computer, the emulator's host or the home network: an address, not a name that starts like one. */
        private val LOCAL = Regex(
            "^(localhost|127(\\.\\d{1,3}){3}|10(\\.\\d{1,3}){3}|192\\.168(\\.\\d{1,3}){2}|172\\.(1[6-9]|2\\d|3[01])(\\.\\d{1,3}){2}|[a-z0-9-]+\\.local)(:\\d+)?(/|$)",
            RegexOption.IGNORE_CASE,
        )

        /**
         * Adds https:// (or http:// for a server on this computer or home network) and drops a trailing /.
         * Unencrypted http only ever goes to such a server, as on iPhone: anywhere else it becomes https.
         */
        fun normalizeUrl(input: String): String {
            val s = input.trim().trimEnd('/')
            if (s.isEmpty() || s.startsWith("https://", ignoreCase = true)) return s
            val bare = if (s.startsWith("http://", ignoreCase = true)) s.substring(7) else s
            return (if (LOCAL.containsMatchIn(bare)) "http://" else "https://") + bare
        }
    }
}
