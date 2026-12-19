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

// ReThink's toolkit for plain Android views, following Google's Material Design 3 in ReThink's black and white:
// a large title that the top app bar takes over as you scroll, rows as rounded pieces in groups (as in Android's
// own Settings), a navigation bar, Material switches, pill buttons, dialogs, bottom sheets and menus, and
// Google's Material Symbols. (The iPhone app is the one that looks like Apple's own.)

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

/** The phone's own typeface (Roboto, or the maker's), in the weights Material uses. */
object Fonts {
    private val cache = HashMap<Int, Typeface>()

    fun weight(w: Int): Typeface = cache.getOrPut(w) {
        if (Build.VERSION.SDK_INT >= 28) Typeface.create(Typeface.DEFAULT, w, false)
        else Typeface.create(if (w >= 500) "sans-serif-medium" else "sans-serif", if (w >= 700) Typeface.BOLD else Typeface.NORMAL)
    }
    val regular get() = weight(400)
    val medium get() = weight(500)
    val semibold get() = weight(600)
    val bold get() = weight(700)
}

// ---- symbols ---------------------------------------------------------------------------------------

/**
 * One of Google's Material Symbols (Outlined, res/drawable/ms_*.xml), by ReThink's name for it, in [color];
 * [filled] for the chosen tab in the navigation bar, which Material shows filled.
 */
class Glyph(ctx: Context, name: String, private var color: Int, filled: Boolean = false) : Drawable() {
    private val icon: Drawable = ctx.getDrawable(resource(name, filled))!!.mutate().apply { setTint(color) }

    override fun draw(canvas: Canvas) {
        val b = bounds
        val s = min(b.width(), b.height())
        icon.setBounds(b.centerX() - s / 2, b.centerY() - s / 2, b.centerX() - s / 2 + s, b.centerY() - s / 2 + s)
        icon.draw(canvas)
    }

    fun tint(c: Int) { color = c; icon.setTint(c); invalidateSelf() }
    override fun setAlpha(alpha: Int) { icon.alpha = alpha }
    override fun setColorFilter(colorFilter: ColorFilter?) { icon.colorFilter = colorFilter }
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
    override fun getIntrinsicWidth() = icon.intrinsicWidth
    override fun getIntrinsicHeight() = icon.intrinsicHeight

    companion object {
        private val FILLED = mapOf(
            "person.2" to R.drawable.ms_group_fill1,
            "bell" to R.drawable.ms_notifications_fill1,
            "gear" to R.drawable.ms_settings_fill1,
            "map" to R.drawable.ms_map_fill1,
            "bookmark" to R.drawable.ms_bookmark_fill1,
        )
        private val OUTLINED = mapOf(
            "circle" to R.drawable.ms_circle,
            "chevron.right" to R.drawable.ms_chevron_right,
            "chevron.left" to R.drawable.ms_arrow_back,
            "chevron.updown" to R.drawable.ms_arrow_drop_down,
            "person.2" to R.drawable.ms_group,
            "person" to R.drawable.ms_person,
            "bell" to R.drawable.ms_notifications,
            "gear" to R.drawable.ms_settings,
            "exclamationmark.triangle" to R.drawable.ms_warning,
            "heart" to R.drawable.ms_favorite,
            "hourglass" to R.drawable.ms_hourglass_empty,
            "moon" to R.drawable.ms_bedtime,
            "quiet" to R.drawable.ms_do_not_disturb_on,
            "book" to R.drawable.ms_menu_book,
            "square.grid" to R.drawable.ms_apps,
            "globe" to R.drawable.ms_language,
            "keyboard" to R.drawable.ms_keyboard,
            "location" to R.drawable.ms_near_me,
            "iphone" to R.drawable.ms_smartphone,
            "laptopcomputer" to R.drawable.ms_computer,
            "lock" to R.drawable.ms_lock,
            "speaker.wave" to R.drawable.ms_volume_up,
            "checkmark" to R.drawable.ms_check,
            "plus" to R.drawable.ms_add,
            "minus" to R.drawable.ms_remove,
            "bubble" to R.drawable.ms_chat_bubble,
            "qrcode" to R.drawable.ms_qr_code_2,
            "clock" to R.drawable.ms_schedule,
            "trash" to R.drawable.ms_delete,
            "xmark" to R.drawable.ms_close,
            "calendar" to R.drawable.ms_calendar_today,
            "key" to R.drawable.ms_key,
            "envelope" to R.drawable.ms_mail,
            "shield" to R.drawable.ms_shield,
            "server" to R.drawable.ms_dns,
            "camera" to R.drawable.ms_photo_camera,
            "number" to R.drawable.ms_pin,
            "hand" to R.drawable.ms_back_hand,
            "battery" to R.drawable.ms_battery_full,
            "mappin" to R.drawable.ms_location_on,
            "graduationcap" to R.drawable.ms_school,
            "eye" to R.drawable.ms_visibility,
            "signout" to R.drawable.ms_logout,
            "checkmark.shield" to R.drawable.ms_verified_user,
            "checkmark.seal" to R.drawable.ms_verified,
            "magnifyingglass" to R.drawable.ms_search,
            "tray" to R.drawable.ms_inbox,
            "sos" to R.drawable.ms_sos,
            "shapes" to R.drawable.ms_category,
            "download" to R.drawable.ms_download,
            "doc.text" to R.drawable.ms_description,
            "house" to R.drawable.ms_home,
            "fingerprint" to R.drawable.ms_fingerprint,
            "backspace" to R.drawable.ms_backspace,
            "phone" to R.drawable.ms_call,
            "map" to R.drawable.ms_map,
            "bookmark" to R.drawable.ms_bookmark,
            "share" to R.drawable.ms_share,
            "hand.thumbsup" to R.drawable.ms_thumb_up,
            "hand.thumbsdown" to R.drawable.ms_thumb_down,
            "checkmark.all" to R.drawable.ms_done_all,
            "arrow.updown" to R.drawable.ms_swap_vert,
            "fork.knife" to R.drawable.ms_restaurant,
            "eye.slash" to R.drawable.ms_visibility_off,
            "photo" to R.drawable.ms_image,
            "bolt" to R.drawable.ms_bolt,
            "bubble.warning" to R.drawable.ms_chat_error,
            "person.slash" to R.drawable.ms_person_off,
            "pill" to R.drawable.ms_pill,
            "clock.arrow" to R.drawable.ms_history,
            "timeline" to R.drawable.ms_timeline,
            "play.rectangle" to R.drawable.ms_smart_display,
            "calendar.clock" to R.drawable.ms_date_range,
            "car" to R.drawable.ms_directions_car,
            "music.note" to R.drawable.ms_music_note,
            "star" to R.drawable.ms_star,
            "figure.run" to R.drawable.ms_directions_run,
            "nosign" to R.drawable.ms_block,
            "safari" to R.drawable.ms_explore,
        )

        fun resource(name: String, filled: Boolean = false) =
            (if (filled) FILLED[name] else null) ?: OUTLINED[name] ?: R.drawable.ms_circle
    }
}

/** The request code for choosing a picture (IosActivity.pickPhoto). */
private const val PICK_PHOTO = 41

