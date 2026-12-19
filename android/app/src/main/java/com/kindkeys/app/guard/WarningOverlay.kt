package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.check.Level
import com.kindkeys.app.check.Verdict
import com.kindkeys.app.ui.Fonts
import com.kindkeys.app.ui.Glyph
import com.kindkeys.app.ui.col
import com.kindkeys.app.ui.dp
import com.kindkeys.app.ui.dpf

/**
 * The warning shown above the text box, styled like the iPhone's: a frosted glass card with an outline
 * symbol and iOS capsule buttons. Plus an invisible "shield" over the app's Send button that turns a
 * tap on Send into "Are you sure?".
 */
class WarningOverlay(private val service: AccessibilityService, private val listener: Listener) {
    interface Listener {
        fun onDeleteMessage()
        fun onSendAnyway()
        fun onDismiss()
    }

    // ReThink's theme, for its typeface (Inter) and colours; windows still go through the service.
    private val themed = com.kindkeys.app.ui.Appearance.Themed(service) // light or dark as chosen in ReThink
    private val ctx: Context get() = themed.get()
    private val wm = service.getSystemService(WindowManager::class.java)
    private var card: FrameLayout? = null
    private var shield: View? = null
    private var confirming = false
    private var lastKey = ""
    private var move: android.animation.ValueAnimator? = null
    private var moveTo = 0
    /** When the card last faded away, and what it said: a late update from the app mustn't bring it straight back. */
    private var fadedAt = 0L
    private var fadedKey = ""

    /** Is anything of the warning on screen? */
    val showing get() = card != null || shield != null

    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val hideLater = Runnable { hideNow() }

    /** [keyboardTop]: where the on-screen keyboard starts, if it's open; the card never covers its keys. */
    fun show(verdict: Verdict, fieldBounds: Rect, sendBounds: Rect?, parentWillKnow: Boolean, minimized: Boolean, keyboardTop: Int? = null) {
        main.removeCallbacks(hideLater) // back before a "soon" hide happened: it simply stays, no flicker
        // The card is made again only when what it says changes (a worry about the child, or "Are you sure?"),
        // not each time the next word makes the message a little more or less hurtful.
        val base = "${verdict.level == Level.WELLBEING}|$parentWillKnow|$minimized"
        val key = "$base|$confirming"
        // Just faded away (the message was sent or deleted): the app's screen can lag behind for a moment and still
        // show the old words. The same card doesn't come straight back for that; it does once they're really there.
        if (card == null && shield == null && base == fadedKey && android.os.SystemClock.uptimeMillis() - fadedAt < 450) return
        if (card == null || key != lastKey) {
            removeCard()
            if (!minimized || confirming) addCard(verdict, parentWillKnow)
            lastKey = key
        }
        card?.let { positionCard(it, fieldBounds, keyboardTop) }
        updateShield(sendBounds, verdict)
    }

    /**
     * Takes the warning away: at once, or [soon] (in a moment, unless it's shown again first), for what may only
     * last an instant, like the text box being unreadable for a moment while the app redraws.
     */
    fun hide(soon: Boolean = false) {
        if (soon) {
            if (showing) { main.removeCallbacks(hideLater); main.postDelayed(hideLater, 450) }
            return
        }
        main.removeCallbacks(hideLater)
        hideNow()
    }

    private fun hideNow() {
        if (card != null) { fadedAt = android.os.SystemClock.uptimeMillis(); fadedKey = lastKey.substringBeforeLast('|') }
        confirming = false
        removeCard(fade = true)
        removeShield()
        lastKey = ""
    }

    // ---- the card ---------------------------------------------------------------------------------

