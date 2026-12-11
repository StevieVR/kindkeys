package com.kindkeys.app.ui

import android.animation.ValueAnimator
import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.graphics.drawable.StateListDrawable
import android.os.Build
import android.text.InputType
import android.text.TextUtils
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.NumberPicker
import android.widget.ScrollView
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.ApiException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.Executors
import kotlin.math.min

// ReThink's toolkit for plain Android views, in ReThink's own look (the same as the parent website's): a big
// title, grouped cards of rows, a floating tab bar, switches, rounded buttons, alerts and menus, and Lucide's
// outline symbols. (The iPhone app is the one that looks like Apple's own.)

fun Context.dp(v: Int) = (v * resources.displayMetrics.density).toInt()
fun Context.dpf(v: Float) = v * resources.displayMetrics.density
fun Context.col(id: Int) = getColor(id)

private val io = Executors.newCachedThreadPool()

/** Runs [work] off the main thread, then [done] on it (skipped if the screen has closed). */
fun <T> Activity.bg(work: () -> T, done: (Result<T>) -> Unit) {
    io.execute {
        val r = runCatching(work)
        runOnUiThread { if (!isFinishing && !isDestroyed) done(r) }
    }
}

fun friendly(e: Throwable): String = when (e) {
    is ApiException -> e.message ?: "Something went wrong."
    is ConnectException, is SocketTimeoutException, is NoRouteToHostException, is UnknownHostException ->
        "Can't reach ReThink. Check that this phone is online, then try again."
    else -> e.message ?: e.toString()
}

/**
 * ReThink's typeface on Android: Inter (SF Pro may only be used on Apple's platforms), a variable font
 * with named weights in res/font/inter.xml. The theme makes it the default for every text view.
 */
object Fonts {
    private var inter: Typeface? = null
    private val cache = HashMap<Int, Typeface>()

    fun load(ctx: Context) {
        if (inter == null) inter = runCatching { ctx.resources.getFont(R.font.inter) }.getOrNull()
    }

    fun weight(w: Int): Typeface = cache.getOrPut(w) {
        val base = inter ?: Typeface.DEFAULT
        if (Build.VERSION.SDK_INT >= 28) Typeface.create(base, w, false)
        else Typeface.create(base, if (w >= 600) Typeface.BOLD else Typeface.NORMAL)
    }
    val regular get() = weight(400)
    val medium get() = weight(500)
    val semibold get() = weight(600)
    val bold get() = weight(700)
}

// ---- symbols ---------------------------------------------------------------------------------------

/** Outline symbols on a 24×24 grid (Lucide's, see Icons.kt). */
class Glyph(private val name: String, private var color: Int, private val stroke: Float = 1.7f) : Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val shapes = Icons.SHAPES[name] ?: Icons.SHAPES.getValue("circle")

    override fun draw(canvas: Canvas) {
        val b = bounds
        val s = min(b.width(), b.height()) / 24f
        canvas.save()
        canvas.translate(b.left + (b.width() - 24 * s) / 2, b.top + (b.height() - 24 * s) / 2)
        canvas.scale(s, s)
        paint.color = color
        paint.strokeWidth = stroke
        for (shape in shapes) {
            paint.style = if (shape.fill) Paint.Style.FILL_AND_STROKE else Paint.Style.STROKE
            canvas.drawPath(shape.path, paint)
        }
        canvas.restore()
    }

    fun tint(c: Int) { color = c; invalidateSelf() }
    override fun setAlpha(alpha: Int) { paint.alpha = alpha }
    override fun setColorFilter(colorFilter: ColorFilter?) { paint.colorFilter = colorFilter }
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT

    class Shape(val path: Path, val fill: Boolean = false)

    companion object {
        /** A small SVG path reader: absolute M, L, C, Q and Z. */
        fun parse(d: String): Path {
            val path = Path()
            val tokens = Regex("[MLCQZ]|-?\\d*\\.?\\d+").findAll(d).map { it.value }.toList()
            var i = 0
            var cmd = 'M'
            fun num() = tokens[i++].toFloat()
            while (i < tokens.size) {
                val t = tokens[i]
                if (t[0].isLetter()) { cmd = t[0]; i++; if (cmd == 'Z') { path.close(); continue } }
                when (cmd) {
                    'M' -> { path.moveTo(num(), num()); cmd = 'L' }
                    'L' -> path.lineTo(num(), num())
                    'C' -> path.cubicTo(num(), num(), num(), num(), num(), num())
                    'Q' -> path.quadTo(num(), num(), num(), num())
                    else -> i++
                }
            }
            return path
        }
    }
}

