package com.kindkeys.app.ui

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathMeasure
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import kotlin.math.roundToInt

/*
 * Small movements that make the app feel alive without getting in the way: an error shakes, a changed word
 * slides in, a number counts up, a toast rises and goes, a tick draws itself, loading rows shimmer. Every one of
 * them stands still when the phone's "Remove animations" is on.
 */

/** An error: the view shakes side to side, settling, with the phone's "rejected" buzz. */
fun View.shake() {
    performHapticFeedback(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS)
    if (Motion.reduced(context)) return
    val d = context.dpf(10f)
    ObjectAnimator.ofFloat(this, View.TRANSLATION_X, 0f, -d, d * 0.8f, -d * 0.55f, d * 0.35f, -d * 0.15f, 0f).apply { duration = 420; start() }
}

/**
 * A problem shown under a form: the first time, it opens out gently just under the boxes (what's below slides down
 * rather than jumping); after that, new words take the old ones' place. Either way it shakes, as a "no".
 */
fun TextView.showError(t: CharSequence) {
    if (visibility == View.VISIBLE) { swapText(t); shake(); return }
    text = t
    if (Motion.reduced(context)) { visibility = View.VISIBLE; shake(); return }
    (parent as? ViewGroup)?.let { android.transition.TransitionManager.beginDelayedTransition(it, android.transition.ChangeBounds().setDuration(260).setInterpolator(Motion.standard)) }
    visibility = View.VISIBLE
    alpha = 0f
    translationY = -context.dpf(6f)
    animate().alpha(1f).translationY(0f).setDuration(260).setInterpolator(Motion.emphasizedIn).start()
    shake()
}

/** New words in place of old: the old ones lift away and the new ones rise into place. */
fun TextView.swapText(t: CharSequence) {
    if (text.toString() == t.toString()) return
    if (Motion.reduced(context) || !isLaidOut) { text = t; return }
    val d = context.dpf(8f)
    animate().cancel()
    animate().alpha(0f).translationY(-d).setDuration(110).setInterpolator(Motion.emphasizedOut).withEndAction {
        text = t
        translationY = d
        animate().alpha(1f).translationY(0f).setDuration(240).setInterpolator(Motion.emphasizedIn).start()
    }.start()
}

/** A different icon in place of the old one: it shrinks away and the new one pops in. */
fun ImageView.swapIcon(d: Drawable) {
    if (Motion.reduced(context) || !isLaidOut) { setImageDrawable(d); return }
    animate().cancel()
    animate().scaleX(0.5f).scaleY(0.5f).alpha(0f).setDuration(100).setInterpolator(Motion.emphasizedOut).withEndAction {
        setImageDrawable(d)
        animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(320).setInterpolator(Motion.snappy).start()
    }.start()
}

/** A number that counts up to its value as it pops in, for totals like today's screen time. */
fun TextView.countUp(to: Int, format: (Int) -> String) {
    text = format(to)
    if (Motion.reduced(context) || to <= 0) return
    ValueAnimator.ofInt(0, to).apply {
        duration = 700
        interpolator = Motion.decelerate
        addUpdateListener { text = format(it.animatedValue as Int) }
        start()
    }
    alpha = 0f; scaleX = 0.9f; scaleY = 0.9f
    animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(500).setInterpolator(Motion.snappy).start()
}

/** A gentle light passing over the words, again and again, for something that's still waiting. */
fun TextView.shimmer() {
    if (Motion.reduced(context)) return
    val base = currentTextColor
    val bright = blendColors(base, context.col(R.color.bg), 0.75f)
    val m = Matrix()
    val anim = ValueAnimator.ofFloat(-1f, 2f).apply {
        duration = 1800
        repeatCount = ValueAnimator.INFINITE
        interpolator = Motion.easeInOut
        addUpdateListener {
            val w = width.toFloat().coerceAtLeast(1f)
            val s = paint.shader as? LinearGradient ?: LinearGradient(0f, 0f, w * 0.5f, 0f, intArrayOf(base, bright, base), null, Shader.TileMode.CLAMP)
                .also { paint.shader = it }
            m.setTranslate(w * (it.animatedValue as Float) - w * 0.25f, 0f)
            s.setLocalMatrix(m)
            invalidate()
        }
    }
    addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(v: View) = anim.start()
        override fun onViewDetachedFromWindow(v: View) { anim.cancel(); paint.shader = null }
    })
    if (isAttachedToWindow) anim.start()
}

