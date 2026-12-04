package com.kindkeys.app.ui

import android.app.Activity
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.InputType
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.widget.EditText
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

fun Context.dp(v: Int) = (v * resources.displayMetrics.density).toInt()

private val io = Executors.newCachedThreadPool()

/** Runs [work] off the main thread, then [done] on it (skipped if the screen has closed). */
fun <T> Activity.bg(work: () -> T, done: (Result<T>) -> Unit) {
    io.execute {
        val r = runCatching(work)
        runOnUiThread { if (!isFinishing && !isDestroyed) done(r) }
    }
}

fun friendly(e: Throwable, server: String): String = when (e) {
    is ApiException -> e.message ?: "Server error"
    is ConnectException, is SocketTimeoutException, is NoRouteToHostException, is UnknownHostException ->
        "Can't reach the KindKeys server at $server. Check the address, that the server is running, " +
            "and that this phone is on the same Wi-Fi."
    else -> e.message ?: e.toString()
}

/** A simple scrolling page built in code: title, text, inputs, buttons and cards. */
class Page(private val activity: Activity) {
    val root = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(activity.dp(20), activity.dp(24), activity.dp(20), activity.dp(40))
    }

    init {
        val scroll = ScrollView(activity).apply {
            isFillViewport = true
            addView(root)
        }
        if (Build.VERSION.SDK_INT >= 30) {
            scroll.setOnApplyWindowInsetsListener { v, insets ->
                val b = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime())
                v.setPadding(b.left, b.top, b.right, b.bottom)
                WindowInsets.CONSUMED
            }
        }
        activity.setContentView(scroll)
    }

    private fun color(id: Int) = activity.getColor(id)
    private fun dp(v: Int) = activity.dp(v)

    fun text(
        t: CharSequence, size: Float = 16f, colorRes: Int = R.color.ink, bold: Boolean = false,
        top: Int = 0, bottom: Int = 10, parent: ViewGroup = root,
    ): TextView = TextView(activity).apply {
        text = t
        textSize = size
        setTextColor(color(colorRes))
        if (bold) typeface = Typeface.DEFAULT_BOLD
        setLineSpacing(0f, 1.15f)
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            .apply { topMargin = dp(top); bottomMargin = dp(bottom) }
        parent.addView(this)
    }

    fun title(t: String) = text(t, 28f, bold = true, bottom = 6)
    fun body(t: CharSequence, parent: ViewGroup = root) = text(t, 16f, parent = parent)
    fun muted(t: CharSequence, parent: ViewGroup = root) = text(t, 14f, R.color.muted, parent = parent)
    fun heading(t: String) = text(t.uppercase(), 12f, R.color.muted, bold = true, top = 22, bottom = 8).apply {
        letterSpacing = 0.08f
    }

    fun error(parent: ViewGroup = root) = text("", 14f, R.color.danger, parent = parent).apply { visibility = View.GONE }

    fun input(hint: String, value: String = "", type: Int = InputType.TYPE_CLASS_TEXT, parent: ViewGroup = root) =
        EditText(activity).apply {
            this.hint = hint
            setText(value)
            inputType = type
            textSize = 17f
            setTextColor(color(R.color.ink))
            setHintTextColor(color(R.color.muted))
            setPadding(dp(14), dp(12), dp(14), dp(12))
            background = GradientDrawable().apply {
                cornerRadius = dp(12).toFloat()
                setColor(color(R.color.card))
                setStroke(dp(1), color(R.color.line))
            }
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { bottomMargin = dp(10) }
            parent.addView(this)
        }

    fun button(label: String, primary: Boolean = false, parent: ViewGroup = root, onClick: (TextView) -> Unit) =
        TextView(activity).apply {
            text = label
            textSize = 16f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(14), dp(16), dp(14))
            setTextColor(color(if (primary) R.color.accent_ink else R.color.ink))
            val shape = GradientDrawable().apply {
                cornerRadius = dp(14).toFloat()
                setColor(color(if (primary) R.color.accent else R.color.card))
                if (!primary) setStroke(dp(1), color(R.color.line))
            }
            background = RippleDrawable(ColorStateList.valueOf(0x22000000), shape, null)
            isClickable = true
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { bottomMargin = dp(10) }
            setOnClickListener { if (isEnabled) onClick(this) }
            parent.addView(this)
        }

    fun link(label: String, danger: Boolean = false, parent: ViewGroup = root, onClick: () -> Unit) =
        text(label, 15f, if (danger) R.color.danger else R.color.muted, parent = parent).apply {
            paintFlags = paintFlags or android.graphics.Paint.UNDERLINE_TEXT_FLAG
            setPadding(0, dp(6), 0, dp(6))
            setOnClickListener { onClick() }
        }

    fun card(parent: ViewGroup = root, bgRes: Int = R.color.card, build: LinearLayout.() -> Unit = {}) =
        LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(16), dp(14), dp(16), dp(8))
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(color(bgRes))
                setStroke(dp(1), color(R.color.line))
            }
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                .apply { bottomMargin = dp(12) }
            parent.addView(this)
            build()
        }
}

fun TextView.showError(msg: String) {
    text = msg
    visibility = View.VISIBLE
}
