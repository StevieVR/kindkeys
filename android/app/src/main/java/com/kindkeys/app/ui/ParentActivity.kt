package com.kindkeys.app.ui

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.text.format.DateUtils
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Api
import com.kindkeys.app.data.ApiException
import com.kindkeys.app.data.ParentPollWorker
import com.kindkeys.app.data.Prefs
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant

/** Parent's phone: alerts, linked phones, pairing codes and notification settings. */
class ParentActivity : Activity() {
    private val prefs by lazy { Prefs(this) }

    override fun onResume() {
        super.onResume()
        if (prefs.parentKey == null) return signOut()
        render(null, null, loading = true)
        refresh()
    }

    private fun refresh() {
        val key = prefs.parentKey ?: return
        bg({ Api(prefs.serverUrl).let { it.family(key) to it.alerts(key) } }) { r ->
            r.onSuccess { (fam, alerts) ->
                render(fam, alerts)
                var newest = prefs.lastSeenAlertId
                for (i in 0 until alerts.length()) newest = maxOf(newest, alerts.getJSONObject(i).getLong("id"))
                prefs.lastSeenAlertId = newest
            }.onFailure {
                if (it is ApiException && it.code == 401) signOut() else render(null, null, error = friendly(it, prefs.serverUrl))
            }
        }
    }

    private fun render(fam: JSONObject?, alerts: JSONArray?, loading: Boolean = false, error: String? = null) {
        val p = Page(this)
        p.title("Alerts")
        p.link("Refresh") { render(fam, alerts, loading = true); refresh() }
        if (loading) p.muted("Loading…")
        error?.let { p.card(bgRes = R.color.warn_bg) { p.text(it, 15f, R.color.warn_ink, parent = this) } }

        if (alerts != null) {
            if (alerts.length() == 0) {
                p.card {
                    p.text("🌤  No alerts", 17f, bold = true, parent = this, bottom = 4)
                    p.text("Nothing flagged has been sent. Alerts appear here when your child sends a message KindKeys flagged as hurtful, or one that suggests they may be struggling.", 14f, R.color.muted, parent = this)
                }
            }
            for (i in 0 until alerts.length()) alertCard(p, alerts.getJSONObject(i))
        }

        fam?.let { f ->
            p.heading("Phones")
            val devs = f.getJSONArray("devices")
            if (devs.length() == 0) p.muted("No phones linked yet. Tap “Link a child's phone” below.")
            for (i in 0 until devs.length()) deviceCard(p, devs.getJSONObject(i))
        }

        p.heading("Link a child's phone")
        p.button("Show a pairing code", primary = true) { showPairingCode() }

        p.heading("Settings")
        p.button(if (prefs.parentNotifications) "Notifications on ✓ (tap to turn off)" else "Turn on alert notifications") {
            setNotifications(!prefs.parentNotifications)
        }
        p.muted("Your phone checks for new alerts about every 15 minutes. The web dashboard on your computer updates every 15 seconds.")
        p.link("Show my parent key") {
            AlertDialog.Builder(this).setTitle("Parent key").setMessage(prefs.parentKey)
                .setPositiveButton("Copy") { _, _ ->
                    getSystemService(ClipboardManager::class.java)
                        .setPrimaryClip(ClipData.newPlainText("KindKeys parent key", prefs.parentKey))
                }
                .setNegativeButton("Close", null).show()
        }
        p.link("Sign out of this phone") { signOut() }
    }