/**
 * Material's snackbar, as a toast: a short note in the inverse colours that rises from the bottom, stays a
 * few seconds and goes. [aboveTabs] keeps it clear of the navigation bar.
 */
fun Activity.toast(message: String, icon: String? = null, aboveTabs: Boolean = false) {
    val root = window.decorView as ViewGroup
    root.findViewWithTag<View>(TOAST)?.let { root.removeView(it) }
    val bar = LinearLayout(this).apply {
        tag = TOAST
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(8f); setColor(col(R.color.ink)) }
        elevation = dpf(6f)
        minimumHeight = dp(48)
        setPadding(dp(16), dp(12), dp(16), dp(12))
        if (icon != null) addView(glyphView(icon, col(R.color.bg), 20), LinearLayout.LayoutParams(dp(20), dp(20)).apply { marginEnd = dp(12) })
        addView(TextView(this@toast).apply { text = message; textSize = 14f; setTextColor(col(R.color.bg)); setLineSpacing(0f, 1.15f) })
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        contentDescription = message
    }
    val nav = root.rootWindowInsets?.let { if (Build.VERSION.SDK_INT >= 30) it.getInsets(android.view.WindowInsets.Type.systemBars()).bottom else @Suppress("DEPRECATION") it.systemWindowInsetBottom } ?: 0
    root.addView(bar, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM).apply {
        setMargins(dp(16), 0, dp(16), nav + dp(if (aboveTabs) 96 else 16))
    })
    val still = Motion.reduced(this)
    if (!still) {
        bar.alpha = 0f; bar.translationY = dpf(24f); bar.scaleX = 0.96f; bar.scaleY = 0.96f
        bar.animate().alpha(1f).translationY(0f).scaleX(1f).scaleY(1f).setDuration(320).setInterpolator(Motion.emphasizedIn).start()
    }
    bar.postDelayed({
        if (still) root.removeView(bar)
        else bar.animate().alpha(0f).translationY(dpf(12f)).setDuration(200).setInterpolator(Motion.emphasizedOut).withEndAction { root.removeView(bar) }.start()
    }, 3500)
    bar.setOnClickListener { bar.animate().alpha(0f).setDuration(150).withEndAction { root.removeView(bar) }.start() }
}

private const val TOAST = "rethink.toast"

/** Something worked: a circle draws itself round, a tick draws inside it, and it gives a little bounce. */
class SuccessCheck(ctx: Context, private val sizeDp: Int = 72) : View(ctx) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND; color = ctx.col(R.color.ink)
    }
    private var t = if (Motion.reduced(ctx)) 1f else 0f
    private val tick = Path()
    private val part = Path()
    private val oval = RectF()

    init { contentDescription = "Done" }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(context.dp(sizeDp), context.dp(sizeDp))

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (t >= 1f) return
        ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 750
            startDelay = 80
            interpolator = Motion.easeInOut
            addUpdateListener { t = it.animatedValue as Float; invalidate() }
            start()
        }
        scaleX = 0.8f; scaleY = 0.8f
        animate().scaleX(1f).scaleY(1f).setStartDelay(600).setDuration(450).setInterpolator(Spring(0.4f, 0.55f)).start()
        performHapticFeedback(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.CONTEXT_CLICK)
    }

    override fun onDraw(c: Canvas) {
        val s = width.toFloat()
        paint.strokeWidth = s * 0.07f
        val inset = paint.strokeWidth
        oval.set(inset, inset, s - inset, s - inset)
        c.drawArc(oval, -90f, 360f * (t / 0.55f).coerceAtMost(1f), false, paint)
        val k = ((t - 0.45f) / 0.55f).coerceIn(0f, 1f)
        if (k > 0f) {
            tick.reset()
            tick.moveTo(s * 0.29f, s * 0.52f); tick.lineTo(s * 0.44f, s * 0.66f); tick.lineTo(s * 0.72f, s * 0.38f)
            val pm = PathMeasure(tick, false)
            part.reset()
            pm.getSegment(0f, pm.length * k, part, true)
            c.drawPath(part, paint)
        }
    }
}

