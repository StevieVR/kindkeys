package com.kindkeys.app.ui

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.CancellationSignal
import android.os.SystemClock
import android.text.InputType
import android.util.Base64
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.graphics.shapes.Morph
import androidx.graphics.shapes.toPath
import com.google.android.material.shape.MaterialShapes
import com.kindkeys.app.R
import com.kindkeys.app.data.ApiException
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Sync
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec

/** The passcode for opening ReThink: checking it, keeping it (only a salted hash, on this phone), and refusing easy ones. */
object Passcode {
    const val LENGTH = 4
    /** A parent who gets it wrong this many times in a row is signed out, to sign in again. */
    const val PARENT_LIMIT = 10
    private const val ROUNDS = 20_000

    fun isSet(prefs: Prefs) = prefs.passcodeHash != null && prefs.passcodeSalt != null

    fun save(prefs: Prefs, code: String) {
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        prefs.passcodeSalt = Base64.encodeToString(salt, Base64.NO_WRAP)
        prefs.passcodeHash = hash(code, salt)
        prefs.passcodeFails = 0
        prefs.passcodeWaitUntil = 0
    }

    fun matches(prefs: Prefs, code: String): Boolean {
        val salt = prefs.passcodeSalt?.let { runCatching { Base64.decode(it, Base64.NO_WRAP) }.getOrNull() } ?: return false
        val want = prefs.passcodeHash ?: return false
        return MessageDigest.isEqual(hash(code, salt).toByteArray(), want.toByteArray())
    }

    private fun hash(code: String, salt: ByteArray): String {
        val key = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(PBEKeySpec(code.toCharArray(), salt, ROUNDS, 256)).encoded
        return Base64.encodeToString(key, Base64.NO_WRAP)
    }

    /** One digit over and over, a run like 1234 or 9876, or one of the best-known ones. */
    fun easy(code: String): Boolean {
        if (code.toSet().size == 1) return true
        val steps = code.zipWithNext { a, b -> b - a }.toSet()
        if (steps == setOf(1) || steps == setOf(-1)) return true
        return code in setOf("1212", "2580", "0852", "1122", "6969", "1010", "2000", "1004")
    }

    /** How long to wait before trying again, after this many wrong tries in a row. */
    fun wait(fails: Int): Long = when {
        fails < 5 -> 0L
        fails == 5 -> 30_000L
        fails == 6 -> 60_000L
        fails == 7 -> 5 * 60_000L
        fails == 8 -> 15 * 60_000L
        else -> 60 * 60_000L
    }

    fun duration(ms: Long): String {
        val s = (ms + 999) / 1000
        if (s < 60) return if (s == 1L) "1 second" else "$s seconds"
        val m = (s + 59) / 60
        return if (m == 1L) "1 minute" else "$m minutes"
    }
}

/** Whether ReThink is locked: it is when it starts, and when it comes back after being left for a while. */
/**
 * A parent's passcode on the server, so it carries over to each phone they sign in on (as the user asked): sent when
 * it's made or changed, checked there by a phone that hasn't got it yet (just signed in, or changed on another phone).
 * With the server's side off, or offline, each phone keeps using its own, as before.
 */
object PasscodeSync {
    sealed class Check {
        class Right(val version: Int) : Check()
        object Wrong : Check()
        class TooMany(val message: String) : Check()
        object Unavailable : Check()
    }

    /** Made or changed but not sent yet (offline): tried again at the next refresh while ReThink is open. */
    @Volatile private var unsent: String? = null
    /** The server's version has been heard since ReThink opened (0 then means none there, not "not asked yet"). */
    @Volatile private var heardFromServer = false

    private fun token(p: Prefs) = if (p.role == Prefs.ROLE_PARENT) p.parentToken else null

    /** Changed on another phone since this one last had it: what's typed is checked with the server. */
    fun stale(p: Prefs) = token(p) != null && p.serverPasscodeVersion > p.passcodeVersion
    /** The account has one this phone hasn't got (just signed in). */
    fun waiting(p: Prefs) = token(p) != null && !Passcode.isSet(p) && p.serverPasscodeVersion > 0

    /** The server's newest version, from the parent's account (each refresh, and on signing in). */
    fun heard(p: Prefs, me: JSONObject?) {
        if (me == null || !me.has("passcodeVersion")) return
        heardFromServer = true
        p.serverPasscodeVersion = me.optInt("passcodeVersion", 0)
        unsent?.let { send(p, it) }
    }