fun Context.glyphView(name: String, color: Int, size: Int = 22, stroke: Float = 1.7f) = ImageView(this).apply {
    setImageDrawable(Glyph(name, color, stroke))
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

/** A row's icon: a dark symbol on a soft grey tile, the same grey for every row. */
fun Context.iconBox(name: String, size: Int = 36) = FrameLayout(this).apply {
    background = GradientDrawable().apply { cornerRadius = dpf(size * 0.28f); setColor(col(R.color.tile)) }
    addView(ImageView(context).apply { setImageDrawable(Glyph(name, col(R.color.tile_ink), 2f)) }, FrameLayout.LayoutParams(dp(size - 16), dp(size - 16), Gravity.CENTER))
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
}

/**
 * A person's picture: the default contact picture (a white silhouette on a grey circle), the same for
 * everyone, as on the iPhone.
 */
fun Context.avatar(name: String?, size: Int = 44) = View(this).apply {
    contentDescription = name
    background = object : Drawable() {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val clip = Path()
        override fun draw(canvas: Canvas) {
            // Always a circle, even if the view ends up taller or wider than it is meant to be.
            val b = bounds
            val r = minOf(b.width(), b.height()) / 2f
            val cx = b.exactCenterX(); val cy = b.exactCenterY()
            paint.shader = LinearGradient(0f, cy - r, 0f, cy + r, 0xFFA8A8AD.toInt(), 0xFF85858A.toInt(), Shader.TileMode.CLAMP)
            canvas.drawCircle(cx, cy, r, paint)
            paint.shader = null
            paint.color = Color.WHITE
            canvas.save()
            clip.reset(); clip.addCircle(cx, cy, r, Path.Direction.CW)
            canvas.clipPath(clip)
            canvas.drawCircle(cx, cy - r * 0.2f, r * 0.36f, paint)
            canvas.drawOval(cx - r * 0.7f, cy + r * 0.3f, cx + r * 0.7f, cy + r * 1.55f, paint)
            canvas.restore()
        }
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(colorFilter: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }
    minimumWidth = dp(size)
    minimumHeight = dp(size)
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

// ---- the switch ------------------------------------------------------------------------------------------

/**
 * ReThink's switch: a rounded 46 × 28 track, grey when off and black when on (white in dark mode, with a
 * dark thumb), and a plain white thumb with a soft shadow, as on the website. The thumb widens a little under a finger.
 */
class ToggleSwitch(context: Context) : View(context) {
    var checked = false
        private set
    var onChange: ((Boolean) -> Unit)? = null
    private var pos = 0f
    /** How far the thumb has widened under a finger, 0 to 1. */
    private var press = 0f
    private var pressing: ValueAnimator? = null
    private var moving: ValueAnimator? = null
    private val track = Paint(Paint.ANTI_ALIAS_FLAG)
    private val thumb = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val shade = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK }
    private val on = context.col(R.color.switch_on)
    private val thumbOn = context.col(R.color.switch_thumb_on)
    private val off = context.col(R.color.switch_off)

    init {
        isClickable = true
        contentDescription = "Switch"
        setOnClickListener {
            flipped = java.lang.ref.WeakReference(this); flippedAt = android.os.SystemClock.uptimeMillis()
            set(!checked, animate = true, notify = true)
        }
    }

    /**
     * When the page is drawn again because this switch was flipped (to show more rows, say), the new switch
     * takes over from the old one mid-slide instead of appearing already on: called once it has its title.
     */
    fun carryOn() {
        val old = flipped?.get() ?: return
        if (old === this || android.os.SystemClock.uptimeMillis() - flippedAt > 600) return
        if (old.contentDescription != contentDescription || old.checked != checked || Motion.reduced(context)) return
        flipped = java.lang.ref.WeakReference(this)
        pos = old.pos
        moving = ValueAnimator.ofFloat(pos, if (checked) 1f else 0f).apply {
            duration = Motion.toggle.ms
            interpolator = Motion.toggle
            addUpdateListener { pos = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    private companion object {
        /** The switch last flipped by a finger, and when. */
        var flipped: java.lang.ref.WeakReference<ToggleSwitch>? = null
        var flippedAt = 0L
    }

    fun set(value: Boolean, animate: Boolean = false, notify: Boolean = false) {
        if (value == checked && (pos == if (value) 1f else 0f)) return
        checked = value
        isActivated = value
        stateDescription(value)
        moving?.cancel()
        if (animate && !Motion.reduced(context)) moving = ValueAnimator.ofFloat(pos, if (value) 1f else 0f).apply {
            duration = Motion.toggle.ms
            interpolator = Motion.toggle
            addUpdateListener { pos = it.animatedValue as Float; invalidate() }
            start()
        } else { pos = if (value) 1f else 0f; invalidate() }
        if (notify) onChange?.invoke(value)
    }

    private fun stateDescription(v: Boolean) { if (Build.VERSION.SDK_INT >= 30) stateDescription = if (v) "On" else "Off" }

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> pressTo(1f)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> pressTo(0f)
        }
        return super.onTouchEvent(event)
    }

    private fun pressTo(target: Float) {
        pressing?.cancel()
        if (Motion.reduced(context)) { press = target; invalidate(); return }
        pressing = ValueAnimator.ofFloat(press, target).apply {
            duration = 120
            interpolator = Motion.easeOut
            addUpdateListener { press = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(46), context.dp(28))

    override fun getAccessibilityClassName(): CharSequence = android.widget.Switch::class.java.name
    override fun onInitializeAccessibilityNodeInfo(info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.isCheckable = true
        info.isChecked = checked
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        track.color = blend(off, on, pos)
        canvas.drawRoundRect(0f, 0f, w, h, h / 2, h / 2, track)
        val pad = context.dpf(3f)
        val d = h - 2 * pad
        val extra = context.dpf(3f) * press
        // The thumb widens towards the middle: to the right when off, to the left when on.
        val l = pad + (w - 2 * pad - d) * pos - extra * pos
        val r = l + d + extra
        val t = pad; val b = pad + d
        // A soft shadow under the thumb.
        shade.alpha = 26
        canvas.drawRoundRect(l, t + context.dpf(1f), r, b + context.dpf(1f), d / 2, d / 2, shade)
        shade.alpha = 12
        canvas.drawRoundRect(l - context.dpf(0.5f), t + context.dpf(1.5f), r + context.dpf(0.5f), b + context.dpf(2f), d / 2, d / 2, shade)
        thumb.color = blend(Color.WHITE, thumbOn, pos)
        canvas.drawRoundRect(l, t, r, b, d / 2, d / 2, thumb)
    }

    private fun blend(a: Int, b: Int, t: Float): Int {
        fun ch(s: Int) = ((a shr s and 0xFF) * (1 - t) + (b shr s and 0xFF) * t).toInt() shl s
        return ch(24) or ch(16) or ch(8) or ch(0)
    }
}

// ---- buttons ---------------------------------------------------------------------------------------

private fun Context.pressable(color: Int, pressed: Int, radius: Float) = StateListDrawable().apply {
    addState(intArrayOf(android.R.attr.state_pressed), GradientDrawable().apply { cornerRadius = radius; setColor(pressed) })
    addState(intArrayOf(), GradientDrawable().apply { cornerRadius = radius; setColor(color) })
    // The grey comes at once and fades after the finger lifts, like a table cell's highlight.
    setExitFadeDuration(250)
}

/** ReThink's buttons: rounded rectangles; [prominent] is filled blue, otherwise blue words on a soft blue (red for [destructive]). */
fun Context.capsule(label: String, prominent: Boolean = true, destructive: Boolean = false, small: Boolean = false, onClick: (TextView) -> Unit) =
    TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        typeface = Fonts.semibold
        textSize = if (small) 14f else 16f
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        val fill = when { destructive && prominent -> col(R.color.danger); prominent -> col(R.color.accent); destructive -> col(R.color.danger_soft); else -> col(R.color.accent_soft) }
        setTextColor(when { destructive && prominent -> Color.WHITE; prominent -> col(R.color.accent_ink); destructive -> col(R.color.danger); else -> col(R.color.accent) })
        background = GradientDrawable().apply { cornerRadius = dpf(if (small) 10f else 12f); setColor(fill) }
        pressEffect()
        setPadding(dp(if (small) 14 else 18), dp(if (small) 7 else 13), dp(if (small) 14 else 18), dp(if (small) 7 else 13))
        minHeight = dp(if (small) 36 else 50)
        isClickable = true
        setOnClickListener {
            if (!isEnabled) return@setOnClickListener
            (context as? IosActivity)?.hint(IosActivity.Move.PUSH)
            onClick(this)
        }
    }

/** A card's surface: its colour, rounded [radius], with a fine edge. For cards, Back and the tab bar. */
fun Context.chip(radius: Float = 12f, color: Int = R.color.card): Drawable = GradientDrawable().apply {
    cornerRadius = dpf(radius)
    setColor(col(color))
    setStroke(maxOf(1, dp(1)), col(R.color.edge))
}

fun View.enabled(on: Boolean) { isEnabled = on; alpha = if (on) 1f else 0.4f }

/** A touch on a button: it dips a little under the finger and springs back when let go. */
fun View.pressEffect() {
    setOnTouchListener { v, e ->
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> if (v.isEnabled && !Motion.reduced(v.context)) {
                v.animate().scaleX(0.97f).scaleY(0.97f).setDuration(90).setInterpolator(Motion.easeOut).start()
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                v.animate().scaleX(1f).scaleY(1f).setDuration(Motion.snappy.ms).setInterpolator(Motion.snappy).start()
        }
        false
    }
}

/**
 * SwiftUI's spring(response:dampingFraction:) as an interpolator: [response] is roughly how long one swing
 * takes, in seconds; [damping] 1 settles without overshooting, lower values bounce. Run it for [ms].
 */
class Spring(response: Float, private val damping: Float = 1f) : android.animation.TimeInterpolator {
    private val w0 = 2f * Math.PI.toFloat() / response
    /** Long enough for the swing to die away to well under a pixel. */
    val ms: Long = (1000f * (8f / (damping.coerceAtLeast(0.1f) * w0)).coerceAtMost(1.5f)).toLong()
    private val seconds = ms / 1000f

    override fun getInterpolation(x: Float): Float {
        if (x >= 1f) return 1f
        val t = x * seconds
        return if (damping >= 1f) {
            1f - kotlin.math.exp(-w0 * t) * (1f + w0 * t)
        } else {
            val wd = w0 * kotlin.math.sqrt(1f - damping * damping)
            1f - kotlin.math.exp(-damping * w0 * t) * (kotlin.math.cos(wd * t) + damping * w0 / wd * kotlin.math.sin(wd * t))
        }
    }
}

/** iOS's timing curves. */
object Motion {
    /** UIKit's navigation push and sheet curve. */
    val push = android.view.animation.PathInterpolator(0.32f, 0.72f, 0f, 1f)
    val easeOut = android.view.animation.PathInterpolator(0.25f, 0.1f, 0.25f, 1f)
    val easeInOut = android.view.animation.PathInterpolator(0.42f, 0f, 0.58f, 1f)
    /** Fast at first and gently settling: things arriving, like another tab's page. */
    val decelerate = android.view.animation.PathInterpolator(0.2f, 0.8f, 0.2f, 1f)
    const val PUSH_MS = 440L
    /** SwiftUI's .smooth (no bounce), .snappy (a little) and the glass press and release. */
    val smooth = Spring(0.5f, 1f)
    val snappy = Spring(0.45f, 0.85f)
    val press = Spring(0.25f, 0.9f)
    val release = Spring(0.4f, 0.62f)
    /** The tab bar's pill, sliding over to the tab that was tapped. */
    val lens = Spring(0.45f, 0.82f)
    /** An action sheet coming up, and an alert settling to its size. */
    val sheet = Spring(0.42f, 0.95f)
    val alert = Spring(0.38f, 1f)
    /** A switch flipping. */
    val toggle = Spring(0.35f, 0.85f)
    /** A pull-down menu springing out of its row. */
    val menu = Spring(0.4f, 0.8f)

    /** Reduce Motion: Android's "Remove animations" (animator duration scale 0). */
    fun reduced(ctx: Context) =
        android.provider.Settings.Global.getFloat(ctx.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
}

// ---- pages -----------------------------------------------------------------------------------------

/**
 * A screen like an iOS navigation stack page: a glass bar with a back button, a large title that
 * shrinks into the bar as you scroll, inset grouped sections, and optionally a floating tab bar.
 */
class Page(
    val activity: Activity,
    title: String?,
    back: (() -> Unit)? = null,
    action: Pair<String, () -> Unit>? = null,
    tabs: TabBar? = null,
    large: Boolean = true,
) {
    private val ctx: Context = activity
    val root = FrameLayout(ctx).apply { setBackgroundColor(ctx.col(R.color.bg)) }
    private val scroll = ScrollView(ctx).apply { isFillViewport = true; clipToPadding = false; tag = BODY }
    val content = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
    private val bar = FrameLayout(ctx)
    private val smallTitle = TextView(ctx)
    private val barLine = View(ctx)
    private var largeTitle: TextView? = null
    /** The view the bar's small title waits for: it shows once this has scrolled up under the bar. */
    private var titleAnchor: View? = null
    private var topInset = 0
    private val barHeight = ctx.dp(48)

    init {
        if (Build.VERSION.SDK_INT >= 30) activity.window.setDecorFitsSystemWindows(false)
        else @Suppress("DEPRECATION") {
            activity.window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        scroll.addView(content, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(scroll, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // The bar: clear at the top; once the page scrolls under it, the page's colour with a fine line under it.
        bar.background = ColorDrawable(ctx.col(R.color.bg)).apply { alpha = 0 }
        bar.addView(barLine.apply { setBackgroundColor(ctx.col(R.color.line)); alpha = 0f },
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, ctx.dp(1)), Gravity.BOTTOM))
        smallTitle.apply {
            text = title ?: ""
            typeface = Fonts.semibold; textSize = 16f; setTextColor(ctx.col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            alpha = if (large) 0f else 1f
            gravity = Gravity.CENTER
        }
        bar.addView(smallTitle, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight, Gravity.TOP).apply { marginStart = ctx.dp(90); marginEnd = ctx.dp(90) })
        if (back != null) {
            // A rounded square on the card's colour, with the chevron.
            val b = FrameLayout(ctx).apply {
                background = ctx.chip(12f)
                addView(ctx.glyphView("chevron.left", ctx.col(R.color.ink), 20, 2.2f), FrameLayout.LayoutParams(ctx.dp(20), ctx.dp(20), Gravity.CENTER))
                isClickable = true; contentDescription = "Back"
                pressEffect()
                setOnClickListener { (activity as? IosActivity)?.hint(IosActivity.Move.POP); back() }
            }
            bar.addView(b, FrameLayout.LayoutParams(ctx.dp(40), ctx.dp(40), Gravity.TOP or Gravity.START).apply { marginStart = ctx.dp(16); topMargin = ctx.dp(4) })
        }
        if (action != null) {
            bar.addView(TextView(ctx).apply {
                text = action.first; textSize = 16f; typeface = Fonts.semibold; setTextColor(ctx.col(R.color.ink))
                gravity = Gravity.CENTER; setPadding(ctx.dp(14), 0, ctx.dp(14), 0); isClickable = true
                background = ctx.chip(12f)
                pressEffect()
                setOnClickListener { action.second() }
            }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ctx.dp(40), Gravity.TOP or Gravity.END).apply { marginEnd = ctx.dp(16); topMargin = ctx.dp(4) })
        }
        root.addView(bar, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight))

        if (large && title != null) {
            largeTitle = text(title, 30f, weight = 700, top = 8, bottom = 16).apply { letterSpacing = -0.02f; setPadding(ctx.dp(4), 0, 0, 0) }
        }
        tabs?.let { root.addView(it.view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL)) }

        scroll.setOnScrollChangeListener { _, _, y, _, _ -> onScrolled(y) }
        root.setOnApplyWindowInsetsListener { _, insets ->
            val top: Int; val bottom: Int; val left: Int; val right: Int
            if (Build.VERSION.SDK_INT >= 30) {
                val sys = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                val ime = insets.getInsets(WindowInsets.Type.ime())
                top = sys.top; bottom = maxOf(sys.bottom, ime.bottom); left = sys.left; right = sys.right
                if (ime.bottom > 0) scroll.post { keepFocusAbove(ime.bottom) }
            } else @Suppress("DEPRECATION") {
                top = insets.systemWindowInsetTop; bottom = insets.systemWindowInsetBottom; left = insets.systemWindowInsetLeft; right = insets.systemWindowInsetRight
            }
            topInset = top
            bar.layoutParams = (bar.layoutParams as FrameLayout.LayoutParams).apply { height = top + barHeight + ctx.dp(4) }
            bar.setPadding(left, top, right, 0)
            val tabSpace = if (tabs != null) ctx.dp(96) else ctx.dp(32)
            content.setPadding(left + ctx.dp(16), top + barHeight, right + ctx.dp(16), bottom + tabSpace)
            tabs?.view?.let { v -> v.layoutParams = (v.layoutParams as FrameLayout.LayoutParams).apply { bottomMargin = bottom + ctx.dp(14) } }
            insets
        }
        (activity as? IosActivity)?.setBack(back)
        (activity as? IosActivity)?.show(root, title) ?: activity.setContentView(root)
        root.requestApplyInsets()
    }

    /** When the keyboard opens, scrolls the text box being typed in up above it, as iOS does. */
    private fun keepFocusAbove(keyboard: Int) {
        val f = root.findFocus() ?: return
        val at = IntArray(2).also { f.getLocationInWindow(it) }
        val overflow = at[1] + f.height - (root.height - keyboard - ctx.dp(12))
        if (overflow > 0) scroll.smoothScrollBy(0, overflow)
    }

    private fun onScrolled(y: Int) {
        val under = (y / ctx.dpf(12f)).coerceIn(0f, 1f)
        bar.background.alpha = (under * 255).toInt()
        barLine.alpha = under
        (largeTitle ?: titleAnchor)?.let { smallTitle.alpha = ((y - it.bottom + barHeight + ctx.dp(8)) / ctx.dpf(16f)).coerceIn(0f, 1f) }
    }

    /** Scrolls to [y] once the page is laid out, before it's first drawn, so a redrawn page never shows its top first. */
    fun scrollTo(y: Int) {
        scroll.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                scroll.viewTreeObserver.removeOnPreDrawListener(this)
                scroll.scrollTo(0, y)
                return true
            }
        })
    }

    /** Keeps the bar's title hidden until [v] (a name under a picture, say) scrolls up under the bar, as iOS does. */
    fun titleAfter(v: View) { titleAnchor = v; smallTitle.alpha = 0f }
    val scrollY get() = scroll.scrollY

    fun text(
        t: CharSequence, size: Float = 17f, color: Int = R.color.ink, weight: Int = 400, center: Boolean = false,
        top: Int = 0, bottom: Int = 8, parent: ViewGroup = content,
    ): TextView = TextView(ctx).apply {
        text = t
        textSize = size
        setTextColor(ctx.col(color))
        typeface = Fonts.weight(weight)
        setLineSpacing(0f, 1.12f)
        if (center) gravity = Gravity.CENTER_HORIZONTAL
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = ctx.dp(top); bottomMargin = ctx.dp(bottom) }
        parent.addView(this)
    }

    fun subtitle(t: CharSequence, center: Boolean = false) = text(t, 15f, R.color.muted, center = center, bottom = 20).apply { setPadding(ctx.dp(4), 0, ctx.dp(4), 0) }

    fun error() = text("", 15f, R.color.danger, top = 0, bottom = 12).apply { visibility = View.GONE; setPadding(ctx.dp(16), 0, ctx.dp(16), 0) }

    fun space(h: Int) = View(ctx).also { content.addView(it, LinearLayout.LayoutParams(1, ctx.dp(h))) }

    fun add(v: View, bottom: Int = 12, width: Int = ViewGroup.LayoutParams.MATCH_PARENT, gravity: Int = Gravity.NO_GRAVITY): View {
        content.addView(v, LinearLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(bottom); this.gravity = gravity })
        return v
    }

    fun button(label: String, prominent: Boolean = true, destructive: Boolean = false, onClick: (TextView) -> Unit) =
        ctx.capsule(label, prominent, destructive, onClick = onClick).also { add(it) }

    /**
     * A big centred symbol, title and text, like the top of an iOS setup screen (the iPhone app's PageHeader):
     * it settles in with a short fade and rise while the symbol bounces once, as SF Symbols' bounce does.
     * [still] is for an empty list ("No Alerts"), which iOS shows without any movement.
     */
    fun hero(symbol: String?, title: String, body: String?, tint: Int = R.color.ink, still: Boolean = false) {
        val parts = ArrayList<View>()
        var glyph: View? = null
        if (symbol != null) {
            val g = ctx.glyphView(symbol, ctx.col(tint), 64, 1.4f)
            val box = FrameLayout(ctx).apply { addView(g, FrameLayout.LayoutParams(ctx.dp(64), ctx.dp(64), Gravity.CENTER)) }
            content.addView(box, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ctx.dp(96)).apply { topMargin = ctx.dp(8) })
            parts += box
            glyph = g
        }
        parts += text(title, 26f, weight = 700, center = true, bottom = 8).apply { letterSpacing = -0.02f }
        if (body != null) parts += text(body, 16f, R.color.muted, center = true, bottom = 24).apply { setPadding(ctx.dp(8), 0, ctx.dp(8), 0) }
        if (still || Motion.reduced(ctx)) return
        for (v in parts) {
            v.alpha = 0f
            v.translationY = ctx.dpf(12f)
            v.animate().alpha(1f).translationY(0f).setDuration(Motion.smooth.ms).setInterpolator(Motion.smooth).start()
        }
        glyph?.let { g ->
            g.animate().scaleX(1.18f).scaleY(1.18f).setStartDelay(60).setDuration(150).setInterpolator(Motion.easeOut)
                .withEndAction {
                    g.animate().scaleX(1f).scaleY(1f).setStartDelay(0).setDuration(Motion.release.ms).setInterpolator(Motion.release).start()
                }.start()
        }
    }

    /** iOS's activity indicator in the middle of a page that is still loading; the content fades in over it. */
    fun loading() {
        root.tag = LOADING
        add(Spinner(ctx), gravity = Gravity.CENTER_HORIZONTAL, width = LinearLayout.LayoutParams.WRAP_CONTENT)
            .apply { (layoutParams as LinearLayout.LayoutParams).topMargin = ctx.dp(80) }
    }

    companion object {
        /** The tag on a page that only shows a spinner. */
        const val LOADING = "loading"
        /** The tag on the page's scrolling body: what moves when another tab's page arrives. */
        const val BODY = "body"
    }

    fun section(header: String? = null, footer: CharSequence? = null, build: Section.() -> Unit = {}): Section {
        // A small grey heading over a white card of rows, rounded 16 with a fine edge, and a note under it.
        if (header != null) text(header, 13f, R.color.muted, weight = 600, bottom = 8).apply { setPadding(ctx.dp(4), 0, ctx.dp(4), 0) }
        val list = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            background = ctx.chip(16f)
            clipToOutline = true
        }
        content.addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(if (footer != null) 8 else 28) })
        val s = Section(ctx, list)
        s.build()
        if (footer != null) text(footer, 13f, R.color.muted, bottom = 28).apply { setPadding(ctx.dp(4), 0, ctx.dp(4), 0); setLineSpacing(0f, 1.2f) }
        return s
    }
}