    private fun addCard(v: Verdict, parentWillKnow: Boolean) {
        val wellbeing = v.level == Level.WELLBEING
        val (title, body) = when {
            confirming -> "Are you sure you want to send this?" to
                "It may be hurtful to the person who reads it." + if (parentWillKnow) " If you send it, your parent will be notified." else ""
            wellbeing -> "Are you okay?" to
                "It sounds like things might be really hard right now. You're not alone. Talk to someone you trust, " +
                "or call or text 988 (US) any time." + if (parentWillKnow) " If you send this, your parent will be told so they can check in on you." else ""
            else -> "This message may be inappropriate or hurtful" to
                "Are you sure you want to send it?" + if (parentWillKnow) " If you send it, your parent will be notified." else ""
        }

        // Glass, like iOS 26's: a soft light-to-darker sheen with a bright edge and a shadow. Solid rather
        // than see-through, because an overlay window that lets the app show through is hard to read.
        val glass = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(ctx.dp(14), ctx.dp(14), ctx.dp(14), ctx.dp(14))
            background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(ctx.col(R.color.warning_sheen), ctx.col(R.color.warning_glass))).apply {
                cornerRadius = ctx.dpf(24f)
                setStroke(ctx.dp(1), ctx.col(R.color.glass_edge))
            }
            elevation = ctx.dpf(12f)
        }

        val top = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        val symbol = if (wellbeing) "heart" else "exclamationmark.triangle"
        val symbolColor = ctx.col(R.color.ink)
        top.addView(android.widget.ImageView(ctx).apply { setImageDrawable(Glyph(ctx, symbol, symbolColor)) },
            LinearLayout.LayoutParams(ctx.dp(24), ctx.dp(24)).apply { marginEnd = ctx.dp(10); topMargin = ctx.dp(1) })
        val texts = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        texts.addView(TextView(ctx).apply {
            text = title; textSize = 15f; typeface = Fonts.semibold; setTextColor(ctx.col(R.color.ink))
            contentDescription = title
            tag = "rethink.banner.title"
        })
        texts.addView(TextView(ctx).apply {
            text = body; textSize = 13.5f; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(3), 0, 0); setLineSpacing(0f, 1.08f)
        })
        top.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        glass.addView(top)

        val actions = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
        if (confirming) {
            actions.addView(button("Keep Editing", prominent = false) { confirming = false; lastKey = ""; listener.onDismiss() })
            actions.addView(button("Send Anyway", prominent = true) { confirming = false; listener.onSendAnyway() })
        } else {
            actions.addView(button("Hide", prominent = false) { listener.onDismiss() })
            actions.addView(button("Delete", prominent = true) { listener.onDeleteMessage() })
        }
        glass.addView(actions, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = ctx.dp(12) })

        val frame = FrameLayout(ctx).apply {
            setPadding(ctx.dp(8), ctx.dp(4), ctx.dp(8), ctx.dp(8))
            clipToPadding = false
            addView(glass, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        wm.addView(frame, params(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 0, 0))
        card = frame
        // It rises into place and settles, rather than appearing all at once.
        if (!com.kindkeys.app.ui.Motion.reduced(ctx)) com.kindkeys.app.ui.Motion.arrive(glass, ctx.dpf(14f))
    }

    /** iOS capsule buttons of equal width: a grey glass one, and a red one for Delete / Send Anyway. */
    private fun button(label: String, prominent: Boolean, onClick: () -> Unit) = TextView(ctx).apply {
        text = label
        textSize = 15f
        typeface = Fonts.semibold
        gravity = Gravity.CENTER
        setTextColor(if (prominent) Color.WHITE else ctx.col(R.color.ink))
        background = GradientDrawable().apply {
            cornerRadius = ctx.dpf(999f)
            setColor(if (prominent) ctx.col(R.color.danger) else ctx.col(R.color.warning_button))
        }
        contentDescription = label
        layoutParams = LinearLayout.LayoutParams(0, ctx.dp(36), 1f).apply { marginStart = ctx.dp(4); marginEnd = ctx.dp(4) }
        isClickable = true
        defaultFocusHighlightEnabled = false // no grey box behind the capsule when it has keyboard focus
        setOnClickListener { onClick() }
    }

    private fun positionCard(v: View, field: Rect, keyboardTop: Int?) {
        val screenW = ctx.resources.displayMetrics.widthPixels
        v.measure(View.MeasureSpec.makeMeasureSpec(screenW, View.MeasureSpec.EXACTLY), View.MeasureSpec.UNSPECIFIED)
        val h = v.measuredHeight
        var y = field.top - h
        if (y < statusBarHeight()) y = field.bottom + ctx.dp(4) // the text box is near the top: show it underneath
        // Never over the keys: if the text box is hidden behind the keyboard, sit on top of the keyboard instead.
        // (A keyboard window as tall as the screen says nothing about where its keys start, so it's ignored.)
        val screenH = ctx.resources.displayMetrics.heightPixels
        if (keyboardTop != null && keyboardTop > screenH / 3 && y + h > keyboardTop) y = maxOf(statusBarHeight(), keyboardTop - h)
        val lp = v.layoutParams as WindowManager.LayoutParams
        if (lp.y == y || (move?.isRunning == true && moveTo == y)) return
        move?.cancel()
        moveTo = y
        // A card that's already showing glides to its new place (the keyboard opened or closed under it).
        if (lp.y == 0 || com.kindkeys.app.ui.Motion.reduced(ctx)) {
            lp.y = y
            runCatching { wm.updateViewLayout(v, lp) }
            return
        }
        move = android.animation.ValueAnimator.ofInt(lp.y, y).apply {
            duration = 220
            interpolator = com.kindkeys.app.ui.Motion.standard
            addUpdateListener { a ->
                if (card !== v) { cancel(); return@addUpdateListener }
                lp.y = a.animatedValue as Int
                runCatching { wm.updateViewLayout(v, lp) }
            }
            start()
        }
    }

    private fun removeCard(fade: Boolean = false) {
        move?.cancel()
        val v = card ?: return
        card = null
        if (!fade) { runCatching { wm.removeView(v) }; return }
        wm.fadeAway(v, 150) // OverlayFade.kt: no flash back at the end
    }

    // ---- the Send button shield --------------------------------------------------------------------

    private fun updateShield(bounds: Rect?, v: Verdict) {
        if (bounds == null || confirming || !v.showWarning) {
            removeShield()
            return
        }
        val existing = shield
        if (existing == null) {
            val view = View(ctx).apply {
                // The outline follows the Send button's own box: its edges, with rounded corners, rather than a pill
                // or circle drawn over it.
                background = GradientDrawable().apply {
                    cornerRadius = boxRadius(bounds)
                    setStroke(ctx.dp(2), ctx.col(R.color.danger))
                    setColor(0x22FF3B30)
                }
                contentDescription = "Send (ReThink will ask if you're sure)"
                setOnClickListener {
                    confirming = true
                    lastKey = ""
                    listener.onDismiss() // re-renders: shows "Are you sure?"
                }
            }
            wm.addView(view, params(bounds.width(), bounds.height(), bounds.left, bounds.top))
            shield = view
        } else {
            val lp = existing.layoutParams as WindowManager.LayoutParams
            if (lp.x != bounds.left || lp.y != bounds.top || lp.width != bounds.width() || lp.height != bounds.height()) {
                lp.x = bounds.left; lp.y = bounds.top; lp.width = bounds.width(); lp.height = bounds.height()
                (existing.background as? GradientDrawable)?.cornerRadius = boxRadius(bounds)
                wm.updateViewLayout(existing, lp)
            }
        }
    }

    /** The corners of the Send button's box: rounded like a button's, never so far that it turns into a circle. */
    private fun boxRadius(r: Rect) = (minOf(r.width(), r.height()) * 0.28f).coerceIn(ctx.dpf(6f), ctx.dpf(18f))

    private fun removeShield() {
        shield?.let { runCatching { wm.removeView(it) } }
        shield = null
    }

    private fun params(w: Int, h: Int, x: Int, y: Int) = WindowManager.LayoutParams(
        w, h,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
            WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        this.x = x
        this.y = y
    }

    private fun statusBarHeight(): Int {
        val id = ctx.resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (id > 0) ctx.resources.getDimensionPixelSize(id) else ctx.dp(24)
    }
}