fun Context.glyphView(name: String, color: Int, size: Int = 24) = ImageView(this).apply {
    setImageDrawable(Glyph(context, name, color))
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

/** A row's leading icon, as in Android's Settings: the symbol on its own, in the quieter text colour. */
fun Context.iconBox(name: String, size: Int = 24) = FrameLayout(this).apply {
    addView(ImageView(context).apply { setImageDrawable(Glyph(context, name, col(R.color.icon))) }, FrameLayout.LayoutParams(dp(size), dp(size), Gravity.CENTER))
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
    importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
}

/** A person's picture, as in Google's Contacts: their first letter on a soft grey circle (a person symbol without a name). */
/**
 * A person's picture: their profile picture ([photo], its id on the server; or [bitmap], one chosen but not
 * saved yet), otherwise the first letter of their name on a grey circle.
 */
fun Context.avatar(name: String?, size: Int = 40, photo: String? = null, bitmap: android.graphics.Bitmap? = null) = FrameLayout(this).apply {
    contentDescription = name
    // No picture: the same grey silhouette as on iPhone and the website.
    background = Silhouette()
    // The picture is cut to the circle.
    outlineProvider = android.view.ViewOutlineProvider.BACKGROUND
    clipToOutline = true
    val put = { b: android.graphics.Bitmap, fade: Boolean ->
        removeAllViews()
        val img = ImageView(context).apply {
            setImageBitmap(b); scaleType = ImageView.ScaleType.CENTER_CROP
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        addView(img, FrameLayout.LayoutParams(dp(size), dp(size), Gravity.CENTER)) // exactly the circle, whatever the picture's own size
        if (fade && !Motion.reduced(context)) { img.alpha = 0f; img.animate().alpha(1f).setDuration(220).start() }
    }
    when {
        bitmap != null -> put(bitmap, false)
        photo != null -> Photos.cached(photo)?.let { put(it, false) } ?: Photos.load(context, photo) { b -> if (b != null) put(b, true) }
    }
    minimumWidth = dp(size)
    minimumHeight = dp(size)
    layoutParams = LinearLayout.LayoutParams(dp(size), dp(size))
}

/**
 * Someone with no picture: a white head and shoulders on a grey circle that darkens downwards, drawn to the same
 * proportions as the iPhone app's and the website's (a 100-wide circle: head r 18 at 50,40; shoulders 35 × 31 at
 * 50,96).
 */
class Silhouette : android.graphics.drawable.Drawable() {
    private val paint = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG)
    private val white = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val clip = android.graphics.Path()

    override fun onBoundsChange(bounds: android.graphics.Rect) {
        paint.shader = android.graphics.LinearGradient(0f, bounds.top.toFloat(), 0f, bounds.bottom.toFloat(),
            0xFFA8A8AD.toInt(), 0xFF85858A.toInt(), android.graphics.Shader.TileMode.CLAMP)
        clip.reset()
        clip.addOval(android.graphics.RectF(bounds), android.graphics.Path.Direction.CW)
    }

    override fun draw(canvas: android.graphics.Canvas) {
        val b = bounds
        val u = b.width() / 100f
        canvas.save()
        canvas.clipPath(clip)
        canvas.drawOval(android.graphics.RectF(b), paint)
        canvas.drawCircle(b.left + 50 * u, b.top + 40 * u, 18 * u, white)
        canvas.drawOval(b.left + 15 * u, b.top + 65 * u, b.left + 85 * u, b.top + 127 * u, white)
        canvas.restore()
    }

    override fun getOutline(outline: android.graphics.Outline) = outline.setOval(bounds)
    override fun setAlpha(alpha: Int) { paint.alpha = alpha; white.alpha = alpha }
    override fun setColorFilter(colorFilter: android.graphics.ColorFilter?) { paint.colorFilter = colorFilter; white.colorFilter = colorFilter }
    @Deprecated("Deprecated in Java")
    override fun getOpacity() = android.graphics.PixelFormat.TRANSLUCENT
}

/**
 * Google's Material 3 text box (TextInputLayout), filled, in Material 3 Expressive's rounder shape, with the label
 * in it, which rises once the box is chosen or has something in it. A password box has the eye that shows or
 * hides what's typed. The box is the text field's parent: see [boxed].
 */
fun Context.outlinedField(label: String, type: Int = InputType.TYPE_CLASS_TEXT, value: String = ""): EditText {
    // Google's filled text box, in Material 3 Expressive's rounder shape: a soft fill rounded all round, no lines.
    // The label sits inside and moves up when it's used.
    val box = com.google.android.material.textfield.TextInputLayout(this, null, com.google.android.material.R.attr.textInputFilledStyle)
    box.hint = label
    val r = dp(16).toFloat()
    box.setBoxCornerRadii(r, r, r, r)
    box.boxBackgroundColor = col(R.color.field)
    box.boxStrokeWidth = 0
    box.boxStrokeWidthFocused = 0
    // Made in the box's own context, so it takes the box's style (no underline of its own).
    val e = com.google.android.material.textfield.TextInputEditText(box.context).apply {
        inputType = type
        typeface = Fonts.regular // after inputType: a password box would otherwise be in a typewriter font
        if (value.isNotEmpty()) setText(value)
    }
    val variation = type and InputType.TYPE_MASK_VARIATION
    if ((type and InputType.TYPE_MASK_CLASS) == InputType.TYPE_CLASS_TEXT &&
        (variation == InputType.TYPE_TEXT_VARIATION_PASSWORD || variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD)) {
        box.endIconMode = com.google.android.material.textfield.TextInputLayout.END_ICON_PASSWORD_TOGGLE
    }
    box.addView(e, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    if (box.endIconMode == com.google.android.material.textfield.TextInputLayout.END_ICON_PASSWORD_TOGGLE) hidePasswordFromAccessibility(e)
    return e
}

/**
 * The box tells screen readers and other accessibility apps what's typed in it, a password too. Android's own
 * password boxes don't, while the password is hidden: nor does this one (they get dots, one for each letter).
 */
private fun hidePasswordFromAccessibility(e: EditText) {
    val inner = androidx.core.view.ViewCompat.getAccessibilityDelegate(e)
    fun hidden() = e.transformationMethod is android.text.method.PasswordTransformationMethod
    fun dots() = "\u2022".repeat(e.length())
    androidx.core.view.ViewCompat.setAccessibilityDelegate(e, object : androidx.core.view.AccessibilityDelegateCompat() {
        override fun onInitializeAccessibilityNodeInfo(host: View, info: androidx.core.view.accessibility.AccessibilityNodeInfoCompat) {
            if (inner != null) inner.onInitializeAccessibilityNodeInfo(host, info) else super.onInitializeAccessibilityNodeInfo(host, info)
            if (hidden()) { info.isPassword = true; info.text = if (e.length() > 0) dots() else null }
        }
        override fun onPopulateAccessibilityEvent(host: View, event: android.view.accessibility.AccessibilityEvent) {
            if (inner != null) inner.onPopulateAccessibilityEvent(host, event) else super.onPopulateAccessibilityEvent(host, event)
            if (hidden()) { event.isPassword = true; event.text.clear(); if (e.length() > 0) event.text.add(dots()) }
        }
        override fun onInitializeAccessibilityEvent(host: View, event: android.view.accessibility.AccessibilityEvent) {
            if (inner != null) inner.onInitializeAccessibilityEvent(host, event) else super.onInitializeAccessibilityEvent(host, event)
            if (hidden()) event.isPassword = true
        }
        override fun getAccessibilityNodeProvider(host: View) = inner?.getAccessibilityNodeProvider(host) ?: super.getAccessibilityNodeProvider(host)
    })
}

/** The outlined box a text field from [outlinedField] is in, with [helper] words under it if given. */
fun EditText.boxed(helper: String? = null): com.google.android.material.textfield.TextInputLayout {
    // (The box keeps the field in a frame of its own inside it.)
    val box = generateSequence(parent) { it.parent }.filterIsInstance<com.google.android.material.textfield.TextInputLayout>().firstOrNull()
        ?: com.google.android.material.textfield.TextInputLayout(context, null, com.google.android.material.R.attr.textInputOutlinedStyle)
            .also { it.hint = hint; hint = null; background = null; it.addView(this) }
    if (helper != null) box.helperText = helper
    return box
}

// ---- the switch ------------------------------------------------------------------------------------------

/**
 * Material 3's switch, in black and white and without a tick: a 52 × 32 track with an outline and a small
 * thumb when off; filled black (white in dark mode) with a bigger thumb when on. The thumb grows under a finger.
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
    private val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val thumb = Paint(Paint.ANTI_ALIAS_FLAG)
    private val on = context.col(R.color.switch_on)
    private val thumbOn = context.col(R.color.switch_thumb_on)
    private val off = context.col(R.color.switch_off)
    private val outline = context.col(R.color.outline)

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
            duration = Motion.SPATIAL_FAST_MS
            interpolator = Motion.spatialFast
            addUpdateListener { press = it.animatedValue as Float; invalidate() }
            start()
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(52), context.dp(32))

    override fun getAccessibilityClassName(): CharSequence = android.widget.Switch::class.java.name
    override fun onInitializeAccessibilityNodeInfo(info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.isCheckable = true
        info.isChecked = checked
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat(); val h = height.toFloat()
        val line = context.dpf(2f)
        track.color = blend(off, on, pos)
        canvas.drawRoundRect(0f, 0f, w, h, h / 2, h / 2, track)
        // The outline fades as the track fills.
        edge.strokeWidth = line
        edge.color = blend(outline, on, pos)
        canvas.drawRoundRect(line / 2, line / 2, w - line / 2, h - line / 2, h / 2, h / 2, edge)
        // 16 dp across when off, 24 when on, 28 under a finger; its centre 16 dp in from either end.
        val d = context.dpf(16f + 8f * pos) + (context.dpf(28f) - context.dpf(16f + 8f * pos)) * press
        val cx = h / 2 + (w - h) * pos
        thumb.color = blend(outline, thumbOn, pos)
        canvas.drawCircle(cx, h / 2, d / 2, thumb)
    }

    private fun blend(a: Int, b: Int, t: Float): Int {
        fun ch(s: Int) = ((a shr s and 0xFF) * (1 - t) + (b shr s and 0xFF) * t).toInt() shl s
        return ch(24) or ch(16) or ch(8) or ch(0)
    }
}

// ---- buttons ---------------------------------------------------------------------------------------

/** A rounded shape in [color] that ripples under a finger, as Material's surfaces do. [radii] are top-left, top-right, bottom-right, bottom-left. */
fun Context.ripple(color: Int, radius: Float, radii: FloatArray? = null): RippleDrawable {
    val shape = GradientDrawable().apply { if (radii != null) setRadii(radii) else cornerRadius = radius; setColor(color) }
    val mask = GradientDrawable().apply { if (radii != null) setRadii(radii) else cornerRadius = radius; setColor(Color.WHITE) }
    return RippleDrawable(ColorStateList.valueOf(col(R.color.ripple)), shape, mask)
}

private fun GradientDrawable.setRadii(r: FloatArray) { cornerRadii = floatArrayOf(r[0], r[0], r[1], r[1], r[2], r[2], r[3], r[3]) }

/**
 * Material 3 Expressive's buttons, round: [prominent] is filled (black, white in dark mode), otherwise a "tonal"
 * button, black words on a soft grey; [destructive] ones are red. Medium size (56 tall), or small (40) for [small].
 * Under a finger it squares up a little and springs back round when let go, as Expressive buttons do.
 */
fun Context.capsule(label: String, prominent: Boolean = true, destructive: Boolean = false, small: Boolean = false, onClick: (TextView) -> Unit) =
    TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        typeface = Fonts.medium
        textSize = if (small) 14f else 16f
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
        val fill = when { destructive && prominent -> col(R.color.danger); prominent -> col(R.color.accent); destructive -> col(R.color.danger_soft); else -> col(R.color.accent_soft) }
        setTextColor(when { destructive && prominent -> Color.WHITE; prominent -> col(R.color.accent_ink); destructive -> col(R.color.danger); else -> col(R.color.accent) })
        background = ripple(fill, dpf(100f))
        setPadding(dp(if (small) 16 else 24), 0, dp(if (small) 16 else 24), 0)
        minHeight = dp(if (small) 40 else 56)
        isClickable = true
        morphWhenPressed(dpf(if (small) 8f else 12f))
        setOnClickListener {
            if (!isEnabled) return@setOnClickListener
            (context as? IosActivity)?.hint(IosActivity.Move.PUSH)
            onClick(this)
        }
    }

/**
 * Material 3 Expressive's pressed shape: while a finger is on it, a round button's corners spring in to [pressed]
 * (8 dp for small buttons, 12 for medium), and back out to round when it lets go. The button's background is a
 * [ripple] whose shape and mask follow.
 */
@android.annotation.SuppressLint("ClickableViewAccessibility")
fun View.morphWhenPressed(pressed: Float) {
    var anim: ValueAnimator? = null
    var r = -1f
    fun shapes() = (background as? RippleDrawable)?.let { listOfNotNull(it.getDrawable(0) as? GradientDrawable, it.findDrawableByLayerId(android.R.id.mask) as? GradientDrawable) } ?: emptyList()
    fun to(target: Float) {
        val round = height / 2f
        val from = if (r < 0f) round else r
        anim?.cancel()
        if (Motion.reduced(context) || height == 0) { r = target; shapes().forEach { it.cornerRadius = r }; return }
        anim = ValueAnimator.ofFloat(from, target).apply {
            duration = Motion.SPATIAL_FAST_MS
            interpolator = Motion.spatialFast
            addUpdateListener { r = (it.animatedValue as Float).coerceIn(0f, round); shapes().forEach { s -> s.cornerRadius = r } }
            start()
        }
    }
    setOnTouchListener { _, e ->
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> if (isEnabled) to(pressed)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> to(height / 2f)
        }
        false
    }
}

/** A card's surface: its colour, rounded [radius], without an edge (Material sets cards apart by colour). */
fun Context.chip(radius: Float = 12f, color: Int = R.color.card): Drawable = GradientDrawable().apply {
    cornerRadius = dpf(radius)
    setColor(col(color))
}

fun View.enabled(on: Boolean) { isEnabled = on; alpha = if (on) 1f else 0.38f }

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