/** One card of rows. */
class Section(private val ctx: Context, val list: LinearLayout) {
    private var count = 0

    private fun addRow(v: View, inset: Int) {
        if (count++ > 0) {
            list.addView(View(ctx).apply { setBackgroundColor(ctx.col(R.color.line)) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, ctx.dp(1))).apply { marginStart = inset })
        }
        list.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    private fun base(icon: View?): LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = ctx.dp(if (icon != null) 60 else 56)
        setPadding(ctx.dp(16), ctx.dp(12), ctx.dp(16), ctx.dp(12))
        icon?.let { addView(it); (it.layoutParams as LinearLayout.LayoutParams).marginEnd = ctx.dp(14) }
    }

    private fun insetFor(icon: View?) = if (icon != null) ctx.dp(16 + 36 + 14) else ctx.dp(16)

    fun icon(name: String) = ctx.iconBox(name)

    /** A row with a title, an optional value on the right, a subtitle and a chevron. */
    fun row(
        title: CharSequence, value: CharSequence? = null, sub: CharSequence? = null, icon: View? = null, chevron: Boolean = false,
        titleColor: Int = R.color.ink, bold: Boolean = false, onClick: (() -> Unit)? = null,
    ): LinearLayout {
        val r = base(icon)
        val texts = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(ctx).apply {
            text = title; textSize = 16f; setTextColor(ctx.col(titleColor)); typeface = if (bold) Fonts.semibold else if (titleColor == R.color.ink) Fonts.regular else Fonts.medium
        }
        texts.addView(t)
        if (sub != null) texts.addView(TextView(ctx).apply { text = sub; textSize = 14f; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(2), 0, 0) })
        // A gap between the words and whatever is on the right (a value, a switch, a button).
        r.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = ctx.dp(10) })
        if (value != null) r.addView(TextView(ctx).apply {
            text = value; textSize = 16f; setTextColor(ctx.col(R.color.muted)); gravity = Gravity.END; maxLines = 1
        })
        if (chevron) r.addView(ctx.glyphView("chevron.right", ctx.col(R.color.faint), 16, 2.4f).apply {
            (layoutParams as LinearLayout.LayoutParams).marginStart = ctx.dp(6)
        })
        if (onClick != null) {
            r.isClickable = true
            r.background = ctx.pressable(Color.TRANSPARENT, ctx.col(R.color.card_pressed), 0f)
            r.setOnClickListener {
                if (chevron) (ctx as? IosActivity)?.hint(IosActivity.Move.PUSH)
                onClick()
            }
        }
        addRow(r, insetFor(icon))
        return r
    }

    fun toggle(title: CharSequence, on: Boolean, icon: View? = null, sub: CharSequence? = null, onChange: (Boolean) -> Unit): ToggleSwitch {
        val r = row(title, sub = sub, icon = icon)
        val s = ToggleSwitch(ctx).apply { set(on); this.onChange = onChange; contentDescription = title.toString(); carryOn() }
        r.addView(s)
        return s
    }

    /** A tinted text row, like "Add Child" or a red "Delete Account". */
    fun action(title: String, destructive: Boolean = false, icon: View? = null, onClick: () -> Unit): LinearLayout {
        val color = if (destructive) R.color.danger else R.color.accent
        // The tile's symbol takes the row's colour too.
        ((icon as? FrameLayout)?.getChildAt(0) as? ImageView)?.let { (it.drawable as? Glyph)?.tint(ctx.col(color)) }
        return row(title, titleColor = color, icon = icon, onClick = onClick)
    }

    /** A row that opens a menu of choices, showing the chosen one. */
    fun <T> picker(title: String, options: List<Pair<String, T>>, selected: T, icon: View? = null, sub: String? = null, onPick: (T) -> Unit): LinearLayout {
        var current = selected
        lateinit var r: LinearLayout
        val value = TextView(ctx)
        r = row(title, sub = sub, icon = icon) {
            (ctx as Activity).iosPullDown(r, options.map { it.first }, options.indexOfFirst { it.second == current }) { i ->
                current = options[i].second
                value.text = options[i].first
                onPick(current)
            }
        }
        value.apply {
            text = options.firstOrNull { it.second == selected }?.first ?: ""
            textSize = 16f; setTextColor(ctx.col(R.color.muted))
        }
        r.addView(value)
        r.addView(ctx.glyphView("chevron.updown", ctx.col(R.color.faint), 16, 2.2f).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = ctx.dp(4) })
        return r
    }

    fun field(hint: String, value: String = "", type: Int = InputType.TYPE_CLASS_TEXT, icon: View? = null, label: String? = null): EditText {
        val r = base(icon)
        if (label != null) r.addView(TextView(ctx).apply { text = label; textSize = 16f; setTextColor(ctx.col(R.color.ink)); minWidth = ctx.dp(110) })
        val e = EditText(ctx).apply {
            this.hint = hint
            setText(value)
            inputType = type
            typeface = Fonts.regular // after inputType: a password type would otherwise switch to a typewriter font
            textSize = 16f
            setTextColor(ctx.col(R.color.ink))
            setHintTextColor(ctx.col(R.color.faint))
            background = null
            setPadding(0, ctx.dp(4), 0, ctx.dp(4))
            imeOptions = EditorInfo.IME_ACTION_NEXT
            contentDescription = hint
        }
        r.addView(e, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        addRow(r, insetFor(icon))
        return e
    }

    /** Any view as a row. */
    fun view(v: View, pad: Boolean = true): View {
        val wrap = FrameLayout(ctx).apply { if (pad) setPadding(ctx.dp(16), ctx.dp(14), ctx.dp(16), ctx.dp(14)); addView(v) }
        addRow(wrap, ctx.dp(16))
        return wrap
    }
}

