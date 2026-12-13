package com.kindkeys.app.ui

import android.animation.ValueAnimator
import android.app.Activity
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Rules
import kotlin.math.abs
import kotlin.math.roundToInt

/** Minutes from [from] to [to], every [by], with [keep] (one already chosen) kept if it falls between. */
fun minuteSteps(from: Int, to: Int, by: Int, keep: Int? = null): List<Int> =
    ((from..to step by) + listOfNotNull(keep)).distinct().sorted()

/** A ruler's number: 30m, 1h, 1h30. */
private fun shortMinutes(m: Int) = when {
    m < 60 -> "${m}m"
    m % 60 == 0 -> "${m / 60}h"
    else -> "${m / 60}h${m % 60}"
}

/**
 * The website's time ruler, as Material 3 Expressive draws things: rounded ticks you drag or flick along under
 * Expressive's slim slider handle, a number over every half hour (or hour), the ticks up to the handle in black
 * and the rest soft grey, fading out at either end. It settles on a tick with a little spring, gives a soft
 * tick in the hand at each step, and the handle eases thinner while it's held and back after, as Expressive's
 * slider does. Works
 * with TalkBack and the arrow keys too.
 */
class TimeRuler(ctx: Context, private val values: List<Int>, start: Int, private val onChange: (Int) -> Unit) : View(ctx) {
    var value = values.minByOrNull { abs(it - start) } ?: start
        private set
    /** Where the ruler is, in ticks (fractional while it moves). */
    private var pos = values.indexOf(value).coerceAtLeast(0).toFloat()
    private val last get() = (values.size - 1).coerceAtLeast(0)
    private val gap = ctx.dpf(12f)
    private val every = if (values.size > 1 && values[1] - values[0] >= 15) 60 else 30
    private val lit = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.ink) }
    private val unlit = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.outline) }
    private val handle = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.ink) }
    private val words = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = ctx.col(R.color.muted); textSize = ctx.dpf(12f) * ctx.resources.configuration.fontScale.coerceAtMost(1.3f)
        typeface = Fonts.medium; textAlign = Paint.Align.CENTER
    }
    private val r = RectF()
    /** How far the handle has thinned for a finger: 0 its full 4 dp, 1 a slim 2 dp. It eases between the two. */
    private var thin = 0f
    private var thinning: ValueAnimator? = null
    private var dragging = false
    private var downX = 0f
    private var downPos = 0f
    private var tracker: VelocityTracker? = null
    private var glide: ValueAnimator? = null
    private val slop = ViewConfiguration.get(ctx).scaledTouchSlop
    private val minFling = ViewConfiguration.get(ctx).scaledMinimumFlingVelocity.toFloat()
    private val maxFling = ViewConfiguration.get(ctx).scaledMaximumFlingVelocity.toFloat()

    init {
        isFocusable = true
        isClickable = true
        contentDescription = "Time"
    }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), context.dp(84))

    override fun onDraw(c: Canvas) {
        val cx = width / 2f
        val textY = context.dpf(14f)
        val tickTop = context.dpf(28f)
        val handleW = context.dpf(4f - 2f * thin)
        val chosen = pos.roundToInt().coerceIn(0, last)
        val fade = width * 0.18f
        val first = (pos - cx / gap - 1).toInt().coerceAtLeast(0)
        val end = (pos + cx / gap + 1).toInt().coerceAtMost(last)
        for (i in first..end) {
            val x = cx + (i - pos) * gap
            // Fades out towards either end, like the website's ruler.
            val a = ((minOf(x, width - x)) / fade).coerceIn(0f, 1f)
            if (a <= 0f) continue
            val numbered = values[i] % every == 0
            if (numbered) {
                words.alpha = (255 * a).toInt()
                c.drawText(shortMinutes(values[i]), x, textY, words)
            }
            // The handle stands where the chosen tick is, with a little room either side, as on Expressive's slider.
            if (abs(x - cx) < handleW / 2 + context.dpf(4f)) continue
            val p = if (i <= chosen) lit else unlit
            p.alpha = (255 * a * (if (p === unlit) 0.55f else 1f)).toInt()
            val h = context.dpf(if (numbered) 28f else 18f)
            val w = context.dpf(3f)
            r.set(x - w / 2, tickTop, x + w / 2, tickTop + h)
            c.drawRoundRect(r, w / 2, w / 2, p)
        }
        r.set(cx - handleW / 2, tickTop - context.dpf(8f), cx + handleW / 2, tickTop + context.dpf(36f))
        c.drawRoundRect(r, handleW / 2, handleW / 2, handle)
    }

    /** Eases the handle thinner while a finger is on the ruler, and back when it lets go, on the effects curve. */
    private fun hold(on: Boolean) {
        val to = if (on) 1f else 0f
        thinning?.cancel()
        if (Motion.reduced(context)) { thin = to; invalidate(); return }
        thinning = ValueAnimator.ofFloat(thin, to).apply {
            duration = Motion.EFFECTS_MS
            interpolator = Motion.effects
            addUpdateListener { thin = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    /** The ruler moved to [p]: the tick under the handle is the value, with a soft tick in the hand when it changes. */
    private fun moved(p: Float) {
        pos = p
        val v = values.getOrNull(p.roundToInt().coerceIn(0, last)) ?: return invalidate()
        if (v != value) {
            value = v
            performHapticFeedback(if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.SEGMENT_FREQUENT_TICK else HapticFeedbackConstants.CLOCK_TICK)
            onChange(v)
            sendAccessibilityEvent(AccessibilityEvent.TYPE_VIEW_SELECTED)
        }
        invalidate()
    }

    /** Glides to tick [i]: a short way with Expressive's spatial spring, a flick's long way slowing as it arrives. */
    private fun go(i: Int) {
        val to = i.coerceIn(0, last).toFloat()
        glide?.cancel()
        if (Motion.reduced(context) || to == pos) { moved(to); return }
        val far = abs(to - pos)
        glide = ValueAnimator.ofFloat(pos, to).apply {
            if (far <= 1.5f) { duration = Motion.SPATIAL_FAST_MS; interpolator = Motion.spatialFast }
            else { duration = (220 + far * 18).toLong().coerceAtMost(700); interpolator = Motion.emphasizedIn }
            addUpdateListener { moved(it.animatedValue as Float) }
            start()
        }
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                glide?.cancel()
                parent?.requestDisallowInterceptTouchEvent(true)
                hold(true); dragging = false
                downX = e.x; downPos = pos
                tracker?.recycle()
                tracker = VelocityTracker.obtain().also { it.addMovement(e) }
                invalidate()
            }
            MotionEvent.ACTION_MOVE -> {
                tracker?.addMovement(e)
                val dx = e.x - downX
                if (!dragging && abs(dx) > slop) dragging = true
                if (dragging) {
                    val p = downPos - dx / gap
                    // It gives a little past either end.
                    moved(if (p < 0) p * 0.35f else if (p > last) last + (p - last) * 0.35f else p)
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                hold(false)
                val t = tracker
                tracker = null
                if (e.actionMasked == MotionEvent.ACTION_UP && !dragging) {
                    // A tap: to the tick tapped.
                    go((pos + (e.x - width / 2f) / gap).roundToInt())
                    performClick()
                } else {
                    t?.addMovement(e)
                    t?.computeCurrentVelocity(1000, maxFling)
                    val v = if (e.actionMasked == MotionEvent.ACTION_UP) t?.xVelocity ?: 0f else 0f
                    val vx = if (abs(v) < minFling || v.isNaN()) 0f else v.coerceIn(-maxFling, maxFling)
                    // A flick carries on, as far as its speed takes it.
                    go((pos - vx / gap * 0.24f).roundToInt())
                }
                t?.recycle()
                invalidate()
            }
        }
        return true
    }

    override fun performClick(): Boolean { super.performClick(); return true }

    private fun step(by: Int) = go(pos.roundToInt() + by)

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_DPAD_LEFT -> { step(-1); true }
        KeyEvent.KEYCODE_DPAD_RIGHT -> { step(1); true }
        else -> super.onKeyDown(keyCode, event)
    }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = "android.widget.SeekBar"
        val i = values.indexOf(value)
        info.rangeInfo = AccessibilityNodeInfo.RangeInfo.obtain(AccessibilityNodeInfo.RangeInfo.RANGE_TYPE_INT, 0f, last.toFloat(), i.toFloat())
        if (Build.VERSION.SDK_INT >= 30) info.stateDescription = Rules.duration(value)
        if (i > 0) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
        if (i < last) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
    }

    override fun performAccessibilityAction(action: Int, args: android.os.Bundle?): Boolean = when (action) {
        AccessibilityNodeInfo.ACTION_SCROLL_FORWARD -> { step(1); true }
        AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD -> { step(-1); true }
        else -> super.performAccessibilityAction(action, args)
    }

    override fun onDetachedFromWindow() {
        glide?.cancel()
        thinning?.cancel()
        super.onDetachedFromWindow()
    }
}

