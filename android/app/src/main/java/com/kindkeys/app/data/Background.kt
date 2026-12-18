package com.kindkeys.app.data

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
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
import com.kindkeys.app.guard.FilterVpn
import com.kindkeys.app.guard.GuardService
import com.kindkeys.app.ui.MainActivity
import com.kindkeys.app.ui.ParentActivity
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

private val ONLINE = Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

/** Alerts waiting to be sent. Kept through restarts and times without signal. */
object AlertQueue {
    private const val FILE = "rethink_alert_queue"
    private const val MAX = 200

    /** Alerts are kept on the server for 30 days: one that couldn't be sent in that time is dropped here too. */
    private const val KEEP_MS = 30L * 24 * 60 * 60 * 1000

    private fun read(c: Context): JSONArray {
        val all = JSONArray(c.getSharedPreferences(FILE, 0).getString("q", "[]"))
        val now = System.currentTimeMillis()
        val keep = JSONArray()
        for (i in 0 until all.length()) all.getJSONObject(i).let { if (now - it.optLong("occurredAt", now) < KEEP_MS) keep.put(it) }
        if (keep.length() != all.length()) write(c, keep)
        return keep
    }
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
        for (i in 0 until a.length()) a.getJSONObject(i).let { if (it.optString("clientId") != clientId) keep.put(it) }
        write(context, keep)
    }

    fun clear(context: Context) = context.getSharedPreferences(FILE, 0).edit().clear().commit()
}

class AlertUploadWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = Prefs(applicationContext)
        val token = prefs.deviceToken ?: return Result.success()
        while (true) {
            val next = AlertQueue.peek(applicationContext) ?: return Result.success()
            val id = next.optString("clientId")
            try {
                prefs.api.post("/v1/device/alerts", token, next)
                AlertQueue.remove(applicationContext, id)
            } catch (e: ApiException) {
                if (e.code == 429 || e.code >= 500) return Result.retry()
                AlertQueue.remove(applicationContext, id) // refused for good (e.g. the phone was unlinked)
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
            WorkManager.getInstance(context).enqueueUniqueWork("rt-upload", ExistingWorkPolicy.APPEND_OR_REPLACE, req)
        }
    }
}

/**
 * A child's phone and the server keeping each other up to date: this phone's status, screen time,
 * apps and location go up; the family's rules, extra time, lock and commands (Play Sound, Locate) come back.
 */
object Sync {
    private val io = Executors.newSingleThreadExecutor()
    private val queued = AtomicBoolean(false)

    /** Checks in soon, on a background thread; asking again while one is waiting changes nothing. */
    fun soon(c: Context) {
        val app = c.applicationContext
        if (!Prefs(app).isLinkedChild || !queued.compareAndSet(false, true)) return
        io.execute {
            queued.set(false)
            try { run(app) } catch (e: Exception) { android.util.Log.w("ReThink", "Check-in didn't finish: ${e.javaClass.simpleName} ${e.message}") } // the next check tries again
        }
    }

    /**
     * Checks in if it's been a while: every 30 seconds while the phone's in use, so a lock, Play Sound or new rules
     * get here quickly even without wake-ups. With wake-ups (Firebase), every 2 minutes is plenty.
     */
    fun due(c: Context) {
        val prefs = Prefs(c)
        val every = if (prefs.pushTokenSent != null) 120_000L else 30_000L
        if (System.currentTimeMillis() - prefs.lastCheckin >= every - 2_000) soon(c)
    }

