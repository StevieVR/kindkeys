package com.kindkeys.app.ui

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextWatcher
import android.util.Base64
import android.util.LruCache
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import com.kindkeys.app.R
import com.kindkeys.app.data.Prefs
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.time.LocalDate
import java.time.Period
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.concurrent.Executors
import kotlin.math.min

/**
 * Profile pictures: fetched from the server once and kept in memory (a picture's id changes with the picture,
 * so what an id shows never changes), and pictures chosen on this phone made small before they're sent.
 */
object Photos {
    private val cache = LruCache<String, Bitmap>(40)
    private val waiting = HashMap<String, MutableList<(Bitmap?) -> Unit>>()
    private val pool = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())

    fun cached(id: String): Bitmap? = cache.get(id)

    /** Fetches picture [id] with this phone's sign-in (a parent's, or a linked child's phone), then [done] on the main thread. */
    fun load(c: Context, id: String, done: (Bitmap?) -> Unit) = fetch(c, id, "/v1/photos/$id", done)

    /** An app's icon from the child's phone ([pkg], its package), as the child's phone sent it; cached like pictures. */
    fun appIcon(c: Context, pkg: String, done: (Bitmap?) -> Unit) = fetch(c, "icon:$pkg", "/v1/icons/${android.net.Uri.encode(pkg)}", done)

    fun cachedIcon(pkg: String): Bitmap? = cache.get("icon:$pkg")

    private fun fetch(c: Context, id: String, path: String, done: (Bitmap?) -> Unit) {
        cache.get(id)?.let { return done(it) }
        waiting[id]?.let { it += done; return }
        waiting[id] = mutableListOf(done)
        val prefs = Prefs(c.applicationContext)
        val token = prefs.parentToken ?: prefs.deviceToken
        val api = prefs.api
        pool.execute {
            val bmp = runCatching { api.bytes(path, token).let { BitmapFactory.decodeByteArray(it, 0, it.size) } }.getOrNull()
            main.post {
                if (bmp != null) cache.put(id, bmp)
                waiting.remove(id)?.forEach { it(bmp) }
            }
        }
    }

    fun clear() = cache.evictAll()

    /**
     * A picture chosen on this phone, made ready to send (call off the main thread): turned the right way up,
     * the middle square, 256 pixels across, as a JPEG small enough for the server (under 45 KB). Returns it
     * as a bitmap, to show, and as base64, to send.
     */
    fun shrink(c: Context, uri: Uri): Pair<Bitmap, String> {
        val cr = c.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) throw IOException("That picture couldn't be opened.")
        var sample = 1
        while (min(bounds.outWidth, bounds.outHeight) / (sample * 2) >= SIZE) sample *= 2
        val raw = cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = sample }) }
            ?: throw IOException("That picture couldn't be opened.")
        val turn = runCatching {
            cr.openInputStream(uri)?.use {
                when (ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)) {
                    ExifInterface.ORIENTATION_ROTATE_90 -> 90f
                    ExifInterface.ORIENTATION_ROTATE_180 -> 180f
                    ExifInterface.ORIENTATION_ROTATE_270 -> 270f
                    else -> 0f
                }
            } ?: 0f
        }.getOrDefault(0f)
        val side = min(raw.width, raw.height)
        val out = Bitmap.createBitmap(SIZE, SIZE, Bitmap.Config.ARGB_8888)
        Canvas(out).apply {
            drawColor(Color.WHITE) // a see-through picture goes on white, not black
            val m = Matrix().apply {
                postTranslate(-(raw.width - side) / 2f, -(raw.height - side) / 2f)
                postScale(SIZE.toFloat() / side, SIZE.toFloat() / side)
                postRotate(turn, SIZE / 2f, SIZE / 2f)
            }
            drawBitmap(raw, m, Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG))
        }
        raw.recycle()
        for (q in listOf(85, 75, 65, 50)) {
            val bytes = ByteArrayOutputStream().also { out.compress(Bitmap.CompressFormat.JPEG, q, it) }.toByteArray()
            if (bytes.size < 45_000) return out to Base64.encodeToString(bytes, Base64.NO_WRAP)
        }
        throw IOException("That picture is too detailed to use. Try another.")
    }

    const val SIZE = 256
}