/** Timing curves: Material's, and a few springs. */
object Motion {
    /** Material 3's emphasized curves: things arriving, and things leaving. */
    val emphasizedIn = android.view.animation.PathInterpolator(0.05f, 0.7f, 0.1f, 1f)
    val emphasizedOut = android.view.animation.PathInterpolator(0.3f, 0f, 0.8f, 0.15f)
    /** Material's standard curve, for things that stay on screen. */
    val standard = android.view.animation.PathInterpolator(0.2f, 0f, 0f, 1f)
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

    /*
     * Material 3 Expressive's springs, as the curves and lengths Google gives for them (m3.material.io, motion
     * specs): "spatial" ones for things that move, grow or change shape, which overshoot a touch and settle, and
     * "effects" ones for fading and colour, which don't. Whole pages moving keep the emphasized curves above, as
     * Material's own page transitions still do.
     */
    val spatialFast = android.view.animation.PathInterpolator(0.42f, 1.67f, 0.21f, 0.90f)
    const val SPATIAL_FAST_MS = 350L
    val spatial = android.view.animation.PathInterpolator(0.38f, 1.21f, 0.22f, 1.00f)
    const val SPATIAL_MS = 500L
    val effectsFast = android.view.animation.PathInterpolator(0.31f, 0.94f, 0.34f, 1.00f)
    const val EFFECTS_FAST_MS = 150L
    val effects = android.view.animation.PathInterpolator(0.34f, 0.80f, 0.34f, 1.00f)
    const val EFFECTS_MS = 200L
    /** The calmer "standard" spatial spring, kept from going past its end: for a sheet, whose foot must stay on the bottom edge. */
    val spatialCalm = android.animation.TimeInterpolator { minOf(1f, calm.getInterpolation(it)) }
    private val calm = android.view.animation.PathInterpolator(0.27f, 1.06f, 0.18f, 1.00f)

    /** Fades [v] to [to] on the effects spring, apart from anything moving it. */
    fun fade(v: View, to: Float, ms: Long = EFFECTS_MS, then: (() -> Unit)? = null): android.animation.ObjectAnimator =
        android.animation.ObjectAnimator.ofFloat(v, View.ALPHA, to).apply {
            duration = ms
            interpolator = if (ms <= EFFECTS_FAST_MS) effectsFast else effects
            if (then != null) addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) = then()
            })
            start()
        }

    /** Something small arriving (a note, a card): it rises [dy] and grows from [scale] on the spatial spring as it fades in. */
    fun arrive(v: View, dy: Float, scale: Float = 0.96f) {
        v.alpha = 0f; v.translationY = dy; v.scaleX = scale; v.scaleY = scale
        v.animate().translationY(0f).scaleX(1f).scaleY(1f).setDuration(SPATIAL_MS).setInterpolator(spatial).withLayer().start()
        fade(v, 1f)
    }

    /** Something small leaving: it fades as it drops [dy], quickly, then [then]. */
    fun leave(v: View, dy: Float, then: () -> Unit) {
        v.animate().alpha(0f).translationY(dy).setDuration(EFFECTS_FAST_MS).setInterpolator(effectsFast).withLayer().withEndAction(then).start()
    }

    /** Reduce Motion: Android's "Remove animations" (animator duration scale 0). */
    fun reduced(ctx: Context) =
        android.provider.Settings.Global.getFloat(ctx.contentResolver, android.provider.Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

    /**
     * While a whole page moves and fades, the graphics card keeps a picture of it and just moves that, rather than
     * every row being drawn again each frame (which can stutter). Not for a page with a map or other live view
     * in it, which wouldn't show in the picture.
     */
    fun layer(v: View?, on: Boolean) {
        if (v == null) return
        if (!on) { if (v.layerType == View.LAYER_TYPE_HARDWARE) v.setLayerType(View.LAYER_TYPE_NONE, null); return }
        if (v.layerType == View.LAYER_TYPE_NONE && !live(v)) v.setLayerType(View.LAYER_TYPE_HARDWARE, null)
    }

    private fun live(v: View): Boolean = v is android.view.SurfaceView || v is android.view.TextureView || v is android.webkit.WebView ||
        (v is ViewGroup && (0 until v.childCount).any { live(v.getChildAt(it)) })
}

// ---- pages -----------------------------------------------------------------------------------------

