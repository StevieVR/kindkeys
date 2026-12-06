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
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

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

object Fonts {
    fun weight(w: Int): Typeface = if (Build.VERSION.SDK_INT >= 28) Typeface.create(Typeface.DEFAULT, w, false)
    else if (w >= 600) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
    val regular get() = weight(400)
    val medium get() = weight(500)
    val semibold get() = weight(600)
    val bold get() = weight(700)
}

/** iOS colours for a child's avatar, named like the server's. */
fun avatarColor(name: String?) = when (name) {
    "purple" -> 0xFFAF52DE; "pink" -> 0xFFFF2D55; "red" -> 0xFFFF3B30; "orange" -> 0xFFFF9500
    "yellow" -> 0xFFFFCC00; "green" -> 0xFF34C759; "teal" -> 0xFF30B0C7; "indigo" -> 0xFF5856D6
    else -> 0xFF007AFF
}.toInt()

// ---- symbols ---------------------------------------------------------------------------------------

/** Outline symbols drawn on a 24×24 grid, in the style of SF Symbols. */
class Glyph(private val name: String, private var color: Int, private val stroke: Float = 1.7f) : Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND
    }
    private val shapes = SHAPES[name] ?: SHAPES["circle"]!!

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
        private fun p(d: String, fill: Boolean = false) = Shape(parse(d), fill)
        private fun o(cx: Float, cy: Float, r: Float, fill: Boolean = false) = Shape(Path().apply { addCircle(cx, cy, r, Path.Direction.CW) }, fill)
        private fun r(l: Float, t: Float, rt: Float, b: Float, rad: Float) = Shape(Path().apply { addRoundRect(RectF(l, t, rt, b), rad, rad, Path.Direction.CW) })
        private fun dot(x: Float, y: Float) = o(x, y, 0.6f, fill = true)

        private fun gear(): List<Shape> {
            val path = Path()
            val n = 32
            for (j in 0..n) {
                val a = Math.toRadians(j * 360.0 / n - 5.6).toFloat()
                val rr = if ((j / 2) % 2 == 0) 9.6f else 7.4f
                val x = 12 + rr * cos(a); val y = 12 + rr * sin(a)
                if (j == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            path.close()
            return listOf(Shape(path), o(12f, 12f, 3f))
        }

        val SHAPES: Map<String, List<Shape>> by lazy {
            mapOf(
                "circle" to listOf(o(12f, 12f, 8f)),
                "chevron.right" to listOf(p("M9.5,5.5 L16,12 L9.5,18.5")),
                "chevron.left" to listOf(p("M15,4.5 L7.5,12 L15,19.5")),
                "chevron.updown" to listOf(p("M8,9.5 L12,5.5 L16,9.5"), p("M8,14.5 L12,18.5 L16,14.5")),
                "person.2" to listOf(o(9f, 8f, 3.4f), p("M3,19.5 C3,15.6 5.6,13.3 9,13.3 C12.4,13.3 15,15.6 15,19.5"),
                    o(16.8f, 9.2f, 2.6f), p("M16,13.6 C18.9,13.6 21,15.4 21,18.6")),
                "person" to listOf(o(12f, 8f, 3.6f), p("M5,20 C5,16.1 8,13.8 12,13.8 C16,13.8 19,16.1 19,20")),
                "bell" to listOf(p("M6,16.5 L6,11 C6,7.7 8.7,5 12,5 C15.3,5 18,7.7 18,11 L18,16.5 L19.6,18 L4.4,18 Z"),
                    p("M9.8,20.2 C10.3,21.1 11.1,21.6 12,21.6 C12.9,21.6 13.7,21.1 14.2,20.2"), p("M12,3 L12,5")),
                "gear" to gear(),
                "exclamationmark.triangle" to listOf(p("M10.4,4.6 C11.1,3.4 12.9,3.4 13.6,4.6 L21.2,17.8 C21.9,19 21,20.5 19.6,20.5 L4.4,20.5 C3,20.5 2.1,19 2.8,17.8 Z"),
                    p("M12,9.3 L12,13.8"), o(12f, 17f, 0.55f, fill = true)),
                "heart" to listOf(p("M12,20.3 C12,20.3 3.3,14.8 3.3,8.9 C3.3,6.1 5.4,4.2 7.9,4.2 C9.7,4.2 11.2,5.2 12,6.8 C12.8,5.2 14.3,4.2 16.1,4.2 C18.6,4.2 20.7,6.1 20.7,8.9 C20.7,14.8 12,20.3 12,20.3 Z")),
                "hourglass" to listOf(p("M6.5,3.5 L17.5,3.5"), p("M6.5,20.5 L17.5,20.5"),
                    p("M7.6,3.5 C7.6,8 11.2,9.9 12,12 C12.8,9.9 16.4,8 16.4,3.5"), p("M7.6,20.5 C7.6,16 11.2,14.1 12,12 C12.8,14.1 16.4,16 16.4,20.5")),
                "moon" to listOf(p("M20,14.6 C18.9,15.1 17.7,15.3 16.5,15.3 C12,15.3 8.7,12 8.7,7.5 C8.7,6.3 8.9,5.1 9.4,4 C6.2,5.3 4,8.4 4,12 C4,16.4 7.6,20 12,20 C15.6,20 18.7,17.7 20,14.6 Z")),
                "book" to listOf(p("M3.8,5.2 C6.4,4.2 9.4,4.3 12,5.8 C14.6,4.3 17.6,4.2 20.2,5.2 L20.2,19 C17.6,18 14.6,18.1 12,19.6 C9.4,18.1 6.4,18 3.8,19 Z"), p("M12,5.8 L12,19.6")),
                "square.grid" to listOf(r(4f, 4f, 10.6f, 10.6f, 2.2f), r(13.4f, 4f, 20f, 10.6f, 2.2f), r(4f, 13.4f, 10.6f, 20f, 2.2f), r(13.4f, 13.4f, 20f, 20f, 2.2f)),
                "globe" to listOf(o(12f, 12f, 8.6f), Shape(Path().apply { addOval(RectF(8.2f, 3.4f, 15.8f, 20.6f), Path.Direction.CW) }),
                    p("M3.6,12 L20.4,12"), p("M5,7.8 C9.5,9 14.5,9 19,7.8"), p("M5,16.2 C9.5,15 14.5,15 19,16.2")),
                "keyboard" to listOf(r(2.5f, 6f, 21.5f, 18f, 2.5f), dot(6.5f, 9.6f), dot(9.5f, 9.6f), dot(12.5f, 9.6f), dot(15.5f, 9.6f), dot(18f, 9.6f),
                    dot(7.5f, 12f), dot(10.5f, 12f), dot(13.5f, 12f), dot(16.5f, 12f), p("M8.5,14.8 L15.5,14.8")),
                "location" to listOf(p("M20,4 L4.5,10.9 L11.1,12.9 L13.1,19.5 Z")),
                "iphone" to listOf(r(6.8f, 2.5f, 17.2f, 21.5f, 2.6f), p("M10.6,5 L13.4,5")),
                "lock" to listOf(r(5.8f, 10.5f, 18.2f, 20.5f, 2.2f), p("M8.5,10.5 L8.5,8 C8.5,5.9 10,4.4 12,4.4 C14,4.4 15.5,5.9 15.5,8 L15.5,10.5")),
                "speaker.wave" to listOf(p("M4,9.4 L7.6,9.4 L12,5.6 L12,18.4 L7.6,14.6 L4,14.6 Z"), p("M15.1,9.2 C16.1,10.6 16.1,13.4 15.1,14.8"), p("M17.6,6.8 C19.9,9.4 19.9,14.6 17.6,17.2")),
                "checkmark" to listOf(p("M5,12.6 L9.8,17.4 L19,7")),
                "plus" to listOf(p("M12,5 L12,19"), p("M5,12 L19,12")),
                "bubble" to listOf(p("M6.2,4.5 L17.8,4.5 C19.1,4.5 20,5.4 20,6.7 L20,13.8 C20,15.1 19.1,16 17.8,16 L10.5,16 L6.5,19.6 L6.5,16 L6.2,16 C4.9,16 4,15.1 4,13.8 L4,6.7 C4,5.4 4.9,4.5 6.2,4.5 Z")),
                "qrcode" to listOf(r(4f, 4f, 10f, 10f, 1.2f), r(14f, 4f, 20f, 10f, 1.2f), r(4f, 14f, 10f, 20f, 1.2f),
                    p("M14,14 L16.5,14"), p("M19.5,14 L20,14"), p("M14,17 L14,20"), p("M17,17 L20,17"), p("M17,20 L20,20")),
                "clock" to listOf(o(12f, 12f, 8.6f), p("M12,7.2 L12,12 L15.2,14")),
                "trash" to listOf(p("M4.8,6.8 L19.2,6.8"), p("M9.2,6.8 L9.2,4.6 L14.8,4.6 L14.8,6.8"), p("M6.6,6.8 L7.6,20 L16.4,20 L17.4,6.8")),
                "xmark" to listOf(p("M6.5,6.5 L17.5,17.5"), p("M17.5,6.5 L6.5,17.5")),
                "key" to listOf(o(8f, 15.5f, 3.6f), p("M10.6,13 L19.2,4.4"), p("M16.2,7.4 L18.6,9.8")),
                "envelope" to listOf(r(3.5f, 6f, 20.5f, 18f, 2.2f), p("M4.2,7.2 L12,13 L19.8,7.2")),
                "shield" to listOf(p("M12,3 L19.5,6 L19.5,11.2 C19.5,15.6 16.4,19.1 12,21 C7.6,19.1 4.5,15.6 4.5,11.2 L4.5,6 Z")),
                "server" to listOf(r(4f, 4.4f, 20f, 10.6f, 2.2f), r(4f, 13.4f, 20f, 19.6f, 2.2f), dot(7.6f, 7.5f), dot(7.6f, 16.5f)),
                "camera" to listOf(p("M5.5,7.4 L8.4,7.4 L9.9,5 L14.1,5 L15.6,7.4 L18.5,7.4 C19.9,7.4 21,8.5 21,9.9 L21,17 C21,18.4 19.9,19.5 18.5,19.5 L5.5,19.5 C4.1,19.5 3,18.4 3,17 L3,9.9 C3,8.5 4.1,7.4 5.5,7.4 Z"), o(12f, 13.2f, 3.4f)),
                "number" to listOf(p("M9.5,4.5 L7.5,19.5"), p("M16.5,4.5 L14.5,19.5"), p("M5,9 L19.5,9"), p("M4.5,15 L19,15")),
                "hand" to listOf(p("M8,12 L8,6.2 C8,5.4 8.6,4.8 9.4,4.8 C10.2,4.8 10.8,5.4 10.8,6.2 L10.8,11 L10.8,4.6 C10.8,3.8 11.4,3.2 12.2,3.2 C13,3.2 13.6,3.8 13.6,4.6 L13.6,11 L13.6,5.8 C13.6,5 14.2,4.4 15,4.4 C15.8,4.4 16.4,5 16.4,5.8 L16.4,12 L16.4,8.4 C16.4,7.6 17,7 17.8,7 C18.6,7 19.2,7.6 19.2,8.4 L19.2,14.5 C19.2,18.3 16.4,21 12.8,21 C10.3,21 8.6,19.8 7.4,17.8 L4.9,13.4 C4.5,12.7 4.7,11.8 5.4,11.4 C6.1,11 6.9,11.2 7.4,11.8 Z")),
                "battery" to listOf(r(2.8f, 7.5f, 19f, 16.5f, 2.4f), p("M21,10.5 L21,13.5")),
            )
        }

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

/** A white symbol on a coloured rounded square, like the icons in iOS Settings. */
fun Context.iconBox(name: String, color: Int, size: Int = 30) = FrameLayout(this).apply {
    background = GradientDrawable().apply { cornerRadius = dpf(size * 0.23f); setColor(color) }
    addView(ImageView(context).apply { setImageDrawable(Glyph(name, Color.WHITE, 2f)) }, FrameLayout.LayoutParams(dp(size - 11), dp(size - 11), Gravity.CENTER))
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

fun Context.avatar(name: String?, color: String?, size: Int = 44) = TextView(this).apply {
    text = (name ?: "?").take(1).uppercase()
    gravity = Gravity.CENTER
    setTextColor(Color.WHITE)
    typeface = Fonts.semibold
    textSize = size * 0.42f
    val c = avatarColor(color)
    background = object : Drawable() {
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        override fun draw(canvas: Canvas) {
            // Always a circle, even if the view ends up taller or wider than it is meant to be.
            val b = bounds
            val r = minOf(b.width(), b.height()) / 2f
            paint.shader = LinearGradient(0f, b.exactCenterY() - r, 0f, b.exactCenterY() + r, lighten(c), c, Shader.TileMode.CLAMP)
            canvas.drawCircle(b.exactCenterX(), b.exactCenterY(), r, paint)
        }
        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(colorFilter: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity() = PixelFormat.TRANSLUCENT
    }
    includeFontPadding = false
    minWidth = dp(size)
    minHeight = dp(size)
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

private fun lighten(c: Int) = Color.rgb(Color.red(c) + (255 - Color.red(c)) / 3, Color.green(c) + (255 - Color.green(c)) / 3, Color.blue(c) + (255 - Color.blue(c)) / 3)

// ---- the iOS switch ------------------------------------------------------------------------------

class IosSwitch(context: Context) : View(context) {
    var checked = false
        private set
    var onChange: ((Boolean) -> Unit)? = null
    private var pos = 0f
    private val track = Paint(Paint.ANTI_ALIAS_FLAG)
    private val knob = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; setShadowLayer(context.dpf(2.5f), 0f, context.dpf(1.5f), 0x33000000) }
    private val on = context.col(R.color.green)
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
        setTextColor(when { prominent -> Color.WHITE; destructive -> col(R.color.danger); else -> col(R.color.ink) })
        background = RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), GradientDrawable().apply { cornerRadius = dpf(999f); setColor(fill) }, null)
        setPadding(dp(if (small) 14 else 20), dp(if (small) 6 else 14), dp(if (small) 14 else 20), dp(if (small) 6 else 14))
        minHeight = dp(if (small) 32 else 52)
        isClickable = true
        setOnClickListener { if (isEnabled) onClick(this) }
    }

fun View.enabled(on: Boolean) { isEnabled = on; alpha = if (on) 1f else 0.4f }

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
    val root = FrameLayout(ctx)
    private val scroll = ScrollView(ctx).apply { isFillViewport = true; clipToPadding = false }
    val content = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
    private val bar = FrameLayout(ctx)
    private val barLine = View(ctx)
    private val smallTitle = TextView(ctx)
    private var largeTitle: TextView? = null
    private var topInset = 0
    private val barHeight = ctx.dp(48)

    init {
        if (Build.VERSION.SDK_INT >= 30) activity.window.setDecorFitsSystemWindows(false)
        else @Suppress("DEPRECATION") {
            activity.window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        scroll.addView(content, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(scroll, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // The bar: transparent at the top, glass once the page scrolls under it.
        bar.background = ColorDrawable(ctx.col(R.color.glass)).apply { alpha = 0 }
        barLine.setBackgroundColor(ctx.col(R.color.line)); barLine.alpha = 0f
        bar.addView(barLine, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1, Gravity.BOTTOM))
        smallTitle.apply {
            text = title ?: ""
            typeface = Fonts.semibold; textSize = 17f; setTextColor(ctx.col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            alpha = if (large) 0f else 1f
            gravity = Gravity.CENTER
        }
        bar.addView(smallTitle, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight, Gravity.BOTTOM).apply { marginStart = ctx.dp(90); marginEnd = ctx.dp(90) })
        if (back != null) {
            val b = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
                setPadding(ctx.dp(6), 0, ctx.dp(12), 0)
                addView(ctx.glyphView("chevron.left", ctx.col(R.color.accent), 24, 2.4f))
                addView(TextView(ctx).apply { text = "Back"; textSize = 17f; setTextColor(ctx.col(R.color.accent)) })
                isClickable = true; contentDescription = "Back"
                background = RippleDrawable(ColorStateList.valueOf(0x22000000), null, ColorDrawable(Color.WHITE))
                setOnClickListener { back() }
            }
            bar.addView(b, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, barHeight, Gravity.BOTTOM or Gravity.START))
        }
        if (action != null) {
            bar.addView(TextView(ctx).apply {
                text = action.first; textSize = 17f; typeface = Fonts.semibold; setTextColor(ctx.col(R.color.accent))
                gravity = Gravity.CENTER; setPadding(ctx.dp(16), 0, ctx.dp(16), 0); isClickable = true
                setOnClickListener { action.second() }
            }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, barHeight, Gravity.BOTTOM or Gravity.END))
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
            bar.layoutParams = (bar.layoutParams as FrameLayout.LayoutParams).apply { height = top + barHeight }
            bar.setPadding(left, top, right, 0)
            val tabSpace = if (tabs != null) ctx.dp(96) else ctx.dp(32)
            content.setPadding(left + ctx.dp(16), top + barHeight, right + ctx.dp(16), bottom + tabSpace)
            tabs?.view?.let { v -> v.layoutParams = (v.layoutParams as FrameLayout.LayoutParams).apply { bottomMargin = bottom + ctx.dp(10) } }
            insets
        }
        (activity as? IosActivity)?.setBack(back)
        activity.setContentView(root)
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
        barLine.alpha = glass
        largeTitle?.let { smallTitle.alpha = ((y - it.bottom + barHeight + ctx.dp(8)) / ctx.dpf(16f)).coerceIn(0f, 1f) }
    }

    fun scrollTo(y: Int) = scroll.post { scroll.scrollTo(0, y) }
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
            val box = FrameLayout(ctx).apply {
                addView(ctx.glyphView(symbol, ctx.col(tint), 64, 1.4f), FrameLayout.LayoutParams(ctx.dp(64), ctx.dp(64), Gravity.CENTER))
            }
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

    fun icon(name: String, color: Int) = ctx.iconBox(name, ctx.col(color))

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
            r.setOnClickListener { onClick() }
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
            (ctx as Activity).iosMenu(title, options.map { it.first }, options.indexOfFirst { it.second == current }) { i ->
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
        background = GradientDrawable().apply { cornerRadius = ctx.dpf(999f); setColor(ctx.col(R.color.glass)); setStroke(maxOf(1, ctx.dp(1) / 2), ctx.col(R.color.line)) }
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
                setOnClickListener { if (!on) onSelect(id) }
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
    if (bottom) window?.setGravity(Gravity.BOTTOM)
}

/** An iOS alert: centred, title, message, optional fields, buttons side by side (two) or stacked. */
fun Activity.iosAlert(title: String, message: String? = null, buttons: List<AlertButton>, fields: List<EditText> = emptyList()): Dialog {
    val d = sheet(bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(16f); setColor(col(R.color.card)) }
        clipToOutline = true
    }
    val top = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(18), dp(20), dp(18), dp(18)) }
    top.addView(TextView(this).apply { text = title; textSize = 17f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.ink)) })
    if (message != null) top.addView(TextView(this).apply { text = message; textSize = 13.5f; gravity = Gravity.CENTER; setTextColor(col(R.color.ink)); setPadding(0, dp(4), 0, 0); setLineSpacing(0f, 1.1f) })
    for (f in fields) {
        f.background = GradientDrawable().apply { cornerRadius = dpf(8f); setColor(col(R.color.bg)); setStroke(1, col(R.color.line)) }
        f.setPadding(dp(10), dp(8), dp(10), dp(8)); f.textSize = 15f
        top.addView(f, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(12) })
    }
    card.addView(top)
    val side = buttons.size == 2
    val row = LinearLayout(this).apply { orientation = if (side) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL }
    buttons.forEachIndexed { i, b ->
        if (!side) row.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))
        if (side && i == 1) row.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(1, ViewGroup.LayoutParams.MATCH_PARENT))
        row.addView(TextView(this).apply {
            text = b.label; textSize = 17f; gravity = Gravity.CENTER
            typeface = if (b.style == AlertButton.CANCEL) Fonts.semibold else Fonts.regular
            setTextColor(col(if (b.style == AlertButton.DESTRUCTIVE) R.color.danger else R.color.accent))
            minHeight = dp(46)
            background = pressable(Color.TRANSPARENT, col(R.color.card_pressed), 0f)
            isClickable = true
            setOnClickListener { d.dismiss(); b.onClick() }
        }, if (side) LinearLayout.LayoutParams(0, dp(46), 1f) else LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(46)))
    }
    if (side) card.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))
    card.addView(row)
    d.setContentView(card, ViewGroup.LayoutParams(dp(290), ViewGroup.LayoutParams.WRAP_CONTENT))
    d.show()
    fields.firstOrNull()?.requestFocus()
    return d
}

