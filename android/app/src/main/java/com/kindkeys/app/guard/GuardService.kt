package com.kindkeys.app.guard

import android.accessibilityservice.AccessibilityService
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.content.ComponentName
import android.content.Intent
import android.graphics.Rect
import android.app.KeyguardManager
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.telecom.TelecomManager
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import android.view.inputmethod.InputMethodManager
import com.kindkeys.app.data.AlertQueue
import com.kindkeys.app.data.Block
import com.kindkeys.app.data.BlockKind
import com.kindkeys.app.data.History
import com.kindkeys.app.data.Notifier
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Rules
import com.kindkeys.app.data.Protections
import com.kindkeys.app.data.Sync
import com.kindkeys.app.data.SyncWorker
import com.kindkeys.app.data.Usage
import com.kindkeys.app.check.Level
import com.kindkeys.app.check.PhotoCheck
import com.kindkeys.app.check.ToxicityClassifier
import com.kindkeys.app.check.Verdict
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalTime
import java.util.UUID
import kotlin.math.abs

/**
 * ReThink protection. Works with the phone's own keyboard:
 *  1. Reads the text box being typed in (never password fields) and checks it on the phone.
 *  2. Shows a warning card above the text box when the message looks hurtful.
 *  3. If it can find the app's Send button, covers it so tapping Send asks "Are you sure?".
 *  4. If a flagged message is sent anyway, queues an alert for the parent with the message,
 *     the app and the chat name.
 * And applies the family's rules: downtime, school time, daily and app limits, blocked apps, new apps
 * waiting for a parent's OK, a locked phone, and blocked websites in browsers.
 */
class GuardService : AccessibilityService(), WarningOverlay.Listener {
    private lateinit var classifier: ToxicityClassifier
    private lateinit var overlay: WarningOverlay
    private lateinit var blocker: BlockOverlay
    private val handler = Handler(Looper.getMainLooper())
    private val ignored = HashSet<String>()
    private val prefs by lazy { Prefs(this) }

    // The text box currently being typed in.
    private var fieldKey: String? = null
    private var fieldPkg: String? = null
    private var fieldNode: AccessibilityNodeInfo? = null
    private var sendNode: AccessibilityNodeInfo? = null
    private var lastText = ""
    private var lastVerdict = Verdict.OK
    private var chatTitle: String? = null
    private var reportedText: String? = null
    /** Which box the message is in, by app and box (not window), so leaving the app and coming back is the same box. */
    private var fieldId: String? = null
    /**
     * The message whose warning was hidden. It stays hidden while that message is still being written, even after
     * leaving the app or closing the keyboard, until the box is emptied (sent or deleted) or the message becomes a
     * worry about the child's wellbeing. Tapping Send still asks "Are you sure?".
     */
    private var hidden: Hidden? = null
    private class Hidden(val field: String, val start: String, val wellbeing: Boolean)
    private var ownClearAt = 0L

    // The app on screen, for the family's rules.
    private var foreground: String? = null
    private var essentials: Set<String> = emptySet()
    private var usage: Usage.Day? = null
    private var usageAt = 0L
    private var lastUrlCheck = 0L
    private var lastVideoCheck = 0L
    private var wasLocked = false
    private var categories: Map<String, String?> = emptyMap()
    private var categoriesAt = 0L
    private var homes: Set<String> = emptySet()
    private var callApps: Set<String> = emptySet()
    /** The app whose block screen is up, and the one being closed (its card swiped away) after it. */
    private var blockedApp: String? = null
    private var closing: String? = null
    private var closingAt = 0L
    /** The website the browser was just taken back from: its block screen stays until OK. */
    private var siteHold: String? = null
    private var siteLeftAt = 0L
    private var shadeAt = 0L

