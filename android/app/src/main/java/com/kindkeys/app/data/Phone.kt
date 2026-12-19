package com.kindkeys.app.data

import android.Manifest
import android.app.AppOpsManager
import android.app.admin.DevicePolicyManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.RingtoneManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import com.kindkeys.app.guard.AdminReceiver
import com.kindkeys.app.guard.FilterVpn
import com.kindkeys.app.guard.GuardService
import com.kindkeys.app.guard.IncomingWatch
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Screen time from Android's own usage records (needs Usage Access, turned on during setup). */
object Usage {
    fun hasAccess(c: Context): Boolean {
        val ops = c.getSystemService(AppOpsManager::class.java)
        val mode = if (Build.VERSION.SDK_INT >= 29) ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        else @Suppress("DEPRECATION") ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), c.packageName)
        return mode == AppOpsManager.MODE_ALLOWED
    }

    class Day(val minutes: Map<String, Int>, val opens: Map<String, Int>)

    /**
     * Minutes each app was on screen today, from midnight. Home screens and ReThink itself don't count.
     * Each of an app's screens is timed by itself (from when it's shown until it's paused), because moving between
     * two screens of one app shows the new one before the old one stops; timing by app alone lost those minutes.
     */
    fun today(c: Context, now: Long = System.currentTimeMillis()): Day {
        if (!hasAccess(c)) return Day(emptyMap(), emptyMap())
        val start = LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        // Asked for a year past now, keeping only what's happened by now: if the phone's clock was ever set ahead and
        // back (by a child, say), Android files today's records under that future date, and asking up to now alone
        // would leave them out, showing no screen time until then.
        val events = runCatching { c.getSystemService(UsageStatsManager::class.java).queryEvents(start, now + 366 * 86_400_000L) }.getOrNull()
            ?: return Day(emptyMap(), emptyMap())
        val list = ArrayList<Shown>()
        val e = UsageEvents.Event()
        var tick = 0L
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            if (e.timeStamp > now) continue
            val kind = when (e.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> Shown.RESUMED
                UsageEvents.Event.ACTIVITY_PAUSED -> Shown.PAUSED
                UsageEvents.Event.ACTIVITY_STOPPED -> Shown.STOPPED
                UsageEvents.Event.SCREEN_NON_INTERACTIVE -> Shown.SCREEN_OFF
                UsageEvents.Event.DEVICE_SHUTDOWN, UsageEvents.Event.DEVICE_STARTUP -> Shown.POWER
                // Anything else only says the phone was on then (see Shown.POWER); one every 10 seconds is plenty.
                else -> if (e.timeStamp - tick >= 10_000) { tick = e.timeStamp; Shown.OTHER } else continue
            }
            list += Shown(e.packageName ?: continue, e.className, kind, e.timeStamp)
        }
        list.sortBy { it.at } // records filed under different dates come back one date at a time
        return count(list, start, now, ignored(c), covered(c, now))
    }

    // While ReThink's block or lock screen is up, the app behind it is still "on screen" as far as Android knows,
    // but nobody is using it: those minutes don't count (or a lock would use up a child's daily time).

    /** ReThink's block or lock screen just went up. */
    fun coverShown(c: Context, now: Long = System.currentTimeMillis()) {
        val p = Prefs(c)
        if (p.raw(COVER_SINCE) == null) p.raw(COVER_SINCE, now.toString())
    }

    /** ReThink's block or lock screen just went away. */
    fun coverGone(c: Context, now: Long = System.currentTimeMillis()) {
        val p = Prefs(c)
        val since = p.raw(COVER_SINCE)?.toLongOrNull() ?: return
        val kept = spans(p.raw(COVERED)).filter { it.last > now - 2 * 86_400_000L } + listOf(since..now)
        p.raw(COVERED, kept.joinToString(";") { "${it.first}-${it.last}" })
        p.raw(COVER_SINCE, null)
    }

    /** The times ReThink's screens covered the phone lately, the one up now included. */
    fun covered(c: Context, now: Long = System.currentTimeMillis()): List<LongRange> {
        val p = Prefs(c)
        return spans(p.raw(COVERED)) + listOfNotNull(p.raw(COVER_SINCE)?.toLongOrNull()?.let { it..now })
    }

    private fun spans(s: String?): List<LongRange> = s.orEmpty().split(';').mapNotNull { part ->
        val (a, b) = part.split('-').takeIf { it.size == 2 } ?: return@mapNotNull null
        val from = a.toLongOrNull() ?: return@mapNotNull null
        val to = b.toLongOrNull() ?: return@mapNotNull null
        from..to
    }

    private const val COVERED = "covered"
    private const val COVER_SINCE = "cover_since"

    /** One of the phone's records of a screen being shown or hidden (for [count]). */
    class Shown(val pkg: String, val screen: String?, val kind: Int, val at: Long) {
        companion object {
            const val RESUMED = 1; const val PAUSED = 2; const val SCREEN_OFF = 3; const val STOPPED = 4
            /** The phone starting up, or shutting down (which Android may only write down when it next starts). */
            const val POWER = 5
            /** Something else happened: the phone was on then. */
            const val OTHER = 6
        }
    }

    /**
     * Adds up [list] (oldest first) into minutes and opens per app, from [start] to [now]. Apps in [skip] don't count,
     * and nor do times in [covered] (ReThink's block or lock screen was over them).
     *
     * An app counts while any of its screens is shown, once however many are. A screen hidden that wasn't seen shown
     * today counts from midnight only if it was paused (shown until then); a late "stopped" for it doesn't. If the
     * phone went off without warning (a crash, a flat battery), what was open counts until the last thing that
     * happened before, not until the phone was switched on again.
     */
    fun count(list: List<Shown>, start: Long, now: Long, skip: Set<String>, covered: List<LongRange> = emptyList()): Day {
        val ms = HashMap<String, Long>()
        val opens = HashMap<String, Int>()
        val open = HashMap<String, Pair<String, Long>>() // screen -> (app, shown since)
        val since = HashMap<String, Long>() // app -> on screen since, while any of its screens is
        val seen = HashSet<String>()
        var last: String? = null
        var latest = start
        var before = start // the last moment, before the latest one, that anything happened
        fun add(pkg: String, from: Long, to: Long) {
            if (to <= from) return
            val hidden = covered.sumOf { (minOf(to, it.last) - maxOf(from, it.first)).coerceAtLeast(0) }
            if (to - from > hidden) ms[pkg] = (ms[pkg] ?: 0) + (to - from - hidden)
        }
        fun shown(key: String, pkg: String, at: Long) {
            open[key] = pkg to at
            since[pkg] = minOf(since[pkg] ?: at, at)
        }
        fun hidden(key: String, at: Long) {
            val (pkg, from) = open.remove(key) ?: return
            if (open.values.none { it.first == pkg }) since.remove(pkg)?.let { add(pkg, it, maxOf(at, from)) }
        }
        fun allHidden(at: Long) {
            for (key in open.keys.toList()) hidden(key, at)
            last = null
        }
        for (e in list) {
            if (e.at > latest) { before = latest; latest = e.at }
            val key = e.pkg + "/" + (e.screen ?: "")
            when (e.kind) {
                Shown.RESUMED -> {
                    if (key !in open) shown(key, e.pkg, e.at)
                    if (e.pkg != last && e.pkg !in skip) opens[e.pkg] = (opens[e.pkg] ?: 0) + 1
                    last = e.pkg
                    seen += key
                }
                Shown.PAUSED, Shown.STOPPED -> {
                    if (key in open) hidden(key, e.at)
                    else if (e.kind == Shown.PAUSED && key !in seen) { shown(key, e.pkg, start); hidden(key, e.at) } // shown since before midnight
                    seen += key
                }
                Shown.SCREEN_OFF -> allHidden(e.at)
                Shown.POWER -> allHidden(before)
            }
        }
        for (key in open.keys.toList()) hidden(key, now)
        return Day(wholeMinutes(ms.filterKeys { it !in skip }), opens)
    }

    /**
     * Whole minutes per app that add up to the day's whole minutes. Rounding each app down by itself lost up to a minute
     * an app (and every app used for under a minute), so a phone with many apps showed far less than it was used.
     * Apps used for under a minute are kept, at 0, so the server's figure for them is put right too.
     */
    fun wholeMinutes(ms: Map<String, Long>): Map<String, Int> {
        val out = ms.mapValues { (it.value / 60_000).toInt() }.toMutableMap()
        var left = (ms.values.sum() / 60_000).toInt() - out.values.sum()
        for (pkg in ms.keys.sortedByDescending { ms.getValue(it) % 60_000 }) {
            if (left <= 0) break
            out[pkg] = out.getValue(pkg) + 1
            left--
        }
        return out
    }

    /** Packages that never count: ReThink, home screens, the system UI and keyboards. */
    fun ignored(c: Context): Set<String> {
        val pm = c.packageManager
        val home = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0).map { it.activityInfo.packageName }
        return (home + listOf(c.packageName, "com.android.systemui", "android")).toSet()
    }

    data class App(val pkg: String, val name: String, val category: String?)

    /** Apps with an icon on the home screen. */
    fun apps(c: Context): List<App> {
        val pm = c.packageManager
        return pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
            .map { it.activityInfo.packageName }.distinct().filter { it != c.packageName }
            .mapNotNull { pkg ->
                val info = runCatching { pm.getApplicationInfo(pkg, 0) }.getOrNull() ?: return@mapNotNull null
                App(pkg, pm.getApplicationLabel(info).toString(), category(info))
            }.sortedBy { it.name.lowercase() }
    }

    /** An app's icon as a small PNG (64 px), base64, for the parent to see beside its alerts. */
    fun iconPng(c: Context, pkg: String): String? = runCatching {
        val d = c.packageManager.getApplicationIcon(pkg)
        val size = 64
        val bmp = android.graphics.Bitmap.createBitmap(size, size, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(canvas)
        val out = java.io.ByteArrayOutputStream()
        bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
        bmp.recycle()
        out.toByteArray().takeIf { it.size <= 10 * 1024 }?.let { android.util.Base64.encodeToString(it, android.util.Base64.NO_WRAP) }
    }.getOrNull()

    fun label(c: Context, pkg: String): String = runCatching {
        c.packageManager.getApplicationLabel(c.packageManager.getApplicationInfo(pkg, 0)).toString()
    }.getOrDefault(if (".settings" in pkg) "Settings" else pkg)

    private fun category(info: ApplicationInfo) = when (info.category) {
        ApplicationInfo.CATEGORY_GAME -> "game"
        ApplicationInfo.CATEGORY_AUDIO -> "audio"
        ApplicationInfo.CATEGORY_VIDEO -> "video"
        ApplicationInfo.CATEGORY_IMAGE -> "image"
        ApplicationInfo.CATEGORY_SOCIAL -> "social"
        ApplicationInfo.CATEGORY_NEWS -> "news"
        ApplicationInfo.CATEGORY_MAPS -> "maps"
        ApplicationInfo.CATEGORY_PRODUCTIVITY -> "productivity"
        else -> null
    }

    fun usageJson(day: Day, c: Context) = JSONArray().apply {
        for ((pkg, m) in day.minutes) put(JSONObject().put("package", pkg).put("name", label(c, pkg)).put("minutes", m).put("opens", day.opens[pkg] ?: 0))
    }
}

