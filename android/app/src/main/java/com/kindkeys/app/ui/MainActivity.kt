package com.kindkeys.app.ui

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.text.InputType
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Api
import com.kindkeys.app.data.DeviceStatus
import com.kindkeys.app.data.HeartbeatWorker
import com.kindkeys.app.data.Prefs
import org.json.JSONObject
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.UUID

/** First-run setup for both phones, and the home screen on a child's phone. */
class MainActivity : Activity() {
    private val prefs by lazy { Prefs(this) }
    private var screen = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        route()
    }

    override fun onResume() {
        super.onResume()
        if (prefs.role == Prefs.ROLE_CHILD) childHome() // refresh the ✓ marks after visiting Settings
    }

    private fun route() {
        when (prefs.role) {
            Prefs.ROLE_PARENT -> {
                startActivity(Intent(this, ParentActivity::class.java))
                finish()
            }
            Prefs.ROLE_CHILD -> childHome()
            else -> welcome()
        }
    }

    // ---- first run -------------------------------------------------------------------------------

    private fun welcome() {
        screen = "welcome"
        val p = Page(this)
        p.title("KindKeys")
        p.body("Helps kids think twice before sending something hurtful, and lets a parent know if they send it anyway. Works with the phone's own keyboard.")
        p.heading("Server address")
        val server = p.input("http://192.168.1.20:8787", prefs.serverUrl, InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI)
        p.muted("Shown in the window where the KindKeys server is running on your computer.")
        val err = p.error()
        p.text("", bottom = 4)
        p.button("This is my child's phone", primary = true) { if (saveServer(server.text.toString(), err)) childLink() }
        p.button("I'm the parent") { if (saveServer(server.text.toString(), err)) parentLink() }
    }

    private fun saveServer(input: String, err: TextView): Boolean {
        val url = Api.normalizeUrl(input)
        if (url.isEmpty()) {
            err.showError("Enter the server address first.")
            return false
        }
        prefs.serverUrl = url
        return true
    }

    private fun childLink() {
        screen = "childLink"
        val p = Page(this)
        p.title("Link this phone")
        p.card {
            p.text("What KindKeys does on this phone", 16f, bold = true, parent = this)
            listOf(
                "Checks messages as they're typed, here on the phone. It keeps the phone's normal keyboard. Nothing leaves the phone while typing.",
                "Shows a warning when a message looks hurtful, and asks “Are you sure?” when Send is tapped.",
                "If a flagged message is sent anyway, your parent sees the message, which app it was sent in, and the chat name.",
                "Never reads password fields. A notification shows whenever KindKeys is on.",
            ).forEach { p.text("•  $it", 15f, parent = this, bottom = 6) }
        }
        p.heading("Pairing code from your parent")
        val code = p.input("6-digit code", type = InputType.TYPE_CLASS_NUMBER)
        p.heading("Name for this phone")
        val name = p.input("e.g. Sam's phone", "", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS)
        val err = p.error()
        p.button("Link to parent", primary = true) { btn ->
            btn.isEnabled = false
            btn.alpha = 0.6f
            val n = name.text.toString().trim().ifEmpty { "${Build.MODEL}" }
            bg({ Api(prefs.serverUrl).pair(code.text.toString().trim(), n) }) { r ->
                btn.isEnabled = true
                btn.alpha = 1f
                r.onSuccess { j ->
                    prefs.deviceToken = j.getString("device_token")
                    prefs.deviceName = n
                    prefs.role = Prefs.ROLE_CHILD
                    HeartbeatWorker.schedule(this)
                    HeartbeatWorker.now(this)
                    childHome()
                }.onFailure { err.showError(friendly(it, prefs.serverUrl)) }
            }
        }
        p.link("Back") { welcome() }
    }

    private fun parentLink() {
        screen = "parentLink"
        val p = Page(this)
        p.title("Parent setup")
        p.body("Create a family to get your parent key and a code to link your child's phone.")
        val err = p.error()
        p.button("Create a new family", primary = true) { btn ->
            btn.isEnabled = false
            bg({ Api(prefs.serverUrl).createFamily() }) { r ->
                btn.isEnabled = true
                r.onSuccess { j -> showNewKey(j.getString("parent_key")) }
                    .onFailure { err.showError(friendly(it, prefs.serverUrl)) }
            }
        }
        p.heading("Already have a parent key?")
        val key = p.input("pk_…", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD)
        p.button("Sign in") { btn ->
            val k = key.text.toString().trim()
            btn.isEnabled = false
            bg({ Api(prefs.serverUrl).family(k) }) { r ->
                btn.isEnabled = true
                r.onSuccess { becomeParent(k) }.onFailure { err.showError(friendly(it, prefs.serverUrl)) }
            }
        }
        p.link("Back") { welcome() }
    }

    private fun showNewKey(key: String) {
        AlertDialog.Builder(this)
            .setTitle("Save your parent key")
            .setMessage("This key is the only way back into your family's alerts, here or on the web dashboard. Keep it somewhere safe.\n\n$key")
            .setCancelable(false)
            .setNeutralButton("Copy") { _, _ ->
                getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("KindKeys parent key", key))
                becomeParent(key)
            }
            .setPositiveButton("I've saved it") { _, _ -> becomeParent(key) }
            .show()
    }

    private fun becomeParent(key: String) {
        prefs.parentKey = key
        prefs.role = Prefs.ROLE_PARENT
        startActivity(Intent(this, ParentActivity::class.java))
        finish()
    }

    // ---- child's phone home ------------------------------------------------------------------

    private fun childHome() {
        screen = "child"
        val p = Page(this)
        val on = DeviceStatus.guardEnabled(this)
        val notif = Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        p.title(if (on) "KindKeys is on" else "Finish setting up")
        p.muted("Linked as ${prefs.deviceName}. Alerts go to your parent.")

        step(p, on, "Turn on KindKeys protection",
            "Android calls this an accessibility service. It lets KindKeys check what's typed in other apps while the phone keeps its normal keyboard.",
            if (on) null else "Turn on" to { disclosure() })
        if (!on && Build.VERSION.SDK_INT >= 33) {
            p.muted("If KindKeys is greyed out in the list: open App info, tap ⋮ in the top corner, choose “Allow restricted settings”, then try again.")
            p.link("Open App info") {
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            step(p, notif, "Allow the KindKeys notification",
                "Shows a small notification while protection is on, so it's never hidden.",
                if (notif) null else "Allow" to { requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1) })
        }

        p.heading("Try it")
        p.input("Type a message to test…", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
        p.muted("Type “nobody likes you” to see the warning. Messages typed here aren't sent to anyone.")

        p.heading("This phone")
        p.link("Unlink this phone", danger = true) { confirmUnlink() }
        HeartbeatWorker.now(this)
    }

    private fun step(p: Page, done: Boolean, title: String, body: String, action: Pair<String, () -> Unit>?) {
        p.card {
            p.text((if (done) "✅  " else "○  ") + title, 17f, bold = true, parent = this, bottom = 4)
            p.text(body, 14f, R.color.muted, parent = this)
            action?.let { (label, go) -> p.button(label, primary = true, parent = this) { go() } }
        }
    }

    /** Google Play requires a clear explanation before sending someone to turn on an accessibility service. */
    private fun disclosure() {
        AlertDialog.Builder(this)
            .setTitle("Turn on KindKeys protection?")
            .setMessage(
                "KindKeys uses Android's accessibility service to:\n\n" +
                    "• read text typed in apps on this phone, so it can check messages for hurtful content. Checking happens on the phone.\n" +
                    "• read the chat name at the top of the screen\n" +
                    "• show warnings over other apps, and ask “Are you sure?” when Send is tapped\n\n" +
                    "If a message it flags is sent anyway, the message, the app and the chat name are sent to your parent's KindKeys server. " +
                    "Password fields are never read. Nothing else leaves the phone.\n\n" +
                    "On the next screen, tap “KindKeys protection” and turn it on.",
            )
            .setPositiveButton("Continue") { _, _ -> startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)) }
            .setNegativeButton("Not now", null)
            .show()
    }

    private fun confirmUnlink() {
        AlertDialog.Builder(this)
            .setTitle("Unlink this phone?")
            .setMessage("Your parent will be told this phone was unlinked, and it will stop sending alerts.")
            .setPositiveButton("Unlink") { _, _ ->
                val token = prefs.deviceToken
                val server = prefs.serverUrl
                val note = JSONObject()
                    .put("client_id", UUID.randomUUID().toString())
                    .put("level", "info")
                    .put("message", "KindKeys was unlinked on this phone.")
                    .put("occurred_at", Instant.now().truncatedTo(ChronoUnit.SECONDS).toString())
                bg({ if (token != null) Api(server).postAlert(token, note) }) {
                    prefs.clear()
                    prefs.serverUrl = server
                    welcome()
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (prefs.role == Prefs.ROLE_CHILD) childHome()
    }
}
