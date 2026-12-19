package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.PixelFormat
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Block
import com.kindkeys.app.data.BlockKind
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Usage
import com.kindkeys.app.ui.Fonts
import com.kindkeys.app.ui.Glyph
import com.kindkeys.app.ui.capsule
import com.kindkeys.app.ui.col
import com.kindkeys.app.ui.dp
import org.json.JSONObject
import java.util.concurrent.Executors

/**
 * Covers an app (or website) the family's rules don't allow right now, like Screen Time's "Time Limit"
 * screen: what's paused and why, OK, and a way to ask a parent.
 */
class BlockOverlay(private val service: AccessibilityService) {
    // ReThink's theme, for its typeface (Inter) and colours, light or dark as chosen in ReThink; windows still go
    // through the service.
    private val themed = com.kindkeys.app.ui.Appearance.Themed(service)
    private val ctx: Context get() = themed.get()
    private val wm = service.getSystemService(WindowManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var view: FrameLayout? = null
    private var shownKey: String? = null

    /** The thing currently covered: package, and website host if it's a website. */
    var target: String? = null
        private set

    val showing get() = view != null

    /** After OK, the screen stays until the home screen is in front (or a moment has passed), so the app isn't seen again. */
    private val leaveLater = Runnable { hide() }

    private fun leave(onDone: () -> Unit) {
        main.removeCallbacks(leaveLater)
        main.postDelayed(leaveLater, 1200)
        onDone()
    }

    /** Keeps the screen up after OK until [hide], while what OK does takes longer than a moment. */
    fun keep() = main.removeCallbacks(leaveLater)

    /**
     * Back for the app behind (a browser leaving a blocked website), not this screen, which otherwise takes Back:
     * the screen stops taking it for a moment.
     */
    fun backBehind() {
        passThrough(550)
        main.postDelayed({ service.performGlobalAction(AccessibilityService.GLOBAL_ACTION_BACK) }, 150)
    }

    /** For [ms], keys and typing go to the app behind (while it's still covered), not to this screen. */
    fun passThrough(ms: Long) {
        val v = view ?: return
        val lp = v.layoutParams as? WindowManager.LayoutParams ?: return
        lp.flags = lp.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
        runCatching { wm.updateViewLayout(v, lp) }
        main.postDelayed({
            if (view === v) {
                lp.flags = lp.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
                runCatching { wm.updateViewLayout(v, lp) }
            }
        }, ms)
    }

    /**
     * The whole-screen frame of a cover. Its window takes Back, so Back doesn't reach the app behind: Back does
     * [onBack] (what OK does), or nothing on the lock screen.
     */
    private fun frame(onBack: (() -> Unit)?): FrameLayout = object : FrameLayout(ctx) {
        private var backDone = false
        private fun back() { if (!backDone) { backDone = true; onBack?.invoke() } }

        override fun dispatchKeyEvent(event: android.view.KeyEvent): Boolean {
            if (event.keyCode != android.view.KeyEvent.KEYCODE_BACK) return super.dispatchKeyEvent(event)
            if (event.action == android.view.KeyEvent.ACTION_UP) back()
            return true
        }

        override fun onAttachedToWindow() {
            super.onAttachedToWindow()
            // Android 13 and later: Back (and the back gesture) comes this way instead.
            if (android.os.Build.VERSION.SDK_INT >= 33) findOnBackInvokedDispatcher()?.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_OVERLAY, android.window.OnBackInvokedCallback { back() })
        }
    }.apply {
        // It takes keys, so after a key press Android would tint the whole screen grey as "focused".
        defaultFocusHighlightEnabled = false
    }