/**
 * Grey rows standing in for a page that's still loading, with a soft light drifting over them; the page's
 * content fades in over them when it arrives.
 */
class Skeleton(ctx: Context, private val rows: Int = 3) : View(ctx) {
    private val base = ctx.col(R.color.indicator)
    private val light = blendColors(base, ctx.col(R.color.card), 0.8f)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val card = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.card) }
    private val m = Matrix()
    private var shift = 0f
    private val r = RectF()
    private val anim = ValueAnimator.ofFloat(-1f, 2f).apply {
        duration = 1600
        repeatCount = ValueAnimator.INFINITE
        interpolator = Motion.easeInOut
        addUpdateListener { shift = it.animatedValue as Float; invalidate() }
    }

    init { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }

    override fun onMeasure(w: Int, h: Int) =
        setMeasuredDimension(MeasureSpec.getSize(w), context.dp(30 + rows * 66 + 30 + 2 * 66))

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        // A slanted band of light: it reads as softer and less mechanical than a straight one.
        paint.shader = LinearGradient(0f, 0f, w * 0.6f, h * 0.25f, intArrayOf(base, light, base), floatArrayOf(0.2f, 0.5f, 0.8f), Shader.TileMode.CLAMP)
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); if (!Motion.reduced(context)) anim.start() }
    override fun onDetachedFromWindow() { anim.cancel(); super.onDetachedFromWindow() }

    override fun onDraw(c: Canvas) {
        m.setTranslate(width * shift - width * 0.3f, 0f)
        paint.shader?.setLocalMatrix(m)
        var y = 0f
        fun group(n: Int, header: Float) {
            r.set(context.dpf(16f), y + context.dpf(4f), context.dpf(16f) + width * header, y + context.dpf(16f)); c.drawRoundRect(r, 99f, 99f, paint)
            y += context.dpf(30f)
            for (i in 0 until n) {
                val top = y + i * context.dpf(66f)
                val outer = context.dpf(20f); val inner = context.dpf(4f)
                val radii = floatArrayOf(
                    if (i == 0) outer else inner, if (i == 0) outer else inner, if (i == 0) outer else inner, if (i == 0) outer else inner,
                    if (i == n - 1) outer else inner, if (i == n - 1) outer else inner, if (i == n - 1) outer else inner, if (i == n - 1) outer else inner)
                val p = Path().apply { addRoundRect(RectF(0f, top, width.toFloat(), top + context.dpf(64f)), radii, Path.Direction.CW) }
                c.drawPath(p, card)
                val cy = top + context.dpf(32f)
                c.drawCircle(context.dpf(28f), cy, context.dpf(12f), paint)
                r.set(context.dpf(56f), cy - context.dpf(12f), context.dpf(56f) + width * (0.55f - 0.08f * (i % 2)), cy - context.dpf(2f)); c.drawRoundRect(r, 99f, 99f, paint)
                r.set(context.dpf(56f), cy + context.dpf(4f), context.dpf(56f) + width * (0.32f + 0.06f * (i % 3)), cy + context.dpf(12f)); c.drawRoundRect(r, 99f, 99f, paint)
            }
            y += n * context.dpf(66f) + context.dpf(22f)
        }
        group(rows, 0.22f)
        group(2, 0.16f)
    }
}

/**
 * Material 3's slider: a thick rounded track, filled in up to a slim handle with a little gap either side of
 * it, and a dot at the far end. It moves in [step]s, with a soft tick in the hand at each one, and the handle
 * narrows while it's held. Works with TalkBack and the arrow keys too.
 */