    /** On a background thread. */
    fun check(p: Prefs, code: String): Check {
        val t = token(p) ?: return Check.Unavailable
        return try {
            val r = p.api.post("/v1/me/passcode/check", t, JSONObject().put("passcode", code))
            Check.Right(r.optInt("version", 0))
        } catch (e: ApiException) {
            when (e.code) { 403 -> Check.Wrong; 429 -> Check.TooMany(e.message ?: "Too many tries. Try again later."); else -> Check.Unavailable }
        } catch (e: Exception) {
            Check.Unavailable
        }
    }

    /** Kept here, and the version it is on the server. */
    fun adopt(p: Prefs, code: String, version: Int) {
        Passcode.save(p, code)
        p.passcodeVersion = version
        p.serverPasscodeVersion = maxOf(p.serverPasscodeVersion, version)
    }

    /** Made or changed here: to the server, for the parent's other phones. */
    fun send(p: Prefs, code: String) {
        val t = token(p) ?: return
        unsent = code
        Thread {
            try {
                val r = p.api.put("/v1/me/passcode", t, JSONObject().put("passcode", code))
                if (unsent == code) unsent = null
                p.passcodeVersion = r.optInt("version", 0)
                p.serverPasscodeVersion = p.passcodeVersion
            } catch (e: ApiException) {
                if ((e.code == 503 || e.code == 404 || e.code == 400) && unsent == code) unsent = null // not taken (an older server, or off): this phone keeps its own
            } catch (_: Exception) {}
        }.start()
    }

    /** Typed right on a phone whose passcode the server hasn't got (made before passcodes carried over): sent now. */
    fun typedRight(p: Prefs, code: String) {
        if (token(p) != null && heardFromServer && p.serverPasscodeVersion == 0 && p.passcodeVersion == 0) send(p, code)
    }

    /** Signed out: nothing waits to be sent for that account. */
    fun forget() { unsent = null; heardFromServer = false }
}

object AppLock {
    var locked = true
    /** How long ReThink may be left before it asks again: a moment, or longer when it sent the person to another app. */
    var allowAway = SHORT
    const val SHORT = 30_000L
    const val LONG = 5 * 60_000L
    private var started = 0
    private var leftAt = 0L

    fun started() {
        if (started++ == 0) {
            if (leftAt > 0 && SystemClock.elapsedRealtime() - leftAt > allowAway) locked = true
            allowAway = SHORT
        }
    }

    fun stopped() {
        started = maxOf(0, started - 1)
        if (started == 0) leftAt = SystemClock.elapsedRealtime()
    }
}

/** The phone's fingerprint or face unlock, through Android's own prompt (Android 9 and later). ReThink only learns yes or no. */
object Biometrics {
    fun available(c: Context): Boolean = when {
        Build.VERSION.SDK_INT >= 30 -> c.getSystemService(android.hardware.biometrics.BiometricManager::class.java)
            ?.canAuthenticate(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK) == android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS
        Build.VERSION.SDK_INT == 29 -> @Suppress("DEPRECATION")
            (c.getSystemService(android.hardware.biometrics.BiometricManager::class.java)?.canAuthenticate() == android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS)
        Build.VERSION.SDK_INT == 28 -> c.packageManager.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT)
        else -> false
    }

    /** Asks for a fingerprint or face: exactly one of [ok] or [no] is called. */
    fun ask(a: Activity, title: String, ok: () -> Unit, no: () -> Unit) {
        if (Build.VERSION.SDK_INT < 28) return no()
        var answered = false
        val once = { f: () -> Unit -> if (!answered) { answered = true; f() } }
        val exec = a.mainExecutor
        val b = android.hardware.biometrics.BiometricPrompt.Builder(a).setTitle(title)
            .setNegativeButton("Use Passcode", exec) { _, _ -> once(no) }
        if (Build.VERSION.SDK_INT >= 29) b.setConfirmationRequired(false)
        if (Build.VERSION.SDK_INT >= 30) b.setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_WEAK)
        runCatching {
            b.build().authenticate(CancellationSignal(), exec, object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?) = once(ok)
                override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) = once(no)
            })
        }.onFailure { once(no) }
    }
}

/** What the unlock screen says: hello for the time of day, now and then something else, with their first name. */
object Greeting {
    fun line(name: String?, hour: Int = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)): String {
        val time = when { hour < 5 -> "Hello"; hour < 12 -> "Good morning"; hour < 17 -> "Good afternoon"; else -> "Good evening" }
        val hello = listOf(time, time, time, "Welcome back", "Hi", "Nice to see you").random()
        val first = name?.trim()?.split(Regex("\\s+"))?.firstOrNull()?.takeIf { it.isNotEmpty() }
        return if (first != null) "$hello, $first" else hello
    }

    /** The fingerprint screen's words, as on iPhone's Face ID screen: "Welcome back" and their first name. */
    fun welcome(name: String?): String {
        val first = name?.trim()?.split(Regex("\\s+"))?.firstOrNull()?.takeIf { it.isNotEmpty() }
        return if (first != null) "Welcome back, $first" else "Welcome back"
    }
}