    @Synchronized
    fun run(c: Context) {
        val prefs = Prefs(c)
        val token = prefs.deviceToken ?: return
        val api = prefs.api
        val push = Push.token(c)
        val body = JSONObject()
            .put("policyVersion", prefs.policyVersion)
            .put("timezone", ZoneId.systemDefault().id)
            .put("appVersion", appVersion(c))
            .put("osVersion", Build.VERSION.RELEASE)
            .put("status", Protections.status(c, prefs.rules))
            .put("pushToken", push ?: "")
        val reply = try {
            api.post("/v1/device/checkin", token, body)
        } catch (e: ApiException) {
            if (e.code == 401) unlinked(c)
            throw e
        }
        prefs.pushTokenSent = push
        prefs.lastCheckin = System.currentTimeMillis()
        apply(c, reply)

        // Screen time today (every couple of minutes at most), and the apps on the phone (when they change, or twice a day).
        if (Usage.hasAccess(c) && System.currentTimeMillis() - prefs.lastUsageUpload > 100_000L) {
            val day = Usage.today(c)
            api.post("/v1/device/usage", token, JSONObject().put("day", LocalDate.now().toString()).put("apps", Usage.usageJson(day, c)))
            prefs.lastUsageUpload = System.currentTimeMillis()
        }
        val apps = Usage.apps(c)
        val names = apps.map { it.pkg }.toSet()
        // Each app's icon goes up once, for the parent's alerts and screen time: a few at a time (a request can't be
        // big), the ones the server says it still needs, until it has them all.
        val needIcons = if (prefs.iconsAsked) prefs.needIcons else names
        if (names != prefs.uploadedApps || needIcons.any { it in names } || System.currentTimeMillis() - prefs.lastAppsUpload > 12 * 3600_000L) {
            var room = 40 * 1024
            val list = JSONArray().apply {
                apps.forEach { a ->
                    val o = JSONObject().put("package", a.pkg).put("name", a.name).put("category", a.category)
                    if (a.pkg in needIcons && room > 0) Usage.iconPng(c, a.pkg)?.let { o.put("icon", it); room -= it.length }
                    put(o)
                }
            }
            val reply = api.post("/v1/device/apps", token, JSONObject().put("apps", list))
            prefs.needIcons = reply.optJSONArray("needIcons")?.let { a -> (0 until a.length()).map { a.getString(it) }.toSet() } ?: emptySet()
            prefs.iconsAsked = true
            prefs.uploadedApps = names
            // Apps once seen stay known, even while one is being updated (Android stops listing it for a moment),
            // so an update never makes an app "new" and needing a parent's OK again.
            prefs.knownApps = prefs.knownApps + names
            prefs.lastAppsUpload = System.currentTimeMillis()
            if (prefs.rules.approveNew) apply(c, api.post("/v1/device/checkin", token, body.put("policyVersion", prefs.policyVersion)))
        }

        // Commands from a parent.
        val commands = reply.optJSONArray("commands") ?: JSONArray()
        var located = false
        for (i in 0 until commands.length()) {
            val cmd = commands.getJSONObject(i)
            when (cmd.optString("kind")) {
                "ring" -> Ringer.ring(c)
                "locate" -> located = sendLocation(c, force = true) || located
            }
            runCatching { api.post("/v1/device/commands/${cmd.optLong("id")}/done", token) }
        }
        if (!located && !prefs.live && prefs.rules.locationOn && System.currentTimeMillis() - prefs.lastLocationAt > 14 * 60_000L) sendLocation(c, force = false)
        prefs.lastCheckin = System.currentTimeMillis()
    }

    /** One live-map location. True while a parent is still looking, false once they've stopped, null if it couldn't be sent. */
    fun sendLive(c: Context): Boolean? {
        val prefs = Prefs(c)
        if (!prefs.rules.locationOn) return false
        val l = Locator.current(c, waitSeconds = 8) ?: return null
        val reply = runCatching { prefs.api.post("/v1/device/location", prefs.deviceToken, Locator.json(l)) }.getOrElse { e ->
            if (e is ApiException && e.code == 401) { unlinked(c); return false }
            return null
        }
        prefs.lastLocationAt = maxOf(l.time, System.currentTimeMillis() - 60_000)
        return reply.optBoolean("live", false)
    }

    private fun sendLocation(c: Context, force: Boolean): Boolean {
        val prefs = Prefs(c)
        if (!prefs.rules.locationOn && !force) return false
        val l = Locator.current(c) ?: return false
        if (!force && l.time <= prefs.lastLocationAt) return false
        runCatching { prefs.api.post("/v1/device/location", prefs.deviceToken, Locator.json(l)) }.onFailure { return false }
        prefs.lastLocationAt = maxOf(l.time, System.currentTimeMillis() - 60_000)
        return true
    }