/**
 * A screen with Material's top app bar: a back arrow and a left-aligned title, which shows once the page's
 * large title has scrolled away under it (the bar takes a slightly darker colour as the page goes under it),
 * groups of rows, and optionally the navigation bar along the bottom.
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
    private var largeTitle: TextView? = null
    /** The view the bar's small title waits for: it shows once this has scrolled up under the bar. */
    private var titleAnchor: View? = null
    private var topInset = 0
    private val barHeight = ctx.dp(64)
    private val barColour = ctx.col(R.color.bg)
    private val barScrolled = ctx.col(R.color.bar_scrolled)
    private var under = -1f
    /** A view filling the page under the bar in place of the scrolling list (the map), if [fill] was called. */
    private var filler: View? = null
    /** The coloured band under the bar on the Family tab, if [band] was called. */
    private var bandView: View? = null

    init {
        if (Build.VERSION.SDK_INT >= 30) activity.window.setDecorFitsSystemWindows(false)
        else @Suppress("DEPRECATION") {
            activity.window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        }
        scroll.addView(content, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(scroll, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))

        // The bar: the page's colour at the top; a little darker once the page scrolls under it.
        bar.setBackgroundColor(barColour)
        smallTitle.apply {
            text = title ?: ""
            typeface = Fonts.regular; textSize = 22f; setTextColor(ctx.col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
            alpha = if (large) 0f else 1f
            gravity = Gravity.CENTER_VERTICAL or Gravity.START
        }
        // Material 3's small app bar: the back button 4 dp in, the title 4 dp after it (16 dp in without one).
        bar.addView(smallTitle, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight, Gravity.TOP).apply {
            marginStart = ctx.dp(if (back != null) 56 else 16); marginEnd = ctx.dp(if (action != null) 96 else 16)
        })
        if (back != null) {
            // Material's back arrow, in a round touch area that ripples.
            val b = FrameLayout(ctx).apply {
                background = RippleDrawable(ColorStateList.valueOf(ctx.col(R.color.ripple)), null, null)
                addView(ctx.glyphView("chevron.left", ctx.col(R.color.ink), 24), FrameLayout.LayoutParams(ctx.dp(24), ctx.dp(24), Gravity.CENTER))
                isClickable = true; contentDescription = "Back"
                setOnClickListener { (activity as? IosActivity)?.hint(IosActivity.Move.POP); back() }
            }
            bar.addView(b, FrameLayout.LayoutParams(ctx.dp(48), ctx.dp(48), Gravity.TOP or Gravity.START).apply { marginStart = ctx.dp(4); topMargin = ctx.dp(8) })
        }
        if (action != null) {
            // A text button, as Material's top app bars have.
            bar.addView(TextView(ctx).apply {
                text = action.first; textSize = 14f; typeface = Fonts.medium; setTextColor(ctx.col(R.color.ink))
                gravity = Gravity.CENTER; setPadding(ctx.dp(12), 0, ctx.dp(12), 0); isClickable = true
                background = ctx.ripple(Color.TRANSPARENT, ctx.dpf(100f))
                setOnClickListener { action.second() }
            }, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ctx.dp(48), Gravity.TOP or Gravity.END).apply { marginEnd = ctx.dp(4); topMargin = ctx.dp(8) })
        }
        root.addView(bar, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, barHeight))

        // Material 3 Expressive's large flexible app bar: the title in Display Small, 16 dp in, under the bar's row.
        if (large && title != null) {
            largeTitle = text(title, 36f, weight = 400, top = 4, bottom = 20)
        }
        tabs?.let { root.addView(it.view, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM)) }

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
            val tabSpace = if (tabs != null) ctx.dp(TabBar.HEIGHT + 24) else ctx.dp(32)
            val band = bandHeight()
            bandView?.let { b -> b.layoutParams = (b.layoutParams as FrameLayout.LayoutParams).apply { topMargin = top + barHeight }; b.setPadding(left + ctx.dp(16), 0, right + ctx.dp(16), ctx.dp(16)) }
            // (A gap under the band, as the large title it stands in for has under it.)
            content.setPadding(left + ctx.dp(16), top + barHeight + if (bandView != null) band + ctx.dp(20) else 0, right + ctx.dp(16), bottom + tabSpace)
            filler?.let { f ->
                f.layoutParams = (f.layoutParams as FrameLayout.LayoutParams).apply {
                    topMargin = top + barHeight
                    bottomMargin = if (tabs != null) ctx.dp(TabBar.HEIGHT) + sysBottom(insets) else bottom
                }
            }
            // The navigation bar reaches down behind the phone's own buttons or gesture bar.
            tabs?.inset(left, right, sysBottom(insets))
            insets
        }
        (activity as? IosActivity)?.setBack(back)
        (activity as? IosActivity)?.show(root, title) ?: activity.setContentView(root)
        whiteStatusIcons(false)
        root.requestApplyInsets()
    }

    /**
     * Makes the top of the page a band in ReThink's own colour, as the user liked in a school app (but not blue): the
     * logo and "ReThink" in the bar with [picture] (the parent's) on the right, then [title] (the family's name) and
     * [sub] (today's date) under it, all in white. The band stays put while the page scrolls under it, and the phone's
     * clock and battery turn white over it. In place of the page's large title.
     */
    fun band(title: String, sub: String, picture: View?) {
        val colour = ctx.col(R.color.band)
        bar.setBackgroundColor(colour)
        smallTitle.visibility = View.GONE
        largeTitle?.let { content.removeView(it) }
        largeTitle = null
        val brand = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES; contentDescription = "ReThink"
            addView(ImageView(ctx).apply {
                setImageResource(R.drawable.logo_mark); imageTintList = ColorStateList.valueOf(Color.WHITE)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, LinearLayout.LayoutParams(ctx.dp(22), ctx.dp(23)))
            addView(TextView(ctx).apply {
                text = "ReThink"; typeface = Fonts.medium; textSize = 22f; setTextColor(Color.WHITE)
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = ctx.dp(10) })
        }
        bar.addView(brand, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, barHeight, Gravity.TOP or Gravity.START).apply { marginStart = ctx.dp(16) })
        picture?.let {
            bar.addView(it, FrameLayout.LayoutParams(ctx.dp(36), ctx.dp(36), Gravity.TOP or Gravity.END).apply {
                marginEnd = ctx.dp(16); topMargin = (barHeight - ctx.dp(36)) / 2
            })
        }
        val strip = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(colour)
            setPadding(ctx.dp(16), 0, ctx.dp(16), ctx.dp(16))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_YES; contentDescription = "$title, $sub"
            addView(TextView(ctx).apply {
                text = title; typeface = Fonts.medium; textSize = 20f; setTextColor(Color.WHITE)
                maxLines = 1; ellipsize = TextUtils.TruncateAt.END; importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            })
            addView(TextView(ctx).apply {
                text = sub; typeface = Fonts.regular; textSize = 14f; setTextColor(0xB8FFFFFF.toInt())
                importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
            })
        }
        bandView = strip
        root.addView(strip, root.indexOfChild(bar), FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP))
        whiteStatusIcons(true)
        root.requestApplyInsets()
    }

    /** The band's height, measured across the screen. */
    private fun bandHeight(): Int = bandView?.let {
        it.measure(View.MeasureSpec.makeMeasureSpec(ctx.resources.displayMetrics.widthPixels, View.MeasureSpec.EXACTLY), View.MeasureSpec.UNSPECIFIED)
        it.measuredHeight
    } ?: 0

    /** The phone's clock and battery: white over the band, else as the theme has them (dark on light, white in dark mode). */
    private fun whiteStatusIcons(white: Boolean) {
        val night = (ctx.resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) == android.content.res.Configuration.UI_MODE_NIGHT_YES
        val darkIcons = !white && !night
        if (Build.VERSION.SDK_INT >= 30) {
            val light = android.view.WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
            activity.window.insetsController?.setSystemBarsAppearance(if (darkIcons) light else 0, light)
        } else @Suppress("DEPRECATION") {
            val v = activity.window.decorView
            v.systemUiVisibility = if (darkIcons) v.systemUiVisibility or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
                else v.systemUiVisibility and View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR.inv()
        }
    }

    /** Fills the page between the bar and the tabs with [v] (the map) instead of the scrolling list. */
    fun fill(v: View) {
        root.removeView(scroll)
        filler = v
        root.addView(v, 0, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        bar.setBackgroundColor(barScrolled)
        root.requestApplyInsets()
    }

    /** When the keyboard opens, scrolls the text box being typed in up above it, as iOS does. */
    private fun keepFocusAbove(keyboard: Int) {
        val f = root.findFocus() ?: return
        val at = IntArray(2).also { f.getLocationInWindow(it) }
        val overflow = at[1] + f.height - (root.height - keyboard - ctx.dp(12))
        if (overflow > 0) scroll.smoothScrollBy(0, overflow)
    }

    private fun sysBottom(insets: WindowInsets): Int =
        if (Build.VERSION.SDK_INT >= 30) insets.getInsets(WindowInsets.Type.systemBars()).bottom
        else @Suppress("DEPRECATION") insets.systemWindowInsetBottom

    private fun onScrolled(y: Int) {
        val u = (y / ctx.dpf(16f)).coerceIn(0f, 1f)
        if (bandView != null) return // the band keeps its colour
        if (u != under) { under = u; bar.setBackgroundColor(blendColors(barColour, barScrolled, u)) }
        (largeTitle ?: titleAnchor)?.let { smallTitle.alpha = ((y - it.bottom + barHeight + ctx.dp(8)) / ctx.dpf(16f)).coerceIn(0f, 1f) }
    }

    /** Scrolls to [y] once the page is laid out, before it's first drawn, so a redrawn page never shows its top first. */
    fun scrollTo(y: Int) {
        pendingY = y
        scroll.viewTreeObserver.addOnPreDrawListener(object : android.view.ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                scroll.viewTreeObserver.removeOnPreDrawListener(this)
                scroll.scrollTo(0, y)
                pendingY = null
                return true
            }
        })
    }
    /** Where [scrollTo] will go, until it has: a page redrawn again before then keeps the place too. */
    private var pendingY: Int? = null

    /** Keeps the bar's title hidden until [v] (a name under a picture, say) scrolls up under the bar, as iOS does. */
    fun titleAfter(v: View) { titleAnchor = v; smallTitle.alpha = 0f }
    val scrollY get() = pendingY ?: scroll.scrollY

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

    /** Google's outlined text box, on the page itself, with its label in it (see [boxed]). */
    fun outlined(label: String, value: String = "", type: Int = InputType.TYPE_CLASS_TEXT, bottom: Int = 16): EditText {
        val e = ctx.outlinedField(label, type, value)
        add(e.boxed(), bottom = bottom)
        return e
    }

    fun space(h: Int) = View(ctx).also { content.addView(it, LinearLayout.LayoutParams(1, ctx.dp(h))) }

    fun add(v: View, bottom: Int = 12, width: Int = ViewGroup.LayoutParams.MATCH_PARENT, gravity: Int = Gravity.NO_GRAVITY): View {
        content.addView(v, LinearLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(bottom); this.gravity = gravity })
        return v
    }

    fun button(label: String, prominent: Boolean = true, destructive: Boolean = false, onClick: (TextView) -> Unit) =
        ctx.capsule(label, prominent, destructive, onClick = onClick).also { add(it) }

    /**
     * A big centred symbol, title and text at the top of a setup screen: it settles in with a short fade and
     * rise. [still] is for an empty list ("No Alerts"), shown without any movement.
     */
    fun hero(symbol: String?, title: String, body: String?, tint: Int = R.color.ink, still: Boolean = false): TextView {
        val parts = ArrayList<View>()
        if (symbol != null) {
            val g = ctx.glyphView(symbol, ctx.col(tint), 56)
            val box = FrameLayout(ctx).apply { addView(g, FrameLayout.LayoutParams(ctx.dp(56), ctx.dp(56), Gravity.CENTER)) }
            content.addView(box, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ctx.dp(88)).apply { topMargin = ctx.dp(8) })
            parts += box
        }
        val heading = text(title, 28f, weight = 400, center = true, bottom = 8)
        parts += heading
        if (body != null) parts += text(body, 16f, R.color.muted, center = true, bottom = 24).apply { setPadding(ctx.dp(8), 0, ctx.dp(8), 0) }
        if (still || Motion.reduced(ctx)) return heading
        parts.forEachIndexed { i, v ->
            v.alpha = 0f
            v.translationY = ctx.dpf(16f)
            v.animate().alpha(1f).translationY(0f).setStartDelay(40L * i).setDuration(400).setInterpolator(Motion.emphasizedIn).start()
        }
        return heading
    }

    /** Shimmering grey rows where the page's own will be, while it loads; the content fades in over them. */
    fun loading(plan: List<Bones> = Bones.DEFAULT) {
        root.tag = LOADING
        add(Skeleton(ctx, plan)).apply { (layoutParams as LinearLayout.LayoutParams).topMargin = ctx.dp(8) }
    }

    companion object {
        /** The tag on a page that only shows a spinner. */
        const val LOADING = "loading"
        /** The tag on the page's scrolling body: what moves when another tab's page arrives. */
        const val BODY = "body"
    }

    fun section(header: String? = null, footer: CharSequence? = null, build: Section.() -> Unit = {}): Section {
        // A heading over the group's rows, and a note under it.
        if (header != null) text(header, 14f, R.color.ink, weight = 500, top = 4, bottom = 10).apply { setPadding(ctx.dp(16), 0, ctx.dp(16), 0) }
        val list = Segments(ctx)
        content.addView(list, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { bottomMargin = ctx.dp(if (footer != null) 8 else 24) })
        val s = Section(ctx, list)
        s.build()
        if (footer != null) text(footer, 14f, R.color.muted, bottom = 24).apply { setPadding(ctx.dp(16), 0, ctx.dp(16), 0); setLineSpacing(0f, 1.15f) }
        return s
    }
}

/**
 * A group of rows as Android's Settings shows them: each row its own piece in the card colour, a thin gap
 * between them, the group's outer corners well rounded and the inner ones a little. The corners follow the rows
 * that are showing, so hiding one keeps the group's shape.
 */
class Segments(ctx: Context) : LinearLayout(ctx) {
    // Material 3 Expressive's segmented list: 16 dp outer corners, 4 dp inner ones.
    private val big = ctx.dpf(16f)
    private val small = ctx.dpf(4f)
    private val gap = ctx.dp(2)

    init { orientation = VERTICAL }

    /** Gives [v] its piece's background: rippling if [tap]. */
    fun piece(v: View, tap: Boolean) {
        v.background = if (tap) context.ripple(context.col(R.color.card), small) else GradientDrawable().apply { cornerRadius = small; setColor(context.col(R.color.card)) }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // The gaps: every showing row after the first starts a little lower.
        var first = true
        for (i in 0 until childCount) {
            val c = getChildAt(i)
            if (c.visibility == GONE) continue
            (c.layoutParams as LayoutParams).topMargin = if (first) 0 else gap
            first = false
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        val shown = (0 until childCount).map { getChildAt(it) }.filter { it.visibility != GONE }
        shown.forEachIndexed { i, c ->
            val top = if (i == 0) big else small
            val bottom = if (i == shown.lastIndex) big else small
            val radii = floatArrayOf(top, top, top, top, bottom, bottom, bottom, bottom)
            val shape = when (val bg = c.background) {
                is RippleDrawable -> bg.getDrawable(0) as? GradientDrawable
                is GradientDrawable -> bg
                else -> null
            }
            if (shape != null && !(shape.cornerRadii?.contentEquals(radii) ?: false)) {
                shape.cornerRadii = radii
                ((c.background as? RippleDrawable)?.findDrawableByLayerId(android.R.id.mask) as? GradientDrawable)?.cornerRadii = radii
            }
        }
    }
}

/** One group of rows. */
class Section(private val ctx: Context, val list: LinearLayout) {
    private fun addRow(v: View, tap: Boolean = false) {
        val segments = list as? Segments
        if (segments != null) segments.piece(v, tap)
        else if (tap) v.background = ctx.ripple(Color.TRANSPARENT, ctx.dpf(12f))
        list.addView(v, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }

    private fun base(icon: View?): LinearLayout = LinearLayout(ctx).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = ctx.dp(if (icon != null) 64 else 56)
        setPadding(ctx.dp(16), ctx.dp(12), ctx.dp(16), ctx.dp(12))
        icon?.let { addView(it); (it.layoutParams as LinearLayout.LayoutParams).marginEnd = ctx.dp(12) }
    }

    fun icon(name: String) = ctx.iconBox(name)

