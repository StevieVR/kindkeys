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
        // Material 3's snackbar shape: 4 dp corners.
        background = GradientDrawable().apply { cornerRadius = dpf(4f); setColor(col(R.color.ink)) }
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
        setMargins(dp(16), 0, dp(16), nav + dp(if (aboveTabs) TabBar.HEIGHT + 16 else 16))
    })
    val still = Motion.reduced(this)
    if (!still) Motion.arrive(bar, dpf(24f))
    bar.postDelayed({
        if (still) root.removeView(bar)
        else Motion.leave(bar, dpf(12f)) { root.removeView(bar) }
    }, 3500)
    bar.setOnClickListener { Motion.leave(bar, 0f) { root.removeView(bar) } }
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
        // Out a little and smoothly back, once: no springing back and forth. On its own layer while it moves.
        animate().scaleX(1.08f).scaleY(1.08f).setStartDelay(800).setDuration(190).setInterpolator(Motion.easeOut).withLayer()
            .withEndAction { animate().scaleX(1f).scaleY(1f).setStartDelay(0).setDuration(310).setInterpolator(Motion.easeInOut).withLayer().start() }
            .start()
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
 * What a loading page will hold, top to bottom, so its grey shapes look like the page that comes: a child's
 * picture and name, a screen time card, filter chips, or a group of rows (each row led by a round picture, an
 * app's icon, an alert's app icon with the child on its corner, a symbol, or nothing).
 */
sealed class Bones(val height: Int) {
    class Hero : Bones(84 + 12 + 28 + 2 + 18 + 22)
    class Chart : Bones(30 + 248 + 24)
    class Chips : Bones(36 + 20)
    class Rows(val count: Int, val lead: Lead = Lead.SYMBOL, val header: Boolean = true) :
        Bones((if (header) 30 else 0) + count * (lead.row + 2) - 2 + 24)
    enum class Lead(val row: Int) { NONE(56), SYMBOL(64), FACE(76), APP(64), ALERT(96) }

    companion object {
        val DEFAULT = listOf(Rows(3), Rows(2))
        /** The Family tab: the children, each with their picture, then Add Child. */
        val FAMILY = listOf(Rows(2, Lead.FACE, header = false), Rows(1, header = false))
        /** A child's page: their picture and name, screen time, phones, then limits. */
        val CHILD = listOf(Hero(), Chart(), Rows(1), Rows(3))
        /** The alerts list: the filters, then alerts. */
        val ALERTS = listOf(Chips(), Rows(4, Lead.ALERT))
        /** A child's apps, each with its icon. */
        val APPS = listOf(Rows(6, Lead.APP))
    }
}