/**
 * The passcode screen, over everything else in the window. Opening ReThink with a fingerprint or face on, it first
 * shows their picture and a hello while Android asks, as banking apps do; if that doesn't work, the keypad, whose
 * bottom-left key asks for the fingerprint or face again. It also creates the passcode (when signing in or linking
 * a phone, and for anyone who hasn't one yet) and changes it, from Settings.
 */
class LockScreen private constructor(private val a: IosActivity, private var mode: Mode, private val done: () -> Unit) : FrameLayout(a) {
    /** ADOPT: a parent just signed in whose account has a passcode already (made on another phone): that one is typed. */
    enum class Mode { UNLOCK, CREATE, ADOPT, CHANGE }
    private enum class Step { ENTER, CURRENT, NEW, CONFIRM }

    private val prefs = Prefs(a)
    private val isParent = prefs.role == Prefs.ROLE_PARENT
    private var step = when (mode) { Mode.UNLOCK, Mode.ADOPT -> Step.ENTER; Mode.CREATE -> Step.NEW; Mode.CHANGE -> Step.CURRENT }
    private var entered = ""
    private var first = ""
    private var busy = false
    private var closing = false
    private var waitShown = false
    private val head = LinearLayout(a)
    private val title = TextView(a)
    private val words = TextView(a)
    private val dots = LinearLayout(a)
    private val digits = ArrayList<View>()
    private lateinit var bioKey: View
    private val forgot = TextView(a)
    private var backCallback: android.window.OnBackInvokedCallback? = null
    private val ticker = Runnable { tick() }
    /** Their picture and a hello, while a fingerprint or face is asked for: gone once that doesn't work. */
    private var greeting: View? = null
    private val hello = Greeting.welcome(if (isParent) prefs.myName else prefs.childName)

    init {
        setBackgroundColor(a.col(R.color.bg))
        isClickable = true // nothing behind it can be touched
        isFocusable = true
        val heightDp = resources.configuration.screenHeightDp
        val keySize = a.dp(if (heightDp < 700) 64 else 72)

        val column = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL }
        addView(column, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // A close button, only when changing it from Settings.
        val top = FrameLayout(a)
        if (mode == Mode.CHANGE) top.addView(a.glyphView("xmark", a.col(R.color.ink), 24).apply {
            background = a.ripple(Color.TRANSPARENT, a.dpf(24f))
            setPadding(a.dp(12), a.dp(12), a.dp(12), a.dp(12))
            contentDescription = "Cancel"
            isClickable = true
            setOnClickListener { close(animate = true) }
        }, LayoutParams(a.dp(48), a.dp(48), Gravity.START or Gravity.CENTER_VERTICAL).apply { marginStart = a.dp(4) })
        column.addView(top, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, a.dp(56)))
        column.addView(View(a), LinearLayout.LayoutParams(1, 0, 1f))