    /** A row with a title, an optional value on the right, a subtitle and a chevron. */
    fun row(
        title: CharSequence, value: CharSequence? = null, sub: CharSequence? = null, icon: View? = null, chevron: Boolean = false,
        titleColor: Int = R.color.ink, bold: Boolean = false, onClick: (() -> Unit)? = null,
    ): LinearLayout {
        val r = base(icon)
        val texts = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        val t = TextView(ctx).apply {
            text = title; textSize = 16f; setTextColor(ctx.col(titleColor)); typeface = if (bold) Fonts.medium else Fonts.regular
        }
        texts.addView(t)
        if (sub != null) texts.addView(TextView(ctx).apply { text = sub; textSize = 14f; setTextColor(ctx.col(R.color.muted)); setPadding(0, ctx.dp(2), 0, 0); setLineSpacing(0f, 1.1f) })
        // A gap between the words and whatever is on the right (a value, a switch, a button).
        r.addView(texts, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = ctx.dp(12) })
        if (value != null) r.addView(TextView(ctx).apply {
            text = value; textSize = 14f; setTextColor(ctx.col(R.color.muted)); gravity = Gravity.END; maxLines = 1
        })
        // (No chevron: in Material, a row that opens a page needs no arrow.)
        if (onClick != null) {
            r.isClickable = true
            r.setOnClickListener {
                if (chevron) (ctx as? IosActivity)?.hint(IosActivity.Move.PUSH)
                onClick()
            }
        }
        addRow(r, tap = onClick != null)
        return r
    }

    fun toggle(title: CharSequence, on: Boolean, icon: View? = null, sub: CharSequence? = null, onChange: (Boolean) -> Unit): ToggleSwitch {
        lateinit var s: ToggleSwitch
        // As in Android's Settings, tapping anywhere on the row flips the switch.
        val r = row(title, sub = sub, icon = icon) { s.performClick() }
        r.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        s = ToggleSwitch(ctx).apply { set(on); this.onChange = onChange; contentDescription = title.toString(); carryOn() }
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
            textSize = 14f; setTextColor(ctx.col(R.color.muted))
        }
        r.addView(value)
        // Material's drop-down arrow.
        r.addView(ctx.glyphView("chevron.updown", ctx.col(R.color.muted), 24).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = ctx.dp(2) })
        return r
    }

    /** Any view as a row. */
    fun view(v: View, pad: Boolean = true): View {
        val wrap = FrameLayout(ctx).apply { if (pad) setPadding(ctx.dp(16), ctx.dp(14), ctx.dp(16), ctx.dp(14)); addView(v) }
        addRow(wrap)
        return wrap
    }
}

// ---- navigation bar -------------------------------------------------------------------------------------

/**
 * Material 3 Expressive's flexible navigation bar along the bottom, full width and 64 dp tall: each tab an icon
 * over its name, the chosen one's icon filled, on a 56 × 32 pill. Tapping a tab swaps the page while the new
 * tab's pill springs out from its middle. Each page builds its own bar, so the bar that replaces this one knows a
 * tab was just tapped.
 */
class TabBar(ctx: Context, tabs: List<Triple<String, String, String>>, selected: String, onSelect: (String) -> Unit) {
    companion object {
        /** The bar's height in dp, above the phone's own buttons or gesture bar. */
        const val HEIGHT = 64
        /** The tab bar (by its tabs) a tab was last tapped on, and when: read by the next bar. */
        private var tappedOn: String? = null
        private var tappedAt = 0L
    }

    private val key = tabs.joinToString(",") { it.first }
    private val chosen = tabs.indexOfFirst { it.first == selected }
    private val row = LinearLayout(ctx).apply { orientation = LinearLayout.HORIZONTAL }
    private val pill = View(ctx).apply {
        background = GradientDrawable().apply { cornerRadius = ctx.dpf(16f); setColor(ctx.col(R.color.indicator)) }
    }
    private val bar = LinearLayout(ctx).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundColor(ctx.col(R.color.nav))
        addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ctx.dp(HEIGHT)))
        isClickable = true // taps between the tabs don't reach the page behind
    }
    val view: View get() = bar

    /** Room for the phone's own buttons or gesture bar under the tabs, and any cut-outs at the sides. */
    fun inset(left: Int, right: Int, bottom: Int) = bar.setPadding(left, 0, right, bottom)

    init {
        tabs.forEachIndexed { i, (id, label, glyph) ->
            val on = i == chosen
            val item = LinearLayout(ctx).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER_HORIZONTAL
                setPadding(0, ctx.dp(6), 0, ctx.dp(6))
                // The icon, on the chosen tab's 56 × 32 pill.
                val holder = FrameLayout(ctx).apply {
                    if (on) addView(pill, FrameLayout.LayoutParams(ctx.dp(56), ctx.dp(32), Gravity.CENTER))
                    addView(ImageView(ctx).apply {
                        setImageDrawable(Glyph(ctx, glyph, ctx.col(if (on) R.color.ink else R.color.muted), filled = on))
                        // The ripple: a pill too, under the finger.
                        background = ctx.ripple(Color.TRANSPARENT, ctx.dpf(16f))
                        isDuplicateParentStateEnabled = true
                        scaleType = ImageView.ScaleType.CENTER_INSIDE
                        setPadding(ctx.dp(16), ctx.dp(4), ctx.dp(16), ctx.dp(4))
                    }, FrameLayout.LayoutParams(ctx.dp(56), ctx.dp(32), Gravity.CENTER))
                }
                addView(holder, LinearLayout.LayoutParams(ctx.dp(56), ctx.dp(32)))
                addView(TextView(ctx).apply {
                    text = label; textSize = 12f; typeface = Fonts.medium; includeFontPadding = false
                    if (Build.VERSION.SDK_INT >= 28) lineHeight = ctx.dp(16)
                    setTextColor(ctx.col(if (on) R.color.ink else R.color.muted)); gravity = Gravity.CENTER; maxLines = 1
                }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = ctx.dp(4) })
                isClickable = true
                contentDescription = label
                if (Build.VERSION.SDK_INT >= 30) stateDescription = if (on) "Selected" else null
                setOnClickListener {
                    if (on) return@setOnClickListener
                    tappedOn = key
                    tappedAt = android.os.SystemClock.uptimeMillis()
                    (ctx as? IosActivity)?.hint(IosActivity.Move.TAB)
                    onSelect(id)
                }
            }
            row.addView(item, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f))
        }
        // A tab was just tapped on this bar: the pill springs out sideways from the icon's middle as it fades in.
        val fresh = tappedOn == key && android.os.SystemClock.uptimeMillis() - tappedAt < 1500
        tappedOn = null
        if (fresh && !Motion.reduced(ctx)) {
            pill.scaleX = 0.4f; pill.alpha = 0f
            pill.animate().scaleX(1f).setDuration(Motion.SPATIAL_FAST_MS).setInterpolator(Motion.spatialFast).start()
            Motion.fade(pill, 1f, Motion.EFFECTS_FAST_MS)
        }
    }
}

/** Material's circular progress indicator: an arc that goes round, growing and shrinking as it goes. */
/**
 * Google's Material 3 loading indicator, the shape that morphs as it turns on Pixel phones, in black (white in dark
 * mode). [size] is its width and height in dp.
 */
class Spinner(ctx: Context, private val size: Int = 40) : FrameLayout(ctx) {
    init {
        contentDescription = "Loading"
        addView(com.google.android.material.loadingindicator.LoadingIndicator(ctx).apply {
            setIndicatorColor(ctx.col(R.color.ink))
            indicatorSize = ctx.dp(size * 38 / 48)
            containerWidth = ctx.dp(size)
            containerHeight = ctx.dp(size)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }, LayoutParams(ctx.dp(size), ctx.dp(size), Gravity.CENTER))
    }
}

// ---- dialogs, sheets and menus ---------------------------------------------------------------------------

class AlertButton(val label: String, val style: Int = DEFAULT, val onClick: () -> Unit = {}) {
    companion object { const val DEFAULT = 0; const val CANCEL = 1; const val DESTRUCTIVE = 2 }
}

/**
 * A dialog over the whole screen that does its own dimming, so it moves as Material's do: a dialog fades in
 * as it grows a little to its size, and fades out; a bottom sheet rises from the bottom edge, and goes back
 * down. Every way of closing it (a button, Back, tapping the dimmed screen) goes through [dismiss], which plays the exit.
 */
private class IosDialog(activity: Activity, private val bottom: Boolean) : Dialog(activity) {
    private val screen = FrameLayout(activity)
    private val dim = ColorDrawable(Color.BLACK).apply { alpha = 0 }
    private var card: View? = null
    private var leaving = false
    /** A sheet's own padding at its foot, before room is added for the phone's buttons or gesture bar. */
    private var sheetPad = 0

    init {
        requestWindowFeature(android.view.Window.FEATURE_NO_TITLE)
        screen.background = dim
        screen.clipToPadding = false
        screen.setOnClickListener { dismiss() }
        setContentView(screen)
        window?.apply {
            setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
            clearFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            setWindowAnimations(0)
            setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            if (Build.VERSION.SDK_INT >= 30) {
                // Under the status and navigation bars too, so the whole screen dims and a sheet reaches the bottom edge.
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
                    if (bottom) {
                        // The sheet itself runs down behind the phone's buttons, its rows kept above them.
                        v.setPadding(bars.left, bars.top, bars.right, ime.bottom)
                        card?.let { it.setPadding(it.paddingLeft, it.paddingTop, it.paddingRight, sheetPad + if (ime.bottom > 0) 0 else bars.bottom) }
                    } else v.setPadding(bars.left, bars.top, bars.right, maxOf(bars.bottom, ime.bottom))
                    insets
                }
            }
        }
    }

    fun present(content: View, width: Int) {
        card = content
        sheetPad = content.paddingBottom
        content.isClickable = true // taps on the card itself don't reach the dimmed screen behind it
        screen.addView(content, FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.WRAP_CONTENT, if (bottom) Gravity.BOTTOM else Gravity.CENTER).apply {
            if (bottom) topMargin = context.dp(72)
        })
        show()
        OpenDialogs.add(this)
        screen.requestApplyInsets()
        if (Motion.reduced(context)) { dim.alpha = DIM; return }
        // On Material 3 Expressive's springs: the screen dims on the effects one; a sheet rises on the calm spatial
        // one (its foot stays on the bottom edge), and a dialog grows to its size on the spatial one, settling just
        // past it, as it fades in.
        ValueAnimator.ofInt(0, DIM).apply { duration = Motion.EFFECTS_MS; interpolator = Motion.effects; addUpdateListener { dim.alpha = it.animatedValue as Int }; start() }
        if (bottom) {
            // Off the bottom edge until it has a height, then up.
            content.translationY = context.resources.displayMetrics.heightPixels.toFloat()
            content.post {
                content.translationY = (content.height + screen.paddingBottom).toFloat()
                content.animate().translationY(0f).setDuration(Motion.SPATIAL_MS).setInterpolator(Motion.spatialCalm).withLayer().start()
            }
        } else {
            content.alpha = 0f; content.scaleX = 0.9f; content.scaleY = 0.9f
            content.animate().scaleX(1f).scaleY(1f).setDuration(Motion.SPATIAL_MS).setInterpolator(Motion.spatial).withLayer().start()
            Motion.fade(content, 1f)
        }
    }

    override fun dismiss() {
        val c = card
        if (leaving || c == null || !isShowing || Motion.reduced(context)) { leaving = true; gone(); return }
        leaving = true
        ValueAnimator.ofInt(dim.alpha, 0).apply { duration = Motion.EFFECTS_MS; interpolator = Motion.effects; addUpdateListener { dim.alpha = it.animatedValue as Int }; start() }
        val out = if (bottom) c.animate().translationY((c.height + screen.paddingBottom).toFloat()).setDuration(200).setInterpolator(Motion.emphasizedOut)
        else c.animate().alpha(0f).scaleX(0.96f).scaleY(0.96f).setDuration(Motion.EFFECTS_FAST_MS).setInterpolator(Motion.effectsFast)
        out.withLayer().withEndAction { gone() }.start()
    }

    private fun gone() { OpenDialogs.remove(this); if (isShowing) runCatching { super.dismiss() } }

    companion object { const val DIM = 0x52 } // Material's scrim: black at 32%
}