/** What's switched on, so a parent can see it, and is told if something is switched off. */
object Protections {
    fun guard(c: Context): Boolean {
        val list = Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        return list.split(':').any {
            val cn = ComponentName.unflattenFromString(it)
            cn?.packageName == c.packageName && cn.className == GuardService::class.java.name
        }
    }

    fun admin(c: Context) = c.getSystemService(DevicePolicyManager::class.java).isAdminActive(ComponentName(c, AdminReceiver::class.java))

    fun location(c: Context) = c.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        c.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    fun backgroundLocation(c: Context) = Build.VERSION.SDK_INT < 29 ||
        c.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED

    /** Private DNS set by hand to a service that isn't a family one: lookups would go round the website filter. */
    fun privateDnsBypass(c: Context): Boolean {
        val mode = Settings.Global.getString(c.contentResolver, "private_dns_mode")
        val host = Settings.Global.getString(c.contentResolver, "private_dns_specifier").orEmpty()
        return mode == "hostname" && !host.contains("family")
    }

    /** Can ReThink read notifications, to check incoming messages? */
    fun incoming(c: Context): Boolean {
        val list = Settings.Secure.getString(c.contentResolver, "enabled_notification_listeners") ?: return false
        return list.split(':').any { ComponentName.unflattenFromString(it) == ComponentName(c, IncomingWatch::class.java) }
    }

