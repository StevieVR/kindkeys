package com.kindkeys.app.ui

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.InputType
import android.text.format.DateUtils
import android.util.Base64
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.EditText
import android.widget.ImageView
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.kindkeys.app.R
import com.kindkeys.app.data.Api
import com.kindkeys.app.data.ApiException
import com.kindkeys.app.data.Notifier
import com.kindkeys.app.data.ParentFeedWorker
import com.kindkeys.app.data.Push
import com.kindkeys.app.data.Prefs
import com.kindkeys.app.data.Rules
import com.kindkeys.app.data.Schedule
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** A parent's phone: the family, each child's limits and phones, alerts, requests and settings. */
/**
 * What an alert is about (the server sends it as "category"): its name, its symbol, and what a parent can do, for
 * a message the child sent, one they got, or a search. The same words as the website's and the iPhone app's.
 */
private val ALERT_TYPES: Map<String, ParentActivityAlertType> = linkedMapOf(
    "bullying" to ParentActivityAlertType("Bullying", "bubble.warning", mapOf(
        "sent" to listOf("Talk with them calmly, in private. Ask what was going on before they sent it.",
            "Help them think about how it felt for the person who read it.",
            "Agree together on how to put it right, like saying sorry.",
            "If it keeps happening, their school may be able to help."),
        "received" to listOf("Tell them they're not in trouble, and that you're glad you know.",
            "They shouldn't reply. Keep the messages in case they're needed.",
            "Block and report the person in the app.",
            "If it's someone from school, let the school know."))),
    "mental_health" to ParentActivityAlertType("Mental Health", "heart", mapOf("any" to listOf(
        "Find a quiet time to check in. Ask how they've been feeling, and listen without judging.",
        "Take it seriously, even if it seems small or like a joke.",
        "If you think they may be in danger, call 112 or 999 now.",
        "Their doctor can help, and so can Samaritans, any time, on 116 123."))),
    "eating" to ParentActivityAlertType("Eating & Body Image", "fork.knife", mapOf("any" to listOf(
        "Ask gently how they feel about food and their body. Try not to comment on weight or looks.",
        "Keep talk of diets, and of good and bad foods, out of home.",
        "If you're worried, talk to their doctor. Eating disorders are easier to treat early."))),
    "sexual" to ParentActivityAlertType("Sexual Content", "eye.slash", mapOf(
        "sent" to listOf("Talk calmly about what's OK to share, and that messages and pictures can be saved and passed on.",
            "Ask who they were talking to, and whether they know them in real life.",
            "Stay calm, so they'll come to you next time."),
        "received" to listOf("Ask whether they know the person, and how the message made them feel.",
            "Remind them they never have to reply, or send anything back.",
            "Block and report anyone who sends sexual messages to a child."),
        "search" to listOf("Talk openly about what they were looking for, and answer their questions honestly for their age.",
            "The Website Filter can block adult sites."))),
    "drugs" to ParentActivityAlertType("Drugs & Alcohol", "pill", mapOf("any" to listOf(
        "Ask what they know and what they've heard from friends, without lecturing.",
        "Be honest about the risks, and let them know they can always call you for a lift, no questions asked.",
        "Look out for other changes, in friends, sleep, mood or money."))),
    "violence" to ParentActivityAlertType("Violence", "bolt", mapOf("any" to listOf(
        "Ask what was said, and whether anyone could be hurt.",
        "If someone was threatened or a weapon was mentioned, take it seriously: tell the school, or the police.",
        "Help them find other ways to deal with anger, like walking away or talking to you."))),
    "grooming" to ParentActivityAlertType("Predators", "person.slash", mapOf("any" to listOf(
        "Ask how they know this person. An adult who flatters them, asks for secrets or pictures, or wants to talk somewhere private is a warning sign.",
        "Make sure they know they're not in trouble for telling you.",
        "Keep the messages, block the person, and report them to the app and to the police."))),
    "nudity" to ParentActivityAlertType("Nudity", "photo", mapOf("any" to listOf(
        "The picture stayed on their phone. ReThink only tells you it may show nudity.",
        "Talk calmly about why sharing pictures like this is risky, even with someone they trust.",
        "If an adult asked for it, or it's being passed around, tell the police."))),
    "sos" to ParentActivityAlertType("SOS", "sos", mapOf("any" to listOf(
        "Call them now.",
        "If you can't reach them and you're worried, call 112 or 999.",
        "Where they were when they pressed it is on the map."))),
    "places" to ParentActivityAlertType("Places", "mappin", emptyMap()),
    "notice" to ParentActivityAlertType("Notice", "shield", emptyMap()),
)

private class ParentActivityAlertType(val title: String, val icon: String, val tips: Map<String, List<String>>)

class ParentActivity : IosActivity() {
    private val prefs by lazy { Prefs(this) }
    private val main = Handler(Looper.getMainLooper())
    private var family: JSONObject? = null
    private var alerts = JSONArray()
    private var requests = JSONArray()
    /** The family's data, waiting for the parent to choose where to save it. */
    private var exportJson: String? = null
    private var loadError: String? = null
    private var tab = "family"
    private var pushed: (() -> Unit)? = null
    /** A child's page as last drawn, and how far down it was when one of its own pages opened: coming back goes there again. */
    private var childShown: Page? = null
    private var childY = 0
    private var page: Page? = null
    private var saveTask: Runnable? = null
    private var linkPoll: Runnable? = null
    private var resumed = false

