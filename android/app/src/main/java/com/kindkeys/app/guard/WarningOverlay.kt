package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.ml.Level
import com.kindkeys.app.ml.Verdict

/**
 * The warning card shown above the text box (over the app, not inside the keyboard), plus an
 * invisible "shield" over the app's Send button that turns a tap on Send into "Are you sure?".
 */
class WarningOverlay(private val service: AccessibilityService, private val listener: Listener) {
    interface Listener {
        fun onDeleteMessage()
        fun onSendAnyway()
        fun onDismiss()
    }

    private val ctx: Context = service
    private val wm = service.getSystemService(WindowManager::class.java)
    private var card: FrameLayout? = null
    private var shield: View? = null
    private var confirming = false
    private var lastKey = ""

    fun show(verdict: Verdict, fieldBounds: Rect, sendBounds: Rect?, parentWillKnow: Boolean, minimized: Boolean) {
        val key = "${verdict.level}|$parentWillKnow|$minimized|$confirming"
        if (card == null || key != lastKey) {
            removeCard()
            if (!minimized || confirming) addCard(verdict, parentWillKnow)
            lastKey = key
        }
        card?.let { positionCard(it, fieldBounds) }
        updateShield(sendBounds, verdict)
    }

    fun hide() {
        confirming = false
        removeCard()
        removeShield()
        lastKey = ""
    }

    // ---- card -------------------------------------------------------------------------------

    private fun addCard(v: Verdict, parentWillKnow: Boolean) {
        val wellbeing = v.level == Level.WELLBEING
        val bg = ctx.getColor(if (wellbeing) R.color.well_bg else R.color.warn_bg)
        val ink = ctx.getColor(if (wellbeing) R.color.well_ink else R.color.warn_ink)

        val box = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(10))
            background = GradientDrawable().apply { cornerRadius = dp(16).toFloat(); setColor(bg) }
            elevation = dp(6).toFloat()
        }
        val (title, body) = when {
            confirming -> "Are you sure you want to send this?" to
                "It may be hurtful to the person who reads it." + if (parentWillKnow) " If you send it, your parent will be notified." else ""
            wellbeing -> "💙  Are you okay?" to
                "It sounds like things might be really hard right now. You're not alone. Talk to someone you trust, " +
                "or call or text 988 (US) any time." + if (parentWillKnow) " If you send this, your parent will be told so they can check in on you." else ""
            else -> "⚠️  This message may be inappropriate or hurtful" to
                "Are you sure you want to send it?" + if (parentWillKnow) " If you send it, your parent will be notified." else ""
        }
        box.addView(TextView(ctx).apply {
            text = title
            setTextColor(ink)
            textSize = 15f
            typeface = Typeface.DEFAULT_BOLD
        })
        box.addView(TextView(ctx).apply {
            text = body
            setTextColor(ink)
            textSize = 13f
            setPadding(0, dp(4), 0, dp(6))
        })
        val actions = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.END }
        if (confirming) {
            actions.addView(action("Keep editing", ink, filled = false) { confirming = false; lastKey = ""; listener.onDismiss() })
            actions.addView(action("Send anyway", ink, filled = true) { confirming = false; listener.onSendAnyway() })
        } else {
            actions.addView(action("Hide", ink, filled = false) { listener.onDismiss() })
            actions.addView(action("Delete message", ink, filled = true) { listener.onDeleteMessage() })
        }
        box.addView(actions)

        val frame = FrameLayout(ctx).apply {
            setPadding(dp(10), 0, dp(10), 0)
            addView(box, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        }
        wm.addView(frame, params(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 0, 0))
        card = frame
    }

    private fun action(label: String, ink: Int, filled: Boolean, onClick: () -> Unit) = TextView(ctx).apply {
        text = label
        textSize = 14f
        typeface = Typeface.DEFAULT_BOLD
        setPadding(dp(14), dp(8), dp(14), dp(8))
        setTextColor(if (filled) ctx.getColor(R.color.card) else ink)
        background = GradientDrawable().apply {
            cornerRadius = dp(999).toFloat()
            if (filled) setColor(ink) else setStroke(dp(1), ink)
        }
        layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
        ).apply { marginStart = dp(8) }
        setOnClickListener { onClick() }
    }

    private fun positionCard(v: View, field: Rect) {
        val screenW = ctx.resources.displayMetrics.widthPixels
        v.measure(View.MeasureSpec.makeMeasureSpec(screenW, View.MeasureSpec.EXACTLY), View.MeasureSpec.UNSPECIFIED)
        val h = v.measuredHeight
        var y = field.top - h - dp(8)
        if (y < statusBarHeight()) y = field.bottom + dp(8) // text box is near the top: show it underneath
        val lp = v.layoutParams as WindowManager.LayoutParams
        if (lp.y != y) {
            lp.y = y
            wm.updateViewLayout(v, lp)
        }
    }

    private fun removeCard() {
        card?.let { runCatching { wm.removeView(it) } }
        card = null
    }

    // ---- send-button shield -----------------------------------------------------------------------

    private fun updateShield(bounds: Rect?, v: Verdict) {
        if (bounds == null || confirming || !v.showWarning) {
            removeShield()
            return
        }
        val existing = shield
        if (existing == null) {
            val view = View(ctx).apply {
                background = GradientDrawable().apply {
                    cornerRadius = dp(999).toFloat()
                    setStroke(dp(2), ctx.getColor(R.color.warn_ink))
                    setColor(0x22FFB74D)
                }
                contentDescription = "Send (KindKeys will ask if you're sure)"
                setOnClickListener {
                    confirming = true
                    lastKey = ""
                    listener.onDismiss() // re-renders: shows the confirm card
                }
            }
            wm.addView(view, params(bounds.width(), bounds.height(), bounds.left, bounds.top))
            shield = view
        } else {
            val lp = existing.layoutParams as WindowManager.LayoutParams
            if (lp.x != bounds.left || lp.y != bounds.top || lp.width != bounds.width() || lp.height != bounds.height()) {
                lp.x = bounds.left; lp.y = bounds.top; lp.width = bounds.width(); lp.height = bounds.height()
                wm.updateViewLayout(existing, lp)
            }
        }
    }

    private fun removeShield() {
        shield?.let { runCatching { wm.removeView(it) } }
        shield = null
    }

    // ---- helpers -------------------------------------------------------------------------------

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
        return if (id > 0) ctx.resources.getDimensionPixelSize(id) else dp(24)
    }

    private fun dp(v: Int) = (v * ctx.resources.displayMetrics.density).toInt()
}
