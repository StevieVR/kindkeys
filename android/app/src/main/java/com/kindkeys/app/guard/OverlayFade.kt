package com.kindkeys.app.guard

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.WindowManager
import com.kindkeys.app.ui.Motion

/**
 * Fades one of ReThink's windows over other apps (the typing warning, the block screens) out and takes it away,
 * without the flash some phones showed at the end, where what had just faded came back at full strength for an
 * instant. The window itself fades (the phone applies that to whatever was last drawn, so no frame of the view can
 * be left behind at full strength), the phone's own exit animation is turned off first so it can't replay the
 * window, and the window goes a moment after it's fully clear.
 */
internal fun WindowManager.fadeAway(v: View, ms: Long) {
    val lp = v.layoutParams as? WindowManager.LayoutParams
    if (lp == null || !v.isAttachedToWindow || Motion.reduced(v.context)) { runCatching { removeView(v) }; return }
    lp.windowAnimations = 0
    ValueAnimator.ofFloat(lp.alpha, 0f).apply {
        duration = ms
        interpolator = Motion.standard
        addUpdateListener { a ->
            lp.alpha = a.animatedValue as Float
            if (v.isAttachedToWindow) runCatching { updateViewLayout(v, lp) } else cancel()
        }
        addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: Animator) {
                v.visibility = View.INVISIBLE
                Handler(Looper.getMainLooper()).postDelayed({ runCatching { removeView(v) } }, 48)
            }
        })
        start()
    }
}
