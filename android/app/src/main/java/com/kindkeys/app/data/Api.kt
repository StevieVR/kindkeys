package com.kindkeys.app.data

import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

class ApiException(val code: Int, message: String) : IOException(message)

/** Client for server/kindkeys_server.py. Blocking: call from a background thread or a Worker. */
class Api(baseUrl: String) {
    private val base = normalizeUrl(baseUrl)

    private fun call(method: String, path: String, token: String? = null, body: JSONObject? = null): JSONObject {
        if (base.isEmpty()) throw IOException("No server address set")
        val conn = (URL(base + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 10_000
            readTimeout = 15_000
            setRequestProperty("Accept", "application/json")
            setRequestProperty("Content-Type", "application/json")
            if (token != null) setRequestProperty("Authorization", "Bearer $token")
        }
        try {
            if (body != null) {
                conn.doOutput = true
                conn.outputStream.use { it.write(body.toString().toByteArray()) }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            val json = if (text.isBlank()) JSONObject() else JSONObject(text)
            if (code !in 200..299) throw ApiException(code, json.optString("error", "Server error $code"))
            return json
        } finally {
            conn.disconnect()
        }
    }

    // Parent
    fun createFamily() = call("POST", "/api/families")
    fun family(parentKey: String) = call("GET", "/api/family", parentKey)
    fun newPairingCode(parentKey: String) = call("POST", "/api/family/pairing-code", parentKey)
    fun alerts(parentKey: String, after: Long = 0): JSONArray =
        call("GET", "/api/alerts?after=$after&limit=200", parentKey).getJSONArray("alerts")
    fun deleteAlert(parentKey: String, id: Long) = call("DELETE", "/api/alerts/$id", parentKey)
    fun unlinkDevice(parentKey: String, deviceId: String) = call("DELETE", "/api/devices/$deviceId", parentKey)

    // Child
    fun pair(code: String, deviceName: String) = call(
        "POST", "/api/pair",
        body = JSONObject().put("code", code).put("device_name", deviceName).put("platform", "android"),
    )
    fun postAlert(deviceToken: String, alert: JSONObject) = call("POST", "/api/alerts", deviceToken, alert)
    fun heartbeat(deviceToken: String, status: JSONObject) =
        call("POST", "/api/heartbeat", deviceToken, JSONObject().put("status", status))

    companion object {
        fun normalizeUrl(input: String): String {
            var s = input.trim().trimEnd('/')
            if (s.isNotEmpty() && !s.startsWith("http://") && !s.startsWith("https://")) s = "http://$s"
            return s
        }
    }
}