class MinuteSlider(ctx: Context, private val min: Int, private val max: Int, private val step: Int, start: Int,
                   private val describe: (Int) -> String, private val onChange: (Int) -> Unit) : View(ctx) {
    var value = start.coerceIn(min, max); private set
    private var shown = fraction(value)
    private var held = false
    private var slide: ValueAnimator? = null
    private val active = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.ink) }
    private val inactive = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.indicator) }
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.ink) }
    private val r = RectF()

    init {
        isFocusable = true
        isClickable = true
        contentDescription = "Time"
    }

    private fun fraction(v: Int) = (v - min).toFloat() / (max - min)

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), context.dp(48))

    override fun onDraw(c: Canvas) {
        val pad = context.dpf(2f)
        val w = width - 2 * pad
        val cy = height / 2f
        val track = context.dpf(16f)
        val handleW = context.dpf(if (held) 2f else 4f)
        val gap = context.dpf(6f)
        val x = pad + w * shown
        // The filled part, up to the handle.
        if (x - gap - handleW / 2 > pad) {
            r.set(pad, cy - track / 2, x - gap - handleW / 2, cy + track / 2)
            c.drawRoundRect(r, context.dpf(8f), context.dpf(8f), active)
        }
        // The rest, after it, with a dot at the end.
        if (x + gap + handleW / 2 < pad + w) {
            r.set(x + gap + handleW / 2, cy - track / 2, pad + w, cy + track / 2)
            c.drawRoundRect(r, context.dpf(8f), context.dpf(8f), inactive)
            c.drawCircle(pad + w - context.dpf(8f), cy, context.dpf(2f), dot)
        }
        r.set(x - handleW / 2, cy - context.dpf(22f), x + handleW / 2, cy + context.dpf(22f))
        c.drawRoundRect(r, handleW, handleW, active)
    }

    private fun valueAt(x: Float): Int {
        val pad = context.dpf(2f)
        val f = ((x - pad) / (width - 2 * pad)).coerceIn(0f, 1f)
        return (min + ((f * (max - min)) / step).roundToInt() * step).coerceIn(min, max)
    }

    private fun set(v: Int, animate: Boolean) {
        if (v != value) {
            value = v
            performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            onChange(v)
            sendAccessibilityEvent(android.view.accessibility.AccessibilityEvent.TYPE_VIEW_SELECTED)
        }
        slide?.cancel()
        val to = fraction(v)
        if (!animate || Motion.reduced(context)) { shown = to; invalidate(); return }
        slide = ValueAnimator.ofFloat(shown, to).apply {
            duration = 180
            interpolator = Motion.standard
            addUpdateListener { shown = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { parent?.requestDisallowInterceptTouchEvent(true); held = true; set(valueAt(e.x), animate = true) }
            MotionEvent.ACTION_MOVE -> { slide?.cancel(); val v = valueAt(e.x); if (v != value) set(v, animate = false) else { shown = fraction(v); invalidate() } }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { held = false; invalidate(); if (e.actionMasked == MotionEvent.ACTION_UP) performClick() }
        }
        return true
    }

    override fun performClick(): Boolean { super.performClick(); return true }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_DPAD_LEFT -> { set((value - step).coerceAtLeast(min), true); true }
        KeyEvent.KEYCODE_DPAD_RIGHT -> { set((value + step).coerceAtMost(max), true); true }
        else -> super.onKeyDown(keyCode, event)
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = "android.widget.SeekBar"
        info.rangeInfo = AccessibilityNodeInfo.RangeInfo.obtain(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_INT, min.toFloat(), max.toFloat(), value.toFloat())
        if (Build.VERSION.SDK_INT >= 30) info.stateDescription = describe(value)
        if (value > min) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
        if (value < max) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
    }

    override fun performAccessibilityAction(action: Int, args: android.os.Bundle?): Boolean = when (action) {
        AccessibilityNodeInfo.ACTION_SCROLL_FORWARD -> { set((value + step).coerceAtMost(max), true); true }
        AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD -> { set((value - step).coerceAtLeast(min), true); true }
        else -> super.performAccessibilityAction(action, args)
    }
}
