package com.kindkeys.app.data

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequest
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.kindkeys.app.R
import com.kindkeys.app.guard.GuardService
import com.kindkeys.app.ui.MainActivity
import com.kindkeys.app.ui.ParentActivity
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.TimeUnit

private val ONLINE = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

/** Alerts waiting to be uploaded. Survives restarts and no-signal periods. */
object AlertQueue {
    private const val FILE = "kindkeys_alert_queue"
    private const val MAX = 200

    private fun read(c: Context) = JSONArray(c.getSharedPreferences(FILE, 0).getString("q", "[]"))
    private fun write(c: Context, a: JSONArray) = c.getSharedPreferences(FILE, 0).edit().putString("q", a.toString()).commit()

    @Synchronized
    fun add(context: Context, alert: JSONObject) {
        val a = read(context)
        a.put(alert)
        while (a.length() > MAX) a.remove(0)
        write(context, a)
        AlertUploadWorker.enqueue(context)
    }

    @Synchronized
    fun peek(context: Context): JSONObject? = read(context).let { if (it.length() == 0) null else it.getJSONObject(0) }

    @Synchronized
    fun remove(context: Context, clientId: String) {
        val a = read(context)
        val keep = JSONArray()
        for (i in 0 until a.length()) a.getJSONObject(i).let { if (it.optString("client_id") != clientId) keep.put(it) }
        write(context, keep)
    }
}

class AlertUploadWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = Prefs(applicationContext)
        val token = prefs.deviceToken ?: return Result.success()
        val api = Api(prefs.serverUrl)
        while (true) {
            val next = AlertQueue.peek(applicationContext) ?: return Result.success()
            val id = next.optString("client_id")
            try {
                api.postAlert(token, next)
                AlertQueue.remove(applicationContext, id)
            } catch (e: ApiException) {
                if (e.code == 429 || e.code >= 500) return Result.retry()
                AlertQueue.remove(applicationContext, id) // rejected for good (e.g. phone was unlinked)
                if (e.code == 401) return Result.success()
            } catch (e: IOException) {
                return Result.retry()
            }
        }
    }

    companion object {
        fun enqueue(context: Context) {
            val req = OneTimeWorkRequest.Builder(AlertUploadWorker::class.java)
                .setConstraints(ONLINE)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork("kk-upload", ExistingWorkPolicy.APPEND_OR_REPLACE, req)
        }
    }
}

/** What the parent dashboard shows about this phone, so a parent can tell if protection was switched off. */
object DeviceStatus {
    fun guardEnabled(c: Context): Boolean {
        val list = Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return list.split(':').any {
            val cn = ComponentName.unflattenFromString(it)
            cn?.packageName == c.packageName && cn.className == GuardService::class.java.name
        }
    }

    fun notificationsAllowed(c: Context): Boolean = c.getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    fun json(c: Context): JSONObject = JSONObject()
        .put("guard_enabled", guardEnabled(c))
        .put("notifications_allowed", notificationsAllowed(c))
        .put("app_version", appVersion(c))
        .put("android", Build.VERSION.RELEASE)

    fun appVersion(c: Context): String =
        try { c.packageManager.getPackageInfo(c.packageName, 0).versionName ?: "" } catch (e: PackageManager.NameNotFoundException) { "" }
}

class HeartbeatWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = Prefs(applicationContext)
        val token = prefs.deviceToken ?: return Result.success()
        return try {
            Api(prefs.serverUrl).heartbeat(token, DeviceStatus.json(applicationContext))
            Result.success()
        } catch (e: ApiException) {
            if (e.code >= 500) Result.retry() else Result.success()
        } catch (e: IOException) {
            Result.retry()
        }
    }

    companion object {
        fun schedule(context: Context) {
            val req = PeriodicWorkRequest.Builder(HeartbeatWorker::class.java, 1, TimeUnit.HOURS).setConstraints(ONLINE).build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork("kk-heartbeat", ExistingPeriodicWorkPolicy.KEEP, req)
        }

        fun now(context: Context) {
            val req = OneTimeWorkRequest.Builder(HeartbeatWorker::class.java).setConstraints(ONLINE).build()
            WorkManager.getInstance(context).enqueueUniqueWork("kk-heartbeat-now", ExistingWorkPolicy.REPLACE, req)
        }
    }
}

/** Parent phones: checks for new alerts every 15 minutes and shows a notification. */
class ParentPollWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = Prefs(applicationContext)
        val key = prefs.parentKey ?: return Result.success()
        if (!prefs.parentNotifications) return Result.success()
        return try {
            val alerts = Api(prefs.serverUrl).alerts(key, prefs.lastSeenAlertId)
            var newest = prefs.lastSeenAlertId
            for (i in 0 until alerts.length()) newest = maxOf(newest, alerts.getJSONObject(i).getLong("id"))
            if (alerts.length() > 0) Notifier.showNewAlerts(applicationContext, alerts)
            prefs.lastSeenAlertId = newest
            Result.success()
        } catch (e: ApiException) {
            if (e.code >= 500) Result.retry() else Result.success()
        } catch (e: IOException) {
            Result.retry()
        }
    }

    companion object {
        fun setEnabled(context: Context, on: Boolean) {
            val wm = WorkManager.getInstance(context)
            if (on) {
                val req = PeriodicWorkRequest.Builder(ParentPollWorker::class.java, 15, TimeUnit.MINUTES).setConstraints(ONLINE).build()
                wm.enqueueUniquePeriodicWork("kk-parent-poll", ExistingPeriodicWorkPolicy.KEEP, req)
            } else {
                wm.cancelUniqueWork("kk-parent-poll")
            }
        }
    }
}

object Notifier {
    private const val CHANNEL = "alerts"
    private const val STATUS_CHANNEL = "status"
    private const val STATUS_ID = 1

    /** Always visible while protection runs, so monitoring is never hidden from the child. */
    fun showProtectionOn(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(STATUS_CHANNEL, "KindKeys protection status", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(
            context, 1, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = android.app.Notification.Builder(context, STATUS_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_kindkeys)
            .setContentTitle("KindKeys is on")
            .setContentText("Messages are checked for hurtful content on this phone.")
            .setOngoing(true)
            .setContentIntent(open)
            .build()
        runCatching { nm.notify(STATUS_ID, n) }
    }

    fun hideProtectionOn(context: Context) = context.getSystemService(NotificationManager::class.java).cancel(STATUS_ID)

    fun showNewAlerts(context: Context, alerts: JSONArray) {
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, "Alerts from your child's phone", NotificationManager.IMPORTANCE_HIGH),
        )
        if (Build.VERSION.SDK_INT >= 33 && !nm.areNotificationsEnabled()) return
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, ParentActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        for (i in 0 until minOf(alerts.length(), 5)) {
            val a = alerts.getJSONObject(i)
            val wellbeing = a.optString("level") == "wellbeing"
            val where = listOfNotNull(
                a.optString("app_name").takeIf { it.isNotBlank() },
                a.optString("recipient").takeIf { it.isNotBlank() }?.let { "to $it" },
            ).joinToString(" ")
            val title = if (wellbeing) "Wellbeing check: ${a.optString("device_name")}" else "Hurtful message sent: ${a.optString("device_name")}"
            val body = (if (where.isNotEmpty()) "$where: " else "") + "“" + a.optString("message").take(140) + "”"
            val n = android.app.Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_kindkeys)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(android.app.Notification.BigTextStyle().bigText(body))
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            nm.notify(a.optLong("id").toInt(), n)
        }
    }
}