/** Dialogs on screen, so the passcode screen can hide them while ReThink is locked and bring them back after. */
object OpenDialogs {
    private val open = ArrayList<java.lang.ref.WeakReference<Dialog>>()

    fun add(d: Dialog) { open.add(java.lang.ref.WeakReference(d)) }
    fun remove(d: Dialog) { open.removeAll { it.get() == null || it.get() === d } }

    fun hide(hidden: Boolean) {
        for (d in open.mapNotNull { it.get() }) d.window?.let { w ->
            w.decorView.visibility = if (hidden) View.INVISIBLE else View.VISIBLE
            if (hidden) w.addFlags(android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
            else w.clearFlags(android.view.WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
        }
    }
}

/** A text button for a dialog: words in the text colour (red for [red]) on a pill that ripples. */
private fun Context.textButton(label: String, red: Boolean = false, onClick: () -> Unit) = TextView(this).apply {
    text = label; textSize = 14f; typeface = Fonts.medium; gravity = Gravity.CENTER; maxLines = 1; ellipsize = TextUtils.TruncateAt.END
    setTextColor(col(if (red) R.color.danger else R.color.ink))
    background = ripple(Color.TRANSPARENT, dpf(100f))
    setPadding(dp(12), 0, dp(12), 0)
    minWidth = dp(48)
    isClickable = true
    setOnClickListener { onClick() }
}

/**
 * Material 3's dialog: a card rounded 28, the title and message on the left, optional fields, and its buttons
 * as words along the bottom on the right (stacked when there are more than two); a destructive one is red.
 */
fun Activity.iosAlert(title: String, message: String? = null, buttons: List<AlertButton>, fields: List<EditText> = emptyList(), extra: View? = null): Dialog {
    val d = IosDialog(this, bottom = false)
    val card = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = chip(28f, R.color.dialog)
        setPadding(dp(24), dp(24), dp(24), dp(18))
    }
    card.addView(TextView(this).apply { text = title; textSize = 24f; typeface = Fonts.regular; setTextColor(col(R.color.ink)) })
    if (message != null) card.addView(TextView(this).apply {
        text = message; textSize = 14f; setTextColor(col(R.color.muted)); setPadding(0, dp(16), 0, 0); setLineSpacing(0f, 1.25f)
    })
    if (extra != null) card.addView(extra, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(20) })
    for (f in fields) {
        // Google's outlined text box.
        card.addView(f.boxed(), LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(16) })
    }
    // Side by side when they fit (two, or three short ones like Remove, Cancel and Done), as Material's are.
    val side = buttons.size <= 2 || (buttons.size == 3 && buttons.sumOf { it.label.length } <= 18)
    val row = LinearLayout(this).apply {
        orientation = if (side) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        gravity = Gravity.END
    }
    buttons.forEachIndexed { i, b ->
        row.addView(textButton(b.label, red = b.style == AlertButton.DESTRUCTIVE) { d.dismiss(); b.onClick() },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(40)).apply {
                if (i > 0) { if (side) marginStart = dp(8) else topMargin = dp(4) }
                if (!side) gravity = Gravity.END
            })
    }
    card.addView(row, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(24) })
    val width = minOf(dp(400), resources.displayMetrics.widthPixels - dp(48))
    d.present(card, width)
    fields.firstOrNull()?.requestFocus()
    return d
}

/**
 * Cloudflare's "not a robot" check (Turnstile), in a dialog. Cloudflare's box stays hidden (its "interaction-only"
 * mode): ReThink's own animation shows while Cloudflare checks in the background, then a tick, and the dialog
 * closes. Only if Cloudflare wants a person to tick its box does the box show, in place of the animation. The box
 * is ReThink's own captcha.html page, from ReThink's server, in a web view that goes nowhere else; the page hands
 * the answer back here.
 */
@android.annotation.SuppressLint("SetJavaScriptEnabled")
fun Activity.robotCheck(siteKey: String, message: String, done: (String?) -> Unit) {
    var answered = false
    val finish = { answer: String? -> if (!answered) { answered = true; done(answer) } }
    val base = com.kindkeys.app.data.Api.normalizeUrl(com.kindkeys.app.data.Prefs(this).serverUrl)
    val page = "$base/captcha.html"
    val dark = (resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
        android.content.res.Configuration.UI_MODE_NIGHT_YES
    val main = android.os.Handler(android.os.Looper.getMainLooper())
    var dialog: Dialog? = null

    // The animation: Material 3 Expressive's loading shape while Cloudflare checks, then a tick in a circle.
    val spinner = Spinner(this, 48)
    val tick = ImageView(this).apply {
        setImageResource(R.drawable.ms_check)
        imageTintList = ColorStateList.valueOf(col(R.color.bg))
        background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(col(R.color.ink)) }
        setPadding(dp(10), dp(10), dp(10), dp(10))
        visibility = View.GONE
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    val mark = FrameLayout(this).apply {
        clipChildren = false // the tick's bounce takes it a little past its box
        addView(spinner, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
        addView(tick, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
    }
    val label = TextView(this).apply {
        text = "Checking you're not a robot\u2026"
        textSize = 15f; typeface = Fonts.regular; setTextColor(col(R.color.muted)); gravity = Gravity.CENTER
        accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
    }

    val web = android.webkit.WebView(this)
    web.setBackgroundColor(Color.TRANSPARENT)
    web.alpha = 0f // Cloudflare's box, out of sight unless it needs a person
    web.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
    web.settings.javaScriptEnabled = true
    web.settings.domStorageEnabled = true
    web.settings.allowFileAccess = false
    web.settings.allowContentAccess = false
    android.webkit.CookieManager.getInstance().setAcceptThirdPartyCookies(web, true)
    web.webViewClient = object : android.webkit.WebViewClient() {
        override fun shouldOverrideUrlLoading(view: android.webkit.WebView, request: android.webkit.WebResourceRequest): Boolean =
            request.isForMainFrame && !request.url.toString().startsWith(page)
    }

    var revealed = false
    var errors = 0
    // Cloudflare wants a person to tick its box: show it where the animation was.
    fun reveal() {
        if (revealed || answered) return
        revealed = true
        mark.visibility = View.GONE
        web.alpha = 1f
        web.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        label.text = message
    }
    fun passed(answer: String) {
        if (answered) return
        label.text = "Done"
        if (revealed) { finish(answer); dialog?.dismiss(); return }
        spinner.animate().alpha(0f).scaleX(0.6f).scaleY(0.6f).setDuration(150).start()
        tick.visibility = View.VISIBLE; tick.alpha = 0f; tick.scaleX = 0.4f; tick.scaleY = 0.4f
        tick.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(350)
            .setInterpolator(android.view.animation.OvershootInterpolator(2.5f)).start()
        main.postDelayed({ finish(answer); dialog?.dismiss() }, 700)
    }
    web.addJavascriptInterface(object {
        @android.webkit.JavascriptInterface
        fun done(kind: String, value: String) {
            main.post {
                when (kind) {
                    "answer" -> if (value.isNotEmpty()) passed(value)
                    "show" -> reveal()
                    "expired" -> web.reload()
                    "error" -> if (++errors < 3) web.reload() else {
                        mark.visibility = View.GONE
                        label.text = "The check didn't load. Cancel, then try again."
                    }
                    // Fit the frame to Cloudflare's box, all of it (a page's CSS pixels are dp in a WebView).
                    "size" -> value.toIntOrNull()?.let { h ->
                        web.layoutParams = web.layoutParams.apply { height = dp(h.coerceIn(40, 240)) }
                    }
                }
            }
        }
    }, "ReThinkCheck")
    web.loadUrl("$page?key=${android.net.Uri.encode(siteKey)}&theme=${if (dark) "dark" else "light"}")
    main.postDelayed({
        if (!answered && !revealed && errors < 3) label.text = "Still checking\u2026 Make sure you're online."
    }, 15_000)

    // The animation and Cloudflare's box share one place; the words go underneath.
    val stage = FrameLayout(this).apply {
        clipChildren = false
        addView(web, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(65), Gravity.CENTER))
        addView(mark, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
    }
    val extra = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        addView(stage, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(4) })
        addView(label, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(12) })
    }
    dialog = iosAlert("Quick Check", null, listOf(AlertButton("Cancel") { finish(null) }), extra = extra)
    dialog.setOnDismissListener { main.removeCallbacksAndMessages(null); finish(null); web.destroy() }
}

/**
 * Material 3's bottom sheet of choices: rounded 28 at the top with a handle, the choices as rows, a tick by
 * the chosen one. Tapping outside it, or Back, closes it.
 */
fun Activity.iosMenu(title: String?, options: List<String>, selected: Int = -1, destructive: Set<Int> = emptySet(), onPick: (Int) -> Unit) {
    val d = IosDialog(this, bottom = true)
    val r = dpf(28f)
    val sheet = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f); setColor(col(R.color.dialog)) }
        setPadding(0, 0, 0, dp(12))
    }
    sheet.addView(View(this).apply { background = GradientDrawable().apply { cornerRadius = dpf(2f); setColor(col(R.color.outline)) }; alpha = 0.5f },
        LinearLayout.LayoutParams(dp(32), dp(4)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = dp(16); bottomMargin = dp(12) })
    if (title != null) sheet.addView(TextView(this).apply {
        text = title; textSize = 14f; typeface = Fonts.medium; setTextColor(col(R.color.muted)); setPadding(dp(24), dp(4), dp(24), dp(8))
    })
    val scroll = ScrollView(this)
    val items = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    options.forEachIndexed { i, label ->
        items.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(56)
            setPadding(dp(24), 0, dp(24), 0)
            addView(TextView(this@iosMenu).apply {
                text = label; textSize = 16f
                setTextColor(col(if (i in destructive) R.color.danger else R.color.ink))
                typeface = if (i == selected) Fonts.medium else Fonts.regular
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            if (i == selected) addView(glyphView("checkmark", col(R.color.ink), 24).apply { (layoutParams as LinearLayout.LayoutParams).marginStart = dp(12) })
            background = ripple(Color.TRANSPARENT, 0f)
            isClickable = true
            contentDescription = label
            if (Build.VERSION.SDK_INT >= 30 && i == selected) stateDescription = "Selected"
            setOnClickListener { d.dismiss(); onPick(i) }
        })
    }
    scroll.addView(items)
    sheet.addView(scroll, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
    d.present(sheet, ViewGroup.LayoutParams.MATCH_PARENT)
}