    fun apply(c: Context, r: JSONObject) {
        val prefs = Prefs(c)
        r.optJSONObject("policy")?.let { prefs.policy = it }
        if (r.has("policyVersion")) prefs.policyVersion = r.optInt("policyVersion")
        prefs.locked = r.optBoolean("locked", false)
        val live = r.optBoolean("live", false) && prefs.rules.locationOn
        prefs.live = live
        if (live) Live.start(c)
        r.optJSONObject("today")?.let { prefs.bonus = it.optString("day") + "|" + it.optInt("bonusMinutes") }
        r.optJSONArray("pendingApps")?.let { a -> prefs.pendingApps = (0 until a.length()).map { a.optString(it) }.toSet() }
        r.optJSONObject("child")?.let { ch ->
            ch.optString("name").takeIf { it.isNotEmpty() }?.let { prefs.childName = it }
            ch.optString("id").takeIf { it.isNotEmpty() }?.let { prefs.childId = it }
            if (ch.has("photo")) prefs.childPhoto = if (ch.isNull("photo")) null else ch.optString("photo")
        }
        r.optJSONObject("device")?.optString("name")?.takeIf { it.isNotEmpty() }?.let { prefs.deviceName = it }
        GuardService.rulesChanged()
        FilterVpn.ensure(c)
        // The parent turned uninstall protection off: ReThink stops being a device admin by itself.
        if (!prefs.rules.uninstallProtection && Protections.admin(c)) runCatching {
            c.getSystemService(android.app.admin.DevicePolicyManager::class.java)
                .removeActiveAdmin(android.content.ComponentName(c, com.kindkeys.app.guard.AdminReceiver::class.java))
        }
    }

    /** A parent unlinked this phone (or removed the child): stop applying rules and go back to the start. */
    fun unlinked(c: Context) {
        com.kindkeys.app.guard.Quiet.off(c) // the phone's own Do Not Disturb settings back, if it was locked
        Prefs(c).clear()
        AlertQueue.clear(c)
        // Nothing left to protect: ReThink stops being a device admin, so it can be removed like any other app.
        if (Protections.admin(c)) runCatching {
            c.getSystemService(android.app.admin.DevicePolicyManager::class.java)
                .removeActiveAdmin(android.content.ComponentName(c, com.kindkeys.app.guard.AdminReceiver::class.java))
        }
        SyncWorker.stop(c)
        GuardService.rulesChanged()
        FilterVpn.ensure(c)
        Notifier.hideProtectionOn(c)
    }

    fun appVersion(c: Context): String =
        runCatching { c.packageManager.getPackageInfo(c.packageName, 0).versionName ?: "" }.getOrDefault("")
}

class SyncWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result = try {
        Sync.run(applicationContext)
        Result.success()
    } catch (e: ApiException) {
        if (e.code >= 500 || e.code == 429) Result.retry() else Result.success()
    } catch (e: IOException) {
        Result.retry()
    }

    companion object {
        fun schedule(context: Context) {
            val req = PeriodicWorkRequest.Builder(SyncWorker::class.java, 15, TimeUnit.MINUTES).setConstraints(ONLINE).build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork("rt-sync", ExistingPeriodicWorkPolicy.KEEP, req)
        }

        fun now(context: Context) {
            val req = OneTimeWorkRequest.Builder(SyncWorker::class.java).setConstraints(ONLINE).build()
            WorkManager.getInstance(context).enqueueUniqueWork("rt-sync-now", ExistingWorkPolicy.REPLACE, req)
        }

        fun stop(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork("rt-sync")
        }
    }
}