    fun notifications(c: Context) = c.getSystemService(android.app.NotificationManager::class.java).areNotificationsEnabled()

    fun status(c: Context, rules: Rules): JSONObject {
        val p = JSONObject()
            .put("guard", guard(c))
            .put("usageAccess", Usage.hasAccess(c))
            .apply { if (rules.uninstallProtection) put("deviceAdmin", admin(c)) }
            .put("notifications", notifications(c))
        if (rules.locationOn) p.put("location", location(c))
        if (FilterVpn.wanted(rules)) p.put("webFilter", FilterVpn.allowed(c) && !privateDnsBypass(c))
        if (rules.incomingOn) p.put("incoming", incoming(c))
        if (rules.photosOn) p.put("photos", com.kindkeys.app.check.PhotoCheck.allowed(c))
        // Ways round ReThink it can't switch off itself, only notice: the parent is told if they change.
        p.put("autoTime", Settings.Global.getInt(c.contentResolver, Settings.Global.AUTO_TIME, 1) == 1)
        p.put("noDebugging", Settings.Global.getInt(c.contentResolver, Settings.Global.DEVELOPMENT_SETTINGS_ENABLED, 0) == 0)
        val battery = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = battery?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = battery?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1
        val plugged = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
        return JSONObject().put("protections", p).apply {
            if (level >= 0 && scale > 0) put("battery", level.toDouble() / scale)
            put("charging", plugged)
        }
    }
}