        if (heightDp >= 600) column.addView(ImageView(a).apply {
            setImageResource(R.drawable.logo_mark)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LinearLayout.LayoutParams(a.dp(39), a.dp(40)).apply { bottomMargin = a.dp(24) })

        head.orientation = LinearLayout.VERTICAL
        head.gravity = Gravity.CENTER_HORIZONTAL
        title.apply { textSize = 24f; typeface = Fonts.regular; setTextColor(a.col(R.color.ink)); gravity = Gravity.CENTER }
        words.apply {
            textSize = 14f; setTextColor(a.col(R.color.muted)); gravity = Gravity.CENTER; minLines = 2; setLineSpacing(0f, 1.2f)
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        head.addView(title, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = a.dp(24); marginEnd = a.dp(24) })
        head.addView(words, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(8); marginStart = a.dp(32); marginEnd = a.dp(32) })
        dots.orientation = LinearLayout.HORIZONTAL
        repeat(Passcode.LENGTH) { i ->
            dots.addView(PinDot(a), LinearLayout.LayoutParams(a.dp(24), a.dp(24)).apply { if (i > 0) marginStart = a.dp(16) })
        }
        head.addView(dots, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = a.dp(20) })
        column.addView(head, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        column.addView(View(a), LinearLayout.LayoutParams(1, 0, 1.2f))

        // The keypad: 1–9, then the fingerprint key, 0 and delete.
        val pad = LinearLayout(a).apply { orientation = LinearLayout.VERTICAL }
        val labels = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "bio", "0", "del")
        labels.chunked(3).forEachIndexed { r, row ->
            val line = LinearLayout(a).apply { orientation = LinearLayout.HORIZONTAL }
            row.forEachIndexed { c, label ->
                val k = when (label) {
                    "bio" -> key(a.glyphView("fingerprint", a.col(R.color.ink), 30), "Use fingerprint or face", filled = false) { biometric() }.also { bioKey = it }
                    "del" -> key(a.glyphView("backspace", a.col(R.color.ink), 26), "Delete", filled = false) { delete() }
                    else -> key(TextView(a).apply { text = label; textSize = 28f; typeface = Fonts.regular; setTextColor(a.col(R.color.ink)) }, label) { press(label[0]) }.also { digits += it }
                }
                line.addView(k, LinearLayout.LayoutParams(keySize, keySize).apply { if (c > 0) marginStart = a.dp(28) })
            }
            pad.addView(line, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { if (r > 0) topMargin = a.dp(if (heightDp < 700) 10 else 14) })
        }
        column.addView(pad, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        forgot.apply {
            text = "Forgot Passcode?"; textSize = 14f; typeface = Fonts.medium; setTextColor(a.col(R.color.ink)); gravity = Gravity.CENTER
            background = a.ripple(Color.TRANSPARENT, a.dpf(100f))
            setPadding(a.dp(16), 0, a.dp(16), 0)
            isClickable = true
            setOnClickListener { forgotten() }
        }
        column.addView(forgot, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, a.dp(48)).apply { topMargin = a.dp(12); bottomMargin = a.dp(12) })

        // Opening ReThink with a fingerprint or face on: their picture and "Welcome back" in the middle while Android
        // asks, as on iPhone's Face ID screen. Android's own prompt has the Use Passcode button; a tap here asks again.
        if (mode == Mode.UNLOCK && bioOn) greeting = LinearLayout(a).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(a.col(R.color.bg))
            isClickable = true
            setOnClickListener { biometric() }
            // TalkBack still offers the passcode, as VoiceOver does on iPhone.
            val usePasscode = View.generateViewId()
            accessibilityDelegate = object : View.AccessibilityDelegate() {
                override fun onInitializeAccessibilityNodeInfo(host: View, info: android.view.accessibility.AccessibilityNodeInfo) {
                    super.onInitializeAccessibilityNodeInfo(host, info)
                    info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(usePasscode, "Use Passcode"))
                }
                override fun performAccessibilityAction(host: View, action: Int, args: android.os.Bundle?): Boolean =
                    if (action == usePasscode) { showKeypad(); true } else super.performAccessibilityAction(host, action, args)
            }
            addView(View(a), LinearLayout.LayoutParams(1, 0, 1f))
            addView(a.avatar(if (isParent) prefs.myName else prefs.childName, 84, if (isParent) prefs.myPhoto else prefs.childPhoto))
            addView(TextView(a).apply {
                text = hello; textSize = 24f; typeface = Fonts.bold; setTextColor(a.col(R.color.ink)); gravity = Gravity.CENTER
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply {
                topMargin = a.dp(18); marginStart = a.dp(32); marginEnd = a.dp(32)
            })
            addView(View(a), LinearLayout.LayoutParams(1, 0, 1f))
        }.also { addView(it, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)) }

        setOnApplyWindowInsetsListener { v, insets ->
            if (Build.VERSION.SDK_INT >= 30) {
                val b = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                v.setPadding(b.left, b.top, b.right, b.bottom)
            } else @Suppress("DEPRECATION") v.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop, insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            insets
        }
        showStep()
    }

    private fun key(content: View, description: String, filled: Boolean = true, onClick: () -> Unit) = FrameLayout(a).apply {
        background = a.ripple(if (filled) a.col(R.color.card) else Color.TRANSPARENT, a.dpf(100f))
        addView(content, LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
        contentDescription = description
        isClickable = true
        setOnClickListener { performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP); onClick() }
    }

    private val bioOn get() = mode == Mode.UNLOCK && step == Step.ENTER && prefs.biometricUnlock && Biometrics.available(a)

    /** The title, words, keys and dots for where we are. */
    private fun showStep(error: String? = null) {
        val forChild = if (isParent) "" else " If you forget it, a parent can help."
        val (t, w) = when (step) {
            Step.ENTER -> "Enter Your Passcode" to (if (mode == Mode.ADOPT) "Enter the passcode you use for ReThink on your other phone." else "")
            Step.CURRENT -> "Enter Your Current Passcode" to ""
            Step.NEW -> (if (mode == Mode.CREATE) "Create a Passcode" else "Choose a New Passcode") to "You'll use it to open ReThink on this phone.$forChild"
            Step.CONFIRM -> "Confirm Your Passcode" to "Enter it again."
        }
        title.text = t
        setWords(error ?: w, error != null)
        entered = ""
        // Each place gets one of Material's expressive shapes, a different one from its neighbour each time.
        val picks = PinDot.SHAPES.shuffled().take(Passcode.LENGTH)
        for (i in 0 until dots.childCount) (dots.getChildAt(i) as PinDot).shape = picks[i]
        fill()
        bioKey.visibility = if (bioOn) View.VISIBLE else View.INVISIBLE
        forgot.visibility = if (step == Step.ENTER || step == Step.CURRENT) View.VISIBLE else View.INVISIBLE
        tick()
    }

    private fun setWords(t: String, error: Boolean, animate: Boolean = false) {
        words.setTextColor(a.col(if (error) R.color.danger else R.color.muted))
        if (animate) words.swapText(t) else words.text = t
    }

    /** On to another step: the old words and dots slide away to the left as the new ones come in from the right. */
    private fun go(next: Step, error: String? = null) {
        step = next
        if (Motion.reduced(a)) { showStep(error); return }
        val shift = a.dpf(30f)
        busy = true
        head.animate().alpha(0f).translationX(-shift).setDuration(120).setInterpolator(Motion.emphasizedOut).withEndAction {
            showStep(error)
            head.translationX = shift
            head.animate().alpha(1f).translationX(0f).setDuration(260).setInterpolator(Motion.emphasizedIn).withEndAction { busy = false }.start()
        }.start()
        if (error != null) dots.shake()
    }

    private fun fill() {
        val animate = !Motion.reduced(a)
        for (i in 0 until dots.childCount) (dots.getChildAt(i) as PinDot).set(i < entered.length, animate)
        dots.contentDescription = "${entered.length} of ${Passcode.LENGTH} digits entered"
    }

    private fun waiting() = (step == Step.ENTER || step == Step.CURRENT) && prefs.passcodeWaitUntil > System.currentTimeMillis()

    private fun press(d: Char) {
        if (busy || closing || waiting() || entered.length >= Passcode.LENGTH) return
        entered += d
        fill()
        if (entered.length == Passcode.LENGTH) {
            busy = true
            postDelayed({ busy = false; complete() }, 140)
        }
    }

    private fun delete() {
        if (busy || entered.isEmpty()) return
        entered = entered.dropLast(1)
        fill()
    }

    private fun complete() {
        val code = entered
        val next = { prefs.passcodeFails = 0; prefs.passcodeWaitUntil = 0; go(Step.NEW) }
        when (step) {
            Step.ENTER -> when {
                mode == Mode.ADOPT -> withServer(code) { welcomeIn() }
                PasscodeSync.stale(prefs) -> withServer(code) { unlocked() }
                Passcode.matches(prefs, code) -> { PasscodeSync.typedRight(prefs, code); unlocked() }
                else -> wrong()
            }
            Step.CURRENT -> when {
                PasscodeSync.stale(prefs) -> withServer(code, next)
                Passcode.matches(prefs, code) -> next()
                else -> wrong()
            }
            Step.NEW -> if (Passcode.easy(code)) reject("That one's easy to guess. Try a different passcode.") else { first = code; go(Step.CONFIRM) }
            Step.CONFIRM -> if (code == first) created(code) else { first = ""; go(Step.NEW, "Those didn't match. Try again.") }
        }
    }

    /** A "no": the dots shake, then empty. */
    private fun reject(message: String?) {
        busy = true
        if (message != null) setWords(message, error = true, animate = true)
        dots.shake()
        postDelayed({ entered = ""; fill(); busy = false }, if (Motion.reduced(a)) 0 else 380)
    }

    private fun wrong() {
        val fails = prefs.passcodeFails + 1
        prefs.passcodeFails = fails
        if (isParent && fails >= Passcode.PARENT_LIMIT) { reject(null); tooMany(); return }
        val w = Passcode.wait(fails)
        if (w > 0) prefs.passcodeWaitUntil = System.currentTimeMillis() + w
        reject(if (w > 0) null else "Wrong passcode. Try again.")
        tick()
    }

    /** After too many wrong tries: the keys rest, and the words count down to the next try. */
    private fun tick() {
        removeCallbacks(ticker)
        val left = prefs.passcodeWaitUntil - System.currentTimeMillis()
        val wait = left > 0 && (step == Step.ENTER || step == Step.CURRENT)
        digits.forEach { it.enabled(!wait) }
        if (!wait) {
            if (waitShown) { waitShown = false; setWords("", error = false) }
            return
        }
        val warn = if (isParent) " After ${Passcode.PARENT_LIMIT} wrong tries, you'll need to sign in again." else ""
        setWords("Too many tries. Try again in ${Passcode.duration(left)}.$warn", error = true)
        waitShown = true
        postDelayed(ticker, 1000)
    }

    private fun unlocked() {
        prefs.passcodeFails = 0
        prefs.passcodeWaitUntil = 0
        AppLock.locked = false
        entered = "0".repeat(Passcode.LENGTH)
        fill()
        if (Build.VERSION.SDK_INT >= 30) performHapticFeedback(HapticFeedbackConstants.CONFIRM)
        busy = true
        postDelayed({ finish() }, 160)
    }

    /**
     * Checked with the server: the account's passcode, made or changed on another of the parent's phones. Kept here
     * once it's right. Offline, the one already kept here still opens ReThink.
     */
    private fun withServer(code: String, right: () -> Unit) {
        busy = true
        a.bg({ PasscodeSync.check(prefs, code) }) { r ->
            busy = false
            if (closing) return@bg
            when (val answer = r.getOrDefault(PasscodeSync.Check.Unavailable)) {
                is PasscodeSync.Check.Right -> { PasscodeSync.adopt(prefs, code, answer.version); right() }
                is PasscodeSync.Check.Wrong -> wrong()
                is PasscodeSync.Check.TooMany -> reject(answer.message)
                is PasscodeSync.Check.Unavailable -> when {
                    mode != Mode.ADOPT && Passcode.matches(prefs, code) -> right()
                    mode == Mode.ADOPT -> reject("Couldn't check your passcode. Check your connection and try again.")
                    else -> wrong()
                }
            }
        }
    }

    private fun created(code: String) {
        Passcode.save(prefs, code)
        PasscodeSync.send(prefs, code) // a parent's other phones take it too
        welcomeIn()
    }

    /** A passcode made here, or the account's taken on: on into ReThink. */
    private fun welcomeIn() {
        AppLock.locked = false
        if (Build.VERSION.SDK_INT >= 30) performHapticFeedback(HapticFeedbackConstants.CONFIRM)
        if ((mode != Mode.CREATE && mode != Mode.ADOPT) || !Biometrics.available(a) || prefs.biometricUnlock) { busy = true; postDelayed({ finish() }, 160); return }
        // Offered once, right after creating it, as banking apps do.
        var chose = false
        a.iosAlert("Unlock with Fingerprint or Face?", "Open ReThink with your fingerprint or face instead of typing your passcode.", listOf(
            AlertButton("Not Now", AlertButton.CANCEL) { chose = true; finish() },
            AlertButton("Turn On") {
                chose = true
                Biometrics.ask(a, "Turn On Fingerprint or Face", ok = { prefs.biometricUnlock = true; finish() }, no = { finish() })
            },
        )).setOnDismissListener { if (!chose) finish() }
    }

    private fun finish() {
        if (closing) return
        done()
        close(animate = true)
    }

    private fun biometric() {
        if (closing || !isAttachedToWindow) return
        // Fingerprint turned off since (or no longer set up): straight to the keypad, never stuck on the greeting.
        if (!bioOn) return showKeypad()
        Biometrics.ask(a, "Unlock ReThink", ok = { if (!closing) unlocked() }, no = { showKeypad() })
    }

    /** From the greeting on to the keypad: the greeting fades away. */
    private fun showKeypad() {
        val g = greeting ?: return
        greeting = null
        if (Motion.reduced(a)) removeView(g)
        else g.animate().alpha(0f).setDuration(220).setInterpolator(Motion.standard).withEndAction { removeView(g) }.start()
        announceForAccessibility(title.text)
    }

    private fun forgotten() {
        if (mode == Mode.ADOPT) {
            a.iosAlert("Choose a New Passcode?", "Your other phones will use the new passcode too.", listOf(
                AlertButton("Cancel", AlertButton.CANCEL),
                AlertButton("Choose New") { go(Step.NEW) },
            ))
            return
        }
        if (isParent) {
            a.iosAlert("Forgot Your Passcode?", "Sign out, then sign in again with your email and password to choose a new passcode.", listOf(
                AlertButton("Cancel", AlertButton.CANCEL),
                AlertButton("Sign Out", AlertButton.DESTRUCTIVE) { a.signOutForPasscode() },
            ))
            return
        }
        val email = a.outlinedField("Parent's email", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS)
        val password = a.outlinedField("Password", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        a.iosAlert("Ask a Parent", "A parent can sign in here so you can choose a new passcode. They won't stay signed in on this phone.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Sign In") { checkParent(email.text.toString().trim(), password.text.toString()) },
        ), listOf(email, password))
    }

    /** A parent signs in on the child's phone: if they're this child's parent, the child chooses a new passcode. */
    private fun checkParent(email: String, password: String) {
        if (email.isEmpty() || password.isEmpty()) return
        val api = prefs.api
        a.bg({
            val token = api.post("/v1/auth/signin", null, JSONObject().put("email", email).put("password", password)).getString("token")
            try {
                val child = prefs.childId ?: run { runCatching { Sync.run(a) }; prefs.childId }
                val kids = api.get("/v1/family", token).optJSONArray("children") ?: JSONArray()
                child != null && (0 until kids.length()).any { kids.getJSONObject(it).optString("id") == child }
            } finally {
                runCatching { api.post("/v1/auth/signout", token) } // a parent's sign-in never stays on a child's phone
            }
        }) { r ->
            r.onSuccess { theirs ->
                if (theirs) {
                    prefs.passcodeFails = 0
                    prefs.passcodeWaitUntil = 0
                    go(Step.NEW)
                } else a.iosAlert("Not Your Parent's Account", "That account isn't a parent in this phone's family. Ask a parent in your family to sign in.", listOf(AlertButton("OK")))
            }.onFailure { e -> a.iosAlert("Couldn't Sign In", friendly(e), listOf(AlertButton("OK"))) }
        }
    }

    private fun tooMany() {
        a.iosAlert("Too Many Tries", "For your safety, you've been signed out. Sign in again with your email and password to choose a new passcode.", listOf(AlertButton("OK")))
            .setOnDismissListener { a.signOutForPasscode() }
    }

    private fun back() { if (mode == Mode.CHANGE) close(animate = true) else a.moveTaskToBack(true) }

    private fun show(animate: Boolean) {
        a.lockScreen = this
        // The keyboard goes away and the box that had it lets go, so nothing typed lands in the screen underneath
        // (the keyboard would otherwise stay up over the keypad, straight after signing in).
        a.currentFocus?.let { f ->
            (a.getSystemService(Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager).hideSoftInputFromWindow(f.windowToken, 0)
            f.clearFocus()
        }
        OpenDialogs.hide(true)
        (a.window.decorView as ViewGroup).addView(this, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        (a.findViewById<View>(android.R.id.content) as? ViewGroup)?.apply {
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
        }
        isFocusable = true
        isFocusableInTouchMode = true
        requestFocus()
        requestApplyInsets()
        if (Build.VERSION.SDK_INT >= 33) {
            val cb = android.window.OnBackInvokedCallback { back() }
            a.onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_OVERLAY, cb)
            backCallback = cb
        }
        if (animate && !Motion.reduced(a)) {
            alpha = 0f
            translationY = a.dpf(28f)
            animate().alpha(1f).translationY(0f).setDuration(320).setInterpolator(Motion.emphasizedIn).start()
        }
        announceForAccessibility(if (greeting != null) hello else title.text)
        // Revolut-style: the fingerprint or face first, the keypad if that doesn't work.
        if (bioOn) postDelayed({ biometric() }, 350)
    }

    private fun close(animate: Boolean) {
        if (closing) return
        closing = true
        removeCallbacks(ticker)
        if (Build.VERSION.SDK_INT >= 33) backCallback?.let { a.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
        backCallback = null
        if (a.lockScreen === this) a.lockScreen = null
        OpenDialogs.hide(false)
        (a.findViewById<View>(android.R.id.content) as? ViewGroup)?.apply {
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_AUTO
            descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
        }
        val gone = { (parent as? ViewGroup)?.removeView(this) }
        if (!animate || Motion.reduced(a)) { gone(); return }
        // It lifts away, growing a touch as it fades, onto the screen underneath.
        animate().alpha(0f).scaleX(1.06f).scaleY(1.06f).setDuration(240).setInterpolator(Motion.standard).withEndAction { gone() }.start()
    }

    /** Back, while it's shown on a phone older than Android 13. */
    fun handleBack() = back()

    companion object {
        /**
         * As every screen comes up: asks for the passcode when ReThink is locked, or for a new one when this phone
         * has none yet (it's needed on every parent's and child's phone).
         */
        fun check(a: IosActivity) {
            val prefs = Prefs(a)
            val shown = a.lockScreen
            if (!prefs.needsPasscode) return
            if (shown != null) {
                if (shown.mode == Mode.UNLOCK && !AppLock.locked) shown.close(animate = false)
                return
            }
            if (prefs.role == Prefs.ROLE_PARENT && prefs.passcodeFails >= Passcode.PARENT_LIMIT) { a.signOutForPasscode(); return }
            when {
                !Passcode.isSet(prefs) -> LockScreen(a, if (PasscodeSync.waiting(prefs)) Mode.ADOPT else Mode.CREATE) {}.show(animate = false)
                AppLock.locked -> LockScreen(a, Mode.UNLOCK) {}.show(animate = false)
            }
        }

        /** Creating the passcode, as a step of signing in or linking: [then] runs once there is one. */
        fun require(a: IosActivity, then: () -> Unit) {
            if (Passcode.isSet(Prefs(a))) { AppLock.locked = false; then(); return }
            a.lockScreen?.close(animate = false)
            // The account's passcode if it has one (made on another phone), else a new one.
            LockScreen(a, if (PasscodeSync.waiting(Prefs(a))) Mode.ADOPT else Mode.CREATE, then).show(animate = true)
        }

        /** Settings' Change Passcode: the current one, then a new one twice. */
        fun change(a: IosActivity) {
            if (a.lockScreen != null) return
            LockScreen(a, Mode.CHANGE) { a.toast("Passcode changed", "checkmark") }.show(animate = true)
        }

        /** Settings' switch: turning it on asks for a fingerprint or face first. [result] says whether it's on. */
        fun setBiometrics(a: IosActivity, on: Boolean, result: (Boolean) -> Unit) {
            val prefs = Prefs(a)
            if (!on) { prefs.biometricUnlock = false; result(false); return }
            Biometrics.ask(a, "Turn On Fingerprint or Face", ok = { prefs.biometricUnlock = true; result(true) }, no = { result(false) })
        }
    }
}

/**
 * One digit's place in the passcode, as on Android's own lock screen in Material 3 Expressive: a small soft dot
 * while it's empty, which springs up into one of Material's expressive shapes (a cookie, a clover, a flower...)
 * when a digit is typed, turning a little as it morphs, and shrinks back into the dot when it's deleted.
 */
private class PinDot(ctx: Context) : View(ctx) {
    companion object {
        /** The shapes a digit can become: Material's rounder, even ones, which read well this small. */
        val SHAPES: List<androidx.graphics.shapes.RoundedPolygon> by lazy {
            listOf(MaterialShapes.COOKIE_4, MaterialShapes.COOKIE_6, MaterialShapes.COOKIE_9, MaterialShapes.CLOVER_4, MaterialShapes.CLOVER_8,
                MaterialShapes.SUNNY, MaterialShapes.FLOWER, MaterialShapes.PUFFY, MaterialShapes.PUFFY_DIAMOND, MaterialShapes.GEM,
                MaterialShapes.PENTAGON).map { MaterialShapes.normalize(it, true) }
        }
        private val CIRCLE by lazy { MaterialShapes.normalize(MaterialShapes.CIRCLE, true) }
        /** How big the empty dot is, next to a typed digit's shape. */
        private const val EMPTY = 0.4f
    }

    private val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
    private val path = android.graphics.Path()
    private val matrix = android.graphics.Matrix()
    private val emptyColor = blendColors(ctx.col(R.color.muted), ctx.col(R.color.bg), 0.55f)
    private val fullColor = ctx.col(R.color.ink)
    private var morph: Morph? = null
    /** 0 is the empty dot and 1 the digit's shape; on the way up the spring takes it a little past 1 and back. */
    private var progress = 0f
    private var anim: android.animation.ValueAnimator? = null
    private var on = false

    var shape: androidx.graphics.shapes.RoundedPolygon = SHAPES[0]
        set(v) { field = v; morph = null; invalidate() }

    init { importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO }

    fun set(on: Boolean, animate: Boolean) {
        if (on == this.on) return
        this.on = on
        anim?.cancel()
        val to = if (on) 1f else 0f
        if (!animate) { progress = to; invalidate(); return }
        anim = android.animation.ValueAnimator.ofFloat(progress, to).apply {
            // Growing uses Material's fast spatial spring, which overshoots and settles; shrinking just eases away.
            interpolator = if (on) Motion.spatialFast else Motion.effectsFast
            duration = if (on) Motion.SPATIAL_FAST_MS else Motion.EFFECTS_FAST_MS + 50
            addUpdateListener { progress = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onDraw(canvas: android.graphics.Canvas) {
        val m = morph ?: Morph(CIRCLE, shape).also { morph = it }
        val shapeDone = progress.coerceIn(0f, 1f)
        val side = minOf(width, height) * (EMPTY + (1f - EMPTY) * progress)
        path.rewind()
        m.toPath(shapeDone, path)
        matrix.setScale(side, side)
        matrix.postTranslate(-side / 2f, -side / 2f)
        // A quarter turn as it grows, as Material's shapes do when they change.
        matrix.postRotate(-90f * (1f - shapeDone))
        matrix.postTranslate(width / 2f, height / 2f)
        path.transform(matrix)
        paint.color = blendColors(emptyColor, fullColor, shapeDone)
        canvas.drawPath(path, paint)
    }
}