// ---- tab bar -------------------------------------------------------------------------------------------

/**
 * ReThink's tab bar: a floating card at the bottom with a soft pill behind the chosen tab's icon; the icons
 * are black, as the user chose. Tapping a tab swaps the page at once while the pill slides over to it on a
 * spring. Each page builds its own bar, so the bar that replaces this one picks up where the pill came from.
 */
class TabBar(ctx: Context, tabs: List<Triple<String, String, String>>, selected: String, onSelect: (String) -> Unit) {
    private companion object {
        /** The tab bar (by its tabs) and tab the pill last left, and when: read by the next bar. */
        var leftFrom: Pair<String, Int>? = null
        var leftAt = 0L
    }

    private val key = tabs.joinToString(",") { it.first }
    private val chosen = tabs.indexOfFirst { it.first == selected }
    private val items = ArrayList<View>()
    private val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
    private val bar = Bar(ctx).apply {
        setPadding(ctx.dp(6), ctx.dp(6), ctx.dp(6), ctx.dp(6))
        background = ctx.chip(20f, R.color.bar)
        elevation = ctx.dpf(8f)
        addView(row, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }
    val view: View get() = bar

    init {
        tabs.forEachIndexed { i, (id, label, glyph) ->
            val on = i == chosen
            val item = LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                minimumWidth = ctx.dp(88)
                setPadding(ctx.dp(12), 0, ctx.dp(12), ctx.dp(5))
                // The icon, in the pill's 60 × 32.
                addView(FrameLayout(ctx).apply {
                    addView(ImageView(ctx).apply { setImageDrawable(Glyph(glyph, ctx.col(R.color.ink), if (on) 2.2f else 1.8f)) },
                        FrameLayout.LayoutParams(ctx.dp(22), ctx.dp(22), Gravity.CENTER))
                }, LinearLayout.LayoutParams(ctx.dp(60), ctx.dp(32)))
                // Its own width: a full-width label in a wrap-content column would be cut to the icon's width.
                addView(TextView(ctx).apply {
                    text = label; textSize = 12f; typeface = if (on) Fonts.semibold else Fonts.weight(500)
                    setTextColor(ctx.col(if (on) R.color.ink else R.color.muted)); gravity = Gravity.CENTER; maxLines = 1
                }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = ctx.dp(2) })
                isClickable = true
                contentDescription = label
                if (Build.VERSION.SDK_INT >= 30) stateDescription = if (on) "Selected" else null
                setOnClickListener {
                    if (on) return@setOnClickListener
                    leftFrom = key to chosen
                    leftAt = android.os.SystemClock.uptimeMillis()
                    (ctx as? IosActivity)?.hint(IosActivity.Move.TAB)
                    onSelect(id)
                }
            }
            items += item
            row.addView(item)
        }
        // Place the pill once the tabs have their sizes, before the bar is first drawn.
        bar.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                bar.viewTreeObserver.removeOnPreDrawListener(this)
                place(ctx)
                return true
            }
        })
    }

    private fun centre(v: View) = v.left + v.width / 2f

    private fun place(ctx: Context) {
        val to = items.getOrNull(chosen) ?: return
        val from = leftFrom?.takeIf { it.first == key && android.os.SystemClock.uptimeMillis() - leftAt < 1500 }?.second
            ?.let { items.getOrNull(it) }
        leftFrom = null
        if (from == null || from === to || Motion.reduced(ctx)) {
            bar.pill(centre(to), 1f)
            return
        }
        val spring = Motion.lens
        ValueAnimator.ofFloat(0f, 1f).apply {
            duration = spring.ms
            interpolator = android.view.animation.LinearInterpolator()
            addUpdateListener {
                val time = it.animatedFraction * spring.ms
                val p = spring.getInterpolation(it.animatedFraction)
                // A little longer while it moves, back to its size as it arrives.
                val stretch = 1f + 0.25f * kotlin.math.sin(Math.PI.toFloat() * (time / 300f).coerceIn(0f, 1f))
                bar.pill(centre(from) + (centre(to) - centre(from)) * p, stretch)
            }
            start()
        }
    }

    /**
     * The bar, which draws the pill under the tabs. (Drawn by the bar itself: a view of its own for it would
     * have no size, and Android doesn't redraw a view without one.)
     */
    private class Bar(ctx: Context) : FrameLayout(ctx) {
        private var centre = -1f
        private var stretch = 1f
        private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = ctx.col(R.color.fill2) }

        fun pill(centre: Float, stretch: Float) {
            this.centre = centre; this.stretch = stretch
            invalidate()
        }

        override fun dispatchDraw(canvas: Canvas) {
            if (centre >= 0f) {
                val w = context.dpf(60f) * stretch
                val h = context.dpf(32f)
                val x = paddingLeft + centre
                canvas.drawRoundRect(x - w / 2, paddingTop.toFloat(), x + w / 2, paddingTop + h, h / 2, h / 2, fill)
            }
            super.dispatchDraw(canvas)
        }
    }
}