/**
 * Material 3's bottom sheet holding whatever [build] puts in it, under a handle and an optional title. [build]
 * gets a function that closes the sheet.
 */
fun Activity.sheet(title: String?, build: LinearLayout.(close: () -> Unit) -> Unit): Dialog {
    val d = IosDialog(this, bottom = true)
    val r = dpf(28f)
    val sheet = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = GradientDrawable().apply { cornerRadii = floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f); setColor(col(R.color.dialog)) }
        setPadding(dp(24), 0, dp(24), dp(24))
    }
    sheet.addView(View(this).apply { background = GradientDrawable().apply { cornerRadius = dpf(2f); setColor(col(R.color.outline)) }; alpha = 0.5f },
        LinearLayout.LayoutParams(dp(32), dp(4)).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = dp(16); bottomMargin = dp(16) })
    if (title != null) sheet.addView(TextView(this).apply {
        text = title; textSize = 24f; typeface = Fonts.regular; setTextColor(col(R.color.ink)); setPadding(0, 0, 0, dp(8))
    })
    sheet.build { d.dismiss() }
    d.present(sheet, ViewGroup.LayoutParams.MATCH_PARENT)
    return d
}

/**
 * Material 3's menu for a choice in a list: a card that opens out of the row, with a tick on the chosen
 * option, which sits on a soft pill. Tapping outside closes it.
 */
fun Activity.iosPullDown(anchor: View, options: List<String>, selected: Int, onPick: (Int) -> Unit) {
    val w = dp(240)
    val list = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(4), dp(4), dp(4), dp(4)) }
    // A long list scrolls inside the menu, which stays clear of the top and bottom of the screen.
    val maxH = window.decorView.height - dp(160)
    val card = object : ScrollView(this) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
            super.onMeasure(widthMeasureSpec, View.MeasureSpec.makeMeasureSpec(maxH, View.MeasureSpec.AT_MOST))
    }.apply {
        background = chip(16f, R.color.dialog)
        elevation = dpf(6f)
        clipToOutline = true
        isVerticalScrollBarEnabled = false
        addView(list)
    }
    // Room around the card for its shadow, which a window would otherwise cut off square.
    val pad = dp(28)
    val wrap = FrameLayout(this).apply { setPadding(pad, pad, pad, pad); clipToPadding = false; addView(card, FrameLayout.LayoutParams(w, ViewGroup.LayoutParams.WRAP_CONTENT)) }
    val popup = android.widget.PopupWindow(wrap, w + 2 * pad, ViewGroup.LayoutParams.WRAP_CONTENT, true).apply {
        setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        isOutsideTouchable = true
        animationStyle = 0
    }
    var closing = false
    /** Fades out, then goes; [then] runs straight away, so the row shows the new choice at once. */
    fun close(then: () -> Unit = {}) {
        if (closing) return
        closing = true
        card.animate().alpha(0f).setDuration(Motion.EFFECTS_FAST_MS).setInterpolator(Motion.effectsFast)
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
        val on = i == selected
        list.addView(LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL
            minimumHeight = dp(48)
            setPadding(dp(12), 0, dp(12), 0)
            val tick = FrameLayout(context)
            if (on) tick.addView(glyphView("checkmark", col(R.color.ink), 20), FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER))
            addView(tick, LinearLayout.LayoutParams(dp(24), dp(24)).apply { marginEnd = dp(12) })
            addView(TextView(context).apply {
                text = label; textSize = 16f; setTextColor(col(R.color.ink)); maxLines = 1; ellipsize = TextUtils.TruncateAt.END
                typeface = if (on) Fonts.medium else Fonts.regular
            }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            background = ripple(if (on) col(R.color.indicator) else Color.TRANSPARENT, dpf(12f))
            isClickable = true
            contentDescription = label
            if (Build.VERSION.SDK_INT >= 30 && on) stateDescription = "Selected"
            setOnClickListener { close { onPick(i) } }
        }, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
    }
    card.measure(View.MeasureSpec.makeMeasureSpec(w, View.MeasureSpec.EXACTLY), View.MeasureSpec.UNSPECIFIED)
    // The chosen option in view, a little way down from the top.
    if (selected > 0) card.post { list.getChildAt(selected)?.let { card.scrollTo(0, maxOf(0, it.top - dp(96))) } }
    val at = IntArray(2).also { anchor.getLocationInWindow(it) }
    val screenH = window.decorView.height
    val below = at[1] + anchor.height + card.measuredHeight + dp(16) < screenH
    val x = at[0] + anchor.width - w - dp(8)
    val y = if (below) at[1] + anchor.height - dp(8) else at[1] - card.measuredHeight + dp(8)
    popup.showAtLocation(anchor, Gravity.TOP or Gravity.START, maxOf(dp(8), x) - pad, maxOf(dp(8), y) - pad)
    if (Motion.reduced(this)) return
    // Morphs out of the row's value: a small rounded piece by it grows into the whole menu, shadow and all,
    // downwards if it's below the row and upwards if above, as the choices drift into place.
    var grown = 0f
    card.outlineProvider = object : android.view.ViewOutlineProvider() {
        override fun getOutline(v: View, o: android.graphics.Outline) {
            val sw = minOf(v.width, dp(120)); val sh = minOf(v.height, dp(48))
            fun lerp(a: Int, b: Int) = (a + (b - a) * grown).toInt()
            val top = if (below) 0 else lerp(v.height - sh, 0)
            val bottom = if (below) lerp(sh, v.height) else v.height
            o.setRoundRect(lerp(v.width - sw, 0), top, v.width, bottom, dpf(16f) + dpf(8f) * (1 - grown))
        }
    }
    // (On Material 3 Expressive's spatial spring, kept to the menu's own size: its outline is its shadow.)
    ValueAnimator.ofFloat(0f, 1f).apply {
        duration = Motion.SPATIAL_MS
        interpolator = Motion.spatialCalm
        addUpdateListener { grown = it.animatedValue as Float; card.invalidateOutline() }
        start()
    }
    for (i in 0 until list.childCount) list.getChildAt(i).apply {
        alpha = 0f; translationY = dpf(if (below) -6f else 6f)
        animate().translationY(0f).setStartDelay(60L + 18L * minOf(i, 10)).setDuration(Motion.SPATIAL_FAST_MS).setInterpolator(Motion.spatialFast).start()
        android.animation.ObjectAnimator.ofFloat(this, View.ALPHA, 1f).apply {
            startDelay = 60L + 18L * minOf(i, 10); duration = Motion.EFFECTS_MS; interpolator = Motion.effects; start()
        }
    }
}

/** A time of day ("21:00") as this phone shows times: 9:00 PM, or 21:00 when it's set to 24-hour time. */
fun Context.clockWords(hhmm: String): String = com.kindkeys.app.data.Schedule.minutes(hhmm)?.let { clockWords(it) } ?: hhmm

/** [m] minutes past midnight as this phone shows times. */
fun Context.clockWords(m: Int): String {
    val at = java.util.Calendar.getInstance().apply { set(java.util.Calendar.HOUR_OF_DAY, m / 60); set(java.util.Calendar.MINUTE, m % 60) }
    return android.text.format.DateFormat.getTimeFormat(this).format(at.time)
}

/**
 * Choosing a time in Google's Material 3 time picker: the clock face, with the keyboard button for typing it, in
 * 24-hour or 12-hour time as the phone is set.
 */
fun Activity.iosTimePicker(title: String, minute: Int, onPick: (Int) -> Unit) {
    val fragments = (this as? androidx.fragment.app.FragmentActivity)?.supportFragmentManager ?: return
    if (fragments.isStateSaved) return
    val picker = com.google.android.material.timepicker.MaterialTimePicker.Builder()
        .setTimeFormat(if (android.text.format.DateFormat.is24HourFormat(this)) com.google.android.material.timepicker.TimeFormat.CLOCK_24H
            else com.google.android.material.timepicker.TimeFormat.CLOCK_12H)
        .setHour((minute / 60).coerceIn(0, 23))
        .setMinute(minute % 60)
        .setTitleText(title)
        .setInputMode(com.google.android.material.timepicker.MaterialTimePicker.INPUT_MODE_CLOCK)
        .build()
    picker.addOnPositiveButtonClickListener { onPick(picker.hour * 60 + picker.minute) }
    picker.show(fragments, "time")
}

// ---- days of the week ------------------------------------------------------------------------------------

/**
 * A day's letter for Downtime and routines, a Material 3 Expressive toggle button: round and soft grey when
 * not chosen; black (white in dark mode) and squared off when chosen. It ripples under a finger, and when tapped
 * its colour fades over while its corners spring to the new shape.
 */
class DayButton(context: Context, day: String, private var picked: Boolean, onPick: (Boolean) -> Unit) : TextView(context) {
    private val shape = GradientDrawable()
    private val mask = GradientDrawable().apply { setColor(Color.WHITE) }
    private var fading: ValueAnimator? = null
    private var morphing: ValueAnimator? = null
    /** 0 round, 1 squared off (12 dp corners, as a small Expressive toggle button's when chosen). */
    private var square = if (picked) 1f else 0f

    init {
        text = day.take(1); gravity = Gravity.CENTER; textSize = 14f; typeface = Fonts.medium
        contentDescription = day
        background = shape
        foreground = RippleDrawable(ColorStateList.valueOf(context.col(R.color.ripple)), null, mask)
        paint(if (picked) 1f else 0f)
        stateDescription()
        setOnClickListener {
            picked = !picked
            stateDescription()
            onPick(picked)
            fading?.cancel(); morphing?.cancel()
            if (Motion.reduced(context)) { paint(if (picked) 1f else 0f); square = if (picked) 1f else 0f; corners(); return@setOnClickListener }
            fading = ValueAnimator.ofFloat(if (picked) 0f else 1f, if (picked) 1f else 0f).apply {
                duration = Motion.EFFECTS_MS; interpolator = Motion.effects
                addUpdateListener { paint(it.animatedValue as Float) }
                start()
            }
            morphing = ValueAnimator.ofFloat(square, if (picked) 1f else 0f).apply {
                duration = Motion.SPATIAL_FAST_MS; interpolator = Motion.spatialFast
                addUpdateListener { square = it.animatedValue as Float; corners() }
                start()
            }
        }
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) { super.onSizeChanged(w, h, oldw, oldh); corners() }