/** An iOS action sheet: the choices in a rounded group, with Cancel underneath. */
fun Activity.iosMenu(title: String?, options: List<String>, selected: Int = -1, destructive: Set<Int> = emptySet(), onPick: (Int) -> Unit) {
    val d = sheet(bottom = true)
    val wrap = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(10), 0, dp(10), dp(10)) }
    val group = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadius = dpf(14f); setColor(col(R.color.card)) }
        clipToOutline = true
    }
    if (title != null) group.addView(TextView(this).apply {
        text = title; textSize = 13f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.muted)); setPadding(dp(16), dp(14), dp(16), dp(12))
    })
    val scroll = ScrollView(this)
    val items = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    options.forEachIndexed { i, label ->
        if (i > 0 || title != null) items.addView(View(this).apply { setBackgroundColor(col(R.color.line)) }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 1))
        items.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER
            minimumHeight = dp(56)
            addView(TextView(this@iosMenu).apply {
                text = label; textSize = 19f; gravity = Gravity.CENTER
                setTextColor(col(if (i in destructive) R.color.danger else R.color.accent))
                if (i == selected) typeface = Fonts.semibold
            })
            if (i == selected) addView(glyphView("checkmark", col(R.color.accent), 18, 2.4f).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = dp(8) })
            background = pressable(Color.TRANSPARENT, col(R.color.card_pressed), 0f)
            isClickable = true
            setOnClickListener { d.dismiss(); onPick(i) }
        })
    }
    scroll.addView(items)
    group.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    wrap.addView(group, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
    wrap.addView(TextView(this).apply {
        text = "Cancel"; textSize = 19f; typeface = Fonts.semibold; gravity = Gravity.CENTER; setTextColor(col(R.color.accent))
        background = GradientDrawable().apply { cornerRadius = dpf(14f); setColor(col(R.color.card)) }
        minHeight = dp(56); isClickable = true
        setOnClickListener { d.dismiss() }
    }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(56)).apply { topMargin = dp(8) })
    val maxH = (resources.displayMetrics.heightPixels * 0.8).toInt()
    d.setContentView(wrap)
    d.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    wrap.post { if (wrap.height > maxH) d.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, maxH) }
    d.show()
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

// ---- the back gesture ----------------------------------------------------------------------------------

/** An activity whose system Back does what the page's Back button does (Android 13+ uses a callback for it). */
abstract class IosActivity : Activity() {
    private var back: (() -> Unit)? = null
    private var callback: android.window.OnBackInvokedCallback? = null

    fun setBack(action: (() -> Unit)?) {
        back = action
        if (Build.VERSION.SDK_INT >= 33) {
            callback?.let { onBackInvokedDispatcher.unregisterOnBackInvokedCallback(it) }
            callback = null
            if (action != null) {
                val cb = android.window.OnBackInvokedCallback { back?.invoke() }
                onBackInvokedDispatcher.registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, cb)
                callback = cb
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        val b = back
        if (b != null) b() else @Suppress("DEPRECATION") super.onBackPressed()
    }
}
