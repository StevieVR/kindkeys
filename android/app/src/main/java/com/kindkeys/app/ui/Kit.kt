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

// An iOS-style toolkit for plain Android views: inset grouped lists, large titles, a glass navigation bar,
// a floating tab bar, iOS switches, capsule buttons, alerts and menus, and outline symbols like SF Symbols.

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
        "Can't reach the ReThink server. Check that this phone is online, and the server under Server Settings."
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

/** Outline symbols on a 24×24 grid (Lucide's, see Icons.kt), in the spirit of SF Symbols. */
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

/** A Settings-style icon like iOS 26's "Clear" icons: a white symbol on a grey glass tile. */
fun Context.iconBox(name: String, size: Int = 30) = FrameLayout(this).apply {
    val radius = dpf(size * 0.24f)
    background = android.graphics.drawable.LayerDrawable(arrayOf(
        GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(col(R.color.tile_top), col(R.color.tile_bottom))).apply { cornerRadius = radius },
        // A thin light edge, brighter at the top, for the glass.
        GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, intArrayOf(Color.TRANSPARENT, Color.TRANSPARENT)).apply {
            cornerRadius = radius; setStroke(maxOf(1, dp(1) / 2), 0x55FFFFFF)
        },
    ))
    addView(ImageView(context).apply { setImageDrawable(Glyph(name, Color.WHITE, 2f)) }, FrameLayout.LayoutParams(dp(size - 12), dp(size - 12), Gravity.CENTER))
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

// ---- the iOS switch ------------------------------------------------------------------------------

class IosSwitch(context: Context) : View(context) {
    var checked = false
        private set
    var onChange: ((Boolean) -> Unit)? = null
    private var pos = 0f
    private val track = Paint(Paint.ANTI_ALIAS_FLAG)
    private val knob = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; setShadowLayer(context.dpf(2.5f), 0f, context.dpf(1.5f), 0x33000000) }
    private val on = context.col(R.color.switch_on)
    private val off = context.col(R.color.fill)

    init {
        setLayerType(LAYER_TYPE_SOFTWARE, null) // for the knob's shadow
        isClickable = true
        contentDescription = "Switch"
        setOnClickListener { set(!checked, animate = true, notify = true) }
    }

    fun set(value: Boolean, animate: Boolean = false, notify: Boolean = false) {
        if (value == checked && (pos == if (value) 1f else 0f)) return
        checked = value
        isActivated = value
        stateDescription(value)
        if (animate) ValueAnimator.ofFloat(pos, if (value) 1f else 0f).apply {
            duration = 220
            addUpdateListener { pos = it.animatedValue as Float; invalidate() }
            start()
        } else { pos = if (value) 1f else 0f; invalidate() }
        if (notify) onChange?.invoke(value)
    }

    private fun stateDescription(v: Boolean) { if (Build.VERSION.SDK_INT >= 30) stateDescription = if (v) "On" else "Off" }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(51), context.dp(31))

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
        val pad = context.dpf(2f)
        val r = h / 2 - pad
        val x = pad + r + (w - 2 * pad - 2 * r) * pos
        canvas.drawCircle(x, h / 2, r, knob)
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
}

/** iOS 26's capsule buttons: [prominent] is filled with the tint, otherwise a grey glass capsule. */
fun Context.capsule(label: String, prominent: Boolean = true, destructive: Boolean = false, small: Boolean = false, onClick: (TextView) -> Unit) =
    TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        typeface = Fonts.semibold
        textSize = if (small) 15f else 17f
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        val fill = when { destructive && prominent -> col(R.color.danger); prominent -> col(R.color.accent); else -> col(R.color.fill) }
        setTextColor(when { destructive && prominent -> Color.WHITE; prominent -> col(R.color.accent_ink); destructive -> col(R.color.danger); else -> col(R.color.ink) })
        background = GradientDrawable().apply { cornerRadius = dpf(999f); setColor(fill) }
        pressEffect()
        setPadding(dp(if (small) 14 else 20), dp(if (small) 6 else 14), dp(if (small) 14 else 20), dp(if (small) 6 else 14))
        minHeight = dp(if (small) 32 else 52)
        isClickable = true
        setOnClickListener {
            if (!isEnabled) return@setOnClickListener
            (context as? IosActivity)?.hint(IosActivity.Move.PUSH)
            onClick(this)
        }
    }