    /**
     * The screen: turned off, nothing of ReThink's is left over the phone's own lock screen (which must work,
     * for emergency calls too); unlocked, the app in front is checked again. Turned on, the phone checks in.
     */
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                Intent.ACTION_SCREEN_OFF -> if (::blocker.isInitialized) blocker.hide()
                Intent.ACTION_SCREEN_ON -> if (prefs.isLinkedChild) Sync.soon(this@GuardService)
                Intent.ACTION_USER_PRESENT -> { usageAt = 0; inFront()?.let { check(it) } }
            }
        }
    }

    // Searches: a worrying one is reported once the child stops typing it (or opens its results page).
    private var pendingSearch: Triple<String, String, Verdict>? = null
    private val searchReported = LinkedHashSet<String>()
    private var lastSearchText = ""
    private val searchDone = Runnable { pendingSearch?.let { (t, pkg, v) -> reportSearch(t, pkg, v) }; pendingSearch = null }

    // The warning card follows the text box as the keyboard opens and closes, and the app's layout settles.
    private val reposition = Runnable { refreshOverlay() }
    private fun settle() {
        handler.removeCallbacks(reposition)
        for (ms in longArrayOf(120, 320, 650)) handler.postDelayed(reposition, ms)
    }

    // Settings that could switch ReThink off, locked while uninstall protection is on.
    private lateinit var notice: LockedNotice
    private var settingsCheckAt = 0L
    private var noticeAt = 0L

    override fun onServiceConnected() {
        instance = this
        classifier = ToxicityClassifier.get(this)
        overlay = WarningOverlay(this, this)
        blocker = BlockOverlay(this)
        notice = LockedNotice(this)
        ignored += "com.android.systemui"
        getSystemService(InputMethodManager::class.java).inputMethodList.forEach { ignored += it.packageName }
        essentials = essentialApps()
        homes = Usage.ignored(this) - setOf(packageName, "com.android.systemui", "android")
        callApps = CALL_APPS + setOfNotNull(runCatching { getSystemService(TelecomManager::class.java).defaultDialerPackage }.getOrNull())
        wasLocked = prefs.locked
        Usage.coverGone(this) // a block screen from before the guard restarted is long gone
        Quiet.follow(this, prefs.isLinkedChild && prefs.locked)
        if (prefs.isLinkedChild) Notifier.showProtectionOn(this)
        FilterVpn.ensure(this)
        PhotoCheck.follow(this, prefs.isLinkedChild && prefs.rules.photosOn)
        registerReceiver(screen, IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF); addAction(Intent.ACTION_SCREEN_ON); addAction(Intent.ACTION_USER_PRESENT)
        })
        Sync.soon(this)
        handler.post(tick)
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        handler.removeCallbacksAndMessages(null)
        closing = null // its steps were just cancelled
        blockedApp = null
        runCatching { unregisterReceiver(screen) }
        PhotoCheck.stop(this)
        if (::overlay.isInitialized) overlay.hide()
        if (::blocker.isInitialized) blocker.hide()
        if (::notice.isInitialized) notice.gone()
        Notifier.hideProtectionOn(this)
        SyncWorker.now(this)
        return super.onUnbind(intent)
    }

    override fun onInterrupt() = Unit

    override fun onAccessibilityEvent(e: AccessibilityEvent) {
        // The keyboard opening or closing (its window comes and goes; the event may name the keyboard's app, or
        // nothing): the warning goes with the keyboard and comes back with it.
        if (e.eventType == AccessibilityEvent.TYPE_WINDOWS_CHANGED && fieldNode != null && (overlay.showing || keyboardClosed || keyboardOpen)) {
            refreshOverlay(); settle()
        }
        val pkg = e.packageName?.toString() ?: return
        if (pkg == "com.android.systemui") { if (e.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) onSystemUi(e); return }
        if (pkg in ignored) return
        when (e.eventType) {
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED -> onTextChanged(e, pkg)
            AccessibilityEvent.TYPE_VIEW_CLICKED -> if (pkg != packageName) onClicked(e, pkg)
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED -> {
                if (pkg != packageName) { if (pkg == fieldPkg) { refreshOverlay(); settle() } else overlay.hide() }
                onAppShown(pkg, e)
                if (pkg in SettingsLock.PACKAGES) checkSettings(force = true)
            }
            AccessibilityEvent.TYPE_WINDOWS_CHANGED -> if (fieldNode == null) { refreshOverlay(); settle() }
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED -> {
                if (pkg in BROWSERS && pkg == foreground) checkWebsite(pkg)
                if (pkg == YOUTUBE && pkg == foreground) checkVideo(pkg)
                if (pkg == fieldPkg && (overlay.showing || keyboardClosed)) { handler.removeCallbacks(reposition); handler.postDelayed(reposition, 60) }
                if (pkg in SettingsLock.PACKAGES) checkSettings(force = false)
            }
        }
    }

    /** A locked Settings screen: straight back to the home screen, with a note saying why. */
    private fun checkSettings(force: Boolean) {
        if (!prefs.isLinkedChild || !prefs.setupDone) return
        val rules = prefs.rules
        if (!rules.uninstallProtection) return
        val now = SystemClock.elapsedRealtime()
        if (!force && now - settingsCheckAt < 400) return
        settingsCheckAt = now
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() !in SettingsLock.PACKAGES) return
        val what = SettingsLock.locked(this, root, rules) ?: return
        performGlobalAction(GLOBAL_ACTION_HOME)
        if (now - noticeAt > 2500) {
            noticeAt = now
            notice.show(when (what) {
                "time" -> "Date and time are locked by your parent, so time limits stay right."
                "developer", "reset", "users", "dns" -> "That setting is locked by your parent while ReThink protects this phone."
                else -> "ReThink's settings are locked by your parent. Ask them if something needs changing."
            })
        }
    }

    // ---- the family's rules --------------------------------------------------------------------------

    /** Phone calls, emergency calls, home screens, Settings and ReThink always work. */
    private fun essentialApps(): Set<String> {
        val dialer = runCatching { getSystemService(TelecomManager::class.java).defaultDialerPackage }.getOrNull()
        return Usage.ignored(this) + setOfNotNull(
            dialer, "com.android.phone", "com.android.server.telecom", "com.android.emergency", "com.google.android.dialer",
            "com.android.settings", "com.google.android.permissioncontroller", "com.android.permissioncontroller",
            "com.google.android.packageinstaller", "com.android.packageinstaller",
        )
    }

    private fun onAppShown(pkg: String, e: AccessibilityEvent) {
        // Only full screens count, not pop-ups or keyboards.
        val isActivity = e.className?.let { cls -> runCatching { packageManager.getActivityInfo(ComponentName(pkg, cls.toString()), 0) }.isSuccess } ?: false
        // ReThink's own covers (this block screen, the warning card) aren't an app being opened: counting them
        // made the app behind look newly opened when the cover went, so its block screen came back a second time.
        if (pkg == packageName && !isActivity) return
        if (!isActivity && pkg != foreground && packageManager.getLaunchIntentForPackage(pkg) == null) return
        if (pkg != foreground) {
            foreground = pkg
            check(pkg)
        }
    }

    private fun todayUsage(): Usage.Day {
        val now = SystemClock.elapsedRealtime()
        val cached = usage
        if (cached != null && now - usageAt < 20_000) return cached
        return Usage.today(this).also { usage = it; usageAt = now }
    }

    /** The category an app says it's in (games, social...), for category limits. Read again every 10 minutes. */
    private fun categoryOf(pkg: String): String? {
        val now = SystemClock.elapsedRealtime()
        if (now - categoriesAt > 600_000 || (pkg !in categories && now - categoriesAt > 30_000)) {
            categories = Usage.apps(this).associate { it.pkg to it.category }
            categoriesAt = now
        }
        return categories[pkg]
    }

    /** Covers [pkg] if the rules don't allow it now, or uncovers it if they do. */
    private fun check(pkg: String) {
        // A parent's lock covers everything, every app and the home screen, with notifications silent. Only a call
        // (ringing or going on), emergency calls and alarms come through.
        if (prefs.isLinkedChild && prefs.locked) {
            Quiet.follow(this, true)
            // A call: while it rings the lock steps aside (Android shows the call over whatever is in front), and
            // while it goes on, the call screen and home screen come through. It's back as soon as the call ends.
            val call = callState()
            callWasOn = call != CALL_NONE
            handler.removeCallbacks(callWatch)
            handler.postDelayed(callWatch, 1500)
            val callThrough = call == CALL_RINGING || (call == CALL_ON && (pkg in callApps || pkg in homes))
            if (pkg == packageName || pkg in LOCK_ALLOWED || callThrough) {
                if (blocker.showing) blocker.hide()
            } else {
                blocker.show(Block(BlockKind.LOCKED, "Phone Locked", ""), pkg, Usage.label(this, pkg), onDone = {})
            }
            return
        }
        Quiet.follow(this, false)
        // A blocked app being closed: its block screen stays up till that's done (a few seconds at most).
        if (closing != null && SystemClock.elapsedRealtime() - closingAt < 6000) return
        closing = null
        if (!prefs.isLinkedChild || pkg == packageName || pkg in essentials) {
            if (blocker.showing && pkg != packageName) {
                // The browser just sent back to the home screen from a blocked website: its block screen stays till OK.
                if (siteHold != null && blocker.target == siteHold && pkg in homes &&
                    SystemClock.elapsedRealtime() - siteLeftAt < 2500) return
                // Home (or recent apps) from a blocked app's screen: it's closed fully, as OK does.
                val app = blockedApp
                if (app != null && blocker.target == app && pkg in homes) closeFully(app) else blocker.hide()
            }
            return
        }
        val rules = prefs.rules
        val name = Usage.label(this, pkg)
        val today = LocalDate.now()
        val time = LocalTime.now()
        val day = today.dayOfWeek.value % 7 // Sunday = 0
        val waiting = prefs.pendingApps.toMutableSet()
        // A new app while new apps need approval: ask the server (it makes the request), and wait.
        if (rules.approveNew && pkg !in prefs.knownApps && prefs.knownApps.isNotEmpty() && packageManager.getLaunchIntentForPackage(pkg) != null) {
            waiting += pkg
            Sync.soon(this)
        }
        val block = rules.appBlock(pkg, name, day, time.hour * 60 + time.minute, { todayUsage().minutes }, prefs.bonusMinutes(today.toString()), prefs.locked, waiting,
            extraNow = System.currentTimeMillis() < prefs.bonusUntil, categoryOf = ::categoryOf)
        if (block != null) {
            blockedApp = pkg
            blocker.show(block, pkg, name, onDone = { closeFully(pkg) })
        } else if (blocker.showing && blocker.target == pkg) {
            blocker.hide()
        } else if (pkg in BROWSERS) {
            checkWebsite(pkg)
        }
    }

    /** Reads the address in a browser and covers websites the family's rules don't allow. */
    private fun checkWebsite(pkg: String) {
        if (!prefs.isLinkedChild) return
        val now = SystemClock.elapsedRealtime()
        if (now - lastUrlCheck < 700) return
        lastUrlCheck = now
        val root = rootInActiveWindow ?: return
        val bar = BROWSERS[pkg]?.let { id -> root.findAccessibilityNodeInfosByViewId(id)?.firstOrNull() } ?: return
        if (bar.isFocused) return // still typing
        val address = bar.text?.toString()?.trim().orEmpty()
        if (address.contains(' ')) { // the search, shown in the bar
            History.add(this, "search", address, null, pkg, Usage.label(this, pkg))
            worrying(address)?.let { v -> reportSearch(address, pkg, v) }
            return
        }
        if (address.isEmpty()) return
        if (address.startsWith("about:") || address.contains("://newtab")) return // the browser's own blank pages
        val host = address.removePrefix("https://").removePrefix("http://").substringBefore('/').substringBefore(':').lowercase()
        val rules = prefs.rules
        val query = rules.searchQuery(address)
        query?.let { q -> worrying(q)?.let { v -> reportSearch(q, pkg, v) } }
        val block = rules.siteBlock(host)
        // For the parent's history: the search, or the website with its page's title.
        if (block == null && host.contains('.')) {
            val path = address.substringAfter(host, "").substringBefore('?')
            val title = pageTitle(root)
            when {
                query != null -> History.add(this, "search", query, null, pkg, Usage.label(this, pkg))
                // YouTube in the browser: the video, as YouTube's own app would show it.
                host.removePrefix("www.").removePrefix("m.") == "youtube.com" && (path.startsWith("/watch") || path.startsWith("/shorts/")) ->
                    title?.removeSuffix(" - YouTube")?.trim()?.takeIf { it.isNotEmpty() && it != "YouTube" }?.let { History.add(this, "video", it, null, pkg, Usage.label(this, pkg)) }
                else -> History.add(this, "site", host.removePrefix("www.").removePrefix("m."), title, pkg, Usage.label(this, pkg))
            }
        }
        val safe = if (block == null) rules.safeSearchUrl(address) else null
        when {
            block != null -> {
                val fresh = !(blocker.showing && blocker.target == host)
                blocker.show(block, pkg, Usage.label(this, pkg), host, onDone = { siteHold = null })
                if (fresh) leaveSite(pkg, host)
            }
            safe != null -> blocker.show(
                Block(BlockKind.SAFE_SEARCH, "Use SafeSearch", "Your parent turned on SafeSearch, which keeps search results family-friendly."),
                pkg, Usage.label(this, pkg), host, onDone = { blocker.backBehind() }, safeUrl = safe,
            )
            blocker.showing && blocker.target != pkg && blocker.target != siteHold -> blocker.hide()
        }
    }

    /** The open page's title, as the browser tells accessibility services (the web page's own top node). */
    private fun pageTitle(root: AccessibilityNodeInfo): String? {
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var seen = 0
        while (queue.isNotEmpty() && seen++ < 400) {
            val n = queue.removeFirst()
            if (n.className?.toString() == "android.webkit.WebView") {
                return (n.text ?: n.contentDescription)?.toString()?.trim()?.takeIf { it.isNotEmpty() && !it.contains("://") }
            }
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
        }
        return null
    }

    /**
     * The YouTube video playing, for the parent's history: its title and channel, read from the watch page while
     * it's open (YouTube names these parts of its screen), at most every few seconds.
     */
    private fun checkVideo(pkg: String) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastVideoCheck < 3000 || !prefs.isLinkedChild) return
        lastVideoCheck = now
        val root = rootInActiveWindow ?: return
        if (root.packageName?.toString() != pkg) return
        fun byId(id: String) = root.findAccessibilityNodeInfosByViewId("$pkg:id/$id")?.firstOrNull()
        // The watch page: the player is on screen, with the video's details under it.
        if (byId("watch_player") == null && byId("player_view") == null) return
        val title = (byId("title") ?: byId("video_title"))?.let { (it.text ?: it.contentDescription)?.toString() }?.trim()
        if (title.isNullOrEmpty() || title.length < 2) return
        val channel = (byId("channel_name") ?: byId("owner_name") ?: byId("channel_title"))?.let { (it.text ?: it.contentDescription)?.toString() }
        History.add(this, "video", title, channel, pkg, Usage.label(this, pkg))
    }

    /**
     * Takes the browser's tab off a blocked website straight away, under its block screen, so the site isn't still
     * open (and covered all over again) the next time the browser is opened: the tab goes to a blank page, or where
     * that can't be done, back a page. The block screen stays until OK.
     */
    private fun leaveSite(pkg: String, host: String) {
        siteHold = host
        siteLeftAt = SystemClock.elapsedRealtime()
        handler.postDelayed({
            if (blocker.target != host) return@postDelayed
            blankTab(pkg) { blanked ->
                if (!blanked && blocker.target == host) {
                    siteLeftAt = SystemClock.elapsedRealtime()
                    blocker.backBehind()
                }
            }
        }, 250)
    }

    /** The browser's window, read under the block screen (which is the active window while it's up). */
    private fun browserRoot(pkg: String): AccessibilityNodeInfo? =
        runCatching { windows }.getOrDefault(emptyList()).firstNotNullOfOrNull { w -> w.root?.takeIf { it.packageName == pkg } }

    private fun barText(pkg: String): String? {
        val root = browserRoot(pkg) ?: return null
        val id = BROWSERS[pkg] ?: return null
        return root.findAccessibilityNodeInfosByViewId(id)?.firstOrNull()?.text?.toString()
    }

    /**
     * Opens about:blank in the browser's own tab, the one on the blocked website (browsers reuse the tab when asked
     * for a page as themselves). [done] says whether the tab got there.
     */
    private fun blankTab(pkg: String, done: (Boolean) -> Unit) {
        val opened = runCatching {
            startActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse("about:blank")).setPackage(pkg)
                .putExtra(android.provider.Browser.EXTRA_APPLICATION_ID, pkg).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.isSuccess
        if (!opened) { done(false); return }
        handler.postDelayed({ done(barText(pkg)?.startsWith("about:") == true) }, 900)
    }

    /**
     * Closes a blocked app the way swiping it away in recent apps does, so it isn't left running (or playing) in the
     * background, then goes to the home screen, all under its block screen. Where recent apps can't be read, it
     * just goes home.
     */
    private fun closeFully(pkg: String) {
        if (closing != null) return
        closing = pkg
        closingAt = SystemClock.elapsedRealtime()
        blocker.keep()
        pauseMedia()
        val showing = card(pkg) != null
        if (!showing) performGlobalAction(GLOBAL_ACTION_RECENTS)
        var tries = 0
        val step = object : Runnable {
            override fun run() {
                val card = card(pkg)
                if (card == null && ++tries < 8) { handler.postDelayed(this, 150); return }
                val closed = card?.let { runCatching { closeCard(it) }.getOrDefault(false) } ?: false
                handler.postDelayed({
                    performGlobalAction(GLOBAL_ACTION_HOME)
                    // Long enough for recent apps to finish sliding away, so it's the home screen that shows.
                    handler.postDelayed({ closing = null; blockedApp = null; blocker.hide() }, 800)
                }, if (closed) 450 else 0)
            }
        }
        handler.postDelayed(step, if (showing) 0 else 350)
    }

    /** [pkg]'s card in recent apps, while they're on screen. */
    private fun card(pkg: String): AccessibilityNodeInfo? {
        val label = Usage.label(this, pkg)
        for (w in runCatching { windows }.getOrDefault(emptyList())) {
            val root = w.root ?: continue
            val home = root.packageName?.toString() ?: continue
            if (home !in homes) continue
            val cards = runCatching { root.findAccessibilityNodeInfosByViewId("$home:id/task") }.getOrNull().orEmpty()
            val card = cards.firstOrNull { it.contentDescription?.toString() == label }
                ?: cards.firstOrNull { it.contentDescription?.toString()?.startsWith(label) == true }
            if (card != null) return card
        }
        return null
    }

    /** Closes a card in recent apps with the launcher's own Close action, which is what swiping it away does. */
    private fun closeCard(card: AccessibilityNodeInfo): Boolean {
        val home = card.packageName?.toString() ?: return false
        val closeId = runCatching { packageManager.getResourcesForApplication(home).getIdentifier("accessibility_close", "string", home) }.getOrDefault(0)
        val action = card.actionList.firstOrNull { (closeId != 0 && it.id == closeId) || it.label?.toString()?.lowercase() in CLOSE_WORDS }
            ?: return false
        return card.performAction(action.id)
    }

    /** Stops what's playing: a blocked app's video or music shouldn't carry on in the background. */
    private fun pauseMedia() = runCatching {
        val audio = getSystemService(AudioManager::class.java)
        for (a in intArrayOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) audio.dispatchMediaKeyEvent(KeyEvent(a, KeyEvent.KEYCODE_MEDIA_PAUSE))
    }

    /** A phone call ringing, going on, or neither: Android's audio mode says so, without reading the phone's state. */
    private fun callState(): Int = when (getSystemService(AudioManager::class.java).mode) {
        AudioManager.MODE_RINGTONE -> CALL_RINGING
        AudioManager.MODE_IN_CALL, AudioManager.MODE_IN_COMMUNICATION -> CALL_ON
        AudioManager.MODE_CALL_SCREENING -> if (Build.VERSION.SDK_INT >= 30) CALL_RINGING else CALL_NONE
        else -> CALL_NONE
    }

    private fun callGoingOn() = callState() != CALL_NONE

    /** While locked: a call starting or ending is noticed within a couple of seconds, so the lock steps aside or comes back. */
    private var callWasOn = false
    private val callWatch = object : Runnable {
        override fun run() {
            if (!prefs.isLinkedChild || !prefs.locked) return
            if (callGoingOn() != callWasOn) inFront()?.let { check(it) } ?: run { callWasOn = !callWasOn }
            handler.postDelayed(this, 1500)
        }
    }

    /** While locked, the notification shade and quick settings close as soon as they open (unless a call rings). */
    private fun onSystemUi(e: AccessibilityEvent) {
        if (!prefs.isLinkedChild || !prefs.locked || callGoingOn()) return
        val now = SystemClock.elapsedRealtime()
        if (now - shadeAt < 250) return
        shadeAt = now
        if (Build.VERSION.SDK_INT >= 31) {
            performGlobalAction(GLOBAL_ACTION_DISMISS_NOTIFICATION_SHADE)
        } else {
            val words = (e.text.joinToString(" ") + " " + (e.contentDescription ?: "")).lowercase()
            if ("shade" in words || "quick settings" in words) performGlobalAction(GLOBAL_ACTION_BACK)
        }
    }

    /**
     * Every 30 seconds while the screen is on: limits can run out, and downtime can start, mid-app. And the phone
     * checks in with the server from here, rather than when Android lets a background job run (which can be hours
     * for an app that's rarely opened), so a parent's lock, Play Sound or new rules arrive quickly.
     */
    private val tick = object : Runnable {
        override fun run() {
            val screenOn = getSystemService(PowerManager::class.java).isInteractive
            // Not over the phone's own lock screen, which must work (for emergency calls too).
            val keyguard = getSystemService(KeyguardManager::class.java).isKeyguardLocked
            if (screenOn && !keyguard && prefs.isLinkedChild) {
                usageAt = 0
                inFront()?.let { check(it) }
                Sync.due(this@GuardService)
            }
            handler.postDelayed(this, 30_000)
        }
    }

    /** New rules, extra time or a lock arrived from the parent. */
    private fun onRulesChanged() {
        if (!prefs.isLinkedChild) {
            blocker.hide()
            Quiet.off(this)
            Notifier.hideProtectionOn(this)
            PhotoCheck.follow(this, false)
            return
        }
        Quiet.follow(this, prefs.locked)
        PhotoCheck.follow(this, prefs.rules.photosOn)
        Notifier.showProtectionOn(this)
        // Locked or unlocked: the lock screen shows or goes at once, over whatever's in front (it no longer
        // just turns the screen off, which left a black screen with nothing saying why).
        if (prefs.locked != wasLocked) usageAt = 0
        wasLocked = prefs.locked
        usageAt = 0
        inFront()?.let { check(it) }
    }

    /**
     * The app in front: the last one seen opening, or, when none has been seen since ReThink started (or the phone
     * was already on its home screen when it was locked), whichever window Android says is active.
     */
    private fun inFront(): String? = foreground ?: runCatching { rootInActiveWindow?.packageName?.toString() }.getOrNull()
        ?.takeIf { it !in ignored && it != packageName }
        ?.also { foreground = it }

    // ---- checking messages -----------------------------------------------------------------------------

    private fun onTextChanged(e: AccessibilityEvent, pkg: String) {
        val node = e.source ?: return
        if (e.isPassword || node.isPassword) {
            resetField(null, null)
            overlay.hide()
            return
        }
        if (!node.isEditable) return
        val text = boxText(node) ?: e.text.joinToString("")
        // A browser's own address or search bar (not a box on a web page): not a message. Searches are checked on
        // their own (see searchTyped); a web address typed there is the search being made.
        if (isBrowser(pkg) && !onWebPage(node)) {
            searchTyped(if (text.trim().contains(' ') || !text.contains('.')) text else "", pkg)
            return
        }
        if (isSearchBox(node)) {
            if (fieldKey != null && fieldPkg == pkg) { resetField(null, null); overlay.hide() }
            searchTyped(text, pkg)
            return
        }
        val key = pkg + "|" + (node.viewIdResourceName ?: "") + "|" + e.windowId
        if (key != fieldKey) resetField(key, pkg)
        fieldNode = node
        fieldId = pkg + "|" + (node.viewIdResourceName ?: "")
        if (text != lastText && keyboardTop() == null) keyboardClosed = false // typing on a keyboard plugged in
        boxChanged(node, pkg, text, atOnce = e.removedCount < 0 || e.removedCount >= 2)
    }

    /** What's in a text box, with the grey "Message #general" hint some apps report as text counted as empty. */
    private fun boxText(node: AccessibilityNodeInfo): String? {
        if (node.isShowingHintText) return ""
        val t = node.text?.toString() ?: return null
        return if (node.hintText?.toString()?.let { it.isNotEmpty() && it == t } == true) "" else t
    }

    /**
     * The message box now holds [text], told by the app or found by reading the box again (Discord empties its box
     * on Send without saying so). [atOnce]: more than one character went at a time, as when a message is sent.
     */
    private fun boxChanged(node: AccessibilityNodeInfo, pkg: String, text: String, atOnce: Boolean) {
        // Emptied while we watched (sent or deleted): the next message is warned about afresh. (A box that has
        // only just appeared may be empty for a moment before the app puts its draft back, so that doesn't count.)
        if (text.isBlank() && lastText.isNotBlank()) hidden = null
        // The app emptied the box in one go after the text had several characters: it was sent.
        // (Deleting with backspace empties it one character at a time, so that's not counted.)
        val clearedAtOnce = text.isBlank() && lastText.trim().length >= 2 && atOnce
        if (clearedAtOnce && SystemClock.uptimeMillis() - ownClearAt > 1500) report(lastText, lastVerdict)
        if (text.isBlank()) reportedText = null // the same message sent again later is reported again

        if (text != lastText) {
            lastText = text
            val before = lastVerdict
            lastVerdict = Topics.judge(classifier.classify(text), text)
            if (lastVerdict.notifyParent && !before.notifyParent && chatTitle == null) {
                chatTitle = node.window?.root?.let { ChatTitle.find(it, pkg, this) }
            }
        }
        refreshOverlay()
    }

    // ---- searches ----------------------------------------------------------------------------------

    /** A search box: YouTube's, TikTok's, Google's... found by its name or its "Search" hint. */
    private fun isSearchBox(node: AccessibilityNodeInfo): Boolean {
        val id = node.viewIdResourceName?.substringAfter(":id/")?.lowercase().orEmpty()
        val hint = node.hintText?.toString()?.lowercase().orEmpty()
        return "search" in id || "query" in id || hint.startsWith("search")
    }

    /**
     * A search box or address bar now says [text]. A worrying search is reported once the child stops typing it,
     * or straight away when the bar changes all at once (Enter: browsers empty the bar or put the web address in it
     * at once, which used to lose the search). Typing on past it ("goon" → "goonies") or deleting it drops it.
     */
    private fun searchTyped(text: String, pkg: String) {
        val t = text.trim()
        val before = lastSearchText
        lastSearchText = t
        val v = if (t.length >= 3) worrying(t) else null
        if (v != null) {
            handler.removeCallbacks(searchDone)
            pendingSearch = Triple(t, pkg, v)
            handler.postDelayed(searchDone, 2500)
            return
        }
        val pending = pendingSearch ?: return
        val typedOn = t.length > before.length && t.startsWith(before, ignoreCase = true)
        val deleting = before.startsWith(t, ignoreCase = true) && before.length - t.length == 1
        handler.removeCallbacks(searchDone)
        pendingSearch = null
        // Changed all at once (emptied, or a web address put in): the search was made.
        if (!typedOn && !deleting && pending.second == pkg) reportSearch(pending.first, pending.second, pending.third)
    }

    /** A web browser: one of the known ones, or whichever this phone opens web links in. */
    private fun isBrowser(pkg: String): Boolean = pkg in BROWSERS || pkg in OTHER_BROWSERS || pkg == defaultBrowser

    private val defaultBrowser: String? by lazy {
        runCatching {
            packageManager.resolveActivity(Intent(Intent.ACTION_VIEW, android.net.Uri.parse("https://example.com")).addCategory(Intent.CATEGORY_BROWSABLE),
                android.content.pm.PackageManager.MATCH_DEFAULT_ONLY)?.activityInfo?.packageName
        }.getOrNull()?.takeIf { it != "android" }
    }

    /** Is this box part of a web page (a chat on a website, say), rather than the browser's own bar? */
    private fun onWebPage(node: AccessibilityNodeInfo): Boolean {
        var n: AccessibilityNodeInfo? = node
        var up = 0
        while (n != null && up++ < 30) {
            if (n.className?.toString() == "android.webkit.WebView") return true
            n = n.parent
        }
        return false
    }

    /** Is a search worrying: hurtful, a sign of struggling, or for adult content? */
    private fun worrying(q: String): Verdict? {
        val v = Topics.judge(classifier.classify(q), q)
        if (v.notifyParent) return v
        return SearchCheck.check(q)
    }

    private fun reportSearch(q: String, pkg: String, v: Verdict) {
        if (!prefs.isLinkedChild) return
        val rules = prefs.rules
        if (!rules.searchAlerts || (v.level == Level.WELLBEING && !rules.wellbeingAlerts)) return
        // Once per search, however the browser wrote it (Chrome's bar can add invisible characters or other spaces).
        if (!searchReported.add(SearchCheck.forms(q).first())) return
        while (searchReported.size > 100) searchReported.remove(searchReported.first())
        AlertQueue.add(
            this,
            JSONObject()
                .put("clientId", UUID.randomUUID().toString())
                .put("kind", "search")
                .put("category", v.category)
                .put("level", v.apiLevel)
                .put("score", v.score)
                .put("reason", v.reason)
                .put("message", q.take(300))
                .put("appPackage", pkg)
                .put("appName", Usage.label(this, pkg))
                .put("occurredAt", System.currentTimeMillis()),
        )
    }

    private fun onClicked(e: AccessibilityEvent, pkg: String) {
        if (pkg != fieldPkg || lastText.isBlank()) return
        val n = e.source ?: return
        if (looksLikeSend(n)) report(lastText, lastVerdict)
        // Any tap in the chat may have sent the message: look at the box again shortly, so the warning goes.
        if (overlay.showing || keyboardClosed) settle()
    }

    private var keyboardOpen = false
    private var keyboardClosed = false

    private fun resetField(key: String?, pkg: String?) {
        fieldKey = key
        fieldPkg = pkg
        fieldNode = null
        sendNode = null
        lastText = ""
        lastVerdict = Verdict.OK
        chatTitle = null
        reportedText = null
    }

    /** Is the warning for the message in the box hidden? See [hidden]. */
    private fun isHidden(): Boolean {
        val h = hidden ?: return false
        if (h.field != fieldId) return false
        if (lastVerdict.level == Level.WELLBEING && !h.wellbeing) return false
        val n = minOf(12, h.start.length, lastText.length)
        return n > 0 && lastText.trimStart().take(n).equals(h.start.trimStart().take(n), ignoreCase = true)
    }

    /** Would the parent be told if this were sent? Depends on the phone being linked and the parent's settings. */
    private fun parentWillKnow(v: Verdict): Boolean {
        if (!v.notifyParent || !prefs.isLinkedChild) return false
        val rules = prefs.rules
        return if (v.level == Level.WELLBEING) rules.wellbeingAlerts else rules.keyboardAlerts
    }

    private fun refreshOverlay() {
        val node = fieldNode
        if (node == null || !node.refresh()) { overlay.hide(soon = true); return }
        // The keyboard closed: the warning goes with it, at once, and comes back when it opens again.
        val kb = keyboardTop()
        if (kb != null) { keyboardOpen = true; keyboardClosed = false } else if (keyboardOpen) { keyboardOpen = false; keyboardClosed = true }
        if (keyboardClosed) { overlay.hide(); return }
        // What the box says now: some apps (Discord) empty it on Send without telling, so the warning would stay.
        val now = boxText(node)
        if (now != null && now != lastText && fieldPkg != null) {
            boxChanged(node, fieldPkg!!, now, atOnce = lastText.length - now.length >= 2)
            return
        }
        if (!lastVerdict.showWarning || !prefs.rules.warnings) {
            // Gone while typing (the next word made it read as fine, say): a moment's grace, so it doesn't flicker.
            overlay.hide(soon = lastText.isNotBlank())
            return
        }
        val fieldBounds = Rect().also { node.getBoundsInScreen(it) }
        sendNode = findSendButton(node)
        val sendBounds = sendNode?.let { s -> Rect().also { s.getBoundsInScreen(it) } }
        overlay.show(
            verdict = lastVerdict,
            fieldBounds = fieldBounds,
            sendBounds = sendBounds,
            parentWillKnow = parentWillKnow(lastVerdict),
            minimized = isHidden(),
            keyboardTop = keyboardTop(),
        )
    }

    /** The top of the on-screen keyboard, if one is open. */
    private fun keyboardTop(): Int? = runCatching {
        windows.firstOrNull { it.type == AccessibilityWindowInfo.TYPE_INPUT_METHOD }?.let { w -> Rect().also { w.getBoundsInScreen(it) }.top }
    }.getOrNull()

    private fun report(text: String, v: Verdict) {
        if (!v.notifyParent || text.isBlank() || text == reportedText) return
        reportedText = text
        if (!parentWillKnow(v)) return
        val pkg = fieldPkg
        AlertQueue.add(
            this,
            JSONObject()
                .put("clientId", UUID.randomUUID().toString())
                .put("level", v.apiLevel)
                .put("category", v.category)
                .put("score", v.score)
                .put("reason", v.reason)
                .put("message", text.take(2000))
                .put("appPackage", pkg)
                .put("appName", pkg?.let { Usage.label(this, it) })
                .put("recipient", (chatTitle ?: fieldNode?.window?.root?.let { ChatTitle.find(it, pkg ?: "", this) })
                    ?.takeUnless { IncomingWatch.ownName(it, prefs.childName) }) // never "to" the child themselves
                .put("occurredAt", System.currentTimeMillis()),
        )
    }

    // ---- WarningOverlay.Listener --------------------------------------------------------------

    override fun onDeleteMessage() {
        val node = fieldNode ?: return
        ownClearAt = SystemClock.uptimeMillis()
        node.refresh()
        node.performAction(
            AccessibilityNodeInfo.ACTION_SET_TEXT,
            Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "") },
        )
    }

    override fun onSendAnyway() {
        report(lastText, lastVerdict)
        val send = sendNode
        overlay.hide()
        if (send != null && send.refresh()) send.performAction(AccessibilityNodeInfo.ACTION_CLICK)
    }

    override fun onDismiss() {
        fieldId?.let { hidden = Hidden(it, lastText, lastVerdict.level == Level.WELLBEING) }
        refreshOverlay()
    }

    // ---- finding the Send button ----------------------------------------------------------------

    private fun sendLabel(n: AccessibilityNodeInfo) =
        listOfNotNull(n.contentDescription, n.text, n.viewIdResourceName?.substringAfter(":id/")).joinToString(" ")

    /** The app's Send button: "Send", not "Send a gift", "Send a sticker" or "Send a voice message". */
    private fun looksLikeSend(n: AccessibilityNodeInfo): Boolean {
        val label = sendLabel(n)
        return SEND.containsMatchIn(label) && !NOT_SEND.containsMatchIn(label)
    }

    private fun findSendButton(field: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val root = field.window?.root ?: return null
        val fb = Rect().also { field.getBoundsInScreen(it) }
        val maxSize = (140 * resources.displayMetrics.density).toInt()
        val maxDy = (160 * resources.displayMetrics.density).toInt()
        var best: AccessibilityNodeInfo? = null
        var bestDist = Int.MAX_VALUE
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var visited = 0
        while (queue.isNotEmpty() && visited++ < 800) {
            val n = queue.removeFirst()
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
            if (n.isEditable || !n.isVisibleToUser || !looksLikeSend(n)) continue
            var target: AccessibilityNodeInfo? = n
            var up = 0
            while (target != null && !target.isClickable && up++ < 3) target = target.parent
            if (target == null || !target.isClickable || !target.isEnabled) continue
            val r = Rect().also { target.getBoundsInScreen(it) }
            if (r.width() !in 1..maxSize || r.height() !in 1..maxSize) continue
            val dy = abs(r.centerY() - fb.centerY())
            if (dy > maxDy) continue
            // A button called just "Send" (or "Send message") wins over one that only mentions sending.
            val plain = PLAIN_SEND.matches(sendLabel(n).trim())
            val dist = dy + abs(r.centerX() - fb.right) - if (plain) 100_000 else 0
            if (dist < bestDist) {
                best = target
                bestDist = dist
            }
        }
        return best
    }

    companion object {
        private val SEND = Regex("(?i)(^|[^a-z])send([^a-z]|$)|send_?button|btn_?send|send_?message|send_?btn")
        /** Buttons that mention sending but send something else (Discord's "Send a gift" sits right by its Send). */
        private val NOT_SEND = Regex("(?i)gift|nitro|sticker|\\bgifs?\\b|emoji|attach|photo|image|picture|camera|voice|audio|record|\\bmic|location|money|payment|\\bpay\\b|file|invite|friend|later|schedul|reaction|poll")
        private val PLAIN_SEND = Regex("(?i)send( message| button)?|send_?(button|btn|message)|btn_?send")

        /** Browsers whose bar isn't known by name: every box of theirs outside a web page is the address bar. */
        private val OTHER_BROWSERS = setOf(
            "company.thebrowser.arc", "com.chrome.dev", "com.chrome.canary", "com.vivaldi.browser", "com.opera.gx",
            "com.opera.mini.native", "com.sec.android.app.sbrowser.beta", "org.mozilla.firefox_beta", "org.mozilla.focus",
            "com.kiwibrowser.browser", "com.ecosia.android", "com.google.android.googlequicksearchbox", "com.mi.globalbrowser",
            "com.UCMobile.intl", "com.yandex.browser",
        )

        /** Browsers, and the id of their address bar. */
        const val YOUTUBE = "com.google.android.youtube"
        val BROWSERS = mapOf(
            "com.android.chrome" to "com.android.chrome:id/url_bar",
            "com.chrome.beta" to "com.chrome.beta:id/url_bar",
            "com.brave.browser" to "com.brave.browser:id/url_bar",
            "com.microsoft.emmx" to "com.microsoft.emmx:id/url_bar",
            "com.sec.android.app.sbrowser" to "com.sec.android.app.sbrowser:id/location_bar_edit_text",
            "org.mozilla.firefox" to "org.mozilla.firefox:id/mozac_browser_toolbar_url_view",
            "com.opera.browser" to "com.opera.browser:id/url_field",
            "com.duckduckgo.mobile.android" to "com.duckduckgo.mobile.android:id/omnibarTextInput",
        )

        /** While locked: what can still come up by itself: Android's emergency calls and SOS, and alarms. */
        private val LOCK_ALLOWED = setOf(
            "com.android.phone", "com.android.emergency", "com.google.android.apps.safetyhub",
            "com.google.android.deskclock", "com.android.deskclock", "com.sec.android.app.clockpackage",
        )

        /** The phone's call screens, which come through a lock while a call rings or goes on. */
        private val CALL_APPS = setOf(
            "com.android.server.telecom", "com.google.android.dialer", "com.android.dialer", "com.android.incallui",
            "com.samsung.android.incallui", "com.samsung.android.dialer",
        )

        private const val CALL_NONE = 0
        private const val CALL_RINGING = 1
        private const val CALL_ON = 2

        /** What launchers call closing a card in recent apps, where they don't use Launcher3's own words. */
        private val CLOSE_WORDS = setOf("close", "dismiss", "remove", "clear")

        @Volatile private var instance: GuardService? = null

        /** Called when new rules arrive; safe from any thread. */
        fun rulesChanged() {
            val s = instance ?: return
            s.handler.post { s.onRulesChanged() }
        }
    }
}