    private fun corners() {
        val round = minOf(width, height) / 2f
        val r = (round + (context.dpf(12f) - round) * square).coerceIn(0f, round)
        shape.cornerRadius = r; mask.cornerRadius = r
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
        // The time of this frame on the screen (not of drawing it), so each frame's step is even.
        val now = android.view.animation.AnimationUtils.currentAnimationTimeMillis()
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

    /** A wrong code: the boxes shake, then the digits dissolve one after another and the boxes are ready again. */
    fun reject() {
        val row = boxes[0].parent as View
        row.shake()
        if (Motion.reduced(context)) { clear(); return }
        boxes.forEachIndexed { i, b ->
            b.animate().alpha(0f).scaleX(1.25f).scaleY(1.25f).setStartDelay(260L + 35L * i).setDuration(220).setInterpolator(Motion.emphasizedOut).apply {
                if (Build.VERSION.SDK_INT >= 31) setUpdateListener { a ->
                    val blur = 12f * a.animatedFraction
                    b.setRenderEffect(if (blur > 0.5f) android.graphics.RenderEffect.createBlurEffect(blur, blur, android.graphics.Shader.TileMode.DECAL) else null)
                }
            }.withEndAction {
                if (i == boxes.size - 1) {
                    clear()
                    // The empty boxes come back softly.
                    boxes.forEach { x ->
                        if (Build.VERSION.SDK_INT >= 31) x.setRenderEffect(null)
                        x.scaleX = 0.9f; x.scaleY = 0.9f
                        x.animate().alpha(1f).scaleX(1f).scaleY(1f).setStartDelay(0).setDuration(220).setUpdateListener(null).setInterpolator(Motion.emphasizedIn).start()
                    }
                }
            }.start()
        }
    }

    override fun onInterceptTouchEvent(ev: MotionEvent?): Boolean {
        if (ev?.action == MotionEvent.ACTION_UP) focus()
        return false
    }
}

// ---- the navigation stack ------------------------------------------------------------------------------

/**
 * An activity whose pages move as Material's do: a new page comes in along a shared sideways axis as the old
 * one fades out; Back does the reverse; another tab fades through. System Back does what the page's Back button
 * does (Android 13+ uses a callback for it).
 */
/** Light, dark or the phone's setting, as chosen in Settings (the phone's unless changed). */
object Appearance {
    /** The night-mode bits to force, or null to follow the phone. */
    fun night(ctx: Context): Int? = when (com.kindkeys.app.data.Prefs(ctx).theme) {
        "dark" -> android.content.res.Configuration.UI_MODE_NIGHT_YES
        "light" -> android.content.res.Configuration.UI_MODE_NIGHT_NO
        else -> null
    }

    /**
     * ReThink's theme (Inter, its colours) in the light or dark chosen in Settings, for windows that aren't an
     * activity's, like the block screens: kept until the choice or the phone's own setting changes.
     */
    class Themed(private val base: Context) {
        private var key = Int.MIN_VALUE
        private var made: Context? = null

        fun get(): Context {
            val mask = android.content.res.Configuration.UI_MODE_NIGHT_MASK
            val phone = base.resources.configuration.uiMode and mask
            val want = night(base) ?: phone
            made?.let { if (key == want) return it }
            val config = android.content.res.Configuration(base.resources.configuration).apply { uiMode = (uiMode and mask.inv()) or want }
            return android.view.ContextThemeWrapper(base.createConfigurationContext(config), com.kindkeys.app.R.style.Theme_KindKeys)
                .also { made = it; key = want }
        }
    }
}

// AppCompat's activity, which Google's Material 3 pieces (the date and time pickers) need.
abstract class IosActivity : androidx.appcompat.app.AppCompatActivity() {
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
        delegate.localNightMode = when (Appearance.night(base)) {
            android.content.res.Configuration.UI_MODE_NIGHT_YES -> androidx.appcompat.app.AppCompatDelegate.MODE_NIGHT_YES
            android.content.res.Configuration.UI_MODE_NIGHT_NO -> androidx.appcompat.app.AppCompatDelegate.MODE_NIGHT_NO
            else -> androidx.appcompat.app.AppCompatDelegate.MODE_NIGHT_FOLLOW_SYSTEM
        }
        super.attachBaseContext(base)
    }

    /** The passcode screen over this one, while it's shown. */
    var lockScreen: LockScreen? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        // A date or time picker Android brought back after the screen turned has lost what its OK button does: close it.
        supportFragmentManager.fragments.filterIsInstance<androidx.fragment.app.DialogFragment>().forEach { it.dismissAllowingStateLoss() }
        // Android 13 and later: the list of recent apps shows a blank card for ReThink, not a family's alerts and rules.
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
    }

    // Before the screen is drawn again: the passcode screen goes over it if ReThink is locked.
    override fun onStart() {
        super.onStart()
        AppLock.started()
        LockScreen.check(this)
    }

    override fun onStop() {
        AppLock.stopped()
        super.onStop()
    }

    // The screen in front shows the "not a robot" check when the server asks for it.
    private val showCheck: (String, String, (String?) -> Unit) -> Unit = { key, message, done ->
        if (isFinishing || isDestroyed) done(null) else robotCheck(key, message, done)
    }

    override fun onResume() {
        super.onResume()
        com.kindkeys.app.data.RobotCheck.show = showCheck
    }

    override fun onPause() {
        if (com.kindkeys.app.data.RobotCheck.show === showCheck) com.kindkeys.app.data.RobotCheck.show = null
        super.onPause()
    }

    // Sent to another app (Settings, a browser, the photo picker): a few minutes away before ReThink asks again.
    @Deprecated("Deprecated in Java")
    override fun startActivityForResult(intent: android.content.Intent, requestCode: Int, options: android.os.Bundle?) {
        if (intent.component?.packageName != packageName) AppLock.allowAway = AppLock.LONG
        @Suppress("DEPRECATION") super.startActivityForResult(intent, requestCode, options)
    }

    /** A parent who forgot their passcode, or got it wrong too often: signed out here, to sign in again. */
    open fun signOutForPasscode() {
        val prefs = com.kindkeys.app.data.Prefs(this)
        val t = prefs.parentToken
        val api = prefs.api
        if (t != null) bg({ runCatching { api.post("/v1/auth/signout", t) } }) {}
        com.kindkeys.app.data.ParentFeedWorker.setEnabled(this, false)
        prefs.clear()
        replaceWith(android.content.Intent(this, MainActivity::class.java))
    }

    /** Says how the next page should arrive: set by buttons, rows and Back just before they change the page. */
    fun hint(m: Move) { hinted = m; hintedAt = android.os.SystemClock.uptimeMillis() }

    private var photoPicked: ((android.net.Uri) -> Unit)? = null

    /**
     * Lets the person choose a picture: Android's photo picker (Android 13 and later), otherwise the files app.
     * Neither needs any permission, and ReThink only sees the one picture chosen.
     */
    fun pickPhoto(done: (android.net.Uri) -> Unit) {
        photoPicked = done
        val pick = if (Build.VERSION.SDK_INT >= 33) android.content.Intent(android.provider.MediaStore.ACTION_PICK_IMAGES).setType("image/*")
        else android.content.Intent(android.content.Intent.ACTION_GET_CONTENT).setType("image/*").addCategory(android.content.Intent.CATEGORY_OPENABLE)
        runCatching { @Suppress("DEPRECATION") startActivityForResult(pick, PICK_PHOTO) }.onFailure {
            photoPicked = null
            iosAlert("Couldn't Choose a Picture", "This phone has no app for choosing pictures.", listOf(AlertButton("OK")))
        }
    }

    @Deprecated("Answers from other screens come here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_PHOTO) return
        val then = photoPicked
        photoPicked = null
        val uri = data?.data
        if (resultCode == RESULT_OK && uri != null) then?.invoke(uri)
    }

    fun show(root: View, title: String?) {
        val h = host ?: FrameLayout(this).also { host = it; setContentView(it) }
        val old = current
        // A loading page still sliding in whose content has arrived: the content takes its place in the
        // slide, which carries on, rather than the slide being cut short.
        val sliding = slidingIn
        if (old != null && old === sliding && old.tag == Page.LOADING) {
            root.translationX = old.translationX
            root.alpha = old.alpha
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

    /**
     * Material's shared axis along x: going in, the old page drifts left as it fades out and the new one comes
     * in from a little to the right as it fades in; going back, the reverse.
     */
    private fun slide(h: FrameLayout, old: View, new: View, push: Boolean) {
        val shift = dpf(30f) * if (push) 1 else -1
        h.setBackgroundColor(col(R.color.bg))
        h.addView(new, match())
        new.alpha = 0f
        new.translationX = shift
        if (push) slidingIn = new
        Motion.layer(old, true)
        Motion.layer(new, true)
        val anim = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 300
            interpolator = android.view.animation.LinearInterpolator()
            addUpdateListener {
                val f = it.animatedFraction
                val move = Motion.standard.getInterpolation(f)
                // The page coming in may have been swapped for its loaded content on the way (see show).
                val incoming = if (push) slidingIn ?: new else new
                if (incoming !== new) Motion.layer(incoming, true)
                incoming.translationX = shift * (1 - move)
                old.translationX = -shift * move
                // The old page is gone by a third of the way; the new one fades in over the rest.
                old.alpha = 1f - (f / 0.35f).coerceAtMost(1f)
                incoming.alpha = Motion.standard.getInterpolation(((f - 0.35f) / 0.65f).coerceIn(0f, 1f))
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) {
                    running.remove(a)
                    h.removeView(old); old.alpha = 1f; old.translationX = 0f
                    val arrived = if (push) slidingIn ?: new else new
                    arrived.translationX = 0f; arrived.alpha = 1f
                    Motion.layer(old, false); Motion.layer(new, false); Motion.layer(arrived, false)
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
        Motion.layer(new, true)
        val anim = android.animation.ObjectAnimator.ofFloat(new, View.ALPHA, 0f, 1f).apply {
            duration = ms
            interpolator = Motion.easeOut
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(a: android.animation.Animator) { running.remove(a); h.removeView(old); new.alpha = 1f; Motion.layer(new, false) }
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
        Motion.layer(old, true)
        Motion.layer(body, true)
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
                    Motion.layer(old, false); Motion.layer(body, false)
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
        lockScreen?.let { it.handleBack(); return }
        val b = back
        if (b != null) { hint(Move.POP); b() } else @Suppress("DEPRECATION") super.onBackPressed()
    }
}