/** iOS 26's Liquid Glass for small floating controls: a frosted capsule with a fine light edge. */
fun Context.glassPill(): Drawable = GradientDrawable().apply {
    cornerRadius = dpf(999f)
    setColor(col(R.color.glass_button))
    setStroke(maxOf(1, dp(1) / 2), col(R.color.glass_edge))
}

fun View.enabled(on: Boolean) { isEnabled = on; alpha = if (on) 1f else 0.4f }

/** iOS's touch on a button: it shrinks a little and dims while held, and springs back when let go. */
fun View.pressEffect(scale: Float = 0.96f) {
    setOnTouchListener { v, e ->
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> v.animate().scaleX(scale).scaleY(scale).alpha(if (v.isEnabled) 0.75f else v.alpha)
                .setDuration(110).setInterpolator(Motion.easeOut).start()
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> v.animate().scaleX(1f).scaleY(1f).alpha(if (v.isEnabled) 1f else 0.4f)
                .setDuration(320).setInterpolator(android.view.animation.OvershootInterpolator(2.2f)).start()
        }
        false
    }
}

/** iOS's timing curves. */
object Motion {
    /** UIKit's navigation push and sheet curve. */
    val push = android.view.animation.PathInterpolator(0.32f, 0.72f, 0f, 1f)
    val easeOut = android.view.animation.PathInterpolator(0.25f, 0.1f, 0.25f, 1f)
    const val PUSH_MS = 440L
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
    private val scroll = ScrollView(ctx).apply { isFillViewport = true; clipToPadding = false }
    val content = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
    private val bar = FrameLayout(ctx)
    private val smallTitle = TextView(ctx)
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