/** The phone's location, for a parent who turned on location sharing (and a child who allowed it). */
object Locator {
    /** A fresh fix if Android gives one within [waitSeconds], otherwise the newest it knows. Blocking. */
    fun current(c: Context, waitSeconds: Long = 20): Location? {
        if (!Protections.location(c)) return null
        val lm = c.getSystemService(LocationManager::class.java)
        val providers = lm.getProviders(true)
        var best: Location? = null
        if (Build.VERSION.SDK_INT >= 30) {
            val provider = listOf(LocationManager.FUSED_PROVIDER, LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).firstOrNull { it in providers }
            if (provider != null) {
                val latch = CountDownLatch(1)
                runCatching {
                    lm.getCurrentLocation(provider, null, c.mainExecutor) { best = it; latch.countDown() }
                    latch.await(waitSeconds, TimeUnit.SECONDS)
                }
            }
        }
        if (best == null) {
            best = providers.mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
        }
        return best
    }

    /** The newest location Android already knows, without waiting (for SOS). */
    fun lastKnown(c: Context): Location? {
        if (!Protections.location(c)) return null
        val lm = c.getSystemService(LocationManager::class.java)
        return lm.getProviders(true).mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
    }

    fun json(l: Location) = JSONObject().put("lat", l.latitude).put("lon", l.longitude).put("accuracy", l.accuracy.toDouble()).put("at", l.time)
}

/** "Play Sound": rings the phone loudly for 30 seconds, even on silent, so it can be found. */
object Ringer {
    private var playing: android.media.Ringtone? = null

    fun ring(c: Context) = Handler(Looper.getMainLooper()).post {
        stop()
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM) ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        val tone = RingtoneManager.getRingtone(c, uri) ?: return@post
        tone.audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
        val am = c.getSystemService(AudioManager::class.java)
        runCatching { am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0) }
        tone.play()
        playing = tone
        Notifier.showRinging(c)
        Handler(Looper.getMainLooper()).postDelayed({ stop(); Notifier.hideRinging(c) }, 30_000)
    }

    fun stop() {
        playing?.stop()
        playing = null
    }
}