/** A loading spinner: a grey arc going round. */
class Spinner(ctx: Context, private val size: Int = 28) : View(ctx) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; color = ctx.col(R.color.muted); strokeWidth = ctx.dpf(2.6f)
    }
    private val arc = RectF()
    private val spin = ValueAnimator.ofFloat(0f, 360f).apply {
        duration = 900; repeatCount = ValueAnimator.INFINITE; interpolator = android.view.animation.LinearInterpolator()
        addUpdateListener { invalidate() }
    }

    init { contentDescription = "Loading" }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(size), context.dp(size))
    override fun onAttachedToWindow() { super.onAttachedToWindow(); spin.start() }
    override fun onDetachedFromWindow() { spin.cancel(); super.onDetachedFromWindow() }

    override fun onDraw(canvas: Canvas) {
        val s = paint.strokeWidth
        arc.set(s, s, width - s, height - s)
        canvas.drawArc(arc, spin.animatedValue as Float, 270f, false, paint)
    }
}

// ---- alerts and menus ------------------------------------------------------------------------------------

class AlertButton(val label: String, val style: Int = DEFAULT, val onClick: () -> Unit = {}) {
    companion object { const val DEFAULT = 0; const val CANCEL = 1; const val DESTRUCTIVE = 2 }
}

/**
 * A dialog over the whole screen that does its own dimming, so it arrives and leaves the way iOS's do
 * rather than with Android's window animations: an alert fades in while settling from a little larger,
 * and fades out; an action sheet slides up from the bottom edge, and back down. Every way of closing it
 * (a button, Back, tapping the dimmed screen for a sheet) goes through [dismiss], which plays the exit.
 */
private class IosDialog(activity: Activity, private val bottom: Boolean) : Dialog(activity) {
    private val screen = FrameLayout(activity)
    private val dim = ColorDrawable(Color.BLACK).apply { alpha = 0 }
    private var card: View? = null
    private var leaving = false

    init {
        requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        screen.background = dim
        screen.clipToPadding = false
        if (bottom) screen.setOnClickListener { dismiss() }
        setContentView(screen)
        window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            clearFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            setWindowAnimations(0)
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            if (Build.VERSION.SDK_INT >= 30) {
                // Under the status and navigation bars too, so the whole screen dims as on iOS.
                setDecorFitsSystemWindows(false)
                @Suppress("DEPRECATION") run {
                    addFlags(android.view.WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
                    statusBarColor = Color.TRANSPARENT
                    navigationBarColor = Color.TRANSPARENT
                }
                isStatusBarContrastEnforced = false
                isNavigationBarContrastEnforced = false
                attributes = attributes.apply {
                    fitInsetsTypes = 0
                    layoutInDisplayCutoutMode = android.view.WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
                }
                screen.setOnApplyWindowInsetsListener { v, insets ->
                    val bars = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
                    val ime = insets.getInsets(WindowInsets.Type.ime())
                    v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
                    insets
                }
            }
        }
    }

    fun present(content: View, width: Int) {
        card = content
        content.isClickable = true // taps on the card itself don't reach the dimmed screen behind it
        screen.addView(content, FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT, if (bottom) Gravity.BOTTOM else Gravity.CENTER))
        show()
        if (Motion.reduced(context)) { dim.alpha = DIM; return }
        val fade = ValueAnimator.ofInt(0, DIM).apply { duration = 250; addUpdateListener { dim.alpha = it.animatedValue as Int }; start() }
        if (bottom) {
            // Off the bottom edge until it has a height, then up with UIKit's sheet spring.
            content.translationY = context.resources.displayMetrics.heightPixels.toFloat()
            content.post {
                content.translationY = (content.height + screen.paddingBottom).toFloat()
                content.animate().translationY(0f).setDuration(Motion.sheet.ms).setInterpolator(Motion.sheet).start()
            }
        } else {
            // Rises a little into place as it fades in.
            content.alpha = 0f; content.translationY = context.dpf(12f); content.scaleX = 0.98f; content.scaleY = 0.98f
            content.animate().alpha(1f).translationY(0f).scaleX(1f).scaleY(1f).setDuration(Motion.smooth.ms).setInterpolator(Motion.smooth).start()
        }
    }

    override fun dismiss() {
        val c = card
        if (leaving || c == null || !isShowing || Motion.reduced(context)) { leaving = true; gone(); return }
        leaving = true
        ValueAnimator.ofInt(dim.alpha, 0).apply { duration = 220; addUpdateListener { dim.alpha = it.animatedValue as Int }; start() }
        val out = if (bottom) c.animate().translationY((c.height + screen.paddingBottom).toFloat()).setDuration(260).setInterpolator(Motion.easeInOut)
        else c.animate().alpha(0f).setDuration(180).setInterpolator(Motion.easeOut)
        out.withEndAction { gone() }.start()
    }

    private fun gone() { if (isShowing) runCatching { super.dismiss() } }

    companion object { const val DIM = 0x73 } // black at 45%
}