        // The bar: clear at the top; once the page scrolls under it, iOS 26's scroll edge effect, the page
        // fading out under the bar rather than a hard line.
        val bgc = ctx.col(R.color.bg)
        bar.background = GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
            intArrayOf(bgc, bgc, (bgc and 0xFFFFFF) or (0xD8 shl 24), bgc and 0xFFFFFF)).apply { alpha = 0 }
        smallTitle.apply {
            text = title ?: ""
            typeface = Fonts.semibold; textSize = 17f; setTextColor(ctx.col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            alpha = if (large) 0f else 1f
            gravity = Gravity.CENTER
        }
        bar.addView(smallTitle, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight, Gravity.TOP).apply { marginStart = ctx.dp(90); marginEnd = ctx.dp(90) })
        if (back != null) {
            // iOS 26: a round glass button with just the chevron.
            val b = FrameLayout(ctx).apply {
                background = ctx.glassPill()
                addView(ctx.glyphView("chevron.left", ctx.col(R.color.ink), 22, 2.2f), FrameLayout.LayoutParams(ctx.dp(22), ctx.dp(22), Gravity.CENTER))
                isClickable = true; contentDescription = "Back"
                elevation = ctx.dpf(2f)
                pressEffect(0.92f)
                setOnClickListener { (activity as? IosActivity)?.hint(IosActivity.Move.POP); back() }
            }
            bar.addView(b, FrameLayout.LayoutParams(ctx.dp(44), ctx.dp(44), Gravity.TOP or Gravity.START).apply { marginStart = ctx.dp(16); topMargin = ctx.dp(2) })
        }
        if (action != null) {
            bar.addView(TextView(ctx).apply {
                text = action.first; textSize = 17f; typeface = Fonts.semibold; setTextColor(ctx.col(R.color.ink))
                gravity = Gravity.CENTER; setPadding(ctx.dp(16), 0, ctx.dp(16), 0); isClickable = true
                background = ctx.glassPill()
                elevation = ctx.dpf(2f)
                pressEffect(0.94f)
                setOnClickListener { action.second() }
            }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ctx.dp(44), Gravity.TOP or Gravity.END).apply { marginEnd = ctx.dp(16); topMargin = ctx.dp(2) })
        }
        root.addView(bar, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight))

        if (large && title != null) {
            largeTitle = text(title, 34f, weight = 700, top = 4, bottom = 10).apply { letterSpacing = 0.01f; setPadding(ctx.dp(4), 0, 0, 0) }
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
            bar.layoutParams = (bar.layoutParams as FrameLayout.LayoutParams).apply { height = top + barHeight + ctx.dp(14) }
            bar.setPadding(left, top, right, 0)
            val tabSpace = if (tabs != null) ctx.dp(96) else ctx.dp(32)
            content.setPadding(left + ctx.dp(16), top + barHeight, right + ctx.dp(16), bottom + tabSpace)
            tabs?.view?.let { v -> v.layoutParams = (v.layoutParams as FrameLayout.LayoutParams).apply { bottomMargin = bottom + ctx.dp(10) } }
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
        val glass = (y / ctx.dpf(12f)).coerceIn(0f, 1f)
        bar.background.alpha = (glass * 255).toInt()
        (largeTitle ?: titleAnchor)?.let { smallTitle.alpha = ((y - it.bottom + barHeight + ctx.dp(8)) / ctx.dpf(16f)).coerceIn(0f, 1f) }
    }

    fun scrollTo(y: Int) = scroll.post { scroll.scrollTo(0, y) }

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

    /** A big centred symbol, title and text, like the top of an iOS setup screen. */
    fun hero(symbol: String?, title: String, body: String?, tint: Int = R.color.accent) {
        if (symbol != null) {
            val glyph = ctx.glyphView(symbol, ctx.col(tint), 64, 1.4f)
            val box = FrameLayout(ctx).apply { addView(glyph, FrameLayout.LayoutParams(ctx.dp(64), ctx.dp(64), Gravity.CENTER)) }
            // The symbol bounces once as the page appears, like SF Symbols' bounce effect.
            glyph.scaleX = 0.6f; glyph.scaleY = 0.6f
            glyph.animate().scaleX(1f).scaleY(1f).setStartDelay(120).setDuration(520)
                .setInterpolator(android.view.animation.OvershootInterpolator(2.4f)).start()
            content.addView(box, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ctx.dp(96)).apply { topMargin = ctx.dp(8) })
        }
        text(title, 28f, weight = 700, center = true, bottom = 8)
        if (body != null) text(body, 17f, R.color.muted, center = true, bottom = 24).apply { setPadding(ctx.dp(8), 0, ctx.dp(8), 0) }
    }

    fun section(header: String? = null, footer: CharSequence? = null, build: Section.() -> Unit = {}): Section {
        if (header != null) text(header.uppercase(), 13f, R.color.muted, bottom = 7).apply { setPadding(ctx.dp(16), 0, ctx.dp(16), 0); letterSpacing = 0.02f }
        val list = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply { cornerRadius = ctx.dpf(12f); setColor(ctx.col(R.color.card)) }
            clipToOutline = true
        }
        content.addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(if (footer != null) 7 else 32) })
        val s = Section(ctx, list)
        s.build()
        if (footer != null) text(footer, 13f, R.color.muted, bottom = 32).apply { setPadding(ctx.dp(16), 0, ctx.dp(16), 0) }
        return s
    }
}

/** One inset grouped list. */
class Section(private val ctx: Context, val list: LinearLayout) {
    private var count = 0

