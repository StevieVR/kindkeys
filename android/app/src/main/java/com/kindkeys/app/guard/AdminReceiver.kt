package com.kindkeys.app.guard

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent
import com.kindkeys.app.data.SyncWorker

/**
 * Uninstall protection: while ReThink is a device admin it can't be removed until it's switched off in
 * Settings, and switching it off tells the parent (on the next check-in, as a protection that went off).
 * Also lets ReThink lock the screen when a parent locks this phone.
 */
class AdminReceiver : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) = SyncWorker.now(context)

    override fun onDisableRequested(context: Context, intent: Intent): CharSequence =
        "If you turn this off, your parent will be told that ReThink's uninstall protection was turned off."

    override fun onDisabled(context: Context, intent: Intent) = SyncWorker.now(context)
}
