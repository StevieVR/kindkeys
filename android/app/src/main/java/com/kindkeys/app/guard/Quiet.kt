package com.kindkeys.app.guard

import android.app.NotificationManager
import android.content.Context
import android.os.Build
import com.kindkeys.app.data.Prefs

/**
 * While a parent has locked the phone: Do Not Disturb, so notifications make no sound and don't pop up or show.
 * Calls still ring (and repeat callers), and alarms still go off. Needs Do Not Disturb access, which the child
 * turns on in setup. The phone's own Do Not Disturb settings are kept and put back the moment it's unlocked.
 */
object Quiet {
    private const val KEY = "quiet_saved"

    fun allowed(c: Context): Boolean = runCatching { manager(c).isNotificationPolicyAccessGranted }.getOrDefault(false)

    /** Quiet while [locked], the phone's own settings otherwise. Safe to call as often as needed. */
    fun follow(c: Context, locked: Boolean) = if (locked) on(c) else off(c)

    private fun on(c: Context) {
        val prefs = Prefs(c)
        if (prefs.raw(KEY) != null || !allowed(c)) return
        val nm = manager(c)
        runCatching {
            val was = nm.notificationPolicy
            val effects = if (Build.VERSION.SDK_INT >= 28) was.suppressedVisualEffects else 0
            prefs.raw(KEY, listOf(nm.currentInterruptionFilter, was.priorityCategories, was.priorityCallSenders, was.priorityMessageSenders, effects).joinToString(","))
            nm.notificationPolicy = quietPolicy()
            nm.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
        }
    }

    fun off(c: Context) {
        val prefs = Prefs(c)
        val saved = prefs.raw(KEY) ?: return
        prefs.raw(KEY, null)
        if (!allowed(c)) return
        val v = saved.split(",").mapNotNull { it.toIntOrNull() }
        if (v.size < 5) return
        val nm = manager(c)
        runCatching {
            nm.notificationPolicy = NotificationManager.Policy(v[1], v[2], v[3], v[4])
            nm.setInterruptionFilter(v[0].takeIf { it != NotificationManager.INTERRUPTION_FILTER_UNKNOWN } ?: NotificationManager.INTERRUPTION_FILTER_ALL)
        }
    }

    /** Calls from anyone (and someone calling twice), alarms; nothing else, and nothing seen of what's held back. */
    private fun quietPolicy(): NotificationManager.Policy {
        var categories = NotificationManager.Policy.PRIORITY_CATEGORY_CALLS or NotificationManager.Policy.PRIORITY_CATEGORY_REPEAT_CALLERS
        val effects: Int
        if (Build.VERSION.SDK_INT >= 28) {
            categories = categories or NotificationManager.Policy.PRIORITY_CATEGORY_ALARMS
            effects = NotificationManager.Policy.SUPPRESSED_EFFECT_FULL_SCREEN_INTENT or NotificationManager.Policy.SUPPRESSED_EFFECT_LIGHTS or
                NotificationManager.Policy.SUPPRESSED_EFFECT_PEEK or NotificationManager.Policy.SUPPRESSED_EFFECT_STATUS_BAR or
                NotificationManager.Policy.SUPPRESSED_EFFECT_BADGE or NotificationManager.Policy.SUPPRESSED_EFFECT_AMBIENT or
                NotificationManager.Policy.SUPPRESSED_EFFECT_NOTIFICATION_LIST
        } else {
            @Suppress("DEPRECATION")
            effects = NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_ON or NotificationManager.Policy.SUPPRESSED_EFFECT_SCREEN_OFF
        }
        return NotificationManager.Policy(categories, NotificationManager.Policy.PRIORITY_SENDERS_ANY, NotificationManager.Policy.PRIORITY_SENDERS_ANY, effects)
    }

    private fun manager(c: Context) = c.getSystemService(NotificationManager::class.java)
}