/** Parent phones: checks for new alerts, requests and phones waiting for approval, and shows notifications. */
class ParentFeedWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    override fun doWork(): Result {
        val prefs = Prefs(applicationContext)
        val token = prefs.parentToken ?: return Result.success()
        if (!prefs.parentNotifications) return Result.success()
        return try {
            check(applicationContext)
            // Gives the server this phone's push address again if an earlier try didn't get through.
            runCatching { Push.sendParent(applicationContext) }
            Result.success()
        } catch (e: ApiException) {
            if (e.code >= 500) Result.retry() else Result.success()
        } catch (e: IOException) {
            Result.retry()
        }
    }

    companion object {
        /** One at a time, so a push and the regular check arriving together don't both notify. */
        @Synchronized
        fun check(c: Context) {
            val prefs = Prefs(c)
            val token = prefs.parentToken ?: return
            val first = prefs.lastFeedAt == 0L
            val r = prefs.api.get("/v1/feed?after=${prefs.lastFeedAt}", token)
            if (!first) Notifier.showFeed(c, r)
            prefs.lastFeedAt = r.optLong("now", System.currentTimeMillis())
        }

        fun setEnabled(context: Context, on: Boolean) {
            val wm = WorkManager.getInstance(context)
            if (on) {
                val req = PeriodicWorkRequest.Builder(ParentFeedWorker::class.java, 15, TimeUnit.MINUTES).setConstraints(ONLINE).build()
                wm.enqueueUniquePeriodicWork("rt-parent-feed", ExistingPeriodicWorkPolicy.KEEP, req)
            } else {
                wm.cancelUniqueWork("rt-parent-feed")
            }
        }

        /** Checks once as soon as there's a connection: after a push whose check couldn't get through right then. */
        fun soon(context: Context) {
            val req = OneTimeWorkRequest.Builder(ParentFeedWorker::class.java)
                .setConstraints(ONLINE)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 10, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(context).enqueueUniqueWork("rt-parent-feed-now", ExistingWorkPolicy.REPLACE, req)
        }
    }
}

object Notifier {
    private const val ALERTS = "alerts"
    private const val REQUESTS = "requests"
    private const val SOS = "sos"
    private const val STATUS = "status"
    private const val FIND = "find"
    private const val STATUS_ID = 1
    private const val RING_ID = 2

