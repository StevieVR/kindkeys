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
    // ReThink's theme, for its typeface (Inter) and colours; windows still go through the service.
    private val ctx: Context = android.view.ContextThemeWrapper(service, com.kindkeys.app.R.style.Theme_KindKeys)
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
        onDone()
        main.removeCallbacks(leaveLater)
        main.postDelayed(leaveLater, 1200)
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
            BlockKind.SCHOOL -> "book"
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

        cover(page, block.title)
    }

    /**
     * A phone a parent locked: like the phone's own lock screen, the time and date, then why, and what still works:
     * calls (Phone opens the dialer, for emergencies too) and the apps the parent always allows. It covers the
     * home screen too, and goes the moment the parent unlocks the phone.
     */
    /**
     * The parent's lock, like a phone's own lock screen: the time and date in white over the phone's wallpaper,
     * blurred, with a padlock. Nothing to tap. (Emergency calls still work through Android's own emergency
     * button, and calls and always-allowed apps opened some other way aren't blocked.)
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
        val frame = FrameLayout(ctx).apply {
            // A little over a fifth of the way down, where a phone's own lock screen has its clock.
            addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP).apply {
                topMargin = (ctx.resources.displayMetrics.heightPixels * 0.17f).toInt()
            })
            isClickable = true // nothing behind it can be tapped
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
            contentDescription = block.title
        }
        // The wallpaper, blurred, when the phone can blur windows (Android 12 and later, unless battery saver or
        // the phone turned blurs off); otherwise a blur-like wash of the wallpaper's own colours, never see-through.
        val blurs = android.os.Build.VERSION.SDK_INT >= 31 && wm.isCrossWindowBlurEnabled
        fun backdrop(blurOn: Boolean) {
            frame.background = if (blurOn) android.graphics.drawable.ColorDrawable(0x33000000) else wallpaperWash()
        }
        backdrop(blurs)
        val params = WindowManager.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or WindowManager.LayoutParams.FLAG_SHOW_WALLPAPER,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            if (android.os.Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            if (android.os.Build.VERSION.SDK_INT >= 30) fitInsetsTypes = 0
            if (android.os.Build.VERSION.SDK_INT >= 31) {
                flags = flags or WindowManager.LayoutParams.FLAG_BLUR_BEHIND
                blurBehindRadius = ctx.dp(48)
            }
        }
        wm.addView(frame, params)
        view = frame
        if (android.os.Build.VERSION.SDK_INT >= 31) {
            // Blurs can be switched off while it's up (battery saver): the wash takes over, so nothing shows through.
            val listener = java.util.function.Consumer<Boolean> { on -> main.post { if (view === frame) backdrop(on) } }
            wm.addCrossWindowBlurEnabledListener(ctx.mainExecutor, listener)
            stopListening = { wm.removeCrossWindowBlurEnabledListener(listener) }
        }
    }

    /** Undoes what [showLocked] set up when its cover goes. */
    private var stopListening: (() -> Unit)? = null

    /**
     * A soft wash of the wallpaper's main colours, darkened a little for white text: what a heavily blurred
     * wallpaper looks like. (Android no longer lets apps read the wallpaper itself, but it does share its colours.)
     */
    private fun wallpaperWash(): android.graphics.drawable.Drawable {
        val colors = if (android.os.Build.VERSION.SDK_INT >= 27) runCatching {
            android.app.WallpaperManager.getInstance(ctx).getWallpaperColors(android.app.WallpaperManager.FLAG_SYSTEM)
        }.getOrNull() else null
        val first = colors?.primaryColor?.toArgb() ?: 0xFF3A4A5C.toInt()
        val second = colors?.secondaryColor?.toArgb() ?: first
        val third = colors?.tertiaryColor?.toArgb() ?: second
        fun dim(c: Int) = androidx.core.graphics.ColorUtils.blendARGB(c or 0xFF000000.toInt(), android.graphics.Color.BLACK, 0.28f)
        return android.graphics.drawable.GradientDrawable(
            android.graphics.drawable.GradientDrawable.Orientation.TL_BR, intArrayOf(dim(first), dim(second), dim(third)),
        )
    }

    /** Puts [page] over the whole screen, so nothing behind it shows or can be tapped. */
    private fun cover(page: View, title: String, fill: Boolean = false) {
        val frame = FrameLayout(ctx).apply {
            setBackgroundColor(ctx.col(R.color.bg))
            addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                if (fill) ViewGroup.LayoutParams.MATCH_PARENT else ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            isClickable = true // nothing behind it can be tapped
            contentDescription = title
        }
        wm.addView(frame, WindowManager.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.OPAQUE,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            // The whole screen, under the status bar too, so the app behind doesn't show above it.
            if (android.os.Build.VERSION.SDK_INT >= 28) layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            if (android.os.Build.VERSION.SDK_INT >= 30) fitInsetsTypes = 0
        })
        view = frame
    }

    fun hide() {
        main.removeCallbacks(leaveLater)
        stopListening?.invoke()
        stopListening = null
        view?.let { runCatching { wm.removeView(it) } }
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
