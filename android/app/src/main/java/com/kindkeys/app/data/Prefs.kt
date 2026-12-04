package com.kindkeys.app.data

import android.content.Context

/** Small settings store shared by the app screens, the keyboard and the workers (same process). */
class Prefs(context: Context) {
    private val sp = context.applicationContext.getSharedPreferences("kindkeys", Context.MODE_PRIVATE)

    var role: String?
        get() = sp.getString("role", null)
        set(v) = sp.edit().putString("role", v).apply()

    var serverUrl: String
        get() = sp.getString("server_url", "") ?: ""
        set(v) = sp.edit().putString("server_url", v).apply()

    /** Child phones: the secret this phone uses to send alerts. */
    var deviceToken: String?
        get() = sp.getString("device_token", null)
        set(v) = sp.edit().putString("device_token", v).apply()

    var deviceName: String?
        get() = sp.getString("device_name", null)
        set(v) = sp.edit().putString("device_name", v).apply()

    /** Parent phones: the family's parent key. */
    var parentKey: String?
        get() = sp.getString("parent_key", null)
        set(v) = sp.edit().putString("parent_key", v).apply()

    var lastSeenAlertId: Long
        get() = sp.getLong("last_seen_alert", 0)
        set(v) = sp.edit().putLong("last_seen_alert", v).apply()

    var parentNotifications: Boolean
        get() = sp.getBoolean("parent_notifications", false)
        set(v) = sp.edit().putBoolean("parent_notifications", v).apply()

    val isLinkedChild get() = role == ROLE_CHILD && deviceToken != null

    fun clear() = sp.edit().clear().apply()

    companion object {
        const val ROLE_CHILD = "child"
        const val ROLE_PARENT = "parent"
    }
}
