package com.kindkeys.app.ui

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.text.InputType
import android.view.Gravity
import android.view.ViewGroup
import android.view.View
import android.widget.EditText
import android.widget.ImageView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.check.PhotoCheck
import com.kindkeys.app.R
import com.kindkeys.app.data.Api
import com.kindkeys.app.data.ApiException
import com.kindkeys.app.data.Notifier
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Protections
import com.kindkeys.app.data.Rules
import com.kindkeys.app.data.Schedule
import com.kindkeys.app.data.Sync
import com.kindkeys.app.data.SyncWorker
import com.kindkeys.app.data.Usage
import com.kindkeys.app.data.Locator
import com.kindkeys.app.guard.AdminReceiver
import com.kindkeys.app.guard.FilterVpn
import com.kindkeys.app.guard.IncomingWatch
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime

/** First run for both phones, linking a child's phone, and the home screen on a child's phone. */
class MainActivity : IosActivity() {
    private val prefs by lazy { Prefs(this) }
    private val main = Handler(Looper.getMainLooper())
    private var screen = ""
    private var pendingLink: Uri? = null
    /** Agree and Continue was tapped on the page saying what ReThink does on this phone. */
    private var agreed = false
    private var poll: Runnable? = null
    private var page: Page? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A test build can be pointed at a test server from adb (see Prefs.serverUrl); release builds ignore this.
        intent?.getStringExtra("server")?.let { if (prefs.testBuild) prefs.serverUrl = Api.normalizeUrl(it) }
        agreed = savedInstanceState?.getBoolean("agreed") == true
        if (takeGoogle(intent)) return
        takeLink(intent)
        route()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (takeGoogle(intent)) return
        if (!takeLink(intent) || prefs.role != null) return
        // Scanned after agreeing to what ReThink does (the usual way: Agree and Continue, then Scan QR Code): straight
        // to waiting for approval. Opened before that, the page saying what ReThink does comes first.
        val link = pendingLink
        if (agreed && link != null) { pendingLink = null; claimFromLink(link) } else childIntro()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean("agreed", agreed)
    }

    override fun onResume() {
        super.onResume()
        when (screen) {
            "setup" -> setup()
            "home" -> childHome()
        }
    }

    override fun onDestroy() {
        stopPolling()
        super.onDestroy()
    }

    /** A rethink://link address from the QR code a parent shows, opened by the Camera app. */
    private fun takeLink(i: Intent?): Boolean {
        val uri = i?.data ?: return false
        if (uri.scheme != "rethink" || uri.host != "link") return false
        pendingLink = uri
        return true
    }

    private fun route() {
        when {
            prefs.role == Prefs.ROLE_PARENT && prefs.parentToken != null -> {
                replaceWith(Intent(this, ParentActivity::class.java), animate = false)
            }
            prefs.isLinkedChild -> if (prefs.setupDone) childHome() else setup()
            pendingLink != null -> {
                val link = pendingLink
                if (agreed && link != null) { pendingLink = null; claimFromLink(link) } else childIntro()
            }
            else -> welcome()
        }
    }

    // ---- welcome -------------------------------------------------------------------------------------

    private fun welcome() {
        screen = "welcome"
        stopPolling()
        val p = Page(this, null, large = false)
        p.space(28)
        // The logo on its own, in the text colour, so it sits on the page like the title under it.
        p.add(ImageView(this).apply {
            setImageResource(R.drawable.logo_mark)
            contentDescription = null
        }.also { it.layoutParams = LinearLayout.LayoutParams(dp(54), dp(56)) }, bottom = 10, width = dp(54), gravity = Gravity.CENTER_HORIZONTAL)
        p.text("ReThink", 36f, weight = 400, center = true, bottom = 4)
        p.subtitle("Keeping parents updated and kids safer online.", center = true)
        feature(p, "exclamationmark.triangle", "Think Before Sending", "A gentle warning when a message might hurt someone.")
        feature(p, "hourglass", "Healthy Screen Time", "Daily limits, downtime and app limits your family agrees on.")
        feature(p, "person.2", "Parents Stay in the Loop", "Alerts, requests and location, all in one place.")
        p.space(20)
        p.button("I'm a Parent") { parentStart() }.contentDescription = "I'm a Parent"
        p.button("Set Up My Child's Phone", prominent = false) { childIntro() }
    }

    private fun feature(p: Page, symbol: String, title: String, body: String) {
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(dp(8), 0, dp(8), 0) }
        row.addView(glyphView(symbol, col(R.color.ink), 32).apply { (layoutParams as LinearLayout.LayoutParams).marginEnd = dp(16) })
        val texts = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        texts.addView(TextView(this).apply { text = title; textSize = 16f; typeface = Fonts.medium; setTextColor(col(R.color.ink)) })
        texts.addView(TextView(this).apply { text = body; textSize = 15f; setTextColor(col(R.color.muted)) })
        row.addView(texts, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        p.add(row, bottom = 18)
    }

    // ---- parents ---------------------------------------------------------------------------------

    private fun parentStart() {
        screen = "parent"
        val p = Page(this, null, back = { welcome() }, large = false)
        p.hero("person.2", "Set Up as a Parent", "Create an account to link your children's phones, choose their limits and get alerts.")
        p.button("Create Account") { accountForm(signUp = true) }
        p.button("Sign In", prominent = false) { accountForm(signUp = false) }
    }

    private fun accountForm(signUp: Boolean, problem: String? = null) {
        screen = "account"
        val p = Page(this, if (signUp) "Create Account" else "Sign In", back = { parentStart() })
        var name: EditText? = null
        lateinit var email: EditText
        lateinit var password: EditText
        if (signUp) name = p.outlined("Name", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS or InputType.TYPE_TEXT_VARIATION_PERSON_NAME)
        email = p.outlined("Email", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS)
        password = p.outlined("Password", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD, bottom = 8)
        if (signUp) {
            p.text("Use 8 or more characters for your password.", 14f, R.color.muted, bottom = 8)
                .apply { setPadding(dp(16), 0, dp(16), 0) }
        }
        // Parents only: a box to tick, agreeing to the terms and the privacy policy, each a tap away.
        val agree = if (!signUp) null else android.widget.CheckBox(this).apply {
            val words = android.text.SpannableString("I'm 18 or over and agree to the Terms of Service and Privacy Policy.")
            for ((label, page) in listOf("Terms of Service" to "/terms.html", "Privacy Policy" to "/privacy.html")) {
                val at = words.indexOf(label)
                words.setSpan(object : android.text.style.ClickableSpan() {
                    override fun onClick(v: View) {
                        runCatching { startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(prefs.serverUrl.trimEnd('/') + page))) }
                    }
                    override fun updateDrawState(ds: android.text.TextPaint) { ds.color = col(R.color.ink); ds.isUnderlineText = true }
                }, at, at + label.length, 0)
            }
            text = words; textSize = 14f; setTextColor(col(R.color.muted)); typeface = Fonts.regular
            movementMethod = android.text.method.LinkMovementMethod.getInstance()
            buttonTintList = android.content.res.ColorStateList.valueOf(col(R.color.ink))
            setPadding(dp(8), 0, 0, 0)
        }.also { p.add(it, bottom = 16) }
        val err = p.error()
        val go = p.button(if (signUp) "Continue" else "Sign In") { b ->
            b.enabled(false)
            val address = email.text.toString().trim()
            val body = JSONObject().put("email", address).put("password", password.text.toString())
            name?.let { body.put("name", it.text.toString().trim()) }
            if (agree != null) body.put("acceptTerms", agree.isChecked)
            if (signUp) {
                // A code goes to the email first, to show it's theirs: the account is made on the next page.
                bg({ prefs.api.post("/v1/auth/signup/code", null, body) }) { r ->
                    b.enabled(true)
                    r.onSuccess { hint(IosActivity.Move.PUSH); signUpCode(body) }.onFailure { err.showError(friendly(it)) }
                }
                return@button
            }
            body.put("deviceName", Build.MODEL)
            bg({ prefs.api.post("/v1/auth/signin", null, body) }) { r ->
                b.enabled(true)
                r.onSuccess { j -> becomeParent(j.getString("token")) }
                    .onFailure { err.showError(friendly(it)) }
            }
        }
        // Sign in with Google, once it's set up on the server. A new account with it needs the box ticked too.
        val or = orLine().apply { visibility = View.GONE }.also { p.add(it, bottom = 12) }
        val google = googleButton { startGoogle(signUp, agree?.isChecked == true) }.apply { visibility = View.GONE }.also { p.add(it) }
        bg({ prefs.api.get("/v1/auth/options") }) { r ->
            if (r.getOrNull()?.optBoolean("google") == true) { or.visibility = View.VISIBLE; google.visibility = View.VISIBLE }
        }
        agree?.let { box -> go.enabled(false); google.enabled(false); box.setOnCheckedChangeListener { _, on -> go.enabled(on); google.enabled(on) } }
        if (problem != null) err.showError(problem)
        if (!signUp) p.add(TextView(this).apply {
            text = "Forgot Password?"; textSize = 15f; setTextColor(col(R.color.accent)); gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(8)); setOnClickListener { hint(IosActivity.Move.PUSH); forgotPassword(email.text.toString().trim()) }
        })
        (name ?: email).requestFocus()
    }

    // ---- Sign in with Google ------------------------------------------------------------------------
    // In the phone's browser (Google doesn't sign in inside apps), through ReThink's server, which sends the browser
    // back to rethink://auth with a one-time code. The code is swapped for a sign-in with a secret only this app has.

    private fun startGoogle(signUp: Boolean, terms: Boolean) {
        val random = java.security.SecureRandom()
        val flags = android.util.Base64.URL_SAFE or android.util.Base64.NO_PADDING or android.util.Base64.NO_WRAP
        fun key(n: Int) = android.util.Base64.encodeToString(ByteArray(n).also { random.nextBytes(it) }, flags)
        val state = key(24)
        val verifier = key(32)
        val challenge = android.util.Base64.encodeToString(java.security.MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()), flags)
        prefs.googleSignIn = JSONObject().put("state", state).put("verifier", verifier).put("signUp", signUp).toString()
        val start = Uri.parse(prefs.serverUrl.trimEnd('/') + "/v1/auth/google/start").buildUpon()
            .appendQueryParameter("app", "android").appendQueryParameter("state", state).appendQueryParameter("challenge", challenge)
            .apply { if (terms) appendQueryParameter("terms", "1") }.build()
        runCatching { startActivity(Intent(Intent.ACTION_VIEW, start)) }
            .onFailure { accountForm(signUp, "There's no web browser on this phone to sign in with Google.") }
    }

    /** rethink://auth?... : back from Google. Signed in, or the form again saying what happened. */
    private fun takeGoogle(i: Intent?): Boolean {
        val uri = i?.data ?: return false
        if (uri.scheme != "rethink" || uri.host != "auth") return false
        i.data = null // taken once
        val started = prefs.googleSignIn?.let { runCatching { JSONObject(it) }.getOrNull() }
        prefs.googleSignIn = null
        if (prefs.role != null) { route(); return true }
        val signUp = started?.optBoolean("signUp") == true
        if (started == null || uri.getQueryParameter("state") != started.optString("state")) {
            accountForm(signUp, "That Google sign-in didn't work. Try again.")
            return true
        }
        when (val error = uri.getQueryParameter("error")) {
            null -> {}
            "terms" -> { accountForm(true, "There's no ReThink account for that Google account yet. To make one, tick the box to agree, then choose Continue with Google."); return true }
            else -> { accountForm(signUp, if (error == "cancelled") null else "Google couldn't confirm your email. Try again, or use your email and password."); return true }
        }
        accountForm(signUp)
        val body = JSONObject().put("code", uri.getQueryParameter("code") ?: "").put("verifier", started.optString("verifier")).put("deviceName", Build.MODEL)
        bg({ prefs.api.post("/v1/auth/google/finish", null, body) }) { r ->
            r.onSuccess { j -> becomeParent(j.getString("token")) }.onFailure { accountForm(signUp, friendly(it)) }
        }
        return true
    }

    /** Google's sign-in button, as Google asks for it (its "G", white with a grey edge, or dark at night), in ReThink's capsule shape. */
    private fun googleButton(onClick: () -> Unit): View {
        val night = (resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            minimumHeight = dp(56)
            setPadding(dp(24), 0, dp(24), 0)
            background = ripple(android.graphics.Color.parseColor(if (night) "#131314" else "#FFFFFF"), dpf(100f)).also { r ->
                (r.getDrawable(0) as? android.graphics.drawable.GradientDrawable)?.setStroke(dp(1), android.graphics.Color.parseColor(if (night) "#8E918F" else "#747775"))
            }
            isClickable = true
            contentDescription = "Continue with Google"
            morphWhenPressed(dpf(12f))
            setOnClickListener { if (isEnabled) { hint(IosActivity.Move.PUSH); onClick() } }
        }
        row.addView(ImageView(this).apply { setImageResource(R.drawable.google_g); importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO },
            LinearLayout.LayoutParams(dp(18), dp(18)).apply { marginEnd = dp(10) })
        row.addView(TextView(this).apply {
            text = "Continue with Google"; textSize = 16f; typeface = Fonts.medium; maxLines = 1
            setTextColor(android.graphics.Color.parseColor(if (night) "#E3E3E3" else "#1F1F1F"))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        })
        return row
    }

    /** "or", between two lines: between the form's own button and Google's. */
    private fun orLine(): View {
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(dp(4), dp(4), dp(4), 0) }
        fun line() = View(this).apply { setBackgroundColor(col(R.color.muted)); alpha = 0.35f }
        row.addView(line(), LinearLayout.LayoutParams(0, dp(1), 1f))
        row.addView(TextView(this).apply { text = "or"; textSize = 14f; setTextColor(col(R.color.muted)); setPadding(dp(12), 0, dp(12), 0) })
        row.addView(line(), LinearLayout.LayoutParams(0, dp(1), 1f))
        return row
    }

    /** A new account, step 2: the code emailed to show the email is theirs. Then the account is made, signed in. */
    private fun signUpCode(account: JSONObject) {
        screen = "signup code"
        val email = account.getString("email")
        val p = Page(this, "Check Your Email", back = { accountForm(signUp = true) })
        val words = p.subtitle("We emailed a 6-digit code to $email. It works for 15 minutes.")
        val code = p.outlined("6-digit code", type = InputType.TYPE_CLASS_NUMBER, bottom = 8).apply {
            filters = arrayOf(android.text.InputFilter.LengthFilter(6))
            setAutofillHints("emailOTPCode")
        }
        val err = p.error()
        p.button("Create Account") { b ->
            b.enabled(false)
            val body = JSONObject(account.toString()).put("code", code.text.toString().trim()).put("deviceName", Build.MODEL)
            bg({ prefs.api.post("/v1/auth/signup", null, body) }) { r ->
                b.enabled(true)
                r.onSuccess { j -> becomeParent(j.getString("token")) }.onFailure { err.showError(friendly(it)) }
            }
        }
        p.add(TextView(this).apply {
            text = "Send a New Code"; textSize = 15f; setTextColor(col(R.color.accent)); gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(8))
            setOnClickListener {
                isEnabled = false
                bg({ prefs.api.post("/v1/auth/signup/code", null, account) }) { r ->
                    isEnabled = true
                    r.onSuccess { words.text = "We emailed a new 6-digit code to $email. It works for 15 minutes."; code.setText("") }
                        .onFailure { err.showError(friendly(it)) }
                }
            }
        })
        code.requestFocus()
    }

    /** A forgotten password, step 1: the account's email, and ReThink emails a code to it. */
    private fun forgotPassword(given: String = "") {
        screen = "forgot"
        val p = Page(this, "Reset Password", back = { accountForm(signUp = false) })
        p.subtitle("Enter your account's email, and we'll send you a code to reset your password.")
        val email = p.outlined("Email", given, InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS, bottom = 8)
        val err = p.error()
        p.button("Send Code") { b ->
            b.enabled(false)
            val address = email.text.toString().trim()
            bg({ prefs.api.post("/v1/auth/reset", null, JSONObject().put("email", address)) }) { r ->
                b.enabled(true)
                r.onSuccess { hint(IosActivity.Move.PUSH); resetCode(address) }.onFailure { err.showError(friendly(it)) }
            }
        }
        email.requestFocus()
    }

    /** A forgotten password, step 2: the code from the email and a new password, then signed in. */
    private fun resetCode(email: String) {
        screen = "reset code"
        val p = Page(this, "Enter the Code", back = { forgotPassword(email) })
        p.subtitle("We emailed a 6-digit code to $email. It works for 15 minutes.")
        val code = p.outlined("6-digit code", type = InputType.TYPE_CLASS_NUMBER).apply {
            filters = arrayOf(android.text.InputFilter.LengthFilter(6))
            setAutofillHints("emailOTPCode")
        }
        val password = p.outlined("New password (8 or more characters)", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD, bottom = 8)
        val err = p.error()
        p.button("Reset Password") { b ->
            b.enabled(false)
            val body = JSONObject().put("email", email).put("code", code.text.toString().trim()).put("newPassword", password.text.toString())
            bg({ prefs.api.post("/v1/auth/reset/confirm", null, body) }) { r ->
                b.enabled(true)
                r.onSuccess { j -> becomeParent(j.getString("token")) }.onFailure { err.showError(friendly(it)) }
            }
        }
        p.add(TextView(this).apply {
            text = "Send a New Code"; textSize = 15f; setTextColor(col(R.color.accent)); gravity = Gravity.CENTER
            setPadding(0, dp(8), 0, dp(8)); setOnClickListener { hint(IosActivity.Move.PUSH); forgotPassword(email) }
        })
        code.requestFocus()
    }

    private fun becomeParent(token: String) {
        prefs.parentToken = token
        prefs.role = Prefs.ROLE_PARENT
        // A passcode for opening ReThink on this phone comes first.
        LockScreen.require(this) { replaceWith(Intent(this, ParentActivity::class.java).putExtra("welcome", true)) }
    }

    // ---- linking a child's phone ------------------------------------------------------------------------

    private fun childIntro() {
        screen = "intro"
        stopPolling()
        val p = Page(this, null, back = { pendingLink = null; welcome() }, large = false)
        p.hero("shield", "Set Up Your Child's Phone", "Do this on your child's phone, together with them.")
        p.section("What ReThink does on this phone") {
            row("Warns before hurtful messages are sent", sub = "Messages are checked on this phone, with its normal keyboard.", icon = icon("exclamationmark.triangle"))
            row("Tells your parent about those messages", sub = "Only ones sent after a warning, or that suggest you're struggling.", icon = icon("person"))
            row("Checks searches and websites", sub = "Your parent is told about worrying searches, and can see the websites and videos you open. Adult websites are blocked.", icon = icon("magnifyingglass"))
            row("Applies your family's screen time rules", sub = "Like downtime and app limits, if your parent sets them.", icon = icon("hourglass"))
            row("Shares location if your parent turns it on", sub = "You'll be asked first, and can always see that it's on.", icon = icon("location"))
            row("SOS, any time", sub = "One tap tells your parents you need help.", icon = icon("sos"))
            row("Always shows when it's on", sub = "A notification stays while ReThink is on. It never reads passwords.", icon = icon("bell"))
        }
        p.button("Agree and Continue") {
            agreed = true
            val link = pendingLink
            if (link != null) {
                pendingLink = null
                claimFromLink(link)
            } else linkChoice()
        }
    }

    private fun linkChoice() {
        screen = "link"
        stopPolling()
        val p = Page(this, null, back = { childIntro() }, large = false)
        p.hero("qrcode", "Link to Your Parent", "On your parent's phone or computer, open ReThink, choose your name and tap Add Phone. Then enter the code, or scan the QR code with this phone's Camera app.")
        p.button("Enter Code") { codeEntry() }
        p.button("Scan QR Code with Camera", prominent = false) {
            runCatching { startActivity(Intent(MediaStore.INTENT_ACTION_STILL_IMAGE_CAMERA)) }
                .onFailure { iosAlert("No Camera App", "Enter the code instead.", listOf(AlertButton("OK"))) }
        }
    }

    private fun codeEntry() {
        screen = "code"
        val p = Page(this, "Enter Code", back = { linkChoice() })
        p.subtitle("Type the 6-digit code shown on your parent's screen.")
        val err = p.error()
        lateinit var boxes: CodeBoxes
        boxes = CodeBoxes(this) { code ->
            err.visibility = View.GONE
            claim(JSONObject().put("code", code), prefs.serverUrl) { e -> err.showError(e); boxes.clear() }
        }
        p.add(boxes, bottom = 20)
        boxes.post { boxes.focus() }
    }

    private fun claimFromLink(link: Uri) {
        // Only a test build follows a QR code to another server; the app otherwise always uses ReThink's own.
        val server = link.getQueryParameter("server")?.let { Api.normalizeUrl(it) }?.takeIf { prefs.testBuild } ?: prefs.serverUrl
        val body = JSONObject().put("secret", link.getQueryParameter("secret") ?: "").put("code", link.getQueryParameter("code") ?: "")
        val go = { claim(body, server) { e -> iosAlert("Couldn't Link", e, listOf(AlertButton("OK") { linkChoice() })) } }
        if (prefs.serverUrl.isNotEmpty() && server != prefs.serverUrl) {
            iosAlert("Use a Different Server?", "This QR code is for the ReThink server at ${Uri.parse(server).host}. Only continue if it came from your parent.",
                listOf(AlertButton("Cancel", AlertButton.CANCEL) { linkChoice() }, AlertButton("Continue") { go() }))
        } else go()
    }

    private fun claim(body: JSONObject, server: String, onError: (String) -> Unit) {
        val name = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: Build.MODEL
        body.put("deviceName", name).put("platform", "android").put("model", "${Build.MANUFACTURER.replaceFirstChar { it.uppercase() }} ${Build.MODEL}")
            .put("osVersion", "Android ${Build.VERSION.RELEASE}")
        bg({ Api(server).post("/v1/link/claim", null, body) }) { r ->
            r.onSuccess { j ->
                prefs.serverUrl = server
                waiting(j, name)
            }.onFailure { onError(friendly(it)) }
        }
    }

    private fun waiting(claim: JSONObject, deviceName: String) {
        screen = "waiting"
        currentFocus?.let { getSystemService(android.view.inputmethod.InputMethodManager::class.java).hideSoftInputFromWindow(it.windowToken, 0) }
        val child = claim.optJSONObject("child")?.optString("name").orEmpty()
        val family = claim.optJSONObject("family")?.optString("name").orEmpty()
        val parents = claim.optJSONArray("parents")?.let { a -> (0 until a.length()).map { a.optString(it) } }.orEmpty()
        val who = when (parents.size) { 0 -> "your parent"; 1 -> parents[0]; else -> parents.dropLast(1).joinToString(", ") + " or " + parents.last() }
        val p = Page(this, null, back = { stopPolling(); linkChoice() }, large = false)
        p.hero("iphone", "Waiting for Approval", "Ask $who to approve this phone on their phone or computer. It's linking to $child${if (family.isNotEmpty()) " in $family" else ""}.").shimmer()
        val spinner = FrameLayout(this).apply { addView(Spinner(this@MainActivity), FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER)) }
        p.add(spinner, bottom = 12)
        val status = p.text("", 15f, R.color.muted, center = true)
        val id = claim.getString("claimId")
        val token = claim.getString("claimToken")
        val api = prefs.api
        stopPolling()
        val r = object : Runnable {
            override fun run() {
                bg({ api.get("/v1/link/claim/$id", token) }) { res ->
                    if (poll !== this) return@bg
                    res.onSuccess { j ->
                        when (j.optString("status")) {
                            "approved" -> {
                                stopPolling()
                                prefs.deviceToken = j.getString("deviceToken")
                                prefs.role = Prefs.ROLE_CHILD
                                prefs.childName = j.optJSONObject("child")?.optString("name") ?: child
                                prefs.childId = j.optJSONObject("child")?.optString("id")?.ifEmpty { null }
                                prefs.deviceName = j.optJSONObject("device")?.optString("name") ?: deviceName
                                prefs.familyName = family
                                prefs.setupDone = false
                                SyncWorker.schedule(this@MainActivity)
                                SyncWorker.now(this@MainActivity)
                                Notifier.showProtectionOn(this@MainActivity)
                                // Approved: a tick draws itself where the spinner was, then on to setting up.
                                spinner.removeAllViews()
                                spinner.addView(SuccessCheck(this@MainActivity, 56), FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
                                status.swapText("Approved")
                                // Then the child chooses a passcode for opening ReThink, and on to setting up.
                                main.postDelayed({ if (screen == "waiting") LockScreen.require(this@MainActivity) { setup() } }, if (Motion.reduced(this@MainActivity)) 300 else 1300)
                            }
                            "denied" -> { stopPolling(); ended("Not Approved", "Your parent didn't approve this phone. Ask them for a new code to try again.") }
                            "expired" -> { stopPolling(); ended("Code Expired", "It took too long to approve. Ask your parent for a new code.") }
                            else -> main.postDelayed(this, 2000)
                        }
                    }.onFailure { e ->
                        if (e is ApiException && (e.code == 404 || e.code == 410)) { stopPolling(); ended("Couldn't Link", friendly(e)) }
                        else { status.text = friendly(e); main.postDelayed(this, 4000) }
                    }
                }
            }
        }
        poll = r
        main.post(r)
    }

    private fun ended(title: String, body: String) {
        val p = Page(this, null, back = { linkChoice() }, large = false)
        p.hero("xmark", title, body, tint = R.color.danger)
        p.button("Try Again") { linkChoice() }
    }

    private fun stopPolling() {
        poll?.let { main.removeCallbacks(it) }
        poll = null
    }

    // ---- turning things on -----------------------------------------------------------------------

    private fun setup() {
        val y = if (screen == "setup") page?.scrollY ?: 0 else 0
        screen = "setup"
        val rules = prefs.rules
        // Fresh rules from the server: a step your parent has just turned off goes, one just turned on appears.
        bg({ runCatching { Sync.run(this) }; prefs.rules.uninstallProtection }) { r ->
            if (screen == "setup" && r.getOrNull()?.let { it != rules.uninstallProtection } == true) setup()
        }
        val guard = Protections.guard(this)
        val usage = Usage.hasAccess(this)
        val admin = Protections.admin(this)
        val notif = Build.VERSION.SDK_INT < 33 || checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        val location = Protections.location(this)
        val p = Page(this, "Set Up ReThink", back = if (prefs.setupDone) ({ childHome() }) else null)
        page = p
        p.subtitle("Turn these on so ReThink can protect this phone. Your parent can see which are on.")
        p.section("Needed") {
            step(this, guard, "ReThink Protection", "Checks messages and applies your family's rules. Android calls this an accessibility service.", "shield") { disclosure() }
            step(this, usage, "Screen Time", "Counts how long apps are used, for limits and your parent's screen time view.", "hourglass") {
                val i = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)
                if (Build.VERSION.SDK_INT >= 29) i.data = Uri.parse("package:$packageName")
                runCatching { startActivity(i) }.onFailure { startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS)) }
            }
            if (rules.uninstallProtection) step(this, admin, "Uninstall Protection", "ReThink can't be removed without your parent being told.", "lock") {
                startActivity(Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                    .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, ComponentName(this@MainActivity, AdminReceiver::class.java))
                    .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, getString(R.string.admin_description)))
            }
            if (Build.VERSION.SDK_INT >= 33) step(this, notif, "Notifications", "Shows that ReThink is on, and answers to your requests.", "bell") {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
            }
            if (rules.locationOn) step(this, location && Protections.backgroundLocation(this@MainActivity), "Location",
                "Your parent turned on location sharing. Choose “Allow all the time” so it works in the background.", "location") {
                locationDisclosure(location)
            }
            if (FilterVpn.wanted(rules)) step(this, FilterVpn.allowed(this@MainActivity) && !Protections.privateDnsBypass(this@MainActivity), "Website Filter",
                "Blocks adult websites and keeps searches family-friendly in every app. Android calls this a VPN.", "globe") { filterDisclosure() }
            step(this, com.kindkeys.app.guard.Quiet.allowed(this@MainActivity), "Quiet When Locked",
                "When your parent locks this phone, notifications stay silent. Calls still ring and alarms still go off. Android calls this Do Not Disturb access.", "quiet") {
                runCatching { startActivity(Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS)) }
            }
            if (rules.incomingOn) step(this, Protections.incoming(this@MainActivity), "Incoming Messages",
                "Your parent turned on checks of messages you receive, to catch bullying. Android calls this notification access.", "tray") { incomingDisclosure() }
            if (rules.photosOn) step(this, PhotoCheck.allowed(this@MainActivity), "Photo Checks",
                "Your parent turned on checks of new pictures. Android calls this access to photos.", "photo") { photoDisclosure() }
        }
        if (FilterVpn.wanted(rules) && Protections.privateDnsBypass(this)) {
            p.section(footer = "Private DNS is set to another service, so the website filter can't work. In Settings › Network & internet › Private DNS, choose Automatic.") {
                action("Open Network Settings") { runCatching { startActivity(Intent(Settings.ACTION_WIRELESS_SETTINGS)) } }
            }
        }
        if (!guard && Build.VERSION.SDK_INT >= 33) {
            p.section(footer = "If ReThink is greyed out in the list: open App Info, tap ⋮ in the corner, choose “Allow restricted settings”, then try again.") {
                action("Open App Info") { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))) }
            }
        }
        p.button(if (guard) "Done" else "Finish Later", prominent = guard) {
            prefs.setupDone = true
            childHome()
        }
        if (y > 0) p.scrollTo(y)
    }

    private fun step(s: Section, done: Boolean, title: String, body: String, symbol: String, turnOn: () -> Unit) {
        val r = s.row(title, sub = body, icon = s.icon(symbol))
        r.addView(if (done) glyphView("checkmark", col(R.color.ink), 24).apply { contentDescription = "$title is on" }
        else capsule("Turn On", small = true) { turnOn() }.apply { contentDescription = "Turn on $title" })
    }

    /** Google Play asks apps to explain clearly before sending someone to turn on an accessibility service. */
    private fun disclosure() {
        iosAlert(
            "Turn On ReThink Protection?",
            "ReThink uses Android's accessibility service to:\n\n" +
                "• read text typed in apps on this phone, to check messages for hurtful content (checked on the phone)\n" +
                "• read the chat name at the top of the screen\n" +
                "• notice which app or website is open, to apply your family's limits\n" +
                "• check searches, so your parent is told about worrying ones (only those)\n" +
                "• show warnings and limit screens over other apps\n\n" +
                "If a message it warned about is sent anyway, the message, the app and the chat name go to your parent. Passwords are never read.\n\n" +
                "On the next screen, tap “ReThink protection” and turn it on.",
            listOf(AlertButton("Not Now", AlertButton.CANCEL), AlertButton("Continue") { startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)) }),
        )
    }

    /** Explained before Android's own VPN prompt. */
    private fun filterDisclosure() {
        iosAlert(
            "Turn On the Website Filter?",
            "ReThink sets up a VPN on this phone that only handles website names, to:\n\n" +
                "• block adult websites, and websites your parent chose, in every app\n" +
                "• keep Google, YouTube and Bing searches family-friendly\n\n" +
                "Your browsing isn't sent to ReThink or your parent. Website names are looked up with Cloudflare's family service.\n\n" +
                "On the next screen, tap OK.",
            listOf(AlertButton("Not Now", AlertButton.CANCEL), AlertButton("Continue") {
                val ask = VpnService.prepare(this)
                if (ask == null) { FilterVpn.ensure(this); setup() } else runCatching { startActivityForResult(ask, 5) }
            }),
        )
    }

    /** Explained before Android's notification access screen. */
    private fun incomingDisclosure() {
        iosAlert(
            "Check Incoming Messages?",
            "Your parent turned on checks of messages you receive. ReThink reads message notifications on this phone and checks each message here, on the phone.\n\n" +
                "If one is hurtful or worrying, it goes to your parent with who sent it and the app. Other messages and notifications aren't kept or sent.\n\n" +
                "On the next screen, choose ReThink and allow it.",
            listOf(AlertButton("Not Now", AlertButton.CANCEL), AlertButton("Continue") {
                val detail = Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                    .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, ComponentName(this, IncomingWatch::class.java).flattenToString())
                runCatching { if (Build.VERSION.SDK_INT >= 30) startActivity(detail) else error("old") }
                    .onFailure { runCatching { startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) } }
            }),
        )
    }

    private var photosAskedAt = 0L

    private fun photoDisclosure() {
        iosAlert(
            "Check New Pictures?",
            "Your parent turned on photo checks. ReThink looks at each new picture on this phone and checks it here, on the phone.\n\n" +
                "If one may show nudity, your parent is told that, and which app saved it. The picture itself is never sent, and nothing is kept about the others.\n\n" +
                "Next, choose “Allow all”.",
            listOf(AlertButton("Not Now", AlertButton.CANCEL), AlertButton("Continue") {
                photosAskedAt = System.currentTimeMillis()
                requestPermissions(arrayOf(PhotoCheck.permission), 6)
            }),
        )
    }

    @Deprecated("Android's VPN prompt answers here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 5) {
            FilterVpn.ensure(this)
            SyncWorker.now(this)
            if (screen == "setup") setup()
        }
    }

    /** Google Play asks apps to explain background location before asking for it. */
    private fun locationDisclosure(granted: Boolean) {
        iosAlert(
            "Share This Phone's Location?",
            "Your parent turned on location sharing. ReThink collects this phone's location and sends it to your parent, " +
                "even when the app is closed or not in use, so they can see where this phone is and know when you arrive at or leave places they add, like home or school.\n\n" +
                "Locations are deleted after 7 days. You'll always see the “ReThink is on” notification while it runs.\n\n" +
                "Choose “Allow all the time” so it works in the background.",
            listOf(AlertButton("Not Now", AlertButton.CANCEL), AlertButton("Continue") {
                if (!granted) requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 2)
                else if (Build.VERSION.SDK_INT >= 29) requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), 3)
            }),
        )
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1) Notifier.showProtectionOn(this)
        // Asked before and told not to ask again, Android answers at once without asking: picture access is in App Info.
        if (requestCode == 6 && grantResults.firstOrNull() != PackageManager.PERMISSION_GRANTED && System.currentTimeMillis() - photosAskedAt < 400) {
            runCatching { startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))) }
        }
        if (requestCode == 6) com.kindkeys.app.guard.GuardService.rulesChanged()
        if (requestCode == 2 && grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED && Build.VERSION.SDK_INT >= 29) {
            requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), 3)
        }
        SyncWorker.now(this)
        if (screen == "setup") setup()
    }

    // ---- the child's home screen ---------------------------------------------------------------------

    private fun childHome() {
        val y = if (screen == "home") page?.scrollY ?: 0 else 0
        screen = "home"
        if (!prefs.isLinkedChild) return welcome()
        val rules = prefs.rules
        val shown = prefs.policy.toString()
        val ready = Protections.guard(this) && Usage.hasAccess(this)
        val today = LocalDate.now()
        val day = today.dayOfWeek.value % 7
        val used = Usage.today(this).minutes
        val counted = rules.countedMinutes(used)
        val bonus = prefs.bonusMinutes(today.toString())
        val p = Page(this, "Hi, ${prefs.childName ?: "there"}")
        page = p
        if (y > 0) p.scrollTo(y)
        // Their name and picture: they can ask to change them, if their parent lets them ask for things.
        p.section {
            row(prefs.childName ?: "You", sub = if (rules.requestsOn) "Your name and picture" else null,
                icon = avatar(prefs.childName, 48, prefs.childPhoto), chevron = rules.requestsOn, bold = true,
                onClick = if (rules.requestsOn) ({ profile() }) else null)
        }
        p.section {
            if (ready) row("ReThink Is On", sub = "Linked to ${prefs.familyName?.takeIf { it.isNotEmpty() } ?: "your family"} as ${prefs.deviceName}", icon = icon("checkmark"))
            else row("Finish Setting Up", sub = "Some protections are off. Your parent can see this.", icon = icon("exclamationmark.triangle"), chevron = true) { setup() }
            if (prefs.locked) row("This Phone Is Locked", sub = "Your parent locked it for now. Calls still work.", icon = icon("lock"))
        }

        val limit = rules.dailyLimit(day)
        val time = LocalTime.now()
        val minute = time.hour * 60 + time.minute
        p.section("Today") {
            row("Screen Time", value = Rules.duration(counted) + (limit?.let { " of ${Rules.duration(it + bonus)}" } ?: ""), icon = icon("hourglass"))
            if (bonus > 0) row("Extra Time", value = Rules.duration(bonus), icon = icon("plus"))
            if (rules.downtime.enabled) {
                val now = rules.downtime.activeAt(day, minute)
                row("Downtime", value = if (now) "Until ${clockWords(rules.downtime.end)}" else "${clockWords(rules.downtime.start)}–${clockWords(rules.downtime.end)}", icon = icon("moon"))
            }
            if (rules.schoolTime.enabled && rules.schoolTime.days.contains(day)) {
                row("School Time", value = "${clockWords(rules.schoolTime.start)}–${clockWords(rules.schoolTime.end)}", icon = icon("book"))
            }
            // The parent's own routines today, like homework: when they are, and what they pause.
            for (r in rules.routines) if (r.schedule.enabled && r.schedule.days.contains(day)) {
                val now = r.schedule.activeAt(day, minute)
                row(r.name, value = if (now) "Until ${clockWords(r.schedule.end)}" else "${clockWords(r.schedule.start)}–${clockWords(r.schedule.end)}",
                    sub = if (r.block.isEmpty()) "Pauses apps but Always Allowed" else "Pauses " + r.block.joinToString(", ") { k ->
                        mapOf("game" to "Games", "social" to "Social", "video" to "Video & TV", "audio" to "Music & Audio", "image" to "Photos", "news" to "News")[k] ?: k
                    },
                    icon = icon(r.icon))
            }
        }

        if (rules.sosOn) p.section(footer = "Tells your parents where you are. In an emergency, call 112 or 999.") {
            action("SOS", destructive = true, icon = icon("sos")) { sos() }
        }

        p.section("Your Family's Rules", "Your parent chooses these.") {
            row("Daily Limit", value = limit?.let { Rules.duration(it) } ?: "None", icon = icon("clock"))
            if (rules.appLimits.isNotEmpty() || rules.blockedApps.isNotEmpty()) {
                row("Apps", value = listOfNotNull(
                    rules.appLimits.size.takeIf { it > 0 }?.let { "$it with limits" },
                    rules.blockedApps.size.takeIf { it > 0 }?.let { "$it off" },
                ).joinToString(" · "), icon = icon("square.grid"))
            }
            if (rules.approveNew) row("New Apps", value = "Need a parent's OK", icon = icon("checkmark.seal"))
            row("Websites", value = when { rules.allowListOnly -> "Only chosen sites"; rules.blockAdult -> "Adult sites blocked"; else -> "No filter" }, icon = icon("globe"))
            if (rules.searchAlerts) row("Searches", sub = "Your parent is told about worrying ones", icon = icon("magnifyingglass"))
            if (rules.historyOn) row("History", sub = "Your parent can see the websites, YouTube videos and searches on this phone", icon = icon("clock.arrow"))
            if (rules.incomingOn) row("Messages You Get", sub = "Checked for bullying", icon = icon("tray"))
            if (rules.photosOn) row("New Pictures", sub = "Checked on this phone. Your parent is told if one may show nudity, but never sent it.", icon = icon("photo"))
            row("Location", value = if (rules.locationOn) "Shared with your parent" else "Not shared", icon = icon("location"))
            row("Messages", value = when {
                rules.warnings && rules.keyboardAlerts -> "Parent told after a warning"
                rules.warnings -> "Warnings only"
                rules.keyboardAlerts -> "Parent told about hurtful ones"
                else -> "Not checked"
            }, icon = icon("bubble"))
        }

        val requests = if (!rules.requestsOn) null else p.section("Ask Your Parent") {
            action("Ask for More Time", icon = icon("hourglass")) { askForTime() }
            action("Ask to Visit a Website", icon = icon("globe")) {
                val host = outlinedField("Website, like example.com", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI)
                iosAlert("Ask to Visit a Website", "Your parent will be asked to allow it.", listOf(
                    AlertButton("Cancel", AlertButton.CANCEL),
                    AlertButton("Ask") {
                        val h = host.text.toString().trim().lowercase().removePrefix("https://").removePrefix("http://").removePrefix("www.").substringBefore('/')
                        if (h.contains('.')) ask(JSONObject().put("kind", "site").put("detail", JSONObject().put("host", h)), onSent = { toast("Asked to visit $h", "checkmark") }) { e -> iosAlert("Couldn't Ask", e, listOf(AlertButton("OK"))) }
                    },
                ), listOf(host))
            }
        }
        p.section("Passcode") {
            action("Change Passcode") { LockScreen.change(this@MainActivity) }
            if (Biometrics.available(this@MainActivity)) {
                lateinit var sw: ToggleSwitch
                sw = toggle("Unlock with Fingerprint or Face", prefs.biometricUnlock, icon("fingerprint")) { on ->
                    LockScreen.setBiometrics(this@MainActivity, on) { now -> if (now != on) sw.set(now, animate = true) }
                }
            }
        }
        p.section {
            action("Set Up Again") { setup() }
            action("Unlink This Phone", destructive = true) { unlinkWithCode() }
        }

        // Recent requests and their answers, and fresh rules from the server.
        val token = prefs.deviceToken
        bg({
            runCatching { Sync.run(this) }
            val changed = prefs.policy.toString() != shown
            changed to (prefs.api.get("/v1/device/requests", token).optJSONArray("requests") ?: JSONArray())
        }) { r ->
            r.onSuccess { (changed, list) ->
                if (screen != "home") return@onSuccess
                // Your parent changed the rules (turned SOS or requests on or off, say): the page is drawn again with them.
                if (changed) { childHome(); return@onSuccess }
                if (requests == null) return@onSuccess
                for (i in 0 until minOf(list.length(), 5)) {
                    val q = list.getJSONObject(i)
                    val state = when (q.optString("status")) { "approved" -> "Allowed"; "denied" -> "Not allowed"; else -> "Waiting" }
                    requests.row(Notifier.requestText(q.apply { remove("note") }), value = state)
                }
            }.onFailure { if (it is ApiException && it.code == 401) welcome() }
        }
    }

    /** Asking to change their name or picture: nothing changes until a parent allows it. */
    private fun profile() {
        screen = "profile"
        val p = Page(this, "Your Profile", back = { childHome() })
        page = p
        profileEditor(p, prefs.childName.orEmpty(), prefs.childPhoto, null, 40, "Your parent will be asked.", "Ask Your Parent") { ch, done ->
            val token = prefs.deviceToken ?: return@profileEditor done("This phone isn't linked.")
            val body = JSONObject()
            if (ch.name != prefs.childName) body.put("name", ch.name)
            when (ch.photo) {
                null -> {}
                "" -> body.put("removePhoto", true)
                else -> body.put("photo", ch.photo)
            }
            if (body.length() == 0) return@profileEditor done("Change your name or picture first.")
            bg({ prefs.api.post("/v1/device/profile", token, body) }) { r ->
                r.onSuccess {
                    done(null)
                    hint(IosActivity.Move.POP)
                    childHome()
                    toast("Asked your parent", "checkmark")
                }.onFailure { done(friendly(it)) }
            }
        }
    }

    private fun sos() {
        iosAlert("Send SOS?", "Your parents will be told right away, with where this phone is. If you're in danger, call 112 or 999 too.", listOf(
            AlertButton("Send SOS", AlertButton.DESTRUCTIVE) { sendSos() },
            AlertButton("Call 112") { dial() },
            AlertButton("Cancel", AlertButton.CANCEL),
        ))
    }

    private fun dial() = runCatching { startActivity(Intent(Intent.ACTION_DIAL, Uri.parse("tel:112"))) }

    private fun sendSos() {
        val token = prefs.deviceToken ?: return
        bg({
            val where = Locator.lastKnown(this)?.let { Locator.json(it) } ?: JSONObject()
            prefs.api.post("/v1/device/sos", token, where)
        }) { r ->
            r.onSuccess { iosAlert("SOS Sent", "Your parents have been told. If you're in danger, call 112 or 999.", listOf(AlertButton("OK"))) }
                .onFailure {
                    iosAlert("Couldn't Send SOS", "This phone couldn't reach ReThink. Call 112 or 999, or call your parent.", listOf(
                        AlertButton("Call 112") { dial() }, AlertButton("OK", AlertButton.CANCEL),
                    ))
                }
        }
    }

    private fun ask(body: JSONObject, onSent: () -> Unit, onError: (String) -> Unit) {
        val token = prefs.deviceToken ?: return
        bg({ prefs.api.post("/v1/device/requests", token, body) }) { r ->
            r.onSuccess { onSent(); if (screen == "home") childHome() }.onFailure { onError(friendly(it)) }
        }
    }

    /**
     * Asking for more time: a slider from 5 minutes to 2 hours, a note for why, and Ask. Once it's sent a tick
     * draws itself and the sheet goes.
     */
    private fun askForTime() {
        sheet("Ask for More Time") { close ->
            val body = this
            // How much: the website's ruler, drawn the Material 3 Expressive way; 5 minutes to 2 hours.
            val slider = rulerWithAmount(this, minuteSteps(5, 120, 5), 15)
            (slider.layoutParams as LinearLayout.LayoutParams).bottomMargin = dp(20)
            val note = outlinedField("Why? (optional)", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES)
            addView(note.boxed(), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(12) })
            val err = TextView(this@MainActivity).apply { textSize = 14f; setTextColor(col(R.color.danger)); visibility = View.GONE }
            addView(err, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(8) })
            lateinit var send: TextView
            send = capsule("Ask") {
                send.enabled(false)
                val req = JSONObject().put("kind", "time").put("detail", JSONObject().put("minutes", slider.value)).put("note", note.text.toString().trim())
                ask(req, onSent = {
                    // Sent: the sheet's contents give way to a tick and a few words, then it closes.
                    body.removeViews(1, body.childCount - 1)
                    body.addView(FrameLayout(this@MainActivity).apply { addView(SuccessCheck(this@MainActivity), FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER)) },
                        LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(16); bottomMargin = dp(16) })
                    body.addView(TextView(this@MainActivity).apply { text = "Request Sent"; textSize = 24f; gravity = Gravity.CENTER; setTextColor(col(R.color.ink)) })
                    body.addView(TextView(this@MainActivity).apply {
                        text = "You asked for ${Rules.duration(slider.value)} more. You'll see the answer here."; textSize = 14f; gravity = Gravity.CENTER
                        setTextColor(col(R.color.muted)); setPadding(0, dp(8), 0, dp(16))
                    })
                    body.postDelayed({ close() }, 1800)
                }) { e -> send.enabled(true); err.showError(e) }
            }
            // Cancel beside Ask, as Material's sheets do: the sheet goes and nothing is asked.
            addView(LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.HORIZONTAL
                addView(capsule("Cancel", prominent = false) { close() }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = dp(6) })
                addView(send, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = dp(6) })
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
    }

    /**
     * Unlinking needs a code from the parent's phone or computer, so a child can't simply switch ReThink off. A
     * wrong code shakes and dissolves away.
     */
    private fun unlinkWithCode() {
        val who = prefs.childName.orEmpty().ifBlank { "your" }
        sheet("Unlink This Phone") { close ->
            addView(TextView(this@MainActivity).apply {
                text = "Ask your parent for an unlink code. They'll find it in ReThink on their phone or computer, on ${if (who == "your") "your" else "$who's"} page under Phones."
                textSize = 14f; setTextColor(col(R.color.muted)); setLineSpacing(0f, 1.2f)
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(20) })
            val err = TextView(this@MainActivity).apply { textSize = 14f; setTextColor(col(R.color.danger)); gravity = Gravity.CENTER; minHeight = dp(20) }
            lateinit var boxes: CodeBoxes
            boxes = CodeBoxes(this@MainActivity) { code ->
                val token = prefs.deviceToken ?: return@CodeBoxes
                val api = prefs.api
                bg({ api.post("/v1/device/unlink", token, JSONObject().put("code", code)) }) { r ->
                    r.onSuccess {
                        close()
                        Sync.unlinked(this@MainActivity)
                        if (Protections.admin(this@MainActivity)) runCatching {
                            getSystemService(DevicePolicyManager::class.java).removeActiveAdmin(ComponentName(this@MainActivity, AdminReceiver::class.java))
                        }
                        welcome()
                        toast("This phone was unlinked", "checkmark")
                    }.onFailure { e -> err.swapText(friendly(e)); boxes.reject() }
                }
            }
            addView(boxes, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(12) })
            addView(err, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = dp(8) })
            boxes.post { boxes.focus() }
        }
    }
}
