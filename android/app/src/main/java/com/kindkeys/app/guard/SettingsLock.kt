package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Protections
import com.kindkeys.app.data.Rules
import com.kindkeys.app.data.Usage
import com.kindkeys.app.ui.Glyph
import com.kindkeys.app.ui.Motion
import com.kindkeys.app.ui.col
import com.kindkeys.app.ui.dp
import com.kindkeys.app.ui.dpf

/**
 * The Settings screens a child could use to switch ReThink off or get round it, locked while the parent has
 * uninstall protection on: ReThink's own App Info, storage, accessibility switch, device admin, usage access
 * and VPN pages, uninstalling it, and Date & time, Developer options, Multiple users, Private DNS and factory
 * reset. Opening one goes back to the home screen with a note saying why.
 *
 * Pages are recognised by their words, in English. A page ReThink can't recognise (another language, or a
 * phone maker's own wording) isn't locked, but switching a protection off still tells the parent, as does
 * a phone that stops checking in (safe mode, a reset).
 */
object SettingsLock {
    val PACKAGES = setOf(
        "com.android.settings", "com.google.android.permissioncontroller", "com.android.permissioncontroller",
        "com.google.android.packageinstaller", "com.android.packageinstaller",
    )

    /** What's locked on the screen showing in [root], or null if nothing is. */
    fun locked(c: Context, root: AccessibilityNodeInfo, rules: Rules): String? {
        val words = ArrayList<String>()
        collect(root, words, intArrayOf(0))
        val all = words.joinToString("\n")
        fun has(vararg w: String) = w.any { it in all }
        val us = has("rethink")

        if (us) {
            if (has("do you want to uninstall this app")) return "uninstall"
            // App Info and its storage page. Left open only while a setting that needs "Allow restricted settings"
            // (from App Info's menu) still has to be turned on.
            if (has("force stop", "clear storage", "clear data", "clear cache") && !(rules.incomingOn && !Protections.incoming(c))) return "app"
            if (has("use rethink protection", "rethink protection shortcut")) return "accessibility"
            if (Protections.admin(c) && has("deactivate this device admin app")) return "admin"
            if (Usage.hasAccess(c) && has("permit usage access")) return "usage"
            if (Protections.incoming(c) && has("allow notification access")) return "notifications"
            if (FilterVpn.wanted(rules) && has("always-on vpn", "forget vpn")) return "vpn"
        }
        if (has("set time automatically", "set date and time automatically", "use network-provided time", "automatic date & time")) return "time"
        if (has("use developer options", "usb debugging", "wireless debugging")) return "developer"
        if (has("allow multiple users", "add guest")) return "users"
        if (has("private dns provider hostname")) return "dns"
        if (has("erase all data (factory reset)", "factory data reset")) return "reset"
        return null
    }

    private fun collect(n: AccessibilityNodeInfo?, out: MutableList<String>, seen: IntArray) {
        if (n == null || seen[0] > 400) return
        seen[0]++
        n.text?.let { out += it.toString().lowercase() }
        n.contentDescription?.let { out += it.toString().lowercase() }
        for (i in 0 until n.childCount) collect(n.getChild(i), out, seen)
    }
}

/**
 * A short note at the bottom of the screen, like a toast, saying a setting is locked. It rises in, stays a few
 * seconds and goes, and can't be tapped (taps go through to whatever is under it).
 */
class LockedNotice(private val service: AccessibilityService) {
    private val themed = com.kindkeys.app.ui.Appearance.Themed(service) // light or dark as chosen in ReThink
    private val ctx: android.content.Context get() = themed.get()
    private val wm = service.getSystemService(WindowManager::class.java)
    private val handler = Handler(Looper.getMainLooper())
    private var view: View? = null
    private val hide = Runnable { remove() }

    fun show(message: String) {
        handler.removeCallbacks(hide)
        view?.let { runCatching { wm.removeView(it) } }
        val bar = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            background = GradientDrawable().apply { cornerRadius = ctx.dpf(8f); setColor(ctx.col(R.color.ink)) }
            elevation = ctx.dpf(6f)
            setPadding(ctx.dp(16), ctx.dp(12), ctx.dp(16), ctx.dp(12))
            addView(ImageView(ctx).apply { setImageDrawable(Glyph(ctx, "lock", ctx.col(R.color.bg))) }, LinearLayout.LayoutParams(ctx.dp(20), ctx.dp(20)).apply { marginEnd = ctx.dp(12) })
            addView(TextView(ctx).apply { text = message; textSize = 14f; setTextColor(ctx.col(R.color.bg)); setLineSpacing(0f, 1.15f) })
            contentDescription = message
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        val frame = android.widget.FrameLayout(ctx).apply {
            setPadding(ctx.dp(16), ctx.dp(8), ctx.dp(16), ctx.dp(16))
            clipToPadding = false
            addView(bar, android.widget.FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        val nav = ctx.resources.getIdentifier("navigation_bar_height", "dimen", "android").let { if (it > 0) ctx.resources.getDimensionPixelSize(it) else 0 }
        wm.addView(frame, WindowManager.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply { gravity = Gravity.BOTTOM; y = nav + ctx.dp(16) })
        view = frame
        if (!Motion.reduced(ctx)) {
            bar.alpha = 0f; bar.translationY = ctx.dpf(24f); bar.scaleX = 0.96f; bar.scaleY = 0.96f
            bar.animate().alpha(1f).translationY(0f).scaleX(1f).scaleY(1f).setDuration(320).setInterpolator(Motion.emphasizedIn).withLayer().start()
        }
        handler.postDelayed(hide, 4000)
    }

    private fun remove() {
        val v = view ?: return
        view = null
        val bar = (v as ViewGroup).getChildAt(0)
        if (Motion.reduced(ctx)) { runCatching { wm.removeView(v) }; return }
        bar.animate().alpha(0f).translationY(ctx.dpf(12f)).setDuration(200).setInterpolator(Motion.emphasizedOut).withLayer()
            .withEndAction { runCatching { wm.removeView(v) } }.start()
    }

    fun gone() { handler.removeCallbacks(hide); view?.let { runCatching { wm.removeView(it) } }; view = null }
}