/**
 * An alert: a rounded card with the title and message on the left, optional fields, and its buttons along the
 * bottom on the right (stacked when there are more than two). The first ordinary button is the blue one, a
 * destructive one is red, the rest are blue words on a soft blue.
 */
fun Activity.iosAlert(title: String, message: String? = null, buttons: List<AlertButton>, fields: List<EditText> = emptyList()): Dialog {
    val d = IosDialog(this, bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = chip(22f)
        setPadding(dp(22), dp(22), dp(20), dp(18))
    }
    card.addView(TextView(this).apply { text = title; textSize = 18f; typeface = Fonts.semibold; setTextColor(col(R.color.ink)); letterSpacing = -0.01f })
    if (message != null) card.addView(TextView(this).apply {
        text = message; textSize = 15f; setTextColor(col(R.color.muted)); setPadding(0, dp(6), 0, 0); setLineSpacing(0f, 1.2f)
    })
    for (f in fields) {
        f.background = GradientDrawable().apply { cornerRadius = dpf(10f); setColor(col(R.color.fill)) }
        f.setPadding(dp(12), dp(10), dp(12), dp(10)); f.textSize = 16f
        f.typeface = Fonts.regular // password boxes would otherwise be in a typewriter font
        f.setTextColor(col(R.color.ink)); f.setHintTextColor(col(R.color.faint))
        card.addView(f, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(14) })
    }
    val side = buttons.size <= 2
    val row = LinearLayout(this).apply {
        orientation = if (side) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        gravity = if (side) Gravity.END else Gravity.NO_GRAVITY
    }
    val prominent = buttons.indexOfFirst { it.style == AlertButton.DEFAULT }
    buttons.forEachIndexed { i, b ->
        val main = i == prominent
        val red = b.style == AlertButton.DESTRUCTIVE
        row.addView(TextView(this).apply {
            text = b.label; textSize = 15f; gravity = Gravity.CENTER; maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            typeface = Fonts.semibold
            setTextColor(if (red || main) Color.WHITE else col(R.color.accent))
            background = GradientDrawable().apply { cornerRadius = dpf(10f); setColor(col(when { red -> R.color.danger; main -> R.color.accent; else -> R.color.accent_soft })) }
            setPadding(dp(16), 0, dp(16), 0)
            minWidth = dp(76)
            isClickable = true
            pressEffect()
            setOnClickListener { d.dismiss(); b.onClick() }
        }, (if (side) LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(42)) else LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(46))).apply {
            if (i > 0) { if (side) marginStart = dp(8) else topMargin = dp(8) }
        })
    }
    card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(20) })
    val width = minOf(dp(340), resources.displayMetrics.widthPixels - dp(48))
    d.present(card, width)
    fields.firstOrNull()?.requestFocus()
    return d
}

/** A menu from the bottom: the choices in a rounded card, with Cancel underneath, sliding up. */
fun Activity.iosMenu(title: String?, options: List<String>, selected: Int = -1, destructive: Set<Int> = emptySet(), onPick: (Int) -> Unit) {
    val d = IosDialog(this, bottom = true)
    val wrap = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, dp(10), dp(10)) }
    val group = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = chip(20f)
        clipToOutline = true
    }
    if (title != null) group.addView(TextView(this).apply {
        text = title; textSize = 13f; typeface = Fonts.semibold; setTextColor(col(R.color.muted)); setPadding(dp(20), dp(16), dp(20), dp(10))
    })
    val scroll = ScrollView(this)
    val items = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    options.forEachIndexed { i, label ->
        if (i > 0 || title != null) items.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, dp(1))).apply { marginStart = dp(20) })
        items.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(54)
            setPadding(dp(20), 0, dp(20), 0)
            addView(TextView(this@iosMenu).apply {
                text = label; textSize = 16f
                setTextColor(col(if (i in destructive) R.color.danger else R.color.ink))
                if (i == selected) typeface = Fonts.semibold
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            if (i == selected) addView(glyphView("checkmark", col(R.color.ink), 18, 2.4f).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = dp(8) })
            background = pressable(Color.TRANSPARENT, col(R.color.card_pressed), 0f)
            isClickable = true
            setOnClickListener { d.dismiss(); onPick(i) }
        })
    }
    scroll.addView(items)
    group.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    wrap.addView(group, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
    wrap.addView(TextView(this).apply {
        text = "Cancel"; textSize = 16f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.accent))
        background = chip(16f)
        minHeight = dp(52); isClickable = true
        pressEffect()
        setOnClickListener { d.dismiss() }
    }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(52)).apply { topMargin = dp(8) })
    d.present(wrap, ViewGroup.LayoutParams.MATCH_PARENT)
}

/**
 * A pull-down menu for a choice in a list: a card that springs out from the row, with a tick beside the
 * chosen option. Tapping outside closes it.
 */
fun Activity.iosPullDown(anchor: View, options: List<String>, selected: Int, onPick: (Int) -> Unit) {
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = chip(14f)
        elevation = dpf(16f)
        clipToOutline = true
        setPadding(0, dp(6), 0, dp(6))
    }
    // Room around the card for its shadow, which a window would otherwise cut off square.
    val pad = dp(28)
    val wrap = FrameLayout(this).apply { setPadding(pad, pad, pad, pad); clipToPadding = false; addView(card, FrameLayout.LayoutParams(dp(250), ViewGroup.LayoutParams.WRAP_CONTENT)) }
    val popup = android.widget.PopupWindow(wrap, dp(250) + 2 * pad, ViewGroup.LayoutParams.WRAP_CONTENT, true).apply {
        setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        isOutsideTouchable = true
        animationStyle = 0
    }
    var closing = false
    /** Shrinks back towards the row and fades, then goes; [then] runs straight away, as iOS updates the row. */
    fun close(then: () -> Unit = {}) {
        if (closing) return
        closing = true
        card.animate().alpha(0f).scaleX(0.6f).scaleY(0.6f).setDuration(180).setInterpolator(Motion.easeOut)
            .withEndAction { runCatching { popup.dismiss() } }.start()
        then()
    }
    wrap.setOnClickListener { close() }
    // A tap outside closes it with the same animation, rather than PopupWindow making it vanish.
    // (Android reports it either as an "outside" touch or as a press beyond the menu's window.)
    popup.setTouchInterceptor { v, e ->
        val beyond = e.action == MotionEvent.ACTION_DOWN && (e.x < 0 || e.y < 0 || e.x >= v.width || e.y >= v.height)
        if (e.action == MotionEvent.ACTION_OUTSIDE || beyond) { close(); true } else false
    }
    options.forEachIndexed { i, label ->
        card.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(44)
            setPadding(dp(14), 0, dp(16), 0)
            val tick = FrameLayout(context)
            if (i == selected) tick.addView(glyphView("checkmark", col(R.color.ink), 17, 2.4f), FrameLayout.LayoutParams(dp(17), dp(17), Gravity.CENTER))
            addView(tick, LinearLayout.LayoutParams(dp(20), dp(20)).apply { marginEnd = dp(8) })
            addView(TextView(context).apply { text = label; textSize = 15f; setTextColor(col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END },
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            background = pressable(Color.TRANSPARENT, col(R.color.fill), 0f)
            isClickable = true
            contentDescription = label
            setOnClickListener { close { onPick(i) } }
        })
    }
    card.measure(View.MeasureSpec.makeMeasureSpec(dp(250), View.MeasureSpec.EXACTLY), View.MeasureSpec.UNSPECIFIED)
    val at = IntArray(2).also { anchor.getLocationInWindow(it) }
    val screenH = window.decorView.height
    val below = at[1] + anchor.height + card.measuredHeight + dp(16) < screenH
    val x = at[0] + anchor.width - dp(250) - dp(8)
    val y = if (below) at[1] + anchor.height - dp(6) else at[1] - card.measuredHeight + dp(6)
    popup.showAtLocation(anchor, Gravity.TOP or Gravity.START, maxOf(dp(8), x) - pad, maxOf(dp(8), y) - pad)
    card.pivotX = dp(250) - dp(24).toFloat()
    card.pivotY = if (below) 0f else card.measuredHeight.toFloat()
    card.alpha = 0f; card.scaleX = 0.5f; card.scaleY = 0.5f
    card.animate().scaleX(1f).scaleY(1f).setDuration(Motion.menu.ms).setInterpolator(Motion.menu).start()
    android.animation.ObjectAnimator.ofFloat(card, View.ALPHA, 0f, 1f).setDuration(150).start()
}