/** Shimmering grey shapes in the shape of the page to come ([plan]), while it loads; the page fades in over them. */
class Skeleton(ctx: Context, private val plan: List<Bones> = Bones.DEFAULT) : View(ctx) {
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

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), context.dp(plan.sumOf { it.height }))

    override fun onSizeChanged(w: Int, h: Int, ow: Int, oh: Int) {
        // A slanted band of light: it reads as softer and less mechanical than a straight one.
        paint.shader = LinearGradient(0f, 0f, w * 0.6f, h * 0.25f, intArrayOf(base, light, base), floatArrayOf(0.2f, 0.5f, 0.8f), Shader.TileMode.CLAMP)
    }

    override fun onAttachedToWindow() { super.onAttachedToWindow(); if (!Motion.reduced(context)) anim.start() }
    override fun onDetachedFromWindow() { anim.cancel(); super.onDetachedFromWindow() }

    private fun d(v: Float) = context.dpf(v)
    private fun line(x: Float, y: Float, w: Float, h: Float, c: Canvas) { r.set(x, y, x + w, y + h); c.drawRoundRect(r, 99f, 99f, paint) }
    /** A card in the page's segmented style: rounder outside corners, small inner ones. */
    private fun piece(top: Float, h: Float, first: Boolean, last: Boolean, c: Canvas) {
        val o = d(16f); val i = d(4f)
        val t = if (first) o else i; val b = if (last) o else i
        c.drawPath(Path().apply { addRoundRect(RectF(0f, top, width.toFloat(), top + h), floatArrayOf(t, t, t, t, b, b, b, b), Path.Direction.CW) }, card)
    }

    override fun onDraw(c: Canvas) {
        m.setTranslate(width * shift - width * 0.3f, 0f)
        paint.shader?.setLocalMatrix(m)
        val w = width.toFloat()
        var y = 0f
        for (b in plan) {
            when (b) {
                is Bones.Hero -> {
                    c.drawCircle(w / 2, y + d(42f), d(42f), paint)
                    line(w / 2 - d(64f), y + d(96f) + d(6f), d(128f), d(20f), c)
                    line(w / 2 - d(30f), y + d(96f) + d(36f), d(60f), d(12f), c)
                }
                is Bones.Chart -> {
                    line(d(16f), y + d(4f), w * 0.24f, d(12f), c)
                    val top = y + d(30f)
                    piece(top, d(248f), first = true, last = true, c = c)
                    line(d(16f), top + d(18f), w * 0.22f, d(12f), c)
                    r.set(d(16f), top + d(40f), d(16f) + w * 0.34f, top + d(68f)); c.drawRoundRect(r, d(8f), d(8f), paint)
                    val heights = floatArrayOf(0.44f, 0.7f, 0.52f, 0.86f, 0.6f, 0.3f, 0.76f)
                    val gap = d(8f); val bw = (w - d(32f) - gap * 6) / 7; val floor = top + d(226f); val tall = d(130f)
                    heights.forEachIndexed { k, x ->
                        r.set(d(16f) + k * (bw + gap), floor - tall * x, d(16f) + k * (bw + gap) + bw, floor); c.drawRoundRect(r, d(6f), d(6f), paint)
                    }
                }
                is Bones.Chips -> {
                    var x = 0f
                    for (cw in floatArrayOf(56f, 96f, 88f, 110f, 120f)) { r.set(x, y, x + d(cw), y + d(36f)); c.drawRoundRect(r, d(10f), d(10f), paint); x += d(cw) + d(8f) }
                }
                is Bones.Rows -> {
                    if (b.header) { line(d(16f), y + d(4f), w * 0.22f, d(12f), c); y += d(30f) }
                    val rh = d(b.lead.row.toFloat())
                    for (i in 0 until b.count) {
                        val top = y + i * (rh + d(2f))
                        piece(top, rh, i == 0, i == b.count - 1, c)
                        val cy = top + rh / 2
                        val x = when (b.lead) {
                            Bones.Lead.NONE -> d(16f)
                            Bones.Lead.SYMBOL -> { c.drawCircle(d(28f), cy, d(12f), paint); d(56f) }
                            Bones.Lead.FACE -> { c.drawCircle(d(38f), cy, d(22f), paint); d(76f) }
                            Bones.Lead.APP -> { r.set(d(16f), cy - d(20f), d(56f), cy + d(20f)); c.drawRoundRect(r, d(10f), d(10f), paint); d(72f) }
                            Bones.Lead.ALERT -> {
                                r.set(d(16f), top + d(14f), d(60f), top + d(58f)); c.drawRoundRect(r, d(11f), d(11f), paint)
                                c.drawCircle(d(60f), top + d(58f), d(13f), card); c.drawCircle(d(60f), top + d(58f), d(11f), paint)
                                d(88f)
                            }
                        }
                        val room = w - x - d(16f)
                        if (b.lead == Bones.Lead.ALERT) {
                            line(x, top + d(16f), room * (0.5f - 0.06f * (i % 3)), d(14f), c)
                            line(x, top + d(40f), room * 0.7f, d(10f), c)
                            line(x, top + d(60f), room * 0.9f, d(10f), c)
                        } else {
                            line(x, cy - d(12f), room * (0.62f - 0.1f * (i % 2)), d(10f), c)
                            line(x, cy + d(4f), room * (0.38f + 0.07f * (i % 3)), d(8f), c)
                        }
                    }
                }
            }
            y += d(b.height.toFloat()) - (if (b is Bones.Rows && b.header) d(30f) else 0f)
        }
    }
}