/** Reads the conversation name at the top of a chat screen (best effort, works in most messaging apps). */
object ChatTitle {
    private val KNOWN_IDS = mapOf(
        "com.whatsapp" to "com.whatsapp:id/conversation_contact_name",
        "com.whatsapp.w4b" to "com.whatsapp.w4b:id/conversation_contact_name",
    )
    private val STATUS_TEXT = Regex(
        "(?i)^(online|offline|typing.*|last seen.*|active.*|tap here.*|\\d{1,2}:\\d{2}.*|chats?|messages?|search.*|back|more options)$",
    )

    fun find(root: AccessibilityNodeInfo, pkg: String, service: AccessibilityService): String? {
        KNOWN_IDS[pkg]?.let { id ->
            root.findAccessibilityNodeInfosByViewId(id)?.firstOrNull()?.text?.toString()?.trim()
                ?.takeIf { it.isNotEmpty() }?.let { return it }
        }
        val topLimit = (service.resources.displayMetrics.heightPixels * 0.16).toInt()
        val appLabel = Usage.label(service, pkg)
        var best: Pair<Rect, String>? = null
        val queue = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var visited = 0
        while (queue.isNotEmpty() && visited++ < 500) {
            val n = queue.removeFirst()
            val r = Rect().also { n.getBoundsInScreen(it) }
            if (r.top > topLimit) continue
            for (i in 0 until n.childCount) n.getChild(i)?.let { queue.add(it) }
            val t = n.text?.toString()?.trim()
            if (t.isNullOrEmpty() || t.length > 50 || n.isEditable || !n.isVisibleToUser || r.height() <= 0) continue
            if (STATUS_TEXT.matches(t) || t.equals(appLabel, ignoreCase = true)) continue
            val b = best
            if (b == null || r.top < b.first.top || (r.top == b.first.top && r.left < b.first.left)) best = r to t
        }
        return best?.second
    }
}