/** Choosing a time, with wheels. */
fun Activity.iosTimePicker(title: String, minute: Int, onPick: (Int) -> Unit) {
    val hours = NumberPicker(this).apply { minValue = 0; maxValue = 23; value = minute / 60; setFormatter { "%02d".format(it) } }
    val mins = NumberPicker(this).apply { minValue = 0; maxValue = 11; value = (minute % 60) / 5; displayedValues = Array(12) { "%02d".format(it * 5) } }
    val wheels = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
        addView(hours); addView(TextView(this@iosTimePicker).apply { text = ":"; textSize = 22f; setPadding(dp(8), 0, dp(8), 0) }); addView(mins)
    }
    val d = IosDialog(this, bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
        background = chip(22f)
        setPadding(dp(16), dp(18), dp(16), dp(14))
        addView(TextView(this@iosTimePicker).apply { text = title; textSize = 17f; typeface = Fonts.semibold; setTextColor(col(R.color.ink)) })
        addView(wheels)
        addView(capsule("Done") { d.dismiss(); onPick(hours.value * 60 + mins.value * 5) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(8) })
    }
    d.present(card, dp(300))
}

// ---- days of the week ------------------------------------------------------------------------------------

/**
 * A day's letter for Downtime and School Time: black when chosen (white in dark mode), soft grey when not. It dips
 * under a finger, its colour fades over when tapped, and it springs back a little past its size.
 */
class DayButton(context: Context, day: String, private var picked: Boolean, onPick: (Boolean) -> Unit) : TextView(context) {
    private val shape = GradientDrawable().apply { cornerRadius = context.dpf(10f) }
    private var fading: ValueAnimator? = null

    init {
        text = day.take(1); gravity = Gravity.CENTER; textSize = 14f; typeface = Fonts.semibold
        contentDescription = day
        background = shape
        paint(if (picked) 1f else 0f)
        stateDescription()
        setOnClickListener {
            picked = !picked
            stateDescription()
            onPick(picked)
            fading?.cancel()
            if (Motion.reduced(context)) { paint(if (picked) 1f else 0f); return@setOnClickListener }
            fading = ValueAnimator.ofFloat(if (picked) 0f else 1f, if (picked) 1f else 0f).apply {
                duration = 200; interpolator = Motion.easeOut
                addUpdateListener { paint(it.animatedValue as Float) }
                start()
            }
        }
        setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> if (!Motion.reduced(context)) v.animate().scaleX(0.88f).scaleY(0.88f).setDuration(90).setInterpolator(Motion.easeOut).start()
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                    v.animate().scaleX(1f).scaleY(1f).setDuration(Motion.release.ms).setInterpolator(Motion.release).start()
            }
            false
        }
    }

    /** 0 is not chosen, 1 chosen; in between while the colour fades over. */
    private fun paint(t: Float) {
        shape.setColor(blendColors(context.col(R.color.fill), context.col(R.color.accent), t))
        setTextColor(blendColors(context.col(R.color.ink), context.col(R.color.accent_ink), t))
    }

    private fun stateDescription() { if (Build.VERSION.SDK_INT >= 30) stateDescription = if (picked) "On" else "Off" }
}

/** Mixes two colours, alpha included: [t] 0 is [a], 1 is [b]. */
fun blendColors(a: Int, b: Int, t: Float): Int {
    fun ch(s: Int) = (((a ushr s) and 0xFF) * (1 - t) + ((b ushr s) and 0xFF) * t).toInt().coerceIn(0, 255) shl s
    return ch(24) or ch(16) or ch(8) or ch(0)
}

// ---- a week of screen time ---------------------------------------------------------------------------------

/** The week's screen time, a bar a day, today in black. With [rise], the bars grow up from the bottom one after another when first shown. */
/**
 * A week of screen time as bars, the [selected] day's in the text colour. Tapping a bar picks that day:
 * its colour moves over to the new bar and [onPick] is told.
 */
class BarChart(
    context: Context, private val values: List<Int>, private val labels: List<String>, private var selected: Int,
    rise: Boolean = false, private val onPick: ((Int) -> Unit)? = null,
) : View(context) {
    private val bar = Paint(Paint.ANTI_ALIAS_FLAG)
    private var previous = -1
    /** 0 to 1 as the colour moves from [previous] to [selected]. */
    private var shift = 1f
    private var shifting: ValueAnimator? = null
    private val mix = android.animation.ArgbEvaluator()

    init {
        if (onPick != null) {
            isClickable = true
            contentDescription = "Screen time this week. Tap a day to see it."
        }
    }

    private fun barAt(x: Float): Int {
        val n = values.size.coerceAtLeast(1)
        val gap = context.dpf(8f)
        val bw = (width - gap * (n - 1)) / n
        return (x / (bw + gap)).toInt().coerceIn(0, n - 1)
    }

    @android.annotation.SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val pick = onPick ?: return super.onTouchEvent(e)
        if (e.action == MotionEvent.ACTION_UP) {
            val i = barAt(e.x)
            if (i != selected) {
                previous = selected
                selected = i
                shifting?.cancel()
                if (Motion.reduced(context)) { shift = 1f; invalidate() }
                else shifting = ValueAnimator.ofFloat(0f, 1f).apply {
                    duration = 220
                    interpolator = Motion.easeOut
                    addUpdateListener { shift = it.animatedValue as Float; invalidate() }
                    start()
                }
                performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK)
                pick(i)
            }
            performClick()
        }
        return true
    }

    override fun performClick(): Boolean = super.performClick()
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = context.dpf(11f); color = context.col(R.color.muted); textAlign = Paint.Align.CENTER }
    private val tint = context.col(R.color.ink)
    private val other = context.col(R.color.gray3)
    /** When the bars started rising (the first frame drawn), or -1 once they're up or if they don't rise. */
    private var risingSince = if (rise && !Motion.reduced(context)) 0L else -1L

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), context.dp(130))

    override fun onDraw(canvas: Canvas) {
        val n = values.size.coerceAtLeast(1)
        val gap = context.dpf(8f)
        val bw = (width - gap * (n - 1)) / n
        val top = context.dpf(6f)
        val bottom = height - context.dpf(20f)
        val max = maxOf(60, values.maxOrNull() ?: 0).toFloat()
        val now = android.os.SystemClock.uptimeMillis()
        if (risingSince == 0L) risingSince = now
        var rising = false
        values.forEachIndexed { i, v ->
            val x = i * (bw + gap)
            // Each bar 40 ms after the one before, over 650 ms, fast at first and settling.
            val grown = if (risingSince < 0) 1f else {
                val t = ((now - risingSince - 120 - 40 * i) / 650f).coerceIn(0f, 1f)
                if (t < 1f) rising = true
                Motion.decelerate.getInterpolation(t)
            }
            val h = maxOf(context.dpf(2f), (bottom - top) * v / max * grown)
            bar.color = when (i) {
                selected -> mix.evaluate(shift, other, tint) as Int
                previous -> mix.evaluate(shift, tint, other) as Int
                else -> other
            }
            val r = minOf(context.dpf(6f), bw / 2, h / 2)
            canvas.drawRoundRect(x, bottom - h, x + bw, bottom, r, r, bar)
            canvas.drawText(labels.getOrElse(i) { "" }, x + bw / 2, height - context.dpf(4f), text)
        }
        if (rising) postInvalidateOnAnimation() else risingSince = -1L
    }
}

/** Six boxes for a linking code, typed with the number keyboard. */
class CodeBoxes(context: Context, onComplete: (String) -> Unit) : FrameLayout(context) {
    val input = EditText(context).apply {
        inputType = InputType.TYPE_CLASS_NUMBER
        filters = arrayOf(android.text.InputFilter.LengthFilter(6))
        alpha = 0.01f
        isCursorVisible = false
        background = null
        contentDescription = "Linking code"
    }
    private val boxes = List(6) {
        TextView(context).apply {
            gravity = Gravity.CENTER; textSize = 28f; typeface = Fonts.semibold; setTextColor(context.col(R.color.ink))
            background = context.chip(12f)
        }
    }

    init {
        val row = LinearLayout(context).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
        boxes.forEachIndexed { i, b -> row.addView(b, LinearLayout.LayoutParams(context.dp(46), context.dp(58)).apply { if (i > 0) marginStart = context.dp(if (i == 3) 16 else 8) }) }
        addView(input, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, context.dp(58)))
        addView(row, LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, context.dp(58)))
        row.setOnClickListener { focus() }
        input.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
            override fun afterTextChanged(s: android.text.Editable?) {
                val t = s?.toString().orEmpty()
                boxes.forEachIndexed { i, b -> b.text = t.getOrNull(i)?.toString() ?: "" }
                if (t.length == 6) onComplete(t)
            }
        })
    }

    fun focus() {
        input.requestFocus()
        context.getSystemService(android.view.inputmethod.InputMethodManager::class.java).showSoftInput(input, 0)
    }

    fun clear() = input.setText("")

    override fun onInterceptTouchEvent(ev: MotionEvent?): Boolean {
        if (ev?.action == MotionEvent.ACTION_UP) focus()
        return false
    }
}