/**
 * The time chosen, large, over the ruler: the number springs a little as it changes, the way Expressive's
 * numbers do. For a sheet or a page.
 */
fun Context.rulerWithAmount(parent: LinearLayout, values: List<Int>, start: Int, onChange: (Int) -> Unit = {}): TimeRuler {
    val amount = TextView(this).apply {
        textSize = 45f; typeface = Fonts.regular; gravity = Gravity.CENTER; setTextColor(col(R.color.ink))
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    parent.addView(amount, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(4); bottomMargin = dp(4) })
    val ruler = TimeRuler(this, values, start) { m ->
        amount.text = Rules.duration(m)
        if (!Motion.reduced(this)) {
            amount.animate().cancel()
            amount.scaleX = 1.06f; amount.scaleY = 1.06f
            amount.animate().scaleX(1f).scaleY(1f).setDuration(Motion.SPATIAL_FAST_MS).setInterpolator(Motion.spatialFast).start()
        }
        onChange(m)
    }
    amount.text = Rules.duration(ruler.value)
    parent.addView(ruler, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    return ruler
}

/**
 * Choosing an amount of time in Material's bottom sheet: the amount, the ruler, and Cancel beside Done (or
 * [action], such as "Give Time"), with [none] (such as "No Limit") for no time at all. [onPick] gets the
 * minutes, or null for [none].
 */
fun Activity.timeRulerSheet(title: String, values: List<Int>, start: Int, none: String? = null, action: String? = null, onPick: (Int?) -> Unit) {
    sheet(title) { close ->
        val ruler = rulerWithAmount(this, values, start)
        val buttons = LinearLayout(this@timeRulerSheet).apply { orientation = LinearLayout.HORIZONTAL }
        fun add(v: View, first: Boolean) = buttons.addView(v, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { if (!first) marginStart = dp(8) })
        add(capsule("Cancel", prominent = false) { close() }, true)
        if (none != null) add(capsule(none, prominent = false) { close(); onPick(null) }, false)
        add(capsule(action ?: "Done") { close(); onPick(ruler.value) }, false)
        addView(buttons, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(20) })
    }
}

/**
 * A row for an amount of time, like a menu row: its name and the time chosen. Tapping it brings up the ruler, from
 * [from] to [to] minutes every [by]. With [none] (such as "No Limit") there can be no time, which [value] null is.
 */
fun Section.timeRow(title: String, from: Int, to: Int, by: Int, value: Int?, none: String? = null, start: Int = 30, icon: View? = null,
                    sub: String? = null, onPick: (Int?) -> Unit): LinearLayout {
    var current = value
    lateinit var shown: TextView
    lateinit var r: LinearLayout
    r = row(title, sub = sub, icon = icon) {
        (r.context as Activity).timeRulerSheet(title, minuteSteps(from, to, by, current), current ?: start, none) { m ->
            current = m
            shown.text = m?.let { Rules.duration(it) } ?: none ?: ""
            onPick(m)
        }
    }
    val ctx = r.context
    shown = TextView(ctx).apply {
        text = current?.let { Rules.duration(it) } ?: none ?: ""
        textSize = 14f; setTextColor(ctx.col(R.color.muted))
    }
    r.addView(shown)
    r.addView(ctx.glyphView("chevron.updown", ctx.col(R.color.muted), 24).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = ctx.dp(2) })
    return r
}