    private fun addRow(v: View, inset: Int) {
        if (count++ > 0) {
            list.addView(View(ctx).apply { setBackgroundColor(ctx.col(R.color.line)) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, ctx.dp(1) / 2)).apply { marginStart = inset })
        }
        list.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    private fun base(icon: View?): LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = ctx.dp(48)
        setPadding(ctx.dp(16), ctx.dp(8), ctx.dp(16), ctx.dp(8))
        icon?.let { addView(it); (it.layoutParams as LinearLayout.LayoutParams).marginEnd = ctx.dp(14) }
    }

    private fun insetFor(icon: View?) = if (icon != null) ctx.dp(16 + 30 + 14) else ctx.dp(16)

    fun icon(name: String) = ctx.iconBox(name)

    /** A row with a title, an optional value on the right, a subtitle and a chevron. */
    fun row(
        title: CharSequence, value: CharSequence? = null, sub: CharSequence? = null, icon: View? = null, chevron: Boolean = false,
        titleColor: Int = R.color.ink, bold: Boolean = false, onClick: (() -> Unit)? = null,
    ): LinearLayout {
        val r = base(icon)
        val texts = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(ctx).apply {
            text = title; textSize = 17f; setTextColor(ctx.col(titleColor)); typeface = if (bold) Fonts.semibold else Fonts.regular
        }
        texts.addView(t)
        if (sub != null) texts.addView(TextView(ctx).apply { text = sub; textSize = 15f; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(1), 0, 0) })
        // A gap between the words and whatever is on the right (a value, a switch, a button).
        r.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = ctx.dp(10) })
        if (value != null) r.addView(TextView(ctx).apply {
            text = value; textSize = 17f; setTextColor(ctx.col(R.color.muted)); gravity = Gravity.END; maxLines = 1
        })
        if (chevron) r.addView(ctx.glyphView("chevron.right", ctx.col(R.color.faint), 18, 2.2f).apply {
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

    fun toggle(title: CharSequence, on: Boolean, icon: View? = null, sub: CharSequence? = null, onChange: (Boolean) -> Unit): IosSwitch {
        val r = row(title, sub = sub, icon = icon)
        val s = IosSwitch(ctx).apply { set(on); this.onChange = onChange; contentDescription = title.toString() }
        r.addView(s)
        return s
    }

    /** A tinted text row, like "Add Child" or a red "Delete Account". */
    fun action(title: String, destructive: Boolean = false, icon: View? = null, onClick: () -> Unit) =
        row(title, titleColor = if (destructive) R.color.danger else R.color.accent, icon = icon, onClick = onClick)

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
            textSize = 17f; setTextColor(ctx.col(R.color.muted))
        }
        r.addView(value)
        r.addView(ctx.glyphView("chevron.updown", ctx.col(R.color.faint), 16, 2.2f).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = ctx.dp(4) })
        return r
    }

    fun field(hint: String, value: String = "", type: Int = InputType.TYPE_CLASS_TEXT, icon: View? = null, label: String? = null): EditText {
        val r = base(icon)
        if (label != null) r.addView(TextView(ctx).apply { text = label; textSize = 17f; setTextColor(ctx.col(R.color.ink)); minWidth = ctx.dp(110) })
        val e = EditText(ctx).apply {
            this.hint = hint
            setText(value)
            inputType = type
            textSize = 17f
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
        val wrap = FrameLayout(ctx).apply { if (pad) setPadding(ctx.dp(16), ctx.dp(12), ctx.dp(16), ctx.dp(12)); addView(v) }
        addRow(wrap, ctx.dp(16))
        return wrap
    }
}

// ---- tab bar -------------------------------------------------------------------------------------------

/** iOS 26's floating glass tab bar. */
class TabBar(ctx: Context, tabs: List<Triple<String, String, String>>, selected: String, onSelect: (String) -> Unit) {
    val view = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL
        setPadding(ctx.dp(5), ctx.dp(5), ctx.dp(5), ctx.dp(5))
        background = ctx.glassPill()
        elevation = ctx.dpf(10f)
        for ((id, label, glyph) in tabs) {
            val on = id == selected
            val tint = ctx.col(if (on) R.color.accent else R.color.ink)
            addView(LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(ctx.dp(22), ctx.dp(6), ctx.dp(22), ctx.dp(5))
                if (on) background = GradientDrawable().apply { cornerRadius = ctx.dpf(999f); setColor(ctx.col(R.color.fill)) }
                addView(ctx.glyphView(glyph, tint, 24, 1.8f))
                // Its own width: a full-width label in a wrap-content column would be cut to the icon's width.
                addView(TextView(ctx).apply { text = label; textSize = 10.5f; typeface = Fonts.semibold; setTextColor(tint); gravity = Gravity.CENTER; maxLines = 1 },
                    LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))
                isClickable = true
                contentDescription = label
                setOnClickListener { if (!on) { (ctx as? IosActivity)?.hint(IosActivity.Move.NONE); onSelect(id) } }
            })
        }
    }
}

/** The iOS activity indicator: eight spokes, the darkest one going round. */
class Spinner(ctx: Context, private val size: Int = 30) : View(ctx) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND; color = ctx.col(R.color.muted) }
    private var step = 0
    private val tick = object : Runnable {
        override fun run() { step = (step + 1) % 8; invalidate(); postDelayed(this, 110) }
    }

    init { contentDescription = "Loading" }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(size), context.dp(size))
    override fun onAttachedToWindow() { super.onAttachedToWindow(); postDelayed(tick, 110) }
    override fun onDetachedFromWindow() { removeCallbacks(tick); super.onDetachedFromWindow() }

    override fun onDraw(canvas: Canvas) {
        val r = minOf(width, height) / 2f
        paint.strokeWidth = r * 0.2f
        for (i in 0 until 8) {
            val age = (step - i + 8) % 8 // 0 = the newest, darkest spoke
            paint.alpha = (255 * (1f - age * 0.1f)).toInt()
            canvas.save()
            canvas.rotate(i * 45f, width / 2f, height / 2f)
            canvas.drawLine(width / 2f, height / 2f - r * 0.48f, width / 2f, height / 2f - r * 0.9f, paint)
            canvas.restore()
        }
    }
}