    private fun alertCard(p: Page, a: JSONObject) {
        val level = a.optString("level")
        val (label, bgRes, inkRes) = when (level) {
            "wellbeing" -> Triple("WELLBEING", R.color.well_bg, R.color.well_ink)
            "info" -> Triple("INFO", R.color.line, R.color.ink)
            else -> Triple("HURTFUL", R.color.warn_bg, R.color.warn_ink)
        }
        p.card {
            val top = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.HORIZONTAL }
            addView(top)
            top.addView(TextView(this@ParentActivity).apply {
                text = label
                textSize = 11f
                typeface = Typeface.DEFAULT_BOLD
                letterSpacing = 0.06f
                setTextColor(getColor(inkRes))
                setPadding(dp(10), dp(3), dp(10), dp(3))
                background = GradientDrawable().apply { cornerRadius = dp(99).toFloat(); setColor(getColor(bgRes)) }
            })
            top.addView(TextView(this@ParentActivity).apply {
                text = "   " + whenText(a.optString("occurred_at").ifEmpty { a.optString("received_at") })
                textSize = 13f
                setTextColor(getColor(R.color.muted))
            })
            p.text("", 4f, parent = this, bottom = 4)
            fun row(k: String, v: String?) {
                if (!v.isNullOrBlank()) p.text("$k:  $v", 14f, parent = this, bottom = 2)
            }
            row("Phone", a.optString("device_name"))
            row("App", a.optString("app_name").ifEmpty { a.optString("app_package") })
            row("Sent to", a.optString("recipient").ifEmpty { "Unknown" }.takeIf { level != "info" })
            val reason = a.optString("reason")
            row("Why", if (reason.isNotEmpty()) "matched “$reason”" else if (a.has("score") && !a.isNull("score")) "AI confidence ${(a.getDouble("score") * 100).toInt()}%" else null)
            p.card(parent = this, bgRes = R.color.bg) { p.text(a.optString("message"), 16f, parent = this) }
            if (level == "wellbeing") {
                p.text("This message suggests your child may be going through something hard. A calm, caring check-in usually helps more than a confrontation. In the US you can call or text 988 for guidance any time.", 13f, R.color.muted, parent = this)
            }
            p.link("Delete", parent = this) { deleteAlert(a.getLong("id")) }
        }
    }

    private fun deviceCard(p: Page, d: JSONObject) {
        p.card {
            p.text(d.optString("name"), 16f, bold = true, parent = this, bottom = 2)
            val s = d.optJSONObject("status")
            val platform = if (d.optString("platform") == "ios") "iPhone" else "Android"
            p.text("$platform · last seen ${whenText(d.optString("last_seen"))}", 13f, R.color.muted, parent = this, bottom = 4)
            val status = when {
                s == null -> "Waiting for first check-in"
                d.optString("platform") == "ios" -> "Keyboard last used ${whenText(s.optString("keyboard_used_at"))}"
                s.optBoolean("guard_enabled") -> "✅ Protection on"
                else -> "⚠️ Protection is OFF on this phone"
            }
            p.text(status, 14f, parent = this, bottom = 4)
            p.link("Unlink", danger = true, parent = this) {
                AlertDialog.Builder(this@ParentActivity)
                    .setMessage("Unlink ${d.optString("name")}? It will stop sending alerts until it's linked again.")
                    .setPositiveButton("Unlink") { _, _ ->
                        bg({ Api(prefs.serverUrl).unlinkDevice(prefs.parentKey!!, d.getString("id")) }) { refresh() }
                    }
                    .setNegativeButton("Cancel", null).show()
            }
        }
    }

    private fun showPairingCode() {
        bg({ Api(prefs.serverUrl).newPairingCode(prefs.parentKey!!) }) { r ->
            r.onSuccess { j ->
                AlertDialog.Builder(this)
                    .setTitle("Pairing code: ${j.getString("pairing_code")}")
                    .setMessage(
                        "On your child's phone, open KindKeys and choose “This is my child's phone”.\n\n" +
                            "Server address: ${prefs.serverUrl}\nCode: ${j.getString("pairing_code")}\n\n" +
                            "The code works for 30 minutes.",
                    )
                    .setPositiveButton("Done") { _, _ -> refresh() }
                    .show()
            }.onFailure { render(null, null, error = friendly(it, prefs.serverUrl)) }
        }
    }

    private fun deleteAlert(id: Long) {
        AlertDialog.Builder(this).setMessage("Delete this alert? This can't be undone.")
            .setPositiveButton("Delete") { _, _ -> bg({ Api(prefs.serverUrl).deleteAlert(prefs.parentKey!!, id) }) { refresh() } }
            .setNegativeButton("Cancel", null).show()
    }

    private fun setNotifications(on: Boolean) {
        if (on && Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
            return
        }
        prefs.parentNotifications = on
        ParentPollWorker.setEnabled(this, on)
        refresh()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 2 && grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) setNotifications(true)
    }

    private fun whenText(iso: String?): String {
        if (iso.isNullOrBlank()) return "never"
        return try {
            DateUtils.getRelativeTimeSpanString(Instant.parse(iso).toEpochMilli()).toString()
        } catch (e: Exception) {
            iso
        }
    }

    private fun signOut() {
        ParentPollWorker.setEnabled(this, false)
        val server = prefs.serverUrl
        prefs.clear()
        prefs.serverUrl = server
        startActivity(Intent(this, MainActivity::class.java))
        finish()
    }
}