// ---- the navigation stack ------------------------------------------------------------------------------

/**
 * An activity whose pages move like an iOS navigation stack: a new page slides in from the right over the
 * old one, which drifts left and dims; Back does the reverse. System Back does what the page's Back button
 * does (Android 13+ uses a callback for it).
 */
/** Light, dark or the phone's setting, as chosen in Settings (light unless changed). */
object Appearance {
    /** The night-mode bits to force, or null to follow the phone. */
    fun night(ctx: Context): Int? = when (com.kindkeys.app.data.Prefs(ctx).theme) {
        "dark" -> android.content.res.Configuration.UI_MODE_NIGHT_YES
        "system" -> null
        else -> android.content.res.Configuration.UI_MODE_NIGHT_NO
    }
}

abstract class IosActivity : Activity() {
    enum class Move { PUSH, POP, NONE, TAB }

    private var back: (() -> Unit)? = null
    private var callback: android.window.OnBackInvokedCallback? = null
    private var host: FrameLayout? = null
    private var current: View? = null
    private var currentTitle: String? = null
    private var hinted = Move.NONE
    private var hintedAt = 0L
    private val running = ArrayList<android.animation.Animator>()
    /** The page sliding in on a push, while it moves. */
    private var slidingIn: View? = null

    // Every screen takes the chosen theme: its colours, status bar and dialogs come from the night resources or not.
    override fun attachBaseContext(base: Context) {
        super.attachBaseContext(base)
        val night = Appearance.night(base) ?: return
        applyOverrideConfiguration(android.content.res.Configuration().apply {
            uiMode = (base.resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_TYPE_MASK) or night
        })
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        Fonts.load(this)
        super.onCreate(savedInstanceState)
    }

    /** Says how the next page should arrive: set by buttons, rows and Back just before they change the page. */
    fun hint(m: Move) { hinted = m; hintedAt = android.os.SystemClock.uptimeMillis() }

    fun show(root: View, title: String?) {
        val h = host ?: FrameLayout(this).also { host = it; setContentView(it) }
        val old = current
        // A loading page still sliding in whose content has arrived: the content takes its place in the
        // slide, which carries on, rather than the slide being cut short.
        val sliding = slidingIn
        if (old != null && old === sliding && old.tag == Page.LOADING) {
            root.translationX = old.translationX
            root.elevation = old.elevation
            h.addView(root, h.indexOfChild(old), match())
            h.removeView(old)
            slidingIn = root
            current = root; currentTitle = title
            hinted = Move.NONE
            return
        }
        running.toList().forEach { it.end() }
        val fresh = android.os.SystemClock.uptimeMillis() - hintedAt < 2500
        val hint = if (fresh) hinted else null
        hinted = Move.NONE
        // A page redrawn in place keeps its title; untitled pages (setup screens) are always new ones.
        val sameTitle = title != null && title == currentTitle
        current = root; currentTitle = title
        val reduce = Motion.reduced(this)
        when {
            // The first page: Android's own window animation brings the screen in, so nothing more here.
            old == null -> h.addView(root, match())
            // What a loading page was waiting for: it fades in over the spinner.
            !reduce && old.tag == Page.LOADING && hint != Move.PUSH && hint != Move.POP -> fade(h, old, root)
            reduce -> { h.removeView(old); h.addView(root, match()) }
            // Another tab: the tab bar stays put (its pill slides over) and the new page fades up under it.
            hint == Move.TAB -> tab(h, old, root)
            // The same page drawn again, say a switch that shows more rows: a quick crossfade eases in what changed.
            hint == Move.NONE || (sameTitle && hint != Move.POP) -> fade(h, old, root, 160)
            hint == Move.PUSH -> slide(h, old, root, push = true)
            hint == Move.POP -> slide(h, old, root, push = false)
            else -> fade(h, old, root)
        }
    }

    private fun match() = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

    private fun slide(h: FrameLayout, old: View, new: View, push: Boolean) {
        val w = h.width.toFloat().takeIf { it > 0 } ?: resources.displayMetrics.widthPixels.toFloat()
        val dim = View(this).apply { setBackgroundColor(Color.BLACK); alpha = if (push) 0f else 0.1f }
        if (push) {
            h.addView(dim, match()); h.addView(new, match())
        } else {
            h.addView(new, 0, match()); h.addView(dim, 1, match())
        }
        val top = if (push) new else old
        top.elevation = dpf(12f)
        if (push) slidingIn = new
        val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = Motion.PUSH_MS
            interpolator = Motion.push
            addUpdateListener {
                val t = it.animatedValue as Float
                if (push) {
                    // The page coming in may have been swapped for its loaded content on the way (see show).
                    val incoming = slidingIn ?: new
                    incoming.translationX = w * (1 - t); old.translationX = -0.3f * w * t; dim.alpha = 0.1f * t
                } else {
                    old.translationX = w * t; new.translationX = -0.3f * w * (1 - t); dim.alpha = 0.1f * (1 - t)
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) {
                    running.remove(a)
                    h.removeView(old); h.removeView(dim)
                    val arrived = if (push) slidingIn ?: new else new
                    arrived.translationX = 0f; arrived.elevation = 0f
                    if (push) slidingIn = null
                }
            })
        }
        old.isEnabled = false
        running.add(anim)
        anim.start()
    }

    private fun fade(h: FrameLayout, old: View, new: View, ms: Long = 220) {
        new.alpha = 0f
        h.addView(new, match())
        val anim = android.animation.ObjectAnimator.ofFloat(new, View.ALPHA, 0f, 1f).apply {
            duration = ms
            interpolator = Motion.easeOut
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { running.remove(a); h.removeView(old); new.alpha = 1f }
            })
        }
        running.add(anim)
        anim.start()
    }

    /**
     * Another tab, as Material's "fade through": the tab you're leaving fades out quickly, then the new one fades
     * in as it grows to full size. Each page has its own tab bar in the same place, so the bar stays put and
     * its pill slides over.
     */
    private fun tab(h: FrameLayout, old: View, new: View) {
        val body = new.findViewWithTag<View>(Page.BODY)
        if (body == null) { h.addView(new, match()); h.removeView(old); return }
        // The new page is clear until the old one has gone, so the old one can be seen fading out under it.
        val pageColour = new.background
        new.background = null
        h.setBackgroundColor(col(R.color.bg))
        h.addView(new, match())
        body.alpha = 0f
        body.pivotX = h.width / 2f; body.pivotY = 0f
        body.scaleX = 0.96f; body.scaleY = 0.96f
        val out = android.animation.ObjectAnimator.ofFloat(old, View.ALPHA, 1f, 0f).apply {
            duration = 100
            interpolator = Motion.easeInOut
        }
        val into = android.animation.ObjectAnimator.ofPropertyValuesHolder(body,
            android.animation.PropertyValuesHolder.ofFloat(View.ALPHA, 0f, 1f),
            android.animation.PropertyValuesHolder.ofFloat(View.SCALE_X, 0.96f, 1f),
            android.animation.PropertyValuesHolder.ofFloat(View.SCALE_Y, 0.96f, 1f)).apply {
            startDelay = 90
            duration = 230
            interpolator = Motion.decelerate
        }
        val both = android.animation.AnimatorSet().apply {
            playTogether(out, into)
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) {
                    running.remove(a)
                    h.removeView(old); old.alpha = 1f
                    new.background = pageColour
                    body.alpha = 1f; body.scaleX = 1f; body.scaleY = 1f
                }
            })
        }
        running.add(both)
        both.start()
    }

    /**
     * Swaps this screen for another, crossfading as iOS does when an app replaces its whole view; [animate]
     * false when the app has only just opened (the launch has its own animation).
     */
    fun replaceWith(intent: android.content.Intent, animate: Boolean = true) {
        startActivity(intent)
        finish()
        @Suppress("DEPRECATION")
        if (animate) overridePendingTransition(R.anim.ios_fade_in, R.anim.ios_fade_out) else overridePendingTransition(0, 0)
    }

    fun setBack(action: (() -> Unit)?) {
        back = action
        if (Build.VERSION.SDK_INT >= 33) {
            callback?.let { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
            callback = null
            if (action != null) {
                val cb = android.window.OnBackInvokedCallback { hint(Move.POP); back?.invoke() }
                onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, cb)
                callback = cb
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        val b = back
        if (b != null) { hint(Move.POP); b() } else @Suppress("DEPRECATION") super.onBackPressed()
    }
}