/** What a profile editor ends with. [photo]: null (as it was), "" (taken away) or a new picture as base64 JPEG. */
class ProfileChoice(val name: String, val email: String?, val password: String?, val photo: String?, val birthDate: String? = null)

/**
 * A child's date of birth ("YYYY-MM-DD") in Google's Material 3 date picker: a month's calendar (tap the month to
 * choose the year), or typed with its pencil button; no more than 25 years ago and not in the future.
 */
fun Activity.pickBirthDate(current: String?, onPick: (String) -> Unit) {
    val fragments = (this as? androidx.fragment.app.FragmentActivity)?.supportFragmentManager ?: return
    if (fragments.isStateSaved) return
    fun utc(d: LocalDate) = d.atStartOfDay(java.time.ZoneOffset.UTC).toInstant().toEpochMilli()
    val today = LocalDate.now()
    val earliest = today.minusYears(25)
    val chosen = current?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
    val openAt = (chosen ?: today.minusYears(10)).coerceIn(earliest, today)
    val constraints = com.google.android.material.datepicker.CalendarConstraints.Builder()
        .setStart(utc(earliest.withDayOfMonth(1)))
        .setEnd(utc(today))
        .setOpenAt(utc(openAt))
        .setValidator(com.google.android.material.datepicker.CompositeDateValidator.allOf(listOf(
            com.google.android.material.datepicker.DateValidatorPointForward.from(utc(earliest)),
            com.google.android.material.datepicker.DateValidatorPointBackward.now(),
        )))
        .build()
    val picker = com.google.android.material.datepicker.MaterialDatePicker.Builder.datePicker()
        .setTitleText("Date of birth")
        .setCalendarConstraints(constraints)
        .apply { if (chosen != null) setSelection(utc(chosen)) }
        .build()
    picker.addOnPositiveButtonClickListener { ms ->
        onPick(java.time.Instant.ofEpochMilli(ms).atZone(java.time.ZoneOffset.UTC).toLocalDate().toString())
    }
    picker.show(fragments, "birth-date")
}

/** A date of birth as this phone writes dates: 9 Mar 2017. */
fun birthWords(date: String?): String? =
    date?.let { runCatching { LocalDate.parse(it).format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)) }.getOrNull() }

/** A child's date of birth from the server, or null. */
fun JSONObject.birthDate(): String? = if (isNull("birthDate")) null else optString("birthDate").ifEmpty { null }

/** A child's age in years, from their date of birth (or only the year, which older versions gave). */
fun JSONObject.age(): Int? {
    birthDate()?.let { d -> runCatching { Period.between(LocalDate.parse(d), LocalDate.now()).years }.getOrNull()?.let { return it } }
    return if (isNull("birthYear")) null else LocalDate.now().year - optInt("birthYear")
}

/**
 * Material's date field, for a child's date of birth: a box that opens the date picker instead of taking typing,
 * with a calendar button, which turns into an X to take the date away once there's one. It comes in its
 * outlined box (the box's [android.view.View.getParent]). [onChange] gets each new date, or null.
 */
fun Activity.birthField(label: String, current: String? = null, helper: String? = null, onChange: (String?) -> Unit): EditText {
    var born: String? = current
    val e = outlinedField(label, InputType.TYPE_NULL).apply {
        isFocusable = false
        isLongClickable = false
        isCursorVisible = false
        setText(birthWords(born) ?: "")
    }
    val box = e.boxed(helper)
    fun show() {
        e.setText(birthWords(born) ?: "")
        box.endIconMode = com.google.android.material.textfield.TextInputLayout.END_ICON_CUSTOM
        box.endIconDrawable = Glyph(this, if (born == null) "calendar" else "xmark", col(R.color.muted))
        box.endIconContentDescription = if (born == null) "Choose a date of birth" else "Remove the date of birth"
    }
    fun pick() = pickBirthDate(born) { v -> born = v; show(); onChange(v) }
    e.setOnClickListener { pick() }
    show()
    box.setEndIconOnClickListener { if (born == null) pick() else { born = null; show(); onChange(null) } }
    return e
}

/**
 * Fills [p] with a profile editor: the picture, big (tap it to choose another), buttons to change or remove it,
 * the name, and for a parent their email, with their current password once the email's changed. [save] gets
 * what was chosen and a function to call with an error to show, or null once it's saved.
 */