// ---- alerts and menus ------------------------------------------------------------------------------------

class AlertButton(val label: String, val style: Int = DEFAULT, val onClick: () -> Unit = {}) {
    companion object { const val DEFAULT = 0; const val CANCEL = 1; const val DESTRUCTIVE = 2 }
}

private fun Activity.sheet(bottom: Boolean): Dialog = Dialog(this).apply {
    requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
    window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
    window?.setDimAmount(0.3f)
    // An alert fades in while its card settles (below); an action sheet slides up from the bottom.
    window?.setWindowAnimations(if (bottom) android.R.style.Animation_InputMethod else android.R.style.Animation_Toast)
    if (bottom) window?.setGravity(Gravity.BOTTOM)
}

/** iOS's alert arrival: the card starts a little large and settles to its size as it fades in. */
private fun View.popIn() {
    alpha = 0f; scaleX = 1.12f; scaleY = 1.12f
    animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(380).setInterpolator(Motion.push).start()
}

/**
 * An iOS 26 alert: a rounded card with the title and message on the left, optional fields, and capsule
 * buttons side by side (two) or stacked. The first ordinary button is the prominent one.
 */
fun Activity.iosAlert(title: String, message: String? = null, buttons: List<AlertButton>, fields: List<EditText> = emptyList()): Dialog {
    val d = sheet(bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(32f); setColor(col(R.color.card)) }
        setPadding(dp(22), dp(22), dp(22), dp(18))
    }
    card.addView(TextView(this).apply { text = title; textSize = 17f; typeface = Fonts.semibold; setTextColor(col(R.color.ink)) })
    if (message != null) card.addView(TextView(this).apply {
        text = message; textSize = 15f; setTextColor(col(R.color.ink)); setPadding(0, dp(6), 0, 0); setLineSpacing(0f, 1.15f)
    })
    for (f in fields) {
        f.background = GradientDrawable().apply { cornerRadius = dpf(12f); setColor(col(R.color.fill)) }
        f.setPadding(dp(12), dp(10), dp(12), dp(10)); f.textSize = 17f
        card.addView(f, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(14) })
    }
    val side = buttons.size == 2
    val row = LinearLayout(this).apply { orientation = if (side) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL }
    val prominent = buttons.indexOfFirst { it.style == AlertButton.DEFAULT }
    buttons.forEachIndexed { i, b ->
        val main = i == prominent
        row.addView(TextView(this).apply {
            text = b.label; textSize = 17f; gravity = Gravity.CENTER; maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            typeface = Fonts.semibold
            setTextColor(col(when { b.style == AlertButton.DESTRUCTIVE -> R.color.danger; main -> R.color.accent_ink; else -> R.color.ink }))
            background = GradientDrawable().apply { cornerRadius = dpf(999f); setColor(col(if (main) R.color.accent else R.color.fill)) }
            setPadding(dp(12), 0, dp(12), 0)
            isClickable = true
            pressEffect()
            setOnClickListener { d.dismiss(); b.onClick() }
        }, (if (side) LinearLayout.LayoutParams(0, dp(48), 1f) else LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48))).apply {
            if (i > 0) { if (side) marginStart = dp(10) else topMargin = dp(8) }
        })
    }
    card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(20) })
    val width = minOf(dp(320), resources.displayMetrics.widthPixels - dp(56))
    d.setContentView(card, ViewGroup.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT))
    d.show()
    card.popIn()
    fields.firstOrNull()?.requestFocus()
    return d
}