    fun show(block: Block, pkg: String, appName: String, host: String? = null, onDone: () -> Unit, safeUrl: String? = null) {
        main.removeCallbacks(leaveLater)
        if (block.kind == BlockKind.LOCKED) return showLocked(block, pkg)
        val key = "${block.kind}|$pkg|$host|${block.message}"
        if (key == shownKey) return
        hide()
        shownKey = key
        target = host ?: pkg

        val page = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(ctx.dp(32), 0, ctx.dp(32), 0)
        }
        val symbol = when (block.kind) {
            BlockKind.DOWNTIME -> "moon"
            BlockKind.SCHOOL, BlockKind.ROUTINE -> "book"
            BlockKind.LOCKED -> "lock"
            BlockKind.WEBSITE, BlockKind.SAFE_SEARCH -> "globe"
            BlockKind.BLOCKED_APP, BlockKind.NEW_APP -> "lock"
            else -> "hourglass"
        }
        page.addView(ImageView(ctx).apply { setImageDrawable(Glyph(ctx, symbol, ctx.col(R.color.ink))) },
            LinearLayout.LayoutParams(ctx.dp(72), ctx.dp(72)).apply { bottomMargin = ctx.dp(18) })
        page.addView(TextView(ctx).apply {
            text = block.title; textSize = 28f; typeface = Fonts.regular; gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.ink))
        })
        val message = TextView(ctx).apply {
            text = block.message; textSize = 17f; gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(8), 0, ctx.dp(32))
        }
        page.addView(message)
        val buttons = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        page.addView(buttons, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        fun add(v: View) = buttons.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(12) })

        fun sent(text: String) {
            message.text = text
            buttons.removeAllViews()
            add(ctx.capsule("OK") { leave(onDone) })
        }

        if (block.kind == BlockKind.SAFE_SEARCH && safeUrl != null) {
            add(ctx.capsule("Search with SafeSearch") {
                hide()
                runCatching {
                    service.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(safeUrl))
                        .setPackage(pkg).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            })
        } else {
            add(ctx.capsule("OK") { leave(onDone) })
        }
        val ask = block.ask
        if (ask != null) add(ctx.capsule(ask, prominent = false) {
            if (block.kind == BlockKind.WEBSITE && host != null) {
                request(JSONObject().put("kind", "site").put("detail", JSONObject().put("host", host))) {
                    sent(if (it == null) "Your parent has been asked. You can visit $host once they say yes." else it)
                }
            } else if (block.kind == BlockKind.BLOCKED_APP) {
                request(JSONObject().put("kind", "app").put("detail", JSONObject().put("package", pkg).put("name", appName))) {
                    sent(if (it == null) "Your parent has been asked. You can use $appName once they say yes." else it)
                }
            } else {
                // How much more time?
                buttons.removeAllViews()
                message.text = "How much more time would you like?"
                for ((label, m) in listOf("15 Minutes" to 15, "30 Minutes" to 30, "1 Hour" to 60)) add(ctx.capsule(label, prominent = false) {
                    request(JSONObject().put("kind", "time").put("detail", JSONObject().put("minutes", m).put("package", pkg).put("name", appName))) {
                        sent(if (it == null) "Your parent has been asked for $label more. If they say yes, you'll be able to keep going." else it)
                    }
                })
                add(ctx.capsule("Cancel", prominent = false) { leave(onDone) })
            }
        })

        cover(page, block.title, onBack = { leave(onDone) })
    }

    /**
     * The parent's lock, like a phone's own lock screen: the time and date in white over the phone's wallpaper,
     * blurred, with a padlock. Nothing to tap, nothing behind it shows, and Back does nothing. It covers every app
     * and the home screen, and goes the moment the parent unlocks the phone, or while a call rings or goes on.
     * It fades in and out quickly (unless the phone's animations are off).
     */
    private fun showLocked(block: Block, pkg: String) {
        target = pkg
        if (shownKey == "LOCKED" && view != null) return
        hide()
        shownKey = "LOCKED"
        target = pkg
        val shade = 0x40000000 // a soft shadow, so white text reads on a light wallpaper too
        val page = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(ctx.dp(24), 0, ctx.dp(24), 0)
        }
        page.addView(ImageView(ctx).apply { setImageDrawable(Glyph(ctx, "lock", android.graphics.Color.WHITE)) },
            LinearLayout.LayoutParams(ctx.dp(28), ctx.dp(28)).apply { bottomMargin = ctx.dp(14) })
        page.addView(android.widget.TextClock(ctx).apply {
            format12Hour = "EEEE d MMMM"; format24Hour = "EEEE d MMMM"
            textSize = 19f; typeface = Fonts.medium; gravity = Gravity.CENTER
            setTextColor(android.graphics.Color.WHITE); setShadowLayer(ctx.dp(10).toFloat(), 0f, ctx.dp(1).toFloat(), shade)
        })
        page.addView(android.widget.TextClock(ctx).apply {
            format12Hour = "h:mm"; format24Hour = "HH:mm"
            textSize = 96f; typeface = Fonts.weight(500); gravity = Gravity.CENTER; includeFontPadding = false
            letterSpacing = -0.02f
            setTextColor(android.graphics.Color.WHITE); setShadowLayer(ctx.dp(16).toFloat(), 0f, ctx.dp(2).toFloat(), shade)
        })
        val frame = frame(onBack = null).apply {
            // A little over a fifth of the way down, where a phone's own lock screen has its clock.
            addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP).apply {
                topMargin = (ctx.resources.displayMetrics.heightPixels * 0.17f).toInt()
            })
            isClickable = true // nothing behind it can be tapped
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            contentDescription = block.title
        }
        // The wallpaper, blurred: Android doesn't let apps read the wallpaper picture, and blurring windows would blur
        // the apps behind (and phones can turn it off), so it's the wallpaper's own colours, softly blended, which is
        // what a heavily blurred wallpaper looks like. Never see-through.
        frame.background = wallpaperBlur()
        wm.addView(frame, WindowManager.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS, // takes Back
            PixelFormat.TRANSLUCENT, // so it can fade; what it draws is never see-through
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            windowAnimations = R.style.LockFade
            if (android.os.Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            if (android.os.Build.VERSION.SDK_INT >= 30) fitInsetsTypes = 0
        })
        view = frame
        Usage.coverShown(service) // what's behind isn't being used: it's left out of screen time
    }

    /**
     * The wallpaper's main colours (which Android shares, unlike the picture), as soft glows over a wash of them,
     * darkened a little for white text: what the wallpaper looks like heavily blurred.
     */
    private fun wallpaperBlur(): android.graphics.drawable.Drawable {
        val colors = if (android.os.Build.VERSION.SDK_INT >= 27) runCatching {
            android.app.WallpaperManager.getInstance(ctx).getWallpaperColors(android.app.WallpaperManager.FLAG_SYSTEM)
        }.getOrNull() else null
        val first = colors?.primaryColor?.toArgb() ?: 0xFF3A4A5C.toInt()
        val second = colors?.secondaryColor?.toArgb() ?: first
        val third = colors?.tertiaryColor?.toArgb() ?: second
        fun dim(c: Int, by: Float) = androidx.core.graphics.ColorUtils.blendARGB(c or 0xFF000000.toInt(), android.graphics.Color.BLACK, by)
        val size = ctx.resources.displayMetrics.run { maxOf(widthPixels, heightPixels) }.toFloat()
        fun glow(c: Int, x: Float, y: Float, reach: Float) = android.graphics.drawable.GradientDrawable().apply {
            gradientType = android.graphics.drawable.GradientDrawable.RADIAL_GRADIENT
            val at = dim(c, 0.25f)
            this.colors = intArrayOf(at, at and 0x00FFFFFF) // fades to clear
            setGradientCenter(x, y)
            gradientRadius = size * reach
        }
        return android.graphics.drawable.LayerDrawable(arrayOf(
            android.graphics.drawable.GradientDrawable(android.graphics.drawable.GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(dim(second, 0.3f), dim(first, 0.4f))),
            glow(third, 0.15f, 0.12f, 0.55f),
            glow(second, 0.9f, 0.45f, 0.5f),
            glow(first, 0.3f, 0.95f, 0.6f),
        ))
    }

    /** Puts [page] over the whole screen, so nothing behind it shows or can be tapped; Back does [onBack]. */
    private fun cover(page: View, title: String, fill: Boolean = false, onBack: (() -> Unit)? = null) {
        val frame = frame(onBack).apply {
            setBackgroundColor(ctx.col(R.color.bg))
            addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                if (fill) ViewGroup.LayoutParams.MATCH_PARENT else ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            isClickable = true // nothing behind it can be tapped
            contentDescription = title
        }
        wm.addView(frame, WindowManager.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS, // takes Back
            PixelFormat.TRANSLUCENT, // so it can fade; what it draws is never see-through
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            // The whole screen, under the status bar too, so the app behind doesn't show above it.
            if (android.os.Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            if (android.os.Build.VERSION.SDK_INT >= 30) fitInsetsTypes = 0
        })
        view = frame
        // It fades in, as the phone's own pop-ups do (unless the phone's animations are off).
        if (!com.kindkeys.app.ui.Motion.reduced(ctx)) { frame.alpha = 0f; frame.animate().alpha(1f).setDuration(180).start() }
        Usage.coverShown(service) // what's behind isn't being used: it's left out of screen time
    }

    /** Takes the screen away, fading it out (unless the phone's animations are off). */
    fun hide() {
        main.removeCallbacks(leaveLater)
        view?.let { v ->
            Usage.coverGone(service)
            if (com.kindkeys.app.ui.Motion.reduced(ctx)) runCatching { wm.removeView(v) }
            else v.animate().alpha(0f).setDuration(220).withEndAction { runCatching { wm.removeView(v) } }.start()
        }
        view = null
        shownKey = null
        target = null
    }

    /** Sends a request to the parent; [done] gets null when it went through, or what went wrong. */
    private fun request(body: JSONObject, done: (String?) -> Unit) {
        val prefs = Prefs(ctx)
        val token = prefs.deviceToken ?: return done("This phone isn't linked to a parent.")
        io.execute {
            val error = runCatching { prefs.api.post("/v1/device/requests", token, body) }.exceptionOrNull()
            main.post { done(error?.let { "Couldn't ask right now. Check that the phone is online and try again." }) }
        }
    }

    companion object {
        private val io = Executors.newSingleThreadExecutor()
    }
}