fun IosActivity.profileEditor(
    p: Page, name: String, photo: String?, email: String?, maxName: Int, footer: String?, saveLabel: String,
    withBirth: Boolean = false, birthDate: String? = null,
    save: (ProfileChoice, (String?) -> Unit) -> Unit,
) {
    var born = birthDate
    var chosen: String? = null
    var pictured = photo != null
    val face = FrameLayout(this)
    val err = p.error()
    fun showFace(v: View, pop: Boolean) {
        face.removeAllViews()
        face.addView(v, FrameLayout.LayoutParams(dp(112), dp(112), Gravity.CENTER))
        if (pop && !Motion.reduced(this)) {
            v.scaleX = 0.9f; v.scaleY = 0.9f; v.alpha = 0.4f
            v.animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(420).setInterpolator(Motion.snappy).start()
        }
    }
    lateinit var change: android.widget.TextView
    lateinit var remove: android.widget.TextView
    val choose = {
        pickPhoto { uri ->
            bg({ Photos.shrink(this, uri) }) { r ->
                r.onSuccess { (bmp, data) ->
                    chosen = data
                    pictured = true
                    showFace(avatar(name, 112, bitmap = bmp), pop = true)
                    change.text = "Change Picture"
                    remove.visibility = View.VISIBLE
                    err.visibility = View.GONE
                }.onFailure {
                    err.showError(if (it.message?.contains("detailed") == true) it.message!! else "That picture couldn't be opened. Try another.")
                }
            }
        }
    }
    showFace(avatar(name, 112, photo), pop = false)
    face.contentDescription = if (pictured) "Your picture. Double-tap to change it." else "No picture. Double-tap to add one."
    face.setOnClickListener { choose() }
    p.add(face, bottom = 14)
    val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
    change = capsule(if (pictured) "Change Picture" else "Add Picture", prominent = false, small = true) { choose() }
    remove = capsule("Remove", prominent = false, destructive = true, small = true) {
        chosen = ""
        pictured = false
        showFace(avatar(name, 112), pop = false)
        change.text = "Add Picture"
        it.visibility = View.GONE
    }
    remove.visibility = if (pictured) View.VISIBLE else View.GONE
    buttons.addView(change)
    buttons.addView(remove, LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = dp(8) })
    p.add(buttons, bottom = 24)

    lateinit var nameField: EditText
    var emailField: EditText? = null
    var passwordField: EditText? = null
    nameField = p.outlined("Name", name, InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS or InputType.TYPE_TEXT_VARIATION_PERSON_NAME)
    nameField.filters = arrayOf(InputFilter.LengthFilter(maxName))
    if (email != null) {
        emailField = p.outlined("Email", email, InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS)
        passwordField = p.outlined("Current password", "", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
    }
    if (footer != null) p.text(footer, 14f, R.color.muted, bottom = 20).apply { setPadding(dp(16), 0, dp(16), 0); setLineSpacing(0f, 1.15f) }
    // The password row shows once the email's been changed.
    passwordField?.let { pw ->
        val row: View = pw.boxed()
        row.visibility = View.GONE
        emailField?.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                val changed = !s.toString().trim().equals(email, ignoreCase = true)
                if (changed == (row.visibility == View.VISIBLE)) return
                row.visibility = if (changed) View.VISIBLE else View.GONE
                (row.parent as? View)?.requestLayout()
            }
        })
    }
    // A child's date of birth, for their parent to add, change or take away.
    if (withBirth) {
        val date = birthField("Date of birth", born, helper = "Optional") { born = it }
        p.add(date.boxed(), bottom = 16)
    }
    // The error, under the boxes.
    (err.parent as? ViewGroup)?.removeView(err)
    p.add(err, bottom = 12)
    p.button(saveLabel) { btn ->
        val n = nameField.text.toString().trim()
        if (n.isEmpty()) { err.showError("Enter a name."); return@button }
        btn.enabled(false)
        val e = emailField?.text?.toString()?.trim()
        save(ProfileChoice(n, e, passwordField?.text?.toString()?.takeIf { e != null && !e.equals(email, ignoreCase = true) }, chosen, born)) { problem ->
            btn.enabled(true)
            if (problem != null) err.showError(problem)
        }
    }
}