/** An iOS action sheet: the choices in a rounded glass group, with Cancel underneath, sliding up. */
fun Activity.iosMenu(title: String?, options: List<String>, selected: Int = -1, destructive: Set<Int> = emptySet(), onPick: (Int) -> Unit) {
    val d = sheet(bottom = true)
    val wrap = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, dp(10), dp(10)) }
    val group = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(26f); setColor(col(R.color.card)) }
        clipToOutline = true
    }
    if (title != null) group.addView(TextView(this).apply {
        text = title; textSize = 13f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.muted)); setPadding(dp(16), dp(14), dp(16), dp(12))
    })
    val scroll = ScrollView(this)
    val items = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    options.forEachIndexed { i, label ->
        if (i > 0 || title != null) items.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, maxOf(1, dp(1) / 2)))
        items.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
            minimumHeight = dp(56)
            addView(TextView(this@iosMenu).apply {
                text = label; textSize = 19f; gravity = Gravity.CENTER
                setTextColor(col(if (i in destructive) R.color.danger else R.color.ink))
                if (i == selected) typeface = Fonts.semibold
            })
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
        text = "Cancel"; textSize = 19f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.ink))
        background = GradientDrawable().apply { cornerRadius = dpf(26f); setColor(col(R.color.card)) }
        minHeight = dp(56); isClickable = true
        pressEffect(0.98f)
        setOnClickListener { d.dismiss() }
    }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56)).apply { topMargin = dp(8) })
    val maxH = (resources.displayMetrics.heightPixels * 0.8).toInt()
    d.setContentView(wrap)
    d.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    wrap.post { if (wrap.height > maxH) d.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, maxH) }
    d.show()
}

/**
 * iOS's pull-down menu for a choice in a list: a glass card that springs out from the row, with a tick
 * beside the chosen option. Tapping outside closes it.
 */