    private val token get() = prefs.parentToken
    private val api get() = prefs.api

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (token == null) return signOut()
        // Back from a theme change: the same tab, with what it showed, straight away.
        intent.getStringExtra("tab")?.let { t ->
            tab = t
            shown?.let { (f, a, q) -> family = f; alerts = a; requests = q }
        }
        render()
        intent.getIntExtra("scroll", 0).takeIf { it > 0 }?.let { page?.scrollTo(it) }
        // Alerts and requests show as notifications from the start, on every parent's phone, unless they turn them off.
        if (!prefs.parentNotificationsSet) { prefs.parentNotificationsSet = true; setNotifications(true) }
        else Push.sendParentSoon(this) // so an SOS reaches this phone in seconds (only calls the server if something changed)
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        live = this
        refresh()
        main.postDelayed(timer, 4_000)
        if (mapView != null) { pollLive(); locateMe(ask = false, center = false) }
    }

    override fun onPause() {
        resumed = false
        if (live === this) live = null
        main.removeCallbacks(timer)
        main.removeCallbacks(livePoll)
        stopMe()
        super.onPause()
    }

    override fun onDestroy() {
        dropMap()
        super.onDestroy()
    }

    // While ReThink is open on a tab, it asks every 4 seconds whether anything changed in the family (a tiny answer:
    // /v1/family/pulse) and fetches the rest only then, so a new alert, request or minute of screen time shows up
    // within seconds, sliding in. Everything is fetched again once a minute too, for what the pulse doesn't cover.
    // An SOS or alert wake-up from the server (PushService) checks at once.
    private var pulseSeen: String? = null
    private var lastFull = 0L
    private val timer = object : Runnable {
        override fun run() {
            pulse()
            main.postDelayed(this, 4_000)
        }
    }

    private fun pulse() {
        val t = token ?: return
        if (pushed != null || tab == "map" || family == null) return
        bg({ api.get("/v1/family/pulse", t).optString("v") }) { r ->
            r.onSuccess { v ->
                val changed = pulseSeen != null && v != pulseSeen
                pulseSeen = v
                if (changed || android.os.SystemClock.uptimeMillis() - lastFull > 60_000) refresh(live = true)
            }
        }
    }

    /** Ids of what's shown, as the rows are tagged ("alert:12", "request:3"). */
    private fun idsOf(list: JSONArray, kind: String) = (0 until list.length()).mapTo(HashSet()) { "$kind:${list.optJSONObject(it)?.optLong("id")}" }

    /** After a live update: rows that weren't there before slide in where they now are. */
    private fun arrived(before: Set<String>) {
        if (Motion.reduced(this)) return
        val root = page?.content ?: return
        fun walk(v: View) {
            val tag = v.tag as? String
            if (tag != null && (tag.startsWith("alert:") || tag.startsWith("request:")) && tag !in before) {
                v.alpha = 0f
                v.translationY = -dpf(10f)
                v.animate().alpha(1f).translationY(0f).setDuration(420).setInterpolator(Motion.emphasizedIn).start()
            }
            if (v is ViewGroup) for (i in 0 until v.childCount) walk(v.getChildAt(i))
        }
        walk(root)
    }

    // ---- data and navigation -----------------------------------------------------------------------

    private fun refresh(live: Boolean = false, then: () -> Unit = {}) {
        val t = token ?: return
        lastFull = android.os.SystemClock.uptimeMillis()
        val before = if (live && family != null) idsOf(alerts, "alert") + idsOf(requests, "request") else null
        bg({ Triple(api.get("/v1/family", t), api.get("/v1/alerts?limit=200", t), api.get("/v1/requests", t)) }) { r ->
            r.onSuccess { (f, a, q) ->
                family = f; alerts = a.optJSONArray("alerts") ?: JSONArray(); requests = q.optJSONArray("requests") ?: JSONArray()
                shown = Triple(f, alerts, requests)
                // For the greeting when ReThink is opened with a fingerprint or face.
                f.optJSONObject("me")?.let { me ->
                    prefs.myName = me.optString("name").ifEmpty { null }
                    prefs.myPhoto = if (me.isNull("photo")) null else me.optString("photo").ifEmpty { null }
                    PasscodeSync.heard(prefs, me) // changed on another phone? It's checked with the server next time
                }
                loadError = null
                if (pushed == null && tab != "map") {
                    render(keepScroll = true)
                    before?.let { arrived(it) }
                }
                then()
            }.onFailure {
                if (it is ApiException && it.code == 401) return@onFailure signOut()
                loadError = friendly(it)
                if (pushed == null && family == null && tab != "map") render()
            }
        }
    }

    /** Runs a call to the server, then [ok] on success; failures show an alert. */
    private fun call(work: (Api, String) -> JSONObject, ok: (JSONObject) -> Unit = {}) {
        val t = token ?: return signOut()
        val a = api
        bg({ work(a, t) }) { r ->
            r.onSuccess(ok).onFailure {
                if (it is ApiException && it.code == 401) signOut()
                else iosAlert("Something Went Wrong", friendly(it), listOf(AlertButton("OK")))
            }
        }
    }

    private fun render(keepScroll: Boolean = false) {
        val y = if (keepScroll) page?.scrollY ?: 0 else 0
        pushed = null
        dropMap()
        when (tab) {
            "map" -> mapTab()
            "alerts" -> alertsTab()
            "settings" -> settingsTab()
            else -> familyTab()
        }
        if (y > 0) page?.scrollTo(y)
    }

    private fun tabs() = TabBar(this, listOf(Triple("family", "Family", "person.2"), Triple("map", "Map", "map"),
        Triple("alerts", "Alerts", "bell"), Triple("settings", "Settings", "gear")), tab) {
        tab = it
        render()
    }

    /** Shows a page pushed on top of the tabs. */
    private fun open(view: () -> Unit) {
        page?.let { if (it === childShown) childY = it.scrollY }
        stopLinkPoll()
        dropMap()
        hint(IosActivity.Move.PUSH)
        pushed = view
        view()
    }

    /** Goes back to an earlier page that isn't a tab (a child's page, from one of its own pages): it slides back in. */
    private fun backTo(view: () -> Unit) {
        stopLinkPoll()
        hint(IosActivity.Move.POP)
        pushed = view
        view()
    }

    private fun close() {
        stopLinkPoll()
        hint(IosActivity.Move.POP)
        flushSave()
        render()
        refresh()
    }

    private fun page(p: Page): Page { page = p; return p }

    // ---- family -----------------------------------------------------------------------------------------

    private fun familyTab() {
        val f = family
        val p = page(Page(this, f?.optJSONObject("family")?.optString("name") ?: "Family", tabs = tabs()))
        if (f == null) {
            loadError?.let { p.subtitle(it) } ?: p.loading(Bones.FAMILY)
            return
        }
        val sos = (0 until alerts.length()).map { alerts.getJSONObject(it) }
            .filter { it.optString("level") == "sos" && System.currentTimeMillis() - it.optLong("receivedAt") < 86_400_000L }
        if (sos.isNotEmpty()) p.section("SOS", "In an emergency, call 112 or 999.") {
            for (a in sos) row(a.optString("message"), sub = ago(a.optLong("receivedAt")) + if (a.isNull("lat")) " · location unknown" else " · Show on Map",
                icon = icon("sos"), chevron = true, bold = true) { if (!a.isNull("lat")) showOnMap(pinOf(a)) else open { alertDetail(a.optLong("id"), listOf(a.optLong("id")), null) } }
        }
        val kids = f.optJSONArray("children") ?: JSONArray()
        needsAttention(p, (0 until kids.length()).map { kids.getJSONObject(it) }, link = true)
        if (requests.length() > 0) p.section("Requests") { for (i in 0 until requests.length()) requestRow(this, requests.getJSONObject(i)) }
        if (kids.length() == 0) {
            p.hero("person.2", "Add Your First Child", "Then link their phone and choose their limits.", still = true)
        } else p.section {
            for (i in 0 until kids.length()) {
                val c = kids.getJSONObject(i)
                val r = row(c.optString("name"), sub = childSummary(c), icon = avatar(c.optString("name"), 44, c.photo()), chevron = true, bold = true) {
                    open { childPage(c.getString("id")) }
                }
                r.contentDescription = c.optString("name")
            }
        }
        p.section { action("Add Child", icon = icon("plus")) { addChild() } }
    }

    /**
     * Needs Attention: each phone with something switched off or gone quiet, kept at the top until it's put right
     * (an alert says once when it happens; this stays). On the Family tab a row opens the child's page.
     */
    private fun needsAttention(p: Page, kids: List<JSONObject>, link: Boolean) {
        val found = kids.flatMap { c ->
            val ds = c.optJSONArray("devices") ?: JSONArray()
            (0 until ds.length()).map { Triple(c, ds.getJSONObject(it), trouble(ds.getJSONObject(it))) }
        }.filter { it.third.isNotEmpty() }
        if (found.isEmpty()) return
        p.section("Needs Attention", "Fix these on the phone itself, or ask your child to.") {
            for ((c, dev, what) in found) row(dev.optString("name"), sub = what.joinToString(" · "), icon = icon("exclamationmark.triangle"), bold = true,
                onClick = if (link) ({ open { childPage(c.getString("id")) } }) else null)
        }
    }

    /**
     * What's wrong with a phone or computer now: protections it says are off (a phone only reports the ones its
     * parent turned on), or no word from it for longer than it should be (as the server's QUIET).
     */
    private fun trouble(dev: JSONObject): List<String> {
        val out = mutableListOf<String>()
        val platform = dev.optString("platform")
        val last = dev.optLong("lastSeen")
        val quiet = when (platform) { "ios" -> 3 * 86_400_000L; "computer" -> 4 * 86_400_000L; else -> 12 * 3_600_000L }
        if (last > 0 && System.currentTimeMillis() - last > quiet) out += "${if (platform == "computer") "Last checked" else "Last seen"} ${ago(last).replaceFirstChar { it.lowercase() }}"
        dev.optJSONObject("status")?.optJSONObject("protections")?.let { pr ->
            for (k in pr.keys()) if (!pr.optBoolean(k, true)) out += when (k) {
                "keyboardInUse" -> "ReThink Keyboard not used for a day"
                "noDebugging" -> "Developer Options on"
                else -> "${PROTECTION_NAMES[k] ?: k} off"
            }
        }
        return out
    }

    private fun childSummary(c: JSONObject): String {
        val devices = c.optJSONArray("devices")
        val n = devices?.length() ?: 0
        // ReThink for Computers checks an iPhone too: counted as a computer, not a phone.
        val computers = (0 until n).count { devices?.optJSONObject(it)?.optString("platform") == "computer" }
        val phones = n - computers
        return listOfNotNull(
            if (n == 0) "No phone linked" else null,
            phones.takeIf { it > 0 }?.let { if (it == 1) "1 phone" else "$it phones" },
            computers.takeIf { it > 0 }?.let { if (it == 1) "1 computer" else "$it computers" },
            c.optInt("todayMinutes").takeIf { it > 0 }?.let { "${Rules.duration(it)} today" },
            c.optInt("alertsToday").takeIf { it > 0 }?.let { if (it == 1) "1 alert" else "$it alerts" },
        ).joinToString(" · ")
    }

    private fun requestRow(s: Section, r: JSONObject, childName: String? = null) {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; tag = "request:${r.optLong("id")}" }
        val who = childName ?: r.optString("childName").ifEmpty { "Your child" }
        val title = TextView(this).apply {
            text = "$who is asking"; textSize = 16f; typeface = Fonts.medium; setTextColor(col(R.color.ink))
        }
        val words = TextView(this).apply { text = Notifier.requestText(r); textSize = 15f; setTextColor(col(R.color.muted)); setPadding(0, dp(2), 0, 0) }
        // Asking for a new picture: the picture, so the parent sees it before deciding.
        val d = r.optJSONObject("detail")
        val asked = d?.takeIf { r.optString("kind") == "profile" }?.let { if (it.has("photo") && !it.isNull("photo")) it.optString("photo") else null }
        if (r.optString("kind") == "profile" && (asked != null || d?.optBoolean("removePhoto") == true)) {
            box.addView(LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL; setPadding(0, 0, 0, dp(10))
                addView(avatar(who, 48, asked))
                addView(LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; addView(title); addView(words) },
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginStart = dp(14) })
            })
        } else {
            box.addView(title)
            box.addView(words.apply { setPadding(0, dp(2), 0, dp(10)) })
        }
        val buttons = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        buttons.addView(capsule("Don't Allow", prominent = false, small = true) { decide(r, false) }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = dp(8) })
        buttons.addView(capsule("Allow", small = true) { decide(r, true) }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        box.addView(buttons)
        s.view(box)
    }

    private fun decide(r: JSONObject, allow: Boolean) {
        call({ a, t -> a.post("/v1/requests/${r.getLong("id")}", t, JSONObject().put("decision", if (allow) "approve" else "deny")) }) {
            val who = r.optString("childName").ifEmpty { "your child" }
            toast(if (allow) "Allowed. $who will see it." else "Not allowed. $who will see your answer.", if (allow) "checkmark" else "xmark", aboveTabs = true)
            refresh { pushed?.invoke() }
        }
    }

    private fun addChild() {
        val name = outlinedField("First name", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS)
        var born: String? = null
        val date = birthField("Date of birth (optional)") { born = it }
        iosAlert("Add Child", "Next, you'll link their phone.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Add") {
                val body = JSONObject().put("name", name.text.toString().trim())
                born?.let { body.put("birthDate", it) }
                call({ a, t -> a.post("/v1/children", t, body) }) { j ->
                    refresh()
                    open { linkPhone(j.getJSONObject("child")) }
                }
            },
        ), listOf(name, date))
    }

    /** Daily limits being turned on with no hours chosen yet: 2 hours on school days, 3 at weekends. */
    private fun startingLimits(st: JSONObject) {
        val days = st.optJSONArray("dailyMinutes")
        if (days != null && (0 until days.length()).any { !days.isNull(it) }) return
        st.put("dailyMinutes", JSONArray(listOf(180, 120, 120, 120, 120, 120, 180)))
    }

    // ---- one child ----------------------------------------------------------------------------------------

    private fun childPage(id: String, keepScroll: Boolean = false, returning: Boolean = false) {
        val t = token ?: return
        val y = if (keepScroll) page?.scrollY ?: 0 else if (returning) childY else 0
        if (!keepScroll) page(Page(this, null, back = { close() }, large = false)).loading(Bones.CHILD)
        bg({ api.get("/v1/children/$id", t) to api.get("/v1/children/$id/usage?days=7", t) }) { r ->
            r.onSuccess { (d, week) -> if (pushed != null) { renderChild(d, week, rise = !keepScroll && !returning); if (y > 0) page?.scrollTo(y) } }
                .onFailure { if (it is ApiException && it.code == 404) close() else page?.subtitle(friendly(it)) }
        }
    }

    /** A child's page. [rise]: it has just opened, so the week's bars grow up from the bottom (not each time it's drawn again). */
    private fun renderChild(d: JSONObject, week: JSONObject, rise: Boolean = false) {
        val c = d.getJSONObject("child")
        val id = c.getString("id")
        val name = c.optString("name")
        val policy = c.getJSONObject("policy")
        val devices = c.optJSONArray("devices") ?: JSONArray()
        val hasIPhone = (0 until devices.length()).any { devices.getJSONObject(it).optString("platform") == "ios" }
        val save: () -> Unit = { queueSave(id, policy) }
        val redraw: () -> Unit = { val y = page?.scrollY ?: 0; renderChild(d, week); page?.scrollTo(y) }
        val p = page(Page(this, name, back = { close() }, action = "Edit" to { open { editChild(c) } }, large = false))
        childShown = p

        // Header: their picture, which opens their profile.
        p.add(avatar(name, 84, c.photo()).apply {
            isClickable = true
            setOnClickListener { open { editChild(c) } }
            contentDescription = "$name's picture. Double-tap to change it."
        }, bottom = 8, width = dp(84), gravity = Gravity.CENTER_HORIZONTAL)
        p.titleAfter(p.text(name, 28f, weight = 400, center = true, bottom = 2))
        val age = c.age()
        if (age != null) p.text("Age $age", 15f, R.color.muted, center = true, bottom = 22) else p.space(18)
        needsAttention(p, listOf(c), link = false)

        // Screen time
        val today = d.optJSONObject("today") ?: JSONObject()
        val days = week.optJSONArray("days") ?: JSONArray()
        p.section("Screen Time", if (hasIPhone && devices.length() == (0 until devices.length()).count { devices.getJSONObject(it).optString("platform") == "ios" })
            "For an iPhone, see Settings › Screen Time on it." else null) {
            // The week's last day is today. Tapping another day's bar shows that day's total and top apps here.
            val box = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.VERTICAL }
            val dayName = TextView(this@ParentActivity).apply { textSize = 15f; setTextColor(col(R.color.muted)) }
            val total = TextView(this@ParentActivity).apply { textSize = 34f; typeface = Fonts.regular; setTextColor(col(R.color.ink)) }
            val extra = TextView(this@ParentActivity).apply { textSize = 15f; setTextColor(col(R.color.muted)) }
            box.addView(dayName); box.addView(total); box.addView(extra)
            val values = (0 until days.length()).map { days.getJSONObject(it).optInt("minutes") }
            val dates = (0 until days.length()).map { runCatching { LocalDate.parse(days.getJSONObject(it).optString("day")) }.getOrNull() }
            val labels = dates.map { it?.dayOfWeek?.name?.take(1) ?: "" }
            val last = days.length() - 1
            val dayApps = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.VERTICAL }
            val showDay = { i: Int, fadeIn: Boolean ->
                val isToday = i == last || last < 0
                val label = when {
                    isToday -> "Today"
                    i == last - 1 -> "Yesterday"
                    else -> dates[i]?.dayOfWeek?.getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale.UK) ?: ""
                }
                val mins = if (isToday) today.optInt("minutes") else values[i]
                // Opening the page, the total counts up; tapping a day, its name and total slide in.
                when {
                    fadeIn -> { dayName.swapText(label); total.swapText(Rules.duration(mins)) }
                    rise -> { dayName.text = label; total.countUp(mins) { Rules.duration(it) } }
                    else -> { dayName.text = label; total.text = Rules.duration(mins) }
                }
                val bonus = if (isToday) today.optInt("bonusMinutes") else 0
                extra.text = "Includes ${Rules.duration(bonus)} of extra time"
                extra.visibility = if (bonus > 0) android.view.View.VISIBLE else android.view.View.GONE
                dayApps.removeAllViews()
                val list = Section(this@ParentActivity, dayApps)
                val apps = days.optJSONObject(i)?.optJSONArray("apps") ?: JSONArray()
                if (apps.length() == 0 && values.any { it > 0 }) list.row(if (isToday) "No screen time yet today" else "No screen time counted", titleColor = R.color.muted)
                for (k in 0 until minOf(apps.length(), 3)) apps.getJSONObject(k).let { list.row(it.optString("name"), value = Rules.duration(it.optInt("minutes"))) }
                if (fadeIn && !Motion.reduced(this@ParentActivity)) dayApps.apply {
                    alpha = 0.3f; animate().alpha(1f).setDuration(180).setInterpolator(Motion.easeOut).start()
                }
            }
            // No empty chart when nothing was counted this week (an iPhone, or a phone linked today).
            if (values.any { it > 0 }) box.addView(BarChart(this@ParentActivity, values, labels, last, rise) { i -> showDay(i, true) },
                LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(130)).apply { topMargin = dp(10) })
            view(box)
            showDay(last, false)
            if (dayApps.childCount > 0) view(dayApps, pad = false)
            action("Give Extra Time Today", icon = icon("plus")) {
                timeRulerSheet("Give Extra Time", minuteSteps(5, 240, 5), 30, action = "Give Time") { m ->
                    if (m != null) call({ a, t -> a.post("/v1/children/$id/bonus", t, JSONObject().put("minutes", m)) }) { childPage(id, keepScroll = true) }
                }
            }
            // Extra time given today can be taken back, up to all of it.
            val given = today.optInt("bonusMinutes")
            if (given > 0) action("Take Away Extra Time", icon = icon("minus")) {
                timeRulerSheet("Take Away Extra Time", minuteSteps(5, maxOf(5, given - given % 5), 5, given).filter { it <= given }, given, action = "Take Away") { m ->
                    if (m != null) call({ a, t -> a.post("/v1/children/$id/bonus", t, JSONObject().put("minutes", -m)) }) {
                        toast(if (m >= given) "Extra time taken away" else "${Rules.duration(m)} taken away", "hourglass")
                        childPage(id, keepScroll = true)
                    }
                }
            }
        }

        // Phones, and computers checking an iPhone
        val anyComputer = (0 until devices.length()).any { devices.optJSONObject(it)?.optString("platform") == "computer" }
        p.section(if (anyComputer) "Phones and Computers" else "Phones") {
            for (i in 0 until devices.length()) {
                val dev = devices.getJSONObject(i)
                val off = dev.optJSONObject("status")?.optJSONObject("protections")?.let { pr -> pr.keys().asSequence().count { !pr.optBoolean(it, true) } } ?: 0
                val computer = dev.optString("platform") == "computer"
                row(dev.optString("name"), sub = listOfNotNull(if (computer) "Checks $name's iPhone" else null, "${if (computer) "Checked" else "Seen"} ${ago(dev.optLong("lastSeen"))}", if (off > 0) "$off protection${if (off > 1) "s" else ""} off" else null).joinToString(" · "),
                    icon = icon(if (computer) "laptopcomputer" else "iphone"), chevron = true) { open { deviceDetail(dev, c) } }
            }
            action("Add Phone", icon = icon("plus")) { open { linkPhone(c) } }
        }

        val mine = (0 until requests.length()).map { requests.getJSONObject(it) }.filter { it.optString("childId") == id }
        if (mine.isNotEmpty()) p.section("Requests") { mine.forEach { requestRow(this, it, name) } }

        // Limits
        val st = policy.getJSONObject("screenTime")
        p.section("Limits") {
            toggle("Daily Limits", st.optBoolean("enabled"), icon("hourglass")) { st.put("enabled", it); save(); redraw() }
            if (st.optBoolean("enabled")) {
                val limits = st.getJSONArray("dailyMinutes")
                DAYS.forEachIndexed { i, day ->
                    timeRow(day, 15, 600, 15, if (limits.isNull(i)) null else limits.optInt(i), none = "No Limit", start = 120) { m ->
                        limits.put(i, m ?: JSONObject.NULL); save()
                    }
                }
            }
        }
        schedule(p, "Downtime", "moon", st.getJSONObject("downtime"), save, redraw)
        val routines = st.optJSONArray("routines") ?: JSONArray().also { st.put("routines", it) }
        p.section {
            val on = (0 until routines.length()).count { routines.getJSONObject(it).optBoolean("enabled", true) }
            row("Routines", sub = "Your own times, like homework or dinner", value = if (routines.length() == 0) "None" else "$on on",
                icon = icon("calendar.clock"), chevron = true) { flushSave(); open { routinesPage(c, policy) } }
        }

        val apps = policy.getJSONObject("apps")
        p.section("Apps") {
            toggle("Approve New Apps", apps.optBoolean("approveNew"), icon("checkmark.seal")) { apps.put("approveNew", it); save() }
            row("App Limits & Blocking", value = listOfNotNull(
                apps.optJSONObject("limits")?.length()?.takeIf { it > 0 }?.let { limitsWords(it) },
                apps.optJSONArray("blocked")?.length()?.takeIf { it > 0 }?.let { "$it blocked" },
            ).joinToString(" · "), icon = icon("square.grid"), chevron = true) { open { appsPage(c, policy) } }
            val cats = apps.optJSONObject("categoryLimits")?.length() ?: 0
            row("Category Limits", value = if (cats > 0) limitsWords(cats) else "None", icon = icon("shapes"), chevron = true) { open { categoryPage(c, policy) } }
        }

        val web = policy.getJSONObject("web")
        p.section("Websites") {
            toggle("Block Adult Websites", web.optBoolean("blockAdult"), icon("shield")) { web.put("blockAdult", it); save() }
            toggle("SafeSearch", web.optBoolean("safeSearch"), icon("globe")) { web.put("safeSearch", it); save() }
            toggle("Only Allowed Websites", web.optBoolean("allowListOnly"), icon("checkmark")) { web.put("allowListOnly", it); save(); redraw() }
            row(if (web.optBoolean("allowListOnly")) "Allowed Websites" else "Always Allow", value = web.optJSONArray("allowed")?.length()?.toString(), chevron = true) {
                open { hostsPage(c, policy, "allowed") }
            }
            if (!web.optBoolean("allowListOnly")) row("Never Allow", value = web.optJSONArray("blocked")?.length()?.toString(), chevron = true) { open { hostsPage(c, policy, "blocked") } }
            toggle("Worrying Searches", web.optBoolean("searchAlerts", true), icon("magnifyingglass")) { web.put("searchAlerts", it); save() }
            toggle("Keep History", web.optBoolean("history", true), icon("clock.arrow"), sub = "Websites, YouTube videos and searches") { web.put("history", it); save() }
        }

        p.section("Activity") {
            row("Timeline", sub = "Their day, hour by hour", icon = icon("timeline"), chevron = true) { open { timelinePage(c, false) } }
            row("Web & YouTube History", sub = "Websites, videos and searches", icon = icon("clock.arrow"), chevron = true) { open { historyPage(c, "site") } }
        }

        val kb = policy.getJSONObject("keyboard")
        p.section("Messages") {
            toggle("Message Warnings", kb.optBoolean("warn", true), icon("hand")) { kb.put("warn", it); save() }
            toggle("Hurtful Message Alerts", kb.optBoolean("alerts"), icon("exclamationmark.triangle")) { kb.put("alerts", it); save() }
            toggle("Include the Message", kb.optBoolean("shareText"), icon("bubble"), sub = "Show it in the alert") { kb.put("shareText", it); save() }
            toggle("Wellbeing Alerts", kb.optBoolean("wellbeing"), icon("heart"), sub = "If $name seems to be struggling") { kb.put("wellbeing", it); save() }
            toggle("Incoming Messages", kb.optBoolean("incoming"), icon("tray"), sub = "Checks messages $name gets · Android") { kb.put("incoming", it); save() }
            toggle("Photo Checks", kb.optBoolean("photos"), icon("photo"), sub = "New pictures, checked on $name's phone") { kb.put("photos", it); save() }
        }

        val loc = policy.getJSONObject("location")
        p.section("Location") {
            toggle("Share Location", loc.optBoolean("enabled"), icon("location")) { loc.put("enabled", it); save(); redraw() }
            if (loc.optBoolean("enabled")) {
                val l = d.optJSONObject("location")
                if (l == null) row("No location yet", sub = "$name's phone will ask them to allow it.")
                else row("${l.optString("deviceName").ifEmpty { "Phone" }} · ${ago(l.optLong("at"))}", sub = "Within ${l.optInt("accuracy")} m · See on Map",
                    icon = icon("map"), chevron = true) {
                    showOnMap(JSONObject().put("focus", id))
                }
                row("Location History", sub = "Where they've been, the last 7 days", icon = icon("safari"), chevron = true) { open { timelinePage(c, true) } }
                action("Update Location Now", icon = icon("location")) {
                    val phones = (0 until devices.length()).map { devices.getJSONObject(it) }.filter { it.optString("platform") != "computer" }
                    call({ a, t -> phones.forEach { a.post("/v1/devices/${it.getString("id")}/commands", t, JSONObject().put("kind", "locate")) }; JSONObject() }) {
                        toast("Sent. The map updates when $name's phone answers.", "location")
                    }
                }
                toggle("Arrive & Leave Alerts", loc.optBoolean("placeAlerts", true), icon("mappin")) { loc.put("placeAlerts", it); save() }
                val places = loc.optJSONArray("places") ?: JSONArray().also { loc.put("places", it) }
                for (i in 0 until places.length()) {
                    val pl = places.getJSONObject(i)
                    val r = pl.optInt("radius", 150)
                    row(pl.optString("name"), sub = "Within " + (if (r < 1000) "$r m" else "${r / 1000.0} km".replace(".0 ", " ")),
                        icon = icon(if (pl.optString("name").contains("home", true)) "house" else "mappin"), chevron = true) {
                        iosMenu(pl.optString("name"), listOf("Show on Map", "Remove")) { k ->
                            if (k == 0) showOnMap(JSONObject().put("pin", JSONObject().put("lat", pl.optDouble("lat")).put("lon", pl.optDouble("lon")).put("title", pl.optString("name"))))
                            else { places.remove(i); save(); redraw() }
                        }
                    }
                }
                if (places.length() < 20) action("Add Place", icon = icon("plus")) { addPlace(name, l, places) { save(); redraw() } }
            }
        }

        val phone = policy.optJSONObject("phone") ?: JSONObject().also { policy.put("phone", it) }
        p.section("On $name's Phone") {
            toggle("SOS Button", phone.optBoolean("sos", true), icon("sos")) { phone.put("sos", it); save() }
            toggle("Requests", phone.optBoolean("requests", true), icon("bubble")) { phone.put("requests", it); save() }
            toggle("Uninstall Protection", phone.optBoolean("uninstallProtection", true), icon("lock"), sub = "Android") { phone.put("uninstallProtection", it); save() }
        }

        val count = (0 until alerts.length()).count { alerts.getJSONObject(it).let { a -> a.optString("childId") == id && a.optString("level") != "info" } }
        p.section { row("Alerts", value = count.toString(), icon = icon("bell"), chevron = true) { open { alertsPage(id) } } }
        if (hasIPhone) p.section { row("Limits on iPhone", sub = "Use Apple's Screen Time alongside ReThink", icon = icon("iphone"), chevron = true) { open { iphoneGuide(c) } } }
        p.section {
            action("Remove $name", destructive = true) {
                iosAlert("Remove $name?", "Their phones are unlinked, and their alerts, screen time and locations are deleted.", listOf(
                    AlertButton("Cancel", AlertButton.CANCEL),
                    AlertButton("Remove", AlertButton.DESTRUCTIVE) { call({ a, t -> a.delete("/v1/children/$id", t) }) { close() } },
                ))
            }
        }
    }

    private fun limitsWords(n: Int) = if (n == 1) "1 limit" else "$n limits"

    private fun schedule(p: Page, title: String, symbol: String, s: JSONObject, save: () -> Unit, redraw: () -> Unit) {
        // Under the "Limits" heading the daily limits group has, without one of its own.
        p.section {
            toggle(title, s.optBoolean("enabled"), icon(symbol)) { s.put("enabled", it); save(); redraw() }
            if (s.optBoolean("enabled")) {
                for ((label, key) in listOf("From" to "start", "To" to "end")) {
                    val r = row(label, value = clockWords(s.optString(key)))
                    r.isClickable = true
                    r.setOnClickListener {
                        iosTimePicker(if (key == "start") "$title starts" else "$title ends", Schedule.minutes(s.optString(key)) ?: 0) { m -> s.put(key, Schedule.clock(m).padStart(5, '0')); save(); redraw() }
                    }
                }
                val days = s.optJSONArray("days") ?: JSONArray()
                val on = (0 until days.length()).map { days.optInt(it) }.toMutableSet()
                val row = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
                DAYS.forEachIndexed { i, day ->
                    row.addView(DayButton(this@ParentActivity, day, i in on) { picked ->
                        if (picked) on.add(i) else on.remove(i)
                        s.put("days", JSONArray(on.sorted()))
                        save()
                    }, LinearLayout.LayoutParams(dp(38), dp(38)).apply { marginStart = dp(3); marginEnd = dp(3) })
                }
                view(row)
            }
        }
    }

    // ---- a child's day, history and routines -------------------------------------------------------------

    /** A row of chips that scrolls sideways, out to the screen's edges. */
    private fun chipRow(p: Page, build: LinearLayout.() -> Unit) {
        val chips = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(dp(16), 0, dp(16), 0) }
        chips.build()
        p.content.clipToPadding = false
        p.content.addView(android.widget.HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; clipToPadding = false; addView(chips) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = -dp(16); marginEnd = -dp(16); bottomMargin = dp(20) })
    }

    private fun hm(ms: Long): String = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).toLocalTime().format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))

    /** A history item's picture: the app it was in, or a symbol for websites, videos and searches. */
    private fun activityMark(item: JSONObject, symbol: String): View {
        val box = FrameLayout(this).apply { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }
        val img = ImageView(this).apply { scaleType = ImageView.ScaleType.FIT_CENTER; setImageDrawable(Glyph(this@ParentActivity, symbol, col(R.color.icon))); setPadding(dp(6), dp(6), dp(6), dp(6)) }
        item.str("appPackage")?.let { pkg ->
            Photos.cachedIcon(pkg)?.let { img.setPadding(0, 0, 0, 0); img.setImageBitmap(it) } ?: Photos.appIcon(this, pkg) { b -> if (b != null) { img.setPadding(0, 0, 0, 0); img.setImageBitmap(b) } }
        }
        box.addView(img, FrameLayout.LayoutParams(dp(36), dp(36), Gravity.CENTER))
        box.layoutParams = LinearLayout.LayoutParams(dp(40), dp(40))
        return box
    }

    private val ACTIVITY = listOf(Triple("site", "Websites", "globe"), Triple("video", "Videos", "play.rectangle"), Triple("search", "Searches", "magnifyingglass"))

    private fun activityRow(s: Section, i: JSONObject) {
        val symbol = ACTIVITY.firstOrNull { it.first == i.optString("kind", i.optString("type")) }?.third ?: "globe"
        val title = if (i.optString("kind", i.optString("type")) == "search") "“${i.optString("title")}”" else i.optString("title")
        val sub = listOfNotNull(i.str("detail"), i.str("appName")).joinToString(" · ").ifEmpty { null }
        val r = s.row(title, value = hm(i.optLong("at")), sub = sub, icon = activityMark(i, symbol))
        (r.getChildAt(1) as? LinearLayout)?.let { texts ->
            (texts.getChildAt(0) as? TextView)?.apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END }
            (texts.getChildAt(1) as? TextView)?.apply { maxLines = 2; ellipsize = android.text.TextUtils.TruncateAt.END }
        }
    }

    /** Web & YouTube History: what the child opened on Android, newest first, by day. */
    private fun historyPage(child: JSONObject, kind: String, more: JSONArray? = null) {
        val id = child.getString("id")
        val p = page(Page(this, "History", back = { backTo { childPage(id, returning = true) } }))
        chipRow(p) { for ((k, label, symbol) in ACTIVITY) addView(filterChip(label, k == kind, symbol) { if (k != kind) historyPage(child, k) }) }
        p.loading(listOf(Bones.Rows(6, Bones.Lead.APP, header = false)))
        call({ a, t -> a.get("/v1/children/$id/activity?kind=$kind", t) }) { j ->
            if (pushed == null) return@call
            val items = j.optJSONArray("items") ?: JSONArray()
            val q = page(Page(this, "History", back = { backTo { childPage(id, returning = true) } }))
            chipRow(q) { for ((k, label, symbol) in ACTIVITY) addView(filterChip(label, k == kind, symbol) { if (k != kind) historyPage(child, k) }) }
            if (items.length() == 0) {
                q.section { row("Nothing yet. ${ACTIVITY.first { it.first == kind }.second} show here from ${child.optString("name")}'s Android phone, for 30 days.", titleColor = R.color.muted) }
                return@call
            }
            val zone = ZoneId.systemDefault()
            val today = LocalDate.now(zone)
            (0 until items.length()).map { items.getJSONObject(it) }.groupBy { Instant.ofEpochMilli(it.optLong("at")).atZone(zone).toLocalDate() }.forEach { (day, list) ->
                val label = when (day) { today -> "Today"; today.minusDays(1) -> "Yesterday"; else -> day.format(DateTimeFormatter.ofPattern("EEEE d MMMM")) }
                q.section(label) { list.forEach { activityRow(this, it) } }
            }
        }
    }

    /** Timeline: a child's day in order. With [placesOnly], Location History: only where they were. */
    private fun timelinePage(child: JSONObject, placesOnly: Boolean, day: LocalDate = LocalDate.now()) {
        val id = child.getString("id")
        val name = child.optString("name")
        val title = if (placesOnly) "Location History" else "Timeline"
        fun frame(): Page {
            val p = page(Page(this, title, back = { backTo { childPage(id, returning = true) } }))
            chipRow(p) {
                for (k in 0..6) {
                    val d = LocalDate.now().minusDays(k.toLong())
                    addView(filterChip(when (k) { 0 -> "Today"; 1 -> "Yesterday"; else -> d.dayOfWeek.getDisplayName(java.time.format.TextStyle.FULL, java.util.Locale.getDefault()) }, d == day, null) {
                        if (d != day) timelinePage(child, placesOnly, d)
                    })
                }
            }
            return p
        }
        frame().loading(listOf(Bones.Rows(6, header = false)))
        call({ a, t -> a.get("/v1/children/$id/timeline?day=$day", t) }) { j ->
            if (pushed == null) return@call
            val items = (0 until (j.optJSONArray("items")?.length() ?: 0)).map { j.getJSONArray("items").getJSONObject(it) }.filter { !placesOnly || it.optString("type") == "place" }
            val q = frame()
            if (items.isEmpty()) {
                q.section { row(if (placesOnly) "No places on this day. Location is kept for 7 days." else "Nothing on this day yet.", titleColor = R.color.muted) }
                return@call
            }
            val zone = ZoneId.systemDefault()
            items.groupBy { Instant.ofEpochMilli(it.optLong("at")).atZone(zone).hour.let { h -> if (h < 12) "Morning" else if (h < 17) "Afternoon" else "Evening" } }.forEach { (part, list) ->
                q.section(part) {
                    for (i in list) when (i.optString("type")) {
                        "alert" -> {
                            val a = i.getJSONObject("alert").put("childName", name).put("childPhoto", child.opt("photo") ?: JSONObject.NULL)
                            alertRow(this, a) { open { alertDetail(a.optLong("id"), listOf(a.optLong("id")), id) } }
                        }
                        "place" -> {
                            val at = i.optLong("at"); val until = i.optLong("until")
                            row(i.str("place")?.let { "At $it" } ?: "Somewhere else", value = hm(at), sub = if (until > at + 60_000) "Until ${hm(until)}" else null,
                                icon = icon(if (i.str("place") != null) "mappin" else "location"), chevron = true) {
                                showOnMap(JSONObject().put("pin", JSONObject().put("lat", i.optDouble("lat")).put("lon", i.optDouble("lon")).put("title", i.str("place") ?: name)))
                            }
                        }
                        "request" -> {
                            val r = i.getJSONObject("request"); val d = r.optJSONObject("detail") ?: JSONObject()
                            val what = when (r.optString("kind")) { "time" -> "More time"; "app" -> d.str("name") ?: d.str("package") ?: "An app"; else -> d.str("host") ?: "A website" }
                            row("Asked for $what", value = hm(i.optLong("at")), sub = when (r.optString("status")) { "approved" -> "You said yes"; "denied" -> "You said no"; else -> "Waiting for you" }, icon = icon("bubble"))
                        }
                        else -> activityRow(this, i)
                    }
                }
            }
        }
    }

    private val ROUTINE_ICONS = listOf("book" to "book", "fork.knife" to "fork.knife", "moon" to "moon", "figure.run" to "figure.run",
        "house" to "house", "car" to "car", "music.note" to "music.note", "star" to "star")

    private val ROUTINE_NAMES = mapOf("book" to "Book", "fork.knife" to "Meal", "moon" to "Moon", "figure.run" to "Sport", "house" to "Home",
        "car" to "Car", "music.note" to "Music", "star" to "Star")

    private fun routineWhen(r: JSONObject): String {
        val days = r.optJSONArray("days")?.let { a -> (0 until a.length()).map { a.optInt(it) } } ?: emptyList()
        return "${clockWords(r.optString("start"))}–${clockWords(r.optString("end"))}" + when {
            days.size == 7 -> ", every day"
            days.isEmpty() -> ""
            days.sorted() == listOf(1, 2, 3, 4, 5) -> ", weekdays"
            days.sorted() == listOf(0, 6) -> ", weekends"
            else -> ", " + days.sorted().joinToString(" ") { DAYS[it].take(3) }
        }
    }
    private fun routineBlocks(r: JSONObject): String {
        val b = r.optJSONArray("block")?.let { a -> (0 until a.length()).map { a.optString(it) } } ?: emptyList()
        return if (b.isEmpty()) "All apps but Always Allowed" else b.joinToString(", ") { k -> CATEGORIES.firstOrNull { it.first == k }?.second ?: k }
    }

    /** Routines: the parent's own times (homework, dinner), each pausing chosen kinds of apps, or every app. */
    private fun routinesPage(child: JSONObject, policy: JSONObject) {
        val id = child.getString("id")
        val st = policy.getJSONObject("screenTime")
        val list = st.optJSONArray("routines") ?: JSONArray().also { st.put("routines", it) }
        val p = page(Page(this, "Routines", back = { flushSave(); backTo { childPage(id, returning = true) } }))
        if (list.length() > 0) p.section {
            for (i in 0 until list.length()) {
                val r = list.getJSONObject(i)
                val row = row(r.optString("name"), sub = routineWhen(r) + "\n" + routineBlocks(r), icon = icon(r.optString("icon", "star")), chevron = true) { open { routinePage(child, policy, i, false) } }
                row.addView(ToggleSwitch(this@ParentActivity).apply {
                    set(r.optBoolean("enabled", true)); contentDescription = r.optString("name")
                    onChange = { on -> r.put("enabled", on); queueSave(id, policy) }
                })
            }
        }
        p.section(footer = "During a routine, ${child.optString("name")}'s Android phone pauses the apps it's set to. Always Allowed apps still work. An iPhone can't pause apps yet.") {
            action("Add Routine", icon = icon("plus")) {
                list.put(JSONObject().put("id", "r" + System.currentTimeMillis().toString(36)).put("name", "Homework").put("icon", "book").put("enabled", true)
                    .put("start", "16:00").put("end", "18:00").put("days", JSONArray(listOf(1, 2, 3, 4, 5))).put("block", JSONArray(listOf("game", "social", "video"))))
                queueSave(id, policy)
                open { routinePage(child, policy, list.length() - 1, true) }
            }
        }
    }

    private fun routinePage(child: JSONObject, policy: JSONObject, i: Int, isNew: Boolean) {
        val id = child.getString("id")
        val list = policy.getJSONObject("screenTime").getJSONArray("routines")
        val r = list.getJSONObject(i)
        val save = { queueSave(id, policy) }
        val redraw = { backTo { routinePage(child, policy, i, isNew) } }
        val p = page(Page(this, if (isNew) "New Routine" else r.optString("name"), back = { flushSave(); backTo { routinesPage(child, policy) } }))
        p.section {
            row("Name", value = r.optString("name"), icon = icon(r.optString("icon", "star")), chevron = true) {
                val field = outlinedField("Name, like Homework", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS, r.optString("name"))
                iosAlert("Name", null, listOf(AlertButton("Cancel", AlertButton.CANCEL), AlertButton("Save") {
                    field.text.toString().trim().take(40).takeIf { it.isNotEmpty() }?.let { r.put("name", it); save(); redraw() }
                }), listOf(field))
            }
            // The routine's symbol: round buttons spread across, the chosen one filled.
            val icons = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
            for ((k, symbol) in ROUTINE_ICONS) {
                val on = r.optString("icon") == k
                val ink = col(if (on) R.color.accent_ink else R.color.ink)
                icons.addView(FrameLayout(this@ParentActivity).apply {
                    background = ripple(col(if (on) R.color.accent else R.color.card), dpf(20f)).apply {
                        if (!on) (getDrawable(0) as android.graphics.drawable.GradientDrawable).setStroke(dp(1), col(R.color.outline))
                    }
                    addView(glyphView(symbol, ink, 20), FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER))
                    isClickable = true; isSelected = on
                    contentDescription = ROUTINE_NAMES[k] ?: k
                    setOnClickListener { if (!on) { r.put("icon", k); save(); redraw() } }
                }, LinearLayout.LayoutParams(dp(40), dp(40)))
                if (k != ROUTINE_ICONS.last().first) icons.addView(View(this@ParentActivity), LinearLayout.LayoutParams(0, 1, 1f))
            }
            view(icons)
        }
        schedule(p, r.optString("name"), r.optString("icon", "star"), r.put("enabled", r.optBoolean("enabled", true)), save, redraw)
        val block = r.optJSONArray("block") ?: JSONArray().also { r.put("block", it) }
        val chosen = (0 until block.length()).map { block.optString(it) }.toMutableSet()
        p.section("Pause") {
            toggle("All Apps", chosen.isEmpty(), icon("nosign"), sub = "Except Always Allowed") { all ->
                r.put("block", JSONArray(if (all) emptyList() else listOf("game", "social", "video"))); save(); redraw()
            }
            if (chosen.isNotEmpty()) for ((k, label) in CATEGORIES) toggle(label, k in chosen) { on ->
                if (on) chosen.add(k) else if (chosen.size > 1) chosen.remove(k)
                r.put("block", JSONArray(CATEGORIES.map { it.first }.filter { it in chosen })); save()
            }
        }
        p.section {
            action("Delete Routine", destructive = true) { list.remove(i); save(); flushSave(); backTo { routinesPage(child, policy) } }
        }
    }

    /** Saves a child's rules shortly after the last change. */
    private fun queueSave(id: String, policy: JSONObject) {
        saveTask?.let { main.removeCallbacks(it) }
        val task = Runnable {
            saveTask = null
            val body = JSONObject().put("policy", JSONObject(policy.toString()))
            call({ a, t -> a.put("/v1/children/$id/policy", t, body) })
        }
        saveTask = task
        main.postDelayed(task, 600)
    }

    private fun flushSave() {
        saveTask?.let { main.removeCallbacks(it); it.run() }
    }

    // ---- apps and websites -------------------------------------------------------------------------------

    private fun appsPage(child: JSONObject, policy: JSONObject) {
        val id = child.getString("id")
        val p = page(Page(this, "Apps", back = { flushSave(); backTo { childPage(id, returning = true) } }))
        p.loading(Bones.APPS)
        call({ a, t -> a.get("/v1/children/$id/apps", t) }) { j -> if (pushed != null) renderApps(child, policy, j.optJSONArray("apps") ?: JSONArray()) }
    }

    private fun renderApps(child: JSONObject, policy: JSONObject, list: JSONArray) {
        val id = child.getString("id")
        val y = page?.scrollY ?: 0
        val apps = policy.getJSONObject("apps")
        val limits = apps.optJSONObject("limits") ?: JSONObject().also { apps.put("limits", it) }
        fun arr(k: String) = apps.optJSONArray(k) ?: JSONArray().also { apps.put(k, it) }
        fun has(k: String, pkg: String) = arr(k).let { a -> (0 until a.length()).any { a.optString(it) == pkg } }
        fun drop(k: String, pkg: String) { val a = arr(k); apps.put(k, JSONArray((0 until a.length()).map { a.optString(it) }.filter { it != pkg })) }
        fun rule(pkg: String) = when { has("blocked", pkg) -> "Blocked"; has("alwaysAllowed", pkg) -> "Always Allowed"; limits.has(pkg) -> Rules.duration(limits.optInt(pkg)) + " a day"; else -> "Allowed" }
        val p = page(Page(this, "Apps", back = { flushSave(); backTo { childPage(id, returning = true) } }))
        if (list.length() == 0) {
            p.subtitle("Apps show here once an Android phone is linked.")
            return
        }
        p.section {
            for (i in 0 until list.length()) {
                val app = list.getJSONObject(i)
                val pkg = app.optString("package")
                val sub = when {
                    app.optBoolean("waitingForApproval") -> "${child.optString("name")} is asking to use it"
                    app.optInt("todayMinutes") > 0 -> "${Rules.duration(app.optInt("todayMinutes"))} today"
                    else -> "Not used today"
                }
                row(app.optString("name"), value = rule(pkg), sub = sub) {
                    iosMenu(app.optString("name"), listOf("Allowed", "Time Limit…", "Blocked", "Always Allowed")) { choice ->
                        drop("blocked", pkg); drop("alwaysAllowed", pkg)
                        if (choice != 1) limits.remove(pkg)
                        when (choice) {
                            1 -> {
                                val now = if (limits.has(pkg)) limits.optInt(pkg) else null
                                timeRulerSheet("Time Limit for ${app.optString("name")}", minuteSteps(5, 300, 5, now), now ?: 30) { m ->
                                    if (m != null) { limits.put(pkg, m); queueSave(id, policy); renderApps(child, policy, list) }
                                }
                                return@iosMenu
                            }
                            2 -> arr("blocked").put(pkg)
                            3 -> arr("alwaysAllowed").put(pkg)
                        }
                        queueSave(id, policy)
                        renderApps(child, policy, list)
                    }
                }
            }
        }
        if (y > 0) p.scrollTo(y)
    }

    private fun categoryPage(child: JSONObject, policy: JSONObject) {
        val id = child.getString("id")
        val p = page(Page(this, "Category Limits", back = { flushSave(); backTo { childPage(id, returning = true) } }))
        p.loading()
        call({ a, t -> a.get("/v1/children/$id/apps", t) }) { j -> if (pushed != null) renderCategories(child, policy, j.optJSONArray("apps") ?: JSONArray()) }
    }

    private fun renderCategories(child: JSONObject, policy: JSONObject, list: JSONArray) {
        val id = child.getString("id")
        val apps = policy.getJSONObject("apps")
        val limits = apps.optJSONObject("categoryLimits") ?: JSONObject().also { apps.put("categoryLimits", it) }
        val p = page(Page(this, "Category Limits", back = { flushSave(); backTo { childPage(id, returning = true) } }))
        p.section {
            for ((cat, title) in CATEGORIES) {
                val inIt = (0 until list.length()).map { list.getJSONObject(it) }.filter { it.optString("category") == cat }.map { it.optString("name") }
                timeRow(title, 15, 600, 15, if (limits.has(cat)) limits.optInt(cat) else null, none = "No Limit", start = 60,
                    sub = if (inIt.isEmpty()) "No apps yet" else inIt.take(3).joinToString(", ") + if (inIt.size > 3) " and ${inIt.size - 3} more" else "") { m ->
                    if (m == null) limits.remove(cat) else limits.put(cat, m)
                    queueSave(id, policy)
                }
            }
        }
    }

    /** Adds a place where the child is now, after asking its name and size. */
    private fun addPlace(childName: String, where: JSONObject?, places: JSONArray, done: () -> Unit) {
        if (where == null) {
            iosAlert("Add Place", "Places can be added once $childName's location is known, or on the parent website, where you can use your own location.", listOf(AlertButton("OK")))
            return
        }
        val field = outlinedField("Name, like Home or School", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS)
        iosAlert("Add Place", "Where $childName is now (${ago(where.optLong("at"))}). You'll be told when they arrive or leave.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Next") {
                val placeName = field.text.toString().trim().take(40)
                if (placeName.isEmpty()) return@AlertButton
                val sizes = listOf(100, 150, 250, 500, 1000)
                iosMenu("How big is $placeName?", sizes.map { if (it < 1000) "$it m" else "1 km" }) { k ->
                    places.put(JSONObject().put("id", "p" + java.util.UUID.randomUUID().toString().take(8)).put("name", placeName)
                        .put("lat", where.optDouble("lat")).put("lon", where.optDouble("lon")).put("radius", sizes[k]))
                    done()
                }
            },
        ), listOf(field))
    }

    // ---- the live map ---------------------------------------------------------------------------------------
    // The website's map page (map.html), in a WebView: this phone asks the server where the children are every
    // 10 seconds while it's on screen (which keeps their phones sending every 15 seconds) and hands the page the
    // answer, so the page itself never holds the sign-in. Maps are OpenFreeMap's (OpenStreetMap), free and keyless.

    private var mapView: WebView? = null
    private var mapLoaded = false
    /** What the map starts on, for its first answer: { pin: {...} } or { focus: childId }. */
    private var mapStart: JSONObject? = null
    private val photosSent = HashSet<String>()
    private val livePoll = Runnable { pollLive() }

    /** Where an alert happened, marked on the map. */
    private fun pinOf(a: JSONObject) = JSONObject().put("pin", JSONObject()
        .put("lat", a.optDouble("lat")).put("lon", a.optDouble("lon"))
        .put("at", a.optLong("occurredAt").takeIf { it > 0 } ?: a.optLong("receivedAt"))
        .put("title", a.optString("message")).put("sos", a.optString("level") == "sos"))

    /** Opens the Map tab on [start]: a place marked ({ pin }) or a child ({ focus }). */
    private fun showOnMap(start: JSONObject) {
        flushSave()
        mapStart = start
        tab = "map"
        render()
    }

    private fun mapTab() {
        val p = page(Page(this, "Map", tabs = tabs(), large = false))
        val dark = (resources.configuration.uiMode and android.content.res.Configuration.UI_MODE_NIGHT_MASK) ==
            android.content.res.Configuration.UI_MODE_NIGHT_YES
        val web = WebView(this).apply {
            setBackgroundColor(col(R.color.bg))
            contentDescription = "Map"
            settings.javaScriptEnabled = true
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.setGeolocationEnabled(false)
            webViewClient = object : WebViewClient() {
                // Only the map shows here: its links (the map's credits) open in the browser. Its locate button,
                // when the page doesn't know where the parent is yet, comes here as rethink-app://locate.
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    if (request.url.scheme == "rethink-app") {
                        if (request.url.host == "locate" && view === mapView) locateMe(ask = true, center = true)
                        return true
                    }
                    // The map page itself stays here, also when the server sends it on to another address
                    // (the live site drops ".html", which used to open the website in the browser instead).
                    if (request.isForMainFrame && request.url.host == Uri.parse(prefs.serverUrl).host &&
                        request.url.path?.removeSuffix(".html") == "/map") return false
                    runCatching { startActivity(Intent(Intent.ACTION_VIEW, request.url)) }
                    return true
                }
                override fun onPageFinished(view: WebView, url: String) {
                    if (view !== mapView) return
                    mapLoaded = true
                    pollLive()
                    // The first time the map opens, Android asks whether the parent may see themselves on it.
                    locateMe(ask = !prefs.mapLocationAsked, center = false)
                }
                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                    if (request.isForMainFrame && view === mapView) mapFailed()
                }
            }
        }
        mapView = web
        mapLoaded = false
        photosSent.clear()
        p.fill(web)
        web.loadUrl("${prefs.serverUrl.trimEnd('/')}/map.html?theme=${if (dark) "dark" else "light"}")
    }

    private fun mapFailed() {
        dropMap()
        val p = page(Page(this, "Map", tabs = tabs()))
        p.subtitle("The map couldn't be loaded. Check your internet connection, then try again.")
        p.section { action("Try Again") { render() } }
    }

    /** Asks the server where the children are, hands the map the answer, and asks again in 10 seconds. */
    private fun pollLive() {
        main.removeCallbacks(livePoll)
        val web = mapView ?: return
        if (!mapLoaded || !resumed || pushed != null) return
        val t = token ?: return
        val a = api
        val start = mapStart
        bg({ a.post("/v1/family/live", t) }) { r ->
            if (mapView !== web) return@bg
            r.onSuccess { answer ->
                web.evaluateJavascript("window.rethinkMap ? rethinkMap.set($answer, ${start ?: "{}"}) : false") { ok ->
                    if (ok == "true" && mapStart === start) mapStart = null
                }
                sendPhotos(web, answer)
            }.onFailure { if (it is ApiException && it.code == 401) return@bg signOut() }
            main.postDelayed(livePoll, 10_000)
        }
    }

    /** Each child's picture, handed to the map once (as a data: address: the page can't fetch it without the sign-in). */
    private fun sendPhotos(web: WebView, answer: JSONObject) {
        val kids = answer.optJSONArray("children") ?: return
        for (i in 0 until kids.length()) {
            val id = kids.getJSONObject(i).photo() ?: continue
            if (!photosSent.add(id)) continue
            Photos.load(this, id) { bmp ->
                if (bmp == null || mapView !== web) { photosSent.remove(id); return@load }
                bg({
                    val out = ByteArrayOutputStream()
                    bmp.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, out)
                    "data:image/jpeg;base64," + Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
                }) { r ->
                    r.onSuccess { url -> if (mapView === web) web.evaluateJavascript("window.rethinkMap && rethinkMap.photo(${JSONObject.quote(id)}, ${JSONObject.quote(url)})", null) }
                }
            }
        }
    }

    /** Stops the map and its asking, when another page takes its place. */
    // ---- the parent on the map: a blue dot, as in Apple and Google Maps. Only ever drawn here, never sent. ----

    private var meListener: android.location.LocationListener? = null
    private var centerOnMe = false

    /** Shows where the parent is, if Android allows it; [ask]: asks Android first if it doesn't yet. */
    private fun locateMe(ask: Boolean, center: Boolean) {
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarse = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fine || coarse) return startMe(center)
        if (!ask) return
        if (prefs.mapLocationAsked && !shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_FINE_LOCATION)) {
            // Android won't ask again by itself: only Settings can turn it on now.
            iosAlert("Location Is Off", "To see yourself on the map, let ReThink use this phone's location in Settings. It's only shown to you, on this map.",
                listOf(AlertButton("Cancel", AlertButton.CANCEL) {}, AlertButton("Open Settings") {
                    runCatching { startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))) }
                }))
            return
        }
        prefs.mapLocationAsked = true
        centerOnMe = center
        requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 3)
    }

    @android.annotation.SuppressLint("MissingPermission") // checked by locateMe
    private fun startMe(center: Boolean) {
        val web = mapView ?: return
        if (center) centerOnMe = true
        if (meListener != null) {
            if (center) { centerOnMe = false; web.evaluateJavascript("window.rethinkMap && rethinkMap.centerOnMe()", null) }
            return
        }
        val lm = getSystemService(android.location.LocationManager::class.java) ?: return
        val providers = if (Build.VERSION.SDK_INT >= 31 && lm.hasProvider(android.location.LocationManager.FUSED_PROVIDER))
            listOf(android.location.LocationManager.FUSED_PROVIDER)
        else listOf(android.location.LocationManager.GPS_PROVIDER, android.location.LocationManager.NETWORK_PROVIDER).filter { it in lm.allProviders }
        val listener = android.location.LocationListener { showMe(it) }
        meListener = listener
        for (p in providers) runCatching { lm.requestLocationUpdates(p, 5_000L, 3f, listener, mainLooper) }
        // Where the phone last was, if it's recent, so the dot shows straight away.
        providers.mapNotNull { runCatching { lm.getLastKnownLocation(it) }.getOrNull() }.maxByOrNull { it.time }
            ?.takeIf { System.currentTimeMillis() - it.time < 120_000 }?.let { showMe(it) }
    }

    private fun showMe(loc: android.location.Location) {
        val web = mapView ?: return
        val center = centerOnMe
        centerOnMe = false
        web.evaluateJavascript("window.rethinkMap && rethinkMap.me(${loc.latitude}, ${loc.longitude}, ${if (loc.hasAccuracy()) loc.accuracy else 0}, $center)", null)
    }

    private fun stopMe() {
        val l = meListener ?: return
        meListener = null
        runCatching { getSystemService(android.location.LocationManager::class.java)?.removeUpdates(l) }
    }

    private fun dropMap() {
        main.removeCallbacks(livePoll)
        stopMe()
        val web = mapView ?: return
        mapView = null
        mapLoaded = false
        // After the page has slid away, so it doesn't go blank while it's still on screen.
        main.postDelayed({ web.stopLoading(); web.destroy() }, 600)
    }

    private fun hostsPage(child: JSONObject, policy: JSONObject, key: String) {
        val id = child.getString("id")
        val web = policy.getJSONObject("web")
        val list = web.optJSONArray(key) ?: JSONArray().also { web.put(key, it) }
        val title = if (key == "allowed") (if (web.optBoolean("allowListOnly")) "Allowed Websites" else "Always Allow") else "Never Allow"
        val p = page(Page(this, title, back = { flushSave(); backTo { childPage(id, returning = true) } }))
        if (list.length() > 0) p.section {
            for (i in 0 until list.length()) {
                val host = list.optString(i)
                row(host) {
                    iosMenu(host, listOf("Remove"), destructive = setOf(0)) {
                        web.put(key, JSONArray((0 until list.length()).map { list.optString(it) }.filter { it != host }))
                        queueSave(id, policy); hostsPage(child, policy, key)
                    }
                }
            }
        }
        val field = p.outlined("Add a website, like example.com", type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI)
        p.button("Add") {
            val host = field.text.toString().trim().lowercase().removePrefix("https://").removePrefix("http://").removePrefix("www.").substringBefore('/')
            if (host.contains('.')) {
                list.put(host)
                queueSave(id, policy)
                hostsPage(child, policy, key)
            }
        }
    }

    private fun iphoneGuide(child: JSONObject) {
        val p = page(Page(this, "Limits on iPhone", back = { backTo { childPage(child.getString("id"), returning = true) } }))
        p.subtitle("On an iPhone, limits are set with Apple's Screen Time. Set these up on your iPhone, with ${child.optString("name")} in your Family Sharing group:")
        p.section(footer = "You're told if ${child.optString("name")} stops using ReThink Keyboard.") {
            row("Downtime", sub = "Settings › Screen Time › ${child.optString("name")} › Downtime", icon = icon("moon"))
            row("App Limits", sub = "Choose limits for apps and categories.", icon = icon("hourglass"))
            row("Always Allowed", sub = "Phone, Messages and anything else they always need.", icon = icon("checkmark"))
            row("Content & Privacy", sub = "Limit adult websites.", icon = icon("shield"))
        }
        p.button("Apple's Guide", prominent = false) { runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://support.apple.com/108806"))) } }
    }

    // ---- phones ---------------------------------------------------------------------------------------------

    private fun deviceDetail(dev: JSONObject, child: JSONObject) {
        val childId = child.getString("id")
        val id = dev.getString("id")
        val computer = dev.optString("platform") == "computer"
        val android = dev.optString("platform") != "ios" && !computer
        val status = dev.optJSONObject("status") ?: JSONObject()
        val p = page(Page(this, dev.optString("name"), back = { backTo { childPage(childId, returning = true) } }))
        p.section("About") {
            row("Name", value = dev.optString("name"), chevron = true) {
                val field = outlinedField("Name", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_WORDS, dev.optString("name"))
                iosAlert("Name", null, listOf(AlertButton("Cancel", AlertButton.CANCEL), AlertButton("Save") {
                    val new = field.text.toString().trim().take(60)
                    if (new.isNotEmpty() && new != dev.optString("name")) call({ a, t -> a.patch("/v1/devices/$id", t, JSONObject().put("name", new)) }) {
                        dev.put("name", new)
                        backTo { deviceDetail(dev, child) }
                    }
                }), listOf(field))
            }
            if (computer) row("Checks", value = "${child.optString("name")}'s iPhone")
            row("Model", value = dev.str("model") ?: if (computer) "Computer" else if (android) "Android phone" else "iPhone")
            if (!dev.isNull("osVersion")) row("Software", value = dev.optString("osVersion"))
            if (!dev.isNull("appVersion")) row("ReThink", value = dev.optString("appVersion"))
            if (status.has("battery")) row("Battery", value = "${(status.optDouble("battery") * 100).toInt()}%" + if (status.optBoolean("charging")) " · Charging" else "")
            row(if (computer) "Last Checked" else "Last Seen", value = ago(dev.optLong("lastSeen")))
            if (status.has("keyboardUsedAt")) row("Keyboard Last Used", value = ago(status.optLong("keyboardUsedAt")))
            if (dev.optLong("createdAt") > 0) row("Linked", value = Instant.ofEpochMilli(dev.optLong("createdAt")).atZone(ZoneId.systemDefault()).toLocalDate()
                .format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)))
        }
        val pr = status.optJSONObject("protections")
        if (pr != null && pr.length() > 0) p.section("Protections", "You're told if one of these is turned off.") {
            for (k in pr.keys()) {
                val on = pr.optBoolean(k)
                val r = row(PROTECTION_NAMES[k] ?: k, sub = if (on) null else if (k == "keyboardInUse") "Not used for a day" else "Turned off")
                r.addView(glyphView(if (on) "checkmark" else "xmark", col(if (on) R.color.ink else R.color.danger), 20))
            }
        }
        // Says plainly when the phone will do it: an iPhone gets nothing from ReThink until ReThink opens on it, and a
        // phone that's been away gets it when it's back.
        fun sent(does: String) = when {
            !android -> "Sent. The iPhone $does when ReThink next opens on it."
            System.currentTimeMillis() - dev.optLong("lastSeen") > 10 * 60_000 -> "Sent. It was last seen ${ago(dev.optLong("lastSeen")).lowercase()}, so it $does when it's next online."
            else -> "Sent. The phone $does in a moment."
        }
        if (!computer) p.section(footer = if (android) "Calls still ring while it's locked." else "To lock an iPhone, use Downtime in Apple's Screen Time.") {
            if (android) toggle("Lock Phone", dev.optBoolean("locked"), icon("lock")) { on ->
                call({ a, t -> a.post("/v1/devices/$id/lock", t, JSONObject().put("locked", on)) }) { dev.put("locked", on) }
            }
            action("Play Sound", icon = icon("speaker.wave")) {
                call({ a, t -> a.post("/v1/devices/$id/commands", t, JSONObject().put("kind", "ring")) }) {
                    toast(sent("plays the sound"), "speaker.wave")
                }
            }
            action("Update Location", icon = icon("location")) {
                call({ a, t -> a.post("/v1/devices/$id/commands", t, JSONObject().put("kind", "locate")) }) {
                    toast(sent("sends its location"), "location")
                }
            }
        }
        p.section {
            action(if (computer) "Unlink This Computer" else "Unlink This Phone", destructive = true) {
                iosAlert("Unlink ${dev.optString("name")}?", if (computer) "It stops checking ${child.optString("name")}'s iPhone until it's linked again." else "Its alerts, limits and location stop. To link it again, you'll need it in your hands and a new code.", listOf(
                    AlertButton("Cancel", AlertButton.CANCEL),
                    AlertButton("Unlink", AlertButton.DESTRUCTIVE) { call({ a, t -> a.delete("/v1/devices/$id", t) }) { backTo { childPage(childId) } } },
                ))
            }
        }
    }

    /** Linking a phone: a code for the child's phone, then approving that exact phone. */
    private fun linkPhone(child: JSONObject) {
        val id = child.getString("id")
        val name = child.optString("name")
        val back = { backTo { childPage(id, returning = true) } }
        var offer: JSONObject? = null
        var shown = ""
        var countdown: TextView? = null

        fun left() = offer?.let { maxOf(0L, (it.optLong("expiresAt") - System.currentTimeMillis()) / 1000) } ?: 0L
        fun clock() = "Code works for ${left() / 60}:${"%02d".format(left() % 60)}"

        lateinit var start: () -> Unit
        fun draw(link: JSONObject?) {
            val status = link?.optString("status") ?: "waiting"
            val state = when {
                status == "approved" -> "approved"
                status == "claimed" && link?.optJSONObject("device") != null -> "claimed"
                offer == null -> "loading"
                else -> "code${offer!!.optString("id")}${left() > 0}"
            }
            if (state == shown) { countdown?.text = clock(); return }
            shown = state
            val p = page(Page(this, null, back = back, large = false))
            countdown = null
            when (state) {
                "approved" -> {
                    stopLinkPoll()
                    val linked = link?.optJSONObject("device")
                    if (linked?.optString("platform") == "computer") p.hero("checkmark", "Computer Linked", "${linked.optString("name")} will check $name's iPhone. Next, connect the iPhone to it with a cable: the app shows you how.", tint = R.color.ink)
                    else p.hero("checkmark", "Phone Linked", "${linked?.optString("name") ?: "The phone"} now belongs to $name. Next, $name finishes setting up ReThink on it.", tint = R.color.ink)
                    p.button("Done") { back() }
                }
                "claimed" -> {
                    val dev = link!!.getJSONObject("device")
                    val model = if (!dev.isNull("model")) " (${dev.optString("model")})" else ""
                    if (dev.optString("platform") == "computer") p.hero("laptopcomputer", "Approve This Computer?", "“${dev.optString("name")}”$model wants to check $name's iPhone. Only approve it if it's your computer, and it's in front of you.")
                    else p.hero("iphone", "Approve This Phone?", "“${dev.optString("name")}”$model wants to link to $name. Only approve it if it's $name's phone, and it's in front of you.")
                    p.button("Approve") { call({ a, t -> a.post("/v1/links/${link.getString("id")}/approve", t) }) { draw(JSONObject(link.toString()).put("status", "approved")) } }
                    p.button("Don't Allow", prominent = false) { call({ a, t -> a.post("/v1/links/${link.getString("id")}/deny", t) }) { start() } }
                }
                "loading" -> p.subtitle("Making a code…")
                else -> {
                    p.hero("qrcode", "Link $name's Phone", "On $name's phone, open ReThink and tap Set Up My Child's Phone, then scan this code with the phone's camera or type the numbers.")
                    val url = offer!!.optString("url")
                    if (url.isNotEmpty()) runCatching { QrView(this, url, "QR code for linking $name's phone") }.getOrNull()
                        ?.let { p.add(it, bottom = 8, width = ViewGroup.LayoutParams.WRAP_CONTENT, gravity = Gravity.CENTER_HORIZONTAL) }
                    val code = offer!!.optString("code")
                    p.add(TextView(this).apply {
                        text = code.take(3) + " " + code.drop(3); textSize = 46f; typeface = Fonts.regular; gravity = Gravity.CENTER
                        letterSpacing = 0.12f; setTextColor(col(R.color.ink)); contentDescription = "Code $code"; setTextIsSelectable(true)
                    })
                    if (left() > 0) countdown = p.text(clock(), 15f, R.color.muted, center = true, bottom = 24)
                    else p.button("Make a New Code") { start() }
                }
            }
        }

        start = {
            stopLinkPoll()
            offer = null; shown = ""
            draw(null)
            call({ a, t -> a.post("/v1/children/$id/links", t) }) { j ->
                offer = j
                draw(null)
                val poll = object : Runnable {
                    override fun run() {
                        val o = offer ?: return
                        val t = token ?: return
                        val a = api
                        bg({ a.get("/v1/links/${o.getString("id")}", t) }) { r ->
                            if (linkPoll !== this) return@bg
                            r.onSuccess { draw(it.optJSONObject("link")) }.onFailure { draw(null) }
                            if (linkPoll === this) main.postDelayed(this, 2000)
                        }
                    }
                }
                linkPoll = poll
                main.postDelayed(poll, 2000)
            }
        }
        start()
    }

    private fun stopLinkPoll() {
        linkPoll?.let { main.removeCallbacks(it) }
        linkPoll = null
    }

    // ---- alerts ------------------------------------------------------------------------------------------

    /** How the alerts list is shown: which ones, which type, newest or oldest first. Kept while the app is open. */
    private var alertShow = "all"
    private var alertFilter: String? = null
    private fun childrenOf(): List<JSONObject> = family?.optJSONArray("children")?.let { l -> (0 until l.length()).map { l.getJSONObject(it) } } ?: emptyList()
    /** The child the Alerts tab is showing, or null for all of them. */
    private var alertChild: String? = null
    private var alertOldest = false
    /** The alert just opened from the Unread list: it stays in that list until the list is drawn afresh. */
    private var justRead = -1L

    private fun alertsTab() {
        val p = page(Page(this, "Alerts", tabs = tabs()))
        alertList(p, null)
    }

    private fun alertsPage(childId: String) {
        val p = page(Page(this, "Alerts", back = { backTo { childPage(childId, returning = true) } }))
        alertList(p, childId)
    }

    private fun alertsOf(childId: String?) = (0 until alerts.length()).map { alerts.getJSONObject(it) }.filter { childId == null || it.optString("childId") == childId }
    private fun unreadCount(childId: String?) = alertsOf(childId).count { !it.optBoolean("seen") }

    /** Draws the page again where it is, without moving (a filter chosen, an alert saved). */
    private fun redo(view: () -> Unit) {
        val y = page?.scrollY ?: 0
        pushed = view
        view()
        if (y > 0) page?.scrollTo(y)
    }

    private fun redrawAlerts(childId: String?) = if (childId != null) redo { alertsPage(childId) } else render(keepScroll = true)

    private fun alertList(p: Page, childId: String?) {
        val all = alertsOf(childId)
        val kids = if (childId != null) emptyList() else childrenOf().filter { k -> all.any { it.optString("childId") == k.optString("id") } }
        if (alertChild != null && kids.none { it.optString("id") == alertChild }) alertChild = null
        val mine = all.filter { alertChild == null || it.optString("childId") == alertChild }
        if (mine.isEmpty() && family == null && loadError == null) { p.loading(Bones.ALERTS); return }
        if (mine.isEmpty()) {
            p.hero("bell", "No Alerts", "Alerts about hurtful messages, searches, SOS and places show up here.", tint = R.color.muted, still = true)
            return
        }
        val types = ALERT_TYPES.keys.filter { k -> mine.any { categoryOf(it) == k } }
        if (alertFilter != null && alertFilter !in types) alertFilter = null
        val list = mine.filter { a ->
            (when (alertShow) { "unread" -> !a.optBoolean("seen") || a.optLong("id") == justRead; "saved" -> a.optBoolean("saved"); else -> true }) &&
                (alertFilter == null || categoryOf(a) == alertFilter)
        }.let { l -> if (alertOldest) l.sortedBy { whenOf(it) } else l.sortedByDescending { whenOf(it) } }
        val unread = mine.count { !it.optBoolean("seen") }
        if (kids.size > 1) p.besideTitle(whoPicker(kids) { redrawAlerts(childId) })

        // Material's filter chips, in a row that scrolls sideways, edge to edge.
        val chips = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; setPadding(dp(16), 0, dp(16), 0) }
        fun chip(label: String, on: Boolean, symbol: String? = null, click: () -> Unit) = chips.addView(filterChip(label, on, symbol, click))
        chip("All", alertShow == "all" && alertFilter == null) { alertShow = "all"; alertFilter = null; redrawAlerts(childId) }
        chip(if (unread > 0) "Unread $unread" else "Unread", alertShow == "unread") { alertShow = if (alertShow == "unread") "all" else "unread"; justRead = -1; redrawAlerts(childId) }
        chip("Saved", alertShow == "saved", "bookmark") { alertShow = if (alertShow == "saved") "all" else "saved"; redrawAlerts(childId) }
        if (types.size > 1) for (k in types) ALERT_TYPES.getValue(k).let { t -> chip(t.title, alertFilter == k, t.icon) { alertFilter = if (alertFilter == k) null else k; redrawAlerts(childId) } }
        chip(if (alertOldest) "Oldest First" else "Newest First", false, "arrow.updown") { alertOldest = !alertOldest; redrawAlerts(childId) }
        p.content.clipToPadding = false // the chips scroll out to the screen's edges
        p.content.addView(android.widget.HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false; clipToPadding = false; addView(chips) },
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { marginStart = -dp(16); marginEnd = -dp(16); bottomMargin = dp(20) })

        if (list.isEmpty()) {
            p.section { row(when (alertShow) { "unread" -> "No new alerts."; "saved" -> "Alerts you save show up here."; else -> "No alerts like this." }, titleColor = R.color.muted) }
            return
        }
        val zone = ZoneId.systemDefault()
        val today = LocalDate.now()
        val ids = list.map { it.optLong("id") }
        for ((day, items) in list.groupBy { Instant.ofEpochMilli(whenOf(it)).atZone(zone).toLocalDate() }) {
            val header = when (day) { today -> "Today"; today.minusDays(1) -> "Yesterday"; else -> day.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL)) }
            p.section(header) { for (a in items) alertRow(this, a) { open { alertDetail(a.optLong("id"), ids, childId) } } }
        }
    }

    /**
     * One alert in a list, as Bark shows them: the app it happened in with the child on its corner, what it's
     * about (in bold while it's new), the child and where, and the start of the message.
     */
    private fun alertRow(s: Section, a: JSONObject, open: () -> Unit) {
        val t = typeOf(a)
        val seen = a.optBoolean("seen")
        val time = Instant.ofEpochMilli(whenOf(a)).atZone(ZoneId.systemDefault()).toLocalTime().format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
        val preview = if (a.optString("kind") == "photo") "A picture that may show nudity" else a.optString("message")
        val r = s.row(t.title, sub = listOfNotNull(a.str("childName"), whereOf(a)).joinToString(" · ") + if (preview.isNotEmpty()) "\n$preview" else "",
            icon = alertMark(a), chevron = true, bold = !seen, titleColor = if (a.optString("level") == "sos") R.color.danger else R.color.ink, onClick = open)
        r.tag = "alert:${a.optLong("id")}" // live updates slide new ones in (arrived())
        r.gravity = Gravity.TOP
        val texts = r.getChildAt(1) as LinearLayout
        (texts.getChildAt(1) as TextView).apply { maxLines = 3; ellipsize = android.text.TextUtils.TruncateAt.END }
        // A new one has a dot before its title; the time follows the title, and a saved one has a bookmark after that.
        (texts.getChildAt(0) as TextView).apply {
            val dot = if (seen) null else android.graphics.drawable.GradientDrawable().apply {
                shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(R.color.ink)); setSize(dp(8), dp(8))
            }
            dot?.setBounds(0, 0, dp(8), dp(8))
            setCompoundDrawablesRelative(dot, null, null, null)
            compoundDrawablePadding = dp(8)
            val line = android.text.SpannableStringBuilder(t.title).append("  ")
            val from = line.length
            line.append(time)
            line.setSpan(android.text.style.ForegroundColorSpan(col(R.color.muted)), from, line.length, 0)
            line.setSpan(android.text.style.AbsoluteSizeSpan(13, true), from, line.length, 0)
            line.setSpan(object : android.text.style.MetricAffectingSpan() {
                override fun updateMeasureState(p: android.text.TextPaint) { p.typeface = Fonts.regular }
                override fun updateDrawState(p: android.text.TextPaint) { p.typeface = Fonts.regular }
            }, from, line.length, 0)
            if (a.optBoolean("saved")) {
                val mark = Glyph(this@ParentActivity, "bookmark", col(R.color.muted), filled = true).apply { setBounds(0, 0, dp(14), dp(14)) }
                line.append("  ")
                val at = line.length
                line.append("\u00A0")
                line.setSpan(android.text.style.ImageSpan(mark, android.text.style.DynamicDrawableSpan.ALIGN_BASELINE), at, line.length, 0)
            }
            text = line
        }
        r.contentDescription = (if (seen) "" else "New: ") + "${t.title}, ${whereOf(a)}, $time"
    }

    /** An alert's picture: the app it happened in (its own icon, sent by the child's phone), with the child's picture on its corner. */
    private fun alertMark(a: JSONObject, size: Int = 44): View {
        val t = typeOf(a)
        val box = FrameLayout(this).apply { importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO }
        val app = ImageView(this).apply { scaleType = ImageView.ScaleType.FIT_CENTER }
        val symbol = { app.setImageDrawable(Glyph(this, t.icon, col(if (a.optString("level") == "sos") R.color.danger else R.color.icon))); app.setPadding(dp(size / 6), dp(size / 6), dp(size / 6), dp(size / 6)) }
        val pkg = a.str("appPackage")?.takeIf { a.optBoolean("appIcon") }
        if (pkg == null) symbol()
        else Photos.cachedIcon(pkg)?.let { app.setImageBitmap(it) } ?: run {
            symbol()
            Photos.appIcon(this, pkg) { b ->
                if (b == null) return@appIcon
                app.setPadding(0, 0, 0, 0); app.setImageBitmap(b)
                if (!Motion.reduced(this)) { app.alpha = 0f; app.animate().alpha(1f).setDuration(200).start() }
            }
        }
        box.addView(app, FrameLayout.LayoutParams(dp(size), dp(size), Gravity.TOP or Gravity.START))
        a.str("childName")?.let { name ->
            val small = size / 2
            val ring = FrameLayout(this).apply {
                background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(R.color.card)) }
                setPadding(dp(2), dp(2), dp(2), dp(2))
                addView(avatar(name, small, a.str("childPhoto")), FrameLayout.LayoutParams(dp(small), dp(small)))
            }
            box.addView(ring, FrameLayout.LayoutParams(dp(small + 4), dp(small + 4), Gravity.BOTTOM or Gravity.END))
        }
        box.layoutParams = LinearLayout.LayoutParams(dp(size + 8), dp(size + 8))
        return box
    }

    /** Material's filter chip: outlined; filled in the accent once chosen. */
    /**
     * Whose alerts are shown: one round picture (the child chosen, or the family sign for all of them) that opens
     * a menu out of itself with everyone in it, each name with their picture at its far end and a tick by the one
     * shown; a ring round it while it shows one child. [changed] runs when another is chosen.
     */
    private fun whoPicker(kids: List<JSONObject>, changed: () -> Unit): View {
        val chosen = kids.firstOrNull { it.optString("id") == alertChild }
        fun face(k: JSONObject?, size: Int): View = if (k == null) everyoneAvatar(size) else avatar(k.optString("name"), size, k.photo())
        val ids = listOf<String?>(null) + kids.map { it.optString("id") }
        return FrameLayout(this).apply {
            background = ripple(android.graphics.Color.TRANSPARENT, dpf(24f))
            if (chosen != null) addView(View(context).apply {
                background = android.graphics.drawable.GradientDrawable().apply {
                    shape = android.graphics.drawable.GradientDrawable.OVAL; setStroke(dp(2), col(R.color.ink))
                }
            }, FrameLayout.LayoutParams(dp(42), dp(42), Gravity.CENTER))
            addView(face(chosen, 34), FrameLayout.LayoutParams(dp(34), dp(34), Gravity.CENTER))
            isClickable = true
            contentDescription = "Alerts for ${chosen?.optString("name") ?: "all children"}"
            setOnClickListener {
                iosPullDown(this, listOf("All Children") + kids.map { it.optString("name") }, ids.indexOf(alertChild).coerceAtLeast(0),
                    trailing = { i -> face(if (i == 0) null else kids[i - 1], 28) }) { i ->
                    if (ids[i] != alertChild) { alertChild = ids[i]; changed() }
                }
            }
            layoutParams = LinearLayout.LayoutParams(dp(48), dp(48)).apply { marginStart = dp(12) }
        }
    }

    private fun filterChip(label: String, on: Boolean, symbol: String?, click: () -> Unit) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = dp(36)
        setPadding(dp(if (symbol != null) 10 else 14), 0, dp(14), 0)
        val ink = col(if (on) R.color.accent_ink else R.color.ink)
        background = ripple(col(if (on) R.color.accent else R.color.card), dpf(10f)).apply {
            if (!on) (getDrawable(0) as android.graphics.drawable.GradientDrawable).setStroke(dp(1), col(R.color.outline))
        }
        if (symbol != null) addView(glyphView(symbol, ink, 18).apply { (layoutParams as LinearLayout.LayoutParams).marginEnd = dp(6) })
        addView(TextView(context).apply { text = label; textSize = 14f; typeface = Fonts.medium; setTextColor(ink) })
        isClickable = true
        contentDescription = label
        isSelected = on
        setOnClickListener { click() }
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(36)).apply { marginEnd = dp(8) }
    }

    /** A rounded button with a symbol and words (Save, Share, Yes, No), tonal, or filled in the accent when [on]. */
    private fun tonal(label: String, symbol: String, on: Boolean = false, destructive: Boolean = false, filled: Boolean = false, click: () -> Unit) = LinearLayout(this).apply {
        orientation = LinearLayout.HORIZONTAL
        gravity = Gravity.CENTER
        val ink = col(when { on -> R.color.accent_ink; destructive -> R.color.danger; else -> R.color.accent })
        background = ripple(col(when { on -> R.color.accent; destructive -> R.color.danger_soft; else -> R.color.accent_soft }), dpf(100f))
        addView(ImageView(context).apply { setImageDrawable(Glyph(context, symbol, ink, filled = filled)) }, LinearLayout.LayoutParams(dp(20), dp(20)).apply { marginEnd = dp(8) })
        addView(TextView(context).apply { text = label; textSize = 15f; typeface = Fonts.medium; setTextColor(ink) })
        isClickable = true
        contentDescription = label
        morphWhenPressed(dpf(12f))
        setOnClickListener { click() }
    }

    /** A tonal button fading to on (white) or off, its icon and words with it. */
    private fun fadeTonal(b: LinearLayout, on: Boolean) {
        val bg = ((b.background as? android.graphics.drawable.RippleDrawable)?.getDrawable(0) as? android.graphics.drawable.GradientDrawable) ?: return
        val icon = (b.getChildAt(0) as? ImageView)?.drawable as? Glyph
        val words = b.getChildAt(1) as? TextView ?: return
        val fromBg = bg.color?.defaultColor ?: return
        val toBg = col(if (on) R.color.accent else R.color.accent_soft)
        val fromInk = words.currentTextColor
        val toInk = col(if (on) R.color.accent_ink else R.color.accent)
        if (fromBg == toBg && fromInk == toInk) return
        val mix = android.animation.ArgbEvaluator()
        android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
            duration = if (Motion.reduced(this@ParentActivity)) 0 else 240
            interpolator = Motion.easeInOut
            addUpdateListener {
                val f = it.animatedFraction
                bg.setColor(mix.evaluate(f, fromBg, toBg) as Int)
                val ink = mix.evaluate(f, fromInk, toInk) as Int
                words.setTextColor(ink)
                icon?.tint(ink)
            }
            start()
        }
    }

    private fun JSONObject.str(k: String): String? = if (has(k) && !isNull(k)) optString(k).ifEmpty { null } else null

    private fun typeOf(a: JSONObject) = ALERT_TYPES.getValue(categoryOf(a))
    /** What an alert is about, worked out as the server does when it didn't say, so a notice is never called Bullying. */
    private fun categoryOf(a: JSONObject): String {
        a.optString("category").takeIf { it in ALERT_TYPES }?.let { return it }
        val level = a.optString("level"); val kind = a.optString("kind")
        return when {
            level == "sos" || kind == "sos" -> "sos"
            kind == "place" -> "places"
            kind == "photo" -> "nudity"
            level == "info" -> "notice"
            level == "wellbeing" -> "mental_health"
            else -> "bullying"
        }
    }
    /** Which way it went: something the child sent, something they got, a search, or no message at all (ReThink's own notices, places, SOS). */
    private fun wayOf(a: JSONObject) = when (a.optString("kind")) {
        "incoming" -> "received"; "search" -> "search"; "place", "sos" -> "event"
        else -> if (a.optString("level") == "info" || a.optString("level") == "sos") "event" else "sent"
    }
    private fun tipsOf(a: JSONObject) = typeOf(a).tips.let { it[wayOf(a)] ?: it["any"] ?: it["sent"] ?: emptyList() }

    /** Where it happened and who with, in words: "Message to Sam in WhatsApp", "Search in Chrome". */
    private fun whereOf(a: JSONObject): String {
        val app = a.str("appName")?.let { " in $it" } ?: ""
        val who = a.str("recipient")
        return when {
            a.optString("level") == "sos" -> "Pressed SOS"
            a.optString("kind") == "place" -> "Places"
            a.optString("kind") == "search" -> "Search$app"
            a.optString("kind") == "incoming" -> "Message${who?.let { " from $it" } ?: ""}$app"
            a.optString("kind") == "photo" -> "Photo$app"
            a.optString("level") == "info" -> a.str("deviceName") ?: "Notice"
            else -> "Message${who?.let { " to $it" } ?: ""}$app"
        }
    }

    private fun whenOf(a: JSONObject) = a.optLong("occurredAt").takeIf { it > 0 } ?: a.optLong("receivedAt")

    /**
     * One alert's own page: what it's about, which child, which app, who it was to or from, when, the message,
     * where on the map, what a parent can do, and whether it helped. Opening it marks it read. [ids] is the list
     * it was opened from, for Next Alert.
     */
    private fun alertDetail(id: Long, ids: List<Long>, childId: String?) {
        val back = { if (childId != null) backTo { alertsPage(childId) } else close() }
        val a = alertsOf(null).firstOrNull { it.optLong("id") == id } ?: return back()
        if (!a.optBoolean("seen")) {
            a.put("seen", true)
            justRead = id
            val t = token; val ap = api
            if (t != null) bg({ ap.patch("/v1/alerts/$id", t, JSONObject().put("seen", true)) }) { r -> if (r.isFailure) a.put("seen", false) }
        }
        val type = typeOf(a)
        val way = wayOf(a)
        val level = a.optString("level")
        val kind = a.optString("kind")
        val redraw = { redo { alertDetail(id, ids, childId) } }
        // When Yes or No has finished fading to its new look: the page is only drawn again after that.
        var settled = 0L
        val review = { body: JSONObject ->
            call({ api, t -> api.patch("/v1/alerts/$id", t, body) }) { r ->
                r.optJSONObject("alert")?.let { n -> for (k in n.keys()) a.put(k, n.get(k)) }
                val wait = settled - android.os.SystemClock.uptimeMillis()
                if (wait > 0) window.decorView.postDelayed({ redraw() }, wait) else redraw()
            }
        }
        val p = page(Page(this, type.title, back = back))
        // The app it happened in, with the child on its corner, and who and where in words.
        val head = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(alertMark(a, 52).apply { (layoutParams as LinearLayout.LayoutParams).marginEnd = dp(14) })
        p.text(listOfNotNull(a.str("childName"), whereOf(a)).joinToString(" · "), 16f, R.color.muted, bottom = 0, parent = head).layoutParams =
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        p.content.addView(head, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT).apply { topMargin = -dp(8); bottomMargin = dp(20) })
        p.titleAfter(head)

        // Save, share and delete, as tonal buttons along the top.
        val tools = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        fun tool(v: View) = tools.addView(v, LinearLayout.LayoutParams(0, dp(48), 1f).apply { marginEnd = dp(8) })
        val saved = a.optBoolean("saved")
        tool(tonal(if (saved) "Saved" else "Save", "bookmark", on = saved, filled = saved) { review(JSONObject().put("saved", !saved)) })
        tool(tonal("Share", "share") { shareAlert(a) })
        tool(tonal("Delete", "trash", destructive = true) { deleteAlert(a, back) })
        (tools.getChildAt(2).layoutParams as LinearLayout.LayoutParams).marginEnd = 0
        p.add(tools, bottom = 24)

        val message = a.optString("message")
        if (message.isNotEmpty()) p.section(when {
            kind == "photo" -> "Picture"; way == "search" -> "What They Searched For"; way == "received" -> "Message They Got"
            way == "event" -> "What Happened"; else -> "Message They Sent"
        }, footer = when {
            level == "alert" && way == "sent" && kind != "photo" -> "They were warned it may be hurtful, and sent it anyway."
            level == "wellbeing" -> "This can be a sign they're struggling."
            else -> null
        }) {
            val words = a.str("reason")?.trim()
            val shown = if (kind == "photo") "The picture stayed on their phone. ReThink checked it there, and only tells you it may show nudity." else message
            val text = android.text.SpannableString(shown)
            val at = if (kind != "photo" && words != null && words.length >= 3) shown.lowercase().indexOf(words.lowercase()) else -1
            if (at >= 0) {
                text.setSpan(android.text.style.BackgroundColorSpan(col(R.color.danger)), at, at + words!!.length, 0)
                text.setSpan(android.text.style.ForegroundColorSpan(android.graphics.Color.WHITE), at, at + words.length, 0)
            }
            val mine = way == "sent" && kind != "photo"
            val bubble = TextView(this@ParentActivity).apply {
                this.text = text; textSize = 17f; setTextIsSelectable(true); setLineSpacing(0f, 1.15f)
                setTextColor(col(if (mine) R.color.accent_ink else R.color.ink))
                setPadding(dp(14), dp(10), dp(14), dp(10))
                background = android.graphics.drawable.GradientDrawable().apply {
                    val r = dpf(18f); val tail = dpf(6f)
                    cornerRadii = if (mine) floatArrayOf(r, r, r, r, tail, tail, r, r) else floatArrayOf(r, r, r, r, r, r, tail, tail)
                    setColor(col(if (mine) R.color.accent else R.color.fill2))
                }
                if (way == "search") { setCompoundDrawablesRelativeWithIntrinsicBounds(Glyph(context, "magnifyingglass", col(R.color.muted)), null, null, null); compoundDrawablePadding = dp(8) }
            }
            view(FrameLayout(this@ParentActivity).apply {
                addView(bubble, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, if (mine) Gravity.END else Gravity.START))
            })
        }

        p.section("Details") {
            fun detail(k: String, v: String?) { if (!v.isNullOrBlank()) row(k, value = v) }
            detail("Child", a.str("childName"))
            detail("App", a.str("appName") ?: a.str("appPackage"))
            if (way != "search") detail(if (way == "received") "From" else "To", a.str("recipient"))
            detail("When", DateUtils.formatDateTime(this@ParentActivity, whenOf(a), DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_SHOW_WEEKDAY))
            detail("Phone", a.str("deviceName"))
        }
        if (!a.isNull("lat")) p.section { row("Show on Map", icon = icon("mappin"), chevron = true) { showOnMap(pinOf(a)) } }

        val tips = tipsOf(a)
        if (tips.isNotEmpty()) p.section("What You Can Do") {
            tips.forEachIndexed { i, tip ->
                val n = TextView(this@ParentActivity).apply {
                    text = (i + 1).toString(); textSize = 13f; typeface = Fonts.medium; gravity = Gravity.CENTER; setTextColor(col(R.color.ink))
                    background = android.graphics.drawable.GradientDrawable().apply { shape = android.graphics.drawable.GradientDrawable.OVAL; setColor(col(R.color.fill2)) }
                    layoutParams = LinearLayout.LayoutParams(dp(26), dp(26))
                }
                row(tip, icon = n).gravity = Gravity.TOP
            }
        }

        val helpful = if (a.isNull("helpful")) null else a.optBoolean("helpful")
        p.section("Was This Alert Helpful?", footer = if (helpful == null) "It helps ReThink tell you about the right things." else "Thanks for letting us know.") {
            val pair = LinearLayout(this@ParentActivity).apply { orientation = LinearLayout.HORIZONTAL }
            lateinit var yes: LinearLayout
            lateinit var no: LinearLayout
            // The answer shows at once, fading in (and the other fading out), then it's saved.
            val answer = { pick: Boolean ->
                val value = if (helpful == pick) null else pick
                settled = android.os.SystemClock.uptimeMillis() + 260
                fadeTonal(yes, value == true)
                fadeTonal(no, value == false)
                review(JSONObject().put("helpful", value ?: JSONObject.NULL))
            }
            yes = tonal("Yes", "hand.thumbsup", on = helpful == true) { answer(true) }
            no = tonal("No", "hand.thumbsdown", on = helpful == false) { answer(false) }
            pair.addView(yes, LinearLayout.LayoutParams(0, dp(48), 1f).apply { marginEnd = dp(8) })
            pair.addView(no, LinearLayout.LayoutParams(0, dp(48), 1f))
            view(pair)
        }

        val next = ids.getOrNull(ids.indexOf(id) + 1)?.takeIf { n -> alertsOf(null).any { it.optLong("id") == n } }
        if (next != null) p.button("Next Alert", prominent = false) { open { alertDetail(next, ids, childId) } }
    }

    /** Shares an alert (with another parent, or the school) with Android's share sheet. */
    private fun shareAlert(a: JSONObject) {
        val text = listOfNotNull("ReThink alert: ${typeOf(a).title}", listOfNotNull(a.str("childName"), whereOf(a)).joinToString(" · "),
            DateUtils.formatDateTime(this, whenOf(a), DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME),
            a.str("message")?.takeIf { a.optString("kind") != "photo" }?.let { "\"$it\"" }).joinToString("\n")
        startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), "Share Alert"))
    }

    private fun deleteAlert(a: JSONObject, then: () -> Unit) {
        val who = a.str("childName") ?: "your child"
        iosAlert("Delete This Alert?", "${if (a.optString("level") == "sos") "This SOS alert" else "This alert"} from $who will be deleted for every parent in your family. This can't be undone.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Delete", AlertButton.DESTRUCTIVE) {
                call({ api, t -> api.delete("/v1/alerts/${a.getLong("id")}", t) }) {
                    val keep = JSONArray(); for (i in 0 until alerts.length()) alerts.getJSONObject(i).let { if (it.optLong("id") != a.optLong("id")) keep.put(it) }
                    alerts = keep
                    then()
                    toast("Alert Deleted", "trash")
                }
            },
        ))
    }

    // ---- settings ---------------------------------------------------------------------------------------

    private fun settingsTab() {
        val f = family
        val me = f?.optJSONObject("me")
        val p = page(Page(this, "Settings", tabs = tabs()))
        if (me != null) p.section {
            row(me.optString("name"), sub = me.optString("email"), icon = avatar(me.optString("name"), 56, me.photo()), chevron = true, bold = true) { open { editMe() } }
            action("Change Password") { changePassword() }
        }
        p.section("Passcode") {
            action("Change Passcode") { LockScreen.change(this@ParentActivity) }
            if (Biometrics.available(this@ParentActivity)) {
                lateinit var sw: ToggleSwitch
                sw = toggle("Unlock with Fingerprint or Face", prefs.biometricUnlock, icon("fingerprint")) { on ->
                    LockScreen.setBiometrics(this@ParentActivity, on) { now -> if (now != on) sw.set(now, animate = true) }
                }
            }
        }
        val parents = f?.optJSONArray("parents") ?: JSONArray()
        val organiser = me?.optString("role") == "organiser"
        p.section(f?.optJSONObject("family")?.optString("name") ?: "Family") {
            for (i in 0 until parents.length()) {
                val pa = parents.getJSONObject(i)
                val mine = pa.optString("id") == me?.optString("id")
                row(pa.optString("name") + if (mine) " (You)" else "", value = if (pa.optString("role") == "organiser") "Organiser" else "Parent",
                    onClick = if (organiser && !mine) ({
                        iosMenu(pa.optString("name"), listOf("Remove from Family"), destructive = setOf(0)) {
                            iosAlert("Remove ${pa.optString("name")}?", "They won't see your children in ReThink any more. They keep their own account.", listOf(
                                AlertButton("Cancel", AlertButton.CANCEL),
                                AlertButton("Remove", AlertButton.DESTRUCTIVE) { call({ a, t -> a.delete("/v1/family/parents/${pa.getString("id")}", t) }) { refresh() } },
                            ))
                        }
                    }) else null)
            }
            action("Invite a Parent", icon = icon("plus")) { invite() }
            action("Join a Family", icon = icon("person.2")) { join() }
        }
        p.section("Notifications") {
            toggle("Alerts and Requests", prefs.parentNotifications, icon("bell")) { setNotifications(it) }
        }
        if (me != null) p.section("Emails", "Sent to ${me.optString("email")}.") {
            for ((key, title, sub, symbol) in listOf(
                arrayOf("emailAlerts", "Email Me Each Alert", "What it's about, never the message", "envelope"),
                arrayOf("weeklyEmail", "Weekly Email", "Each child's week, on Sundays", "calendar.clock"),
            )) {
                lateinit var sw: ToggleSwitch
                sw = toggle(title, me.optBoolean(key), icon(symbol), sub = sub) { on ->
                    me.put(key, on)
                    val t = token ?: return@toggle
                    bg({ api.patch("/v1/me", t, JSONObject().put(key, on)) }) { r ->
                        r.onFailure { me.put(key, !on); sw.set(!on, animate = true); iosAlert("Couldn't Change Your Emails", friendly(it), listOf(AlertButton("OK"))) }
                    }
                }
            }
        }
        p.section("Appearance") {
            picker("Theme", listOf("Light" to "light", "Dark" to "dark", "Automatic" to "system"), prefs.theme, icon("moon")) { t ->
                if (t != prefs.theme) {
                    prefs.theme = t
                    // The screen is drawn again in the new theme, crossfading, on the same tab.
                    replaceWith(Intent(this@ParentActivity, ParentActivity::class.java).putExtra("tab", "settings").putExtra("scroll", page?.scrollY ?: 0))
                }
            }
        }
        p.section("Privacy") {
            row("Privacy Policy", icon = icon("doc.text"), chevron = true) {
                runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(prefs.serverUrl.trimEnd('/') + "/privacy.html"))) }
            }
            row("Terms of Service", icon = icon("doc.text"), chevron = true) {
                runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(prefs.serverUrl.trimEnd('/') + "/terms.html"))) }
            }
            action("Download My Family's Data", icon = icon("download")) {
                call({ a, t -> a.get("/v1/me/export", t) }) { j ->
                    exportJson = j.toString(2)
                    runCatching {
                        startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("application/json")
                            .putExtra(Intent.EXTRA_TITLE, "rethink-data-${LocalDate.now()}.json"), SAVE_EXPORT)
                    }
                }
            }
        }
        p.section("Parent Website") {
            action("Open Parent Website") { runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(com.kindkeys.app.data.Api.normalizeUrl(prefs.serverUrl) + "/dashboard"))) } }
        }
        p.section {
            action("Sign Out") {
                iosAlert("Sign Out of ReThink?", null, listOf(AlertButton("Cancel", AlertButton.CANCEL), AlertButton("Sign Out", AlertButton.DESTRUCTIVE) { signOut(remote = true) }))
            }
            action("Delete Account", destructive = true) { deleteAccount() }
        }
        p.text("ReThink ${com.kindkeys.app.data.Sync.appVersion(this)} (built ${com.kindkeys.app.BuildConfig.BUILT})", 13f, R.color.muted, center = true)
    }

    // ---- profiles ---------------------------------------------------------------------------------------

    private fun JSONObject.photo(): String? = if (has("photo") && !isNull("photo")) optString("photo").ifEmpty { null } else null

    /** The parent's own picture, name and email. A new email needs their current password. */
    private fun editMe() {
        val me = family?.optJSONObject("me") ?: return close()
        val p = page(Page(this, "Your Profile", back = { close() }))
        profileEditor(p, me.optString("name"), me.photo(), me.optString("email"), 60, "To change your email, enter your current password too.", "Save") { ch, done ->
            val t = token ?: return@profileEditor signOut()
            val a = api
            bg({
                val body = JSONObject().put("name", ch.name)
                if (ch.email != null) body.put("email", ch.email)
                if (ch.password != null) body.put("password", ch.password)
                a.patch("/v1/me", t, body)
                when (ch.photo) {
                    null -> {}
                    "" -> a.delete("/v1/me/photo", t)
                    else -> a.put("/v1/me/photo", t, JSONObject().put("photo", ch.photo))
                }
            }) { r ->
                r.onSuccess {
                    done(null)
                    toast("Profile saved", "checkmark", aboveTabs = true)
                    refresh()
                    close()
                }.onFailure { if (it is ApiException && it.code == 401) signOut() else done(friendly(it)) }
            }
        }
    }

    /** A child's picture and name, changed by their parent straight away. (A child's own changes come as requests.) */
    private fun editChild(c: JSONObject) {
        val id = c.getString("id")
        val p = page(Page(this, "${c.optString("name")}'s Profile", back = { backTo { childPage(id, returning = true) } }))
        profileEditor(p, c.optString("name"), c.photo(), null, 40, null, "Save", withBirth = true, birthDate = c.birthDate()) { ch, done ->
            val t = token ?: return@profileEditor signOut()
            val a = api
            val change = JSONObject()
            if (ch.name != c.optString("name")) change.put("name", ch.name)
            if (ch.birthDate != c.birthDate()) change.put("birthDate", ch.birthDate ?: JSONObject.NULL)
            bg({
                if (change.length() > 0) a.patch("/v1/children/$id", t, change)
                when (ch.photo) {
                    null -> {}
                    "" -> a.delete("/v1/children/$id/photo", t)
                    else -> a.put("/v1/children/$id/photo", t, JSONObject().put("photo", ch.photo))
                }
            }) { r ->
                r.onSuccess {
                    done(null)
                    toast("Profile saved", "checkmark")
                    backTo { childPage(id, returning = true) }
                    refresh()
                }.onFailure { if (it is ApiException && it.code == 401) signOut() else done(friendly(it)) }
            }
        }
    }

    private fun changePassword() {
        val current = outlinedField("Current password", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        val next = outlinedField("New password (8 or more characters)", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        iosAlert("Change Password", "You'll stay signed in here and be signed out everywhere else.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Save") {
                call({ a, t -> a.post("/v1/me/password", t, JSONObject().put("current", current.text.toString()).put("password", next.text.toString())) }) {
                    iosAlert("Password Changed", null, listOf(AlertButton("OK")))
                }
            },
        ), listOf(current, next))
    }

    private fun invite() {
        call({ a, t -> a.post("/v1/family/invites", t) }) { j ->
            val code = j.optString("code")
            iosAlert("Invite Code: $code", "They sign up for ReThink, then enter this code in Settings › Join a Family. It works once, for 7 days.", listOf(
                AlertButton("Done", AlertButton.CANCEL),
                AlertButton("Share") {
                    startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
                        .putExtra(Intent.EXTRA_TEXT, "Join our family on ReThink: in the app, go to Settings › Join a Family and enter $code"), "Share Invite"))
                },
            ))
        }
    }

    private fun join() {
        val code = outlinedField("Invite code", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS)
        iosAlert("Join a Family", "Enter the invite code another parent made. You'll leave your current family.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Join") { call({ a, t -> a.post("/v1/family/join", t, JSONObject().put("code", code.text.toString().trim())) }) { refresh() } },
        ), listOf(code))
    }

    private fun deleteAccount() {
        val password = outlinedField("Password", InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD)
        iosAlert("Delete Account?", "If you're the only parent in your family, your children, their linked phones, alerts and screen time are deleted too. This can't be undone.", listOf(
            AlertButton("Cancel", AlertButton.CANCEL),
            AlertButton("Delete", AlertButton.DESTRUCTIVE) {
                call({ a, t -> a.delete("/v1/me", t, JSONObject().put("password", password.text.toString())) }) { signOut() }
            },
        ), listOf(password))
    }

    private fun setNotifications(on: Boolean) {
        if (on && Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
            return
        }
        prefs.parentNotifications = on
        ParentFeedWorker.setEnabled(this, on)
        // On: the server gets this phone's push address, so an SOS or a worrying alert shows in seconds. Off: it's taken away.
        val app = applicationContext
        bg({
            if (on) runCatching { ParentFeedWorker.check(app) }
            Push.sendParent(app)
        }) {}
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 2) {
            setNotifications(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            if (tab == "settings" && pushed == null) render(keepScroll = true)
        }
        if (requestCode == 3 && grantResults.any { it == PackageManager.PERMISSION_GRANTED }) startMe(centerOnMe)
    }

    @Deprecated("The file the parent chose for their data comes back here.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION") super.onActivityResult(requestCode, resultCode, data)
        val json = exportJson
        val uri = data?.data
        if (requestCode != SAVE_EXPORT || resultCode != RESULT_OK || json == null || uri == null) return
        exportJson = null
        val saved = runCatching { contentResolver.openOutputStream(uri)?.use { it.write(json.toByteArray()) } ?: error("no file") }
        iosAlert(if (saved.isSuccess) "Data Saved" else "Couldn't Save the File", if (saved.isSuccess) "Your family's data is in the file you chose." else null, listOf(AlertButton("OK")))
    }

    override fun signOutForPasscode() = signOut(remote = true)

    private fun signOut(remote: Boolean = false) {
        val t = token
        val a = api
        if (remote && t != null) bg({ runCatching { a.post("/v1/auth/signout", t) } }) {}
        ParentFeedWorker.setEnabled(this, false)
        shown = null
        prefs.clear()
        PasscodeSync.forget()
        replaceWith(Intent(this, MainActivity::class.java))
    }

    private fun ago(ms: Long): String = if (ms <= 0) "never" else DateUtils.getRelativeTimeSpanString(ms, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString()

    companion object {
        /** The parent screen on show right now, if any, for a wake-up from the server to update it at once. */
        @Volatile private var live: ParentActivity? = null

        /** An SOS or alert just came in (PushService): the screen on show, if any, fetches it now and slides it in. */
        fun liveUpdate() { live?.let { a -> a.runOnUiThread { if (a.pushed == null && a.tab != "map") a.refresh(live = true) } } }

        /** The family, alerts and requests last shown, for drawing the screen again after a theme change. */
        private var shown: Triple<JSONObject, JSONArray, JSONArray>? = null
        val DAYS = listOf("Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday")
        private const val SAVE_EXPORT = 9
        /** App categories a daily limit can be set for (Android's names), in the order they're shown. */
        val CATEGORIES = listOf("game" to "Games", "social" to "Social", "video" to "Video & TV", "audio" to "Music & Audio", "image" to "Photos", "news" to "News")
        val PROTECTION_NAMES = mapOf(
            "keyboard" to "ReThink Keyboard", "keyboardInUse" to "Keyboard In Use", "fullAccess" to "Full Access", "guard" to "ReThink Protection",
            "usageAccess" to "Screen Time Access", "deviceAdmin" to "Uninstall Protection", "location" to "Location",
            "notifications" to "Notifications", "webFilter" to "Website Filter", "incoming" to "Incoming Message Check", "photos" to "Photo Checks",
            "autoTime" to "Automatic Date & Time", "noDebugging" to "Developer Options Off",
        )
    }
}
