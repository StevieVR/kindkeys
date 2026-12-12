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
    private fun showLocked(block: Block, pkg: String) {
        target = pkg
        val allowed = Prefs(ctx).rules.alwaysAllowed.sorted()
        val key = "LOCKED|${allowed.joinToString(",")}"
        if (key == shownKey && view != null) return
        hide()
        shownKey = key
        target = pkg
        val pm = service.packageManager
        val page = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(ctx.dp(32), ctx.dp(24), ctx.dp(32), ctx.dp(24))
        }
        page.addView(android.widget.TextClock(ctx).apply {
            format12Hour = "h:mm"; format24Hour = "HH:mm"
            textSize = 72f; typeface = Fonts.weight(300); gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.ink))
            includeFontPadding = false
        })
        page.addView(android.widget.TextClock(ctx).apply {
            format12Hour = "EEEE d MMMM"; format24Hour = "EEEE d MMMM"
            textSize = 17f; gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(4), 0, ctx.dp(40))
        })
        page.addView(ImageView(ctx).apply { setImageDrawable(Glyph(ctx, "lock", ctx.col(R.color.ink))) },
            LinearLayout.LayoutParams(ctx.dp(48), ctx.dp(48)).apply { bottomMargin = ctx.dp(14) })
        page.addView(TextView(ctx).apply {
            text = "Phone Locked"; textSize = 26f; typeface = Fonts.regular; gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.ink))
        })
        page.addView(TextView(ctx).apply {
            text = "Your parent locked this phone for now. You can still make calls" + (if (allowed.isEmpty()) "." else " and use the apps below.")
            textSize = 16f; gravity = Gravity.CENTER; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(8), 0, ctx.dp(28))
        })
        fun open(intent: android.content.Intent?) {
            intent ?: return
            runCatching { service.startActivity(intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
        page.addView(ctx.capsule("Phone") { open(android.content.Intent(android.content.Intent.ACTION_DIAL)) }.apply {
            setCompoundDrawablesRelativeWithIntrinsicBounds(Glyph(ctx, "phone", currentTextColor).apply { setBounds(0, 0, ctx.dp(20), ctx.dp(20)) }, null, null, null)
            compoundDrawablePadding = ctx.dp(8)
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))

        // The always-allowed apps, as on a home screen: icon and name, four to a row.
        val apps = allowed.mapNotNull { p -> pm.getLaunchIntentForPackage(p)?.let { p to it } }.take(8)
        if (apps.isNotEmpty()) {
            val grid = android.widget.GridLayout(ctx).apply { columnCount = 4; setPadding(0, ctx.dp(28), 0, 0) }
            for ((p, launch) in apps) {
                val cell = LinearLayout(ctx).apply {
                    orientation = LinearLayout.VERTICAL
                    gravity = Gravity.CENTER_HORIZONTAL
                    setPadding(ctx.dp(4), ctx.dp(6), ctx.dp(4), ctx.dp(6))
                    isClickable = true
                    background = ctx.getDrawable(android.R.drawable.list_selector_background)
                    setOnClickListener { open(launch) }
                    contentDescription = Usage.label(ctx, p)
                }
                cell.addView(ImageView(ctx).apply { setImageDrawable(runCatching { pm.getApplicationIcon(p) }.getOrNull()) },
                    LinearLayout.LayoutParams(ctx.dp(52), ctx.dp(52)))
                cell.addView(TextView(ctx).apply {
                    text = Usage.label(ctx, p); textSize = 12f; gravity = Gravity.CENTER; maxLines = 1
                    ellipsize = android.text.TextUtils.TruncateAt.END; setTextColor(ctx.col(R.color.ink)); setPadding(0, ctx.dp(6), 0, 0)
                }, LinearLayout.LayoutParams(ctx.dp(72), ViewGroup.LayoutParams.WRAP_CONTENT))
                grid.addView(cell)
            }
            page.addView(grid, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        cover(android.widget.ScrollView(ctx).apply {
            isFillViewport = true
            isVerticalScrollBarEnabled = false
            addView(FrameLayout(ctx).apply {
                addView(page, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER))
            }, ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        }, block.title, fill = true)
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