fun Activity.iosPullDown(anchor: View, options: List<String>, selected: Int, onPick: (Int) -> Unit) {
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(22f); setColor(col(R.color.glass_button)); setStroke(maxOf(1, dp(1) / 2), col(R.color.line)) }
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
    wrap.setOnClickListener { popup.dismiss() }
    options.forEachIndexed { i, label ->
        card.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(44)
            setPadding(dp(14), 0, dp(16), 0)
            val tick = FrameLayout(context)
            if (i == selected) tick.addView(glyphView("checkmark", col(R.color.ink), 17, 2.4f), FrameLayout.LayoutParams(dp(17), dp(17), Gravity.CENTER))
            addView(tick, LinearLayout.LayoutParams(dp(20), dp(20)).apply { marginEnd = dp(8) })
            addView(TextView(context).apply { text = label; textSize = 17f; setTextColor(col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END },
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            background = pressable(Color.TRANSPARENT, col(R.color.fill), 0f)
            isClickable = true
            contentDescription = label
            setOnClickListener { popup.dismiss(); onPick(i) }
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
    card.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(340).setInterpolator(android.view.animation.OvershootInterpolator(0.9f)).start()
}

/** Choosing a time, with wheels like iOS. */
fun Activity.iosTimePicker(title: String, minute: Int, onPick: (Int) -> Unit) {
    val hours = NumberPicker(this).apply { minValue = 0; maxValue = 23; value = minute / 60; setFormatter { "%02d".format(it) } }
    val mins = NumberPicker(this).apply { minValue = 0; maxValue = 11; value = (minute % 60) / 5; displayedValues = Array(12) { "%02d".format(it * 5) } }
    val wheels = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
        addView(hours); addView(TextView(this@iosTimePicker).apply { text = ":"; textSize = 22f; setPadding(dp(8), 0, dp(8), 0) }); addView(mins)
    }
    val d = sheet(bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_HORIZONTAL
        background = GradientDrawable().apply { cornerRadius = dpf(16f); setColor(col(R.color.card)) }
        setPadding(dp(16), dp(18), dp(16), dp(10))
        addView(TextView(this@iosTimePicker).apply { text = title; textSize = 17f; typeface = Fonts.semibold; setTextColor(col(R.color.ink)) })
        addView(wheels)
        addView(capsule("Done") { d.dismiss(); onPick(hours.value * 60 + mins.value * 5) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(8) })
    }
    d.setContentView(card, ViewGroup.LayoutParams(dp(300), ViewGroup.LayoutParams.WRAP_CONTENT))
    d.show()
}

// ---- a week of screen time ---------------------------------------------------------------------------------

class BarChart(context: Context, private val values: List<Int>, private val labels: List<String>, private val today: Int) : View(context) {
    private val bar = Paint(Paint.ANTI_ALIAS_FLAG)
    private val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = context.dpf(11f); color = context.col(R.color.muted); textAlign = Paint.Align.CENTER }
    private val tint = context.col(R.color.accent)

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), context.dp(130))

    override fun onDraw(canvas: Canvas) {
        val n = values.size.coerceAtLeast(1)
        val gap = context.dpf(8f)
        val bw = (width - gap * (n - 1)) / n
        val top = context.dpf(6f)
        val bottom = height - context.dpf(20f)
        val max = maxOf(60, values.maxOrNull() ?: 0).toFloat()
        values.forEachIndexed { i, v ->
            val x = i * (bw + gap)
            val h = maxOf(context.dpf(2f), (bottom - top) * v / max)
            bar.color = tint
            bar.alpha = if (i == today) 255 else 90
            canvas.drawRoundRect(x, bottom - h, x + bw, bottom, context.dpf(4f), context.dpf(4f), bar)
            canvas.drawText(labels.getOrElse(i) { "" }, x + bw / 2, height - context.dpf(4f), text)
        }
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
            background = GradientDrawable().apply { cornerRadius = context.dpf(10f); setColor(context.col(R.color.card)) }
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
abstract class IosActivity : Activity() {
    enum class Move { PUSH, POP, NONE }

    private var back: (() -> Unit)? = null
    private var callback: android.window.OnBackInvokedCallback? = null
    private var host: FrameLayout? = null
    private var current: View? = null
    private var currentTitle: String? = null
    private var hinted = Move.NONE
    private var hintedAt = 0L
    private val running = ArrayList<android.animation.Animator>()

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        Fonts.load(this)
        super.onCreate(savedInstanceState)
    }

    /** Says how the next page should arrive: set by buttons, rows and Back just before they change the page. */
    fun hint(m: Move) { hinted = m; hintedAt = android.os.SystemClock.uptimeMillis() }

    fun show(root: View, title: String?) {
        running.toList().forEach { it.end() }
        val h = host ?: FrameLayout(this).also { host = it; setContentView(it) }
        val old = current
        val fresh = android.os.SystemClock.uptimeMillis() - hintedAt < 2500
        val hint = if (fresh) hinted else null
        hinted = Move.NONE
        // A page redrawn in place keeps its title; untitled pages (setup screens) are always new ones.
        val sameTitle = title != null && title == currentTitle
        current = root; currentTitle = title
        val reduce = android.provider.Settings.Global.getFloat(contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        when {
            old == null -> { h.addView(root, match()); if (!reduce) settle(root) }
            reduce || hint == Move.NONE || (sameTitle && hint != Move.POP) -> { h.removeView(old); h.addView(root, match()) }
            hint == Move.PUSH -> slide(h, old, root, push = true)
            hint == Move.POP -> slide(h, old, root, push = false)
            else -> fade(h, old, root)
        }
    }

    private fun match() = FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)

    /** The first page of a screen: its content rises a little into place as it fades in. */
    private fun settle(root: View) {
        root.alpha = 0f
        root.translationY = dpf(14f)
        root.animate().alpha(1f).translationY(0f).setDuration(420).setInterpolator(Motion.push).start()
    }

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
        val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = Motion.PUSH_MS
            interpolator = Motion.push
            addUpdateListener {
                val t = it.animatedValue as Float
                if (push) {
                    new.translationX = w * (1 - t); old.translationX = -0.3f * w * t; dim.alpha = 0.1f * t
                } else {
                    old.translationX = w * t; new.translationX = -0.3f * w * (1 - t); dim.alpha = 0.1f * (1 - t)
                }
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) {
                    running.remove(a)
                    h.removeView(old); h.removeView(dim)
                    new.translationX = 0f; new.elevation = 0f
                }
            })
        }
        old.isEnabled = false
        running.add(anim)
        anim.start()
    }

    private fun fade(h: FrameLayout, old: View, new: View) {
        new.alpha = 0f
        h.addView(new, match())
        val anim = android.animation.ObjectAnimator.ofFloat(new, View.ALPHA, 0f, 1f).apply {
            duration = 220
            interpolator = Motion.easeOut
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { running.remove(a); h.removeView(old); new.alpha = 1f }
            })
        }
        running.add(anim)
        anim.start()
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