    private fun open(c: Context, cls: Class<*>, code: Int) = PendingIntent.getActivity(
        c, code, Intent(c, cls).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun channel(c: Context, id: String, name: String, importance: Int) =
        c.getSystemService(NotificationManager::class.java).apply { createNotificationChannel(NotificationChannel(id, name, importance)) }

    /** Always visible while protection runs, so it's never hidden from the child. */
    fun showProtectionOn(c: Context) {
        val nm = channel(c, STATUS, "ReThink is on", NotificationManager.IMPORTANCE_LOW)
        val n = Notification.Builder(c, STATUS)
            .setSmallIcon(R.drawable.ic_stat_kindkeys)
            .setContentTitle("ReThink is on")
            // While a parent has the live map open, the child is told their location is being shared now.
            .setContentText(if (Prefs(c).live) "Sharing your location with your parent right now." else "Checking messages and applying your family's rules.")
            .setOngoing(true)
            .setContentIntent(open(c, MainActivity::class.java, 1))
            .build()
        runCatching { nm.notify(STATUS_ID, n) }
    }

    fun hideProtectionOn(c: Context) = c.getSystemService(NotificationManager::class.java).cancel(STATUS_ID)

    fun showRinging(c: Context) {
        val nm = channel(c, FIND, "Find this phone", NotificationManager.IMPORTANCE_HIGH)
        val n = Notification.Builder(c, FIND)
            .setSmallIcon(R.drawable.ic_stat_kindkeys)
            .setContentTitle("Your parent is looking for this phone")
            .setContentText("It's playing a sound so it can be found.")
            .setAutoCancel(true)
            .setContentIntent(open(c, MainActivity::class.java, 3))
            .build()
        runCatching { nm.notify(RING_ID, n) }
    }

    fun hideRinging(c: Context) = c.getSystemService(NotificationManager::class.java).cancel(RING_ID)

    fun showFeed(c: Context, feed: JSONObject) {
        val nm = channel(c, ALERTS, "Alerts", NotificationManager.IMPORTANCE_HIGH)
        channel(c, REQUESTS, "Requests and new phones", NotificationManager.IMPORTANCE_DEFAULT)
        if (Build.VERSION.SDK_INT >= 33 && !nm.areNotificationsEnabled()) return
        val tap = open(c, ParentActivity::class.java, 0)
        fun post(id: Int, channel: String, title: String, body: String) = runCatching {
            nm.notify(id, Notification.Builder(c, channel).setSmallIcon(R.drawable.ic_stat_kindkeys).setContentTitle(title)
                .setContentText(body).setStyle(Notification.BigTextStyle().bigText(body)).setContentIntent(tap).setAutoCancel(true).build())
        }
        val alerts = feed.optJSONArray("alerts") ?: JSONArray()
        for (i in 0 until minOf(alerts.length(), 5)) {
            val a = alerts.getJSONObject(i)
            val who = a.optString("childName").ifEmpty { "Your child" }
            val kind = a.optString("kind")
            if (a.optString("level") == "sos") {
                // Loud and on top: a child asking for help.
                val sosNm = channel(c, SOS, "SOS", NotificationManager.IMPORTANCE_HIGH)
                runCatching {
                    sosNm.notify(1000 + a.optInt("id"), Notification.Builder(c, SOS).setSmallIcon(R.drawable.ic_stat_kindkeys)
                        .setContentTitle("SOS from $who").setContentText(a.optString("message")).setCategory(Notification.CATEGORY_ALARM)
                        .setContentIntent(tap).setAutoCancel(true).build())
                }
                continue
            }
            val title = when {
                kind == "place" -> a.optString("message").removeSuffix(".")
                kind == "search" -> "$who searched for something worrying"
                kind == "incoming" -> "$who was sent a hurtful message"
                a.optString("level") == "wellbeing" -> "$who may be struggling"
                a.optString("level") == "info" -> "ReThink on ${a.optString("deviceName").ifEmpty { "a phone" }}"
                else -> "$who sent a message ReThink warned about"
            }
            post(1000 + a.optInt("id"), ALERTS, title, if (kind == "place") (a.optString("deviceName").ifEmpty { "ReThink" }) else a.optString("message").take(200))
        }
        val requests = feed.optJSONArray("requests") ?: JSONArray()
        for (i in 0 until minOf(requests.length(), 5)) {
            val r = requests.getJSONObject(i)
            post(500_000 + r.optInt("id"), REQUESTS, "${r.optString("childName").ifEmpty { "Your child" }} is asking", requestText(r))
        }
        val links = feed.optJSONArray("links") ?: JSONArray()
        for (i in 0 until links.length()) {
            val l = links.getJSONObject(i)
            post(l.optString("id").hashCode(), REQUESTS, "A phone wants to link", "“${l.optJSONObject("device")?.optString("name") ?: "A phone"}” is waiting for your approval.")
        }
    }

    /** A change of name or picture a child asked for. */
    fun profileText(d: JSONObject): String {
        val name = d.optString("name").takeIf { it.isNotEmpty() && !d.isNull("name") }
        val pic = when { d.has("photo") && !d.isNull("photo") -> "a new picture"; d.optBoolean("removePhoto") -> "no picture"; else -> null }
        return when {
            name != null && pic != null -> "To be called $name, with $pic"
            name != null -> "To be called $name"
            pic == "no picture" -> "To remove their picture"
            else -> "For a new profile picture"
        }
    }

    fun requestText(r: JSONObject): String {
        val d = r.optJSONObject("detail") ?: JSONObject()
        val text = when (r.optString("kind")) {
            "time" -> "For ${Rules.duration(d.optInt("minutes", 15))} more" + (d.optString("name").takeIf { it.isNotEmpty() }?.let { " on $it" } ?: "")
            "app" -> "To use ${d.optString("name").ifEmpty { d.optString("package") }}"
            "profile" -> profileText(d)
            else -> "To visit ${d.optString("host")}"
        }
        val note = r.optString("note").takeIf { it.isNotEmpty() && !r.isNull("note") }
        return if (note != null) "$text · “$note”" else text
    }
}
