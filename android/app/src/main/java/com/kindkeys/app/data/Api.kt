package com.kindkeys.app.data

import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

class ApiException(val code: Int, message: String) : IOException(message)

/** Client for the ReThink server (server/src/app.ts). Blocking: call it from a background thread or a Worker. */
class Api(baseUrl: String) {
    val base = normalizeUrl(baseUrl)

    fun get(path: String, token: String? = null) = call("GET", path, token)
    fun post(path: String, token: String? = null, body: JSONObject = JSONObject()) = call("POST", path, token, body)
    fun put(path: String, token: String?, body: JSONObject) = call("PUT", path, token, body)
    fun delete(path: String, token: String?, body: JSONObject? = null) = call("DELETE", path, token, body)

    fun call(method: String, path: String, token: String? = null, body: JSONObject? = null): JSONObject {
        if (base.isEmpty()) throw IOException("Choose a server first, under Server Settings.")
        val conn = (URL(base + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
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
            if (code !in 200..299) throw ApiException(code, json.optString("error").ifEmpty { "The server answered $code." })
            return json
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        private val LOCAL = Regex("^(localhost|127\\.|10\\.|192\\.168\\.|172\\.(1[6-9]|2\\d|3[01])\\.|[^/]*\\.local(:|/|$))")

        /** Adds https:// (or http:// for a server on this computer or home network) and drops a trailing /. */
        fun normalizeUrl(input: String): String {
            var s = input.trim().trimEnd('/')
            if (s.isEmpty()) return s
            if (!s.startsWith("http://") && !s.startsWith("https://")) s = (if (LOCAL.containsMatchIn(s)) "http://" else "https://") + s
            return s
        }
    }
}
