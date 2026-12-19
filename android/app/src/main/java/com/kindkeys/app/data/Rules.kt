package com.kindkeys.app.data

import org.json.JSONArray
import org.json.JSONObject

/** A time window on some days, like downtime 21:00 to 07:00. Days: 0 = Sunday. */
class Schedule(val enabled: Boolean, val start: Int, val end: Int, val days: Set<Int>) {
    /** Is it on at [minute] past midnight on [day]? Overnight windows belong to the day they start on. */
    fun activeAt(day: Int, minute: Int): Boolean {
        if (!enabled || start == end) return false
        return if (start < end) day in days && minute >= start && minute < end
        else (day in days && minute >= start) || (((day + 6) % 7) in days && minute < end)
    }

    /** When it ends, the way the phone's language writes times (5:00 PM, or 17:00). */
    val endText: String get() = java.time.LocalTime.of((end / 60) % 24, end % 60)
        .format(java.time.format.DateTimeFormatter.ofLocalizedTime(java.time.format.FormatStyle.SHORT))

    companion object {
        fun parse(o: JSONObject?, start: String, end: String, days: Set<Int>) = Schedule(
            o?.optBoolean("enabled", false) ?: false,
            minutes(o?.optString("start")) ?: minutes(start)!!,
            minutes(o?.optString("end")) ?: minutes(end)!!,
            o?.optJSONArray("days")?.let { a -> (0 until a.length()).map { a.optInt(it) }.toSet() } ?: days,
        )

        fun minutes(hhmm: String?): Int? {
            val m = Regex("^(\\d{1,2}):(\\d{2})$").find(hhmm ?: return null) ?: return null
            val (h, mm) = m.destructured
            return (h.toInt() * 60 + mm.toInt()).takeIf { h.toInt() < 24 && mm.toInt() < 60 }
        }

        fun clock(minute: Int) = String.format("%d:%02d", minute / 60, minute % 60)
    }
}

/** A parent's own time (homework, dinner): [block] is the kinds of apps paused (Usage.App.category), or every app if empty. */
class Routine(val name: String, val schedule: Schedule, val block: Set<String>, val icon: String = "star")

enum class BlockKind { LOCKED, DOWNTIME, SCHOOL, ROUTINE, BLOCKED_APP, NEW_APP, DAILY_LIMIT, APP_LIMIT, CATEGORY_LIMIT, WEBSITE, SAFE_SEARCH }

/** Why something can't be used right now, in the words the child sees. */
data class Block(val kind: BlockKind, val title: String, val message: String, val ask: String? = null)

/** The family's rules for this child (server/src/policy.ts), and what they allow right now. */
class Rules(json: JSONObject) {
    private val st = json.optJSONObject("screenTime")
    private val apps = json.optJSONObject("apps")
    private val web = json.optJSONObject("web")
    private val keyboard = json.optJSONObject("keyboard")

    val screenTimeOn = st?.optBoolean("enabled", false) ?: false
    val dailyMinutes: List<Int?> = st?.optJSONArray("dailyMinutes").let { a -> (0 until 7).map { i -> a?.takeIf { !it.isNull(i) }?.optInt(i) } }
    val downtime = Schedule.parse(st?.optJSONObject("downtime"), "21:00", "07:00", (0..6).toSet())
    val schoolTime = Schedule.parse(st?.optJSONObject("schoolTime"), "08:30", "15:00", (1..5).toSet())
    val routines: List<Routine> = st?.optJSONArray("routines")?.let { a ->
        (0 until a.length()).mapNotNull { a.optJSONObject(it) }.map { o ->
            Routine(o.optString("name").ifBlank { "Routine" }, Schedule.parse(o, "16:00", "18:00", (1..5).toSet()), set(o.optJSONArray("block")),
                o.optString("icon").ifBlank { "star" })
        }
    } ?: emptyList()
    val appLimits: Map<String, Int> = apps?.optJSONObject("limits")?.let { o -> o.keys().asSequence().associateWith { o.optInt(it) } } ?: emptyMap()
    val blockedApps = set(apps?.optJSONArray("blocked"))
    val alwaysAllowed = set(apps?.optJSONArray("alwaysAllowed"))
    val approveNew = apps?.optBoolean("approveNew", false) ?: false
    /** Minutes a day for all the apps in a category together (Usage.App.category). */
    val categoryLimits: Map<String, Int> = apps?.optJSONObject("categoryLimits")?.let { o -> o.keys().asSequence().associateWith { o.optInt(it) } } ?: emptyMap()
    val safeSearch = web?.optBoolean("safeSearch", true) ?: true
    val blockAdult = web?.optBoolean("blockAdult", true) ?: true
    val allowListOnly = web?.optBoolean("allowListOnly", false) ?: false
    val allowedSites = set(web?.optJSONArray("allowed"))
    val blockedSites = set(web?.optJSONArray("blocked"))
    val searchAlerts = web?.optBoolean("searchAlerts", true) ?: true
    /** Keep the websites, YouTube videos and searches for the parent (Web & YouTube History). */
    val historyOn = web?.optBoolean("history", true) ?: true
    val locationOn = json.optJSONObject("location")?.optBoolean("enabled", false) ?: false
    /** The "Are you sure?" warning before a hurtful message is sent. */
    val warnings = keyboard?.optBoolean("warn", true) ?: true
    val keyboardAlerts = keyboard?.optBoolean("alerts", true) ?: true
    val wellbeingAlerts = keyboard?.optBoolean("wellbeing", true) ?: true
    val incomingOn = keyboard?.optBoolean("incoming", false) ?: false
    val photosOn = keyboard?.optBoolean("photos", false) ?: false
    private val phone = json.optJSONObject("phone")
    val sosOn = phone?.optBoolean("sos", true) ?: true
    /** The child can ask for more time, an app or a website. */
    val requestsOn = phone?.optBoolean("requests", true) ?: true
    val uninstallProtection = phone?.optBoolean("uninstallProtection", true) ?: true

    /** A block screen's button for asking the parent, if the child may ask. */
    private fun ask(label: String) = label.takeIf { requestsOn }

    fun dailyLimit(day: Int): Int? = if (screenTimeOn) dailyMinutes.getOrNull(day) else null

    /** Minutes that count towards the daily limit: always-allowed apps don't. */
    fun countedMinutes(used: Map<String, Int>) = used.filterKeys { it !in alwaysAllowed }.values.sum()

    /**
     * Can [pkg] be used now? [day] 0 = Sunday, [minute] past midnight. [used] is today's minutes per app,
     * [bonus] extra minutes a parent gave today, [waiting] apps waiting for a parent's OK.
     */
    fun appBlock(
        pkg: String, name: String, day: Int, minute: Int, used: Map<String, Int>, bonus: Int,
        locked: Boolean, waiting: Set<String>, extraNow: Boolean = false, categoryOf: (String) -> String? = { null },
    ): Block? = appBlock(pkg, name, day, minute, { used }, bonus, locked, waiting, extraNow, categoryOf)

    /**
     * Whether [pkg] can be used now. Rules are checked in this order, and the first that applies is shown:
     * always allowed (nothing stops it), locked, downtime, school time, blocked, waiting for a parent's OK, then the
     * time limits: the daily limit for everything, the app's own limit, then its category's (games, social...).
     * Every limit has to have time left, so whichever runs out first stops the app; extra time adds to each.
     * Where two rules could disagree, the one that makes more sense wins:
     * - an app with a limit of its own goes by that, not its category's (the parent chose its time themselves), and
     *   its minutes aren't counted against the category's other apps;
     * - extra time a parent gave just now ([extraNow]: still running, see Prefs.bonusUntil) works through downtime
     *   and routines too, as they'd expect after saying yes to "Ask for More Time" at bedtime.
     * Today's minutes ([usedNow]) are only read if a limit needs them, so a blocked app is covered at once.
     */
    fun appBlock(
        pkg: String, name: String, day: Int, minute: Int, usedNow: () -> Map<String, Int>, bonus: Int,
        locked: Boolean, waiting: Set<String>, extraNow: Boolean = false, categoryOf: (String) -> String? = { null },
    ): Block? {
        val used by lazy(LazyThreadSafetyMode.NONE, usedNow)
        if (pkg in alwaysAllowed) return null
        if (locked) return Block(BlockKind.LOCKED, "This Phone Is Locked", "Your parent locked this phone for now. Calls still come through.")
        if (!extraNow && downtime.activeAt(day, minute)) {
            return Block(BlockKind.DOWNTIME, "Downtime", "It's downtime until ${downtime.endText}. Calls and always-allowed apps still work.", ask("Ask for More Time"))
        }
        if (!extraNow && schoolTime.activeAt(day, minute)) {
            return Block(BlockKind.SCHOOL, "School Time", "$name is paused until ${schoolTime.endText}.", ask("Ask for More Time"))
        }
        for (r in routines) {
            if (extraNow || !r.schedule.activeAt(day, minute)) continue
            if (r.block.isEmpty()) return Block(BlockKind.ROUTINE, r.name, "It's ${r.name} until ${r.schedule.endText}. Calls and always-allowed apps still work.", ask("Ask for More Time"))
            if (categoryOf(pkg) in r.block) return Block(BlockKind.ROUTINE, r.name, "$name is paused for ${r.name} until ${r.schedule.endText}.", ask("Ask for More Time"))
        }
        if (pkg in blockedApps) return Block(BlockKind.BLOCKED_APP, "$name Isn't Allowed", "Your parent turned off $name.", ask("Ask to Use It"))
        if (approveNew && pkg in waiting) return Block(BlockKind.NEW_APP, "Ask to Use $name?", "New apps need a parent's OK first. Your parent has been asked.")
        val limit = dailyLimit(day)
        if (limit != null && countedMinutes(used) >= limit + bonus) {
            return Block(BlockKind.DAILY_LIMIT, "Time Limit", "You've used your ${duration(limit + bonus)} for today.", ask("Ask for More Time"))
        }
        val appLimit = appLimits[pkg]
        if (appLimit != null && (used[pkg] ?: 0) >= appLimit + bonus) {
            return Block(BlockKind.APP_LIMIT, "Time Limit", "You've reached your ${duration(appLimit + bonus)} limit on $name today.", ask("Ask for More Time"))
        }
        val category = if (categoryLimits.isEmpty() || appLimit != null) null else categoryOf(pkg)
        val categoryLimit = category?.let { categoryLimits[it] }
        if (categoryLimit != null && used.filterKeys { it !in alwaysAllowed && it !in appLimits && categoryOf(it) == category }.values.sum() >= categoryLimit + bonus) {
            return Block(BlockKind.CATEGORY_LIMIT, "Time Limit", "You've used your ${duration(categoryLimit + bonus)} for ${CATEGORY_WORDS[category] ?: "these apps"} today.", ask("Ask for More Time"))
        }
        return null
    }

    /** Should the website filter say [host] doesn't exist? Websites on the never-allow list, and adult ones. */
    fun dnsBlocked(host: String): Boolean {
        val h = host.lowercase().trimEnd('.').removePrefix("www.")
        if (!h.contains('.')) return false
        fun inList(list: Set<String>) = list.any { h == it || h.endsWith(".$it") }
        if (inList(allowedSites)) return false
        return inList(blockedSites) || (blockAdult && ADULT.any { h.contains(it) })
    }

    /** What was searched for, if [address] is a search results page (Google, Bing, DuckDuckGo, YouTube...). */
    fun searchQuery(address: String): String? {
        val a = address.trim().removePrefix("https://").removePrefix("http://")
        val host = a.substringBefore('/').lowercase().removePrefix("www.").removePrefix("m.")
        val path = a.substringAfter('/', "").substringBefore('?')
        val key = when {
            Regex("^google\\.[a-z.]+$").matches(host) && path == "search" -> "q"
            host == "bing.com" && path == "search" -> "q"
            host == "duckduckgo.com" -> "q"
            host == "youtube.com" && path == "results" -> "search_query"
            host == "search.yahoo.com" -> "p"
            else -> return null
        }
        val raw = a.substringAfter('?', "").split('&').firstOrNull { it.startsWith("$key=") }?.substringAfter('=') ?: return null
        return runCatching { java.net.URLDecoder.decode(raw, "UTF-8") }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }
    }

    /** Can [host] be opened in a browser? */
    fun siteBlock(host: String): Block? {
        val h = host.lowercase().removePrefix("www.")
        if (h.isEmpty() || !h.contains('.')) return null
        fun inList(list: Set<String>) = list.any { h == it || h.endsWith(".$it") }
        if (inList(allowedSites)) return null
        val blocked = when {
            allowListOnly -> true
            inList(blockedSites) -> true
            blockAdult && ADULT.any { h.contains(it) } -> true
            else -> false
        }
        return if (blocked) Block(BlockKind.WEBSITE, "$h Isn't Allowed", if (allowListOnly) "Only websites your parent chose can be opened." else "Your parent blocked this website.", ask("Ask to Visit It")) else null
    }

    /** A search results page without SafeSearch: the same search with SafeSearch on, or null if it's fine. */
    fun safeSearchUrl(address: String): String? {
        if (!safeSearch) return null
        val a = address.trim().removePrefix("https://").removePrefix("http://")
        val host = a.substringBefore('/').lowercase().removePrefix("www.").removePrefix("m.")
        val query = a.substringAfter('?', "")
        if (query.isEmpty() || !Regex("(^|&)q=").containsMatchIn(query)) return null
        val path = a.substringAfter('/', "").substringBefore('?')
        return when {
            Regex("^google\\.[a-z.]+$").matches(host) && path == "search" && !query.contains("safe=active") -> "https://$a&safe=active"
            host == "bing.com" && path == "search" && !query.contains("adlt=strict") -> "https://$a&adlt=strict"
            host == "duckduckgo.com" && !query.contains("kp=1") -> "https://$a&kp=1"
            else -> null
        }
    }

    companion object {
        /** Well-known adult sites and words, for "Block adult websites". */
        val ADULT = listOf(
            "porn", "xxx", "xvideos", "xnxx", "xhamster", "redtube", "youporn", "brazzers", "onlyfans", "hentai",
            "rule34", "chaturbate", "stripchat", "livejasmin", "camsoda", "nsfw", "spankbang", "eporner", "motherless",
        )

        /** Category names as the child reads them: "You've used your 1 hr for games today." */
        val CATEGORY_WORDS = mapOf(
            "game" to "games", "social" to "social apps", "video" to "video apps", "audio" to "music and audio apps",
            "image" to "photo apps", "news" to "news apps",
        )

        private fun set(a: JSONArray?): Set<String> = a?.let { (0 until it.length()).map { i -> it.optString(i) }.filter { s -> s.isNotEmpty() }.toSet() } ?: emptySet()

        fun duration(m: Int) = when {
            m < 60 -> "$m min"
            m % 60 == 0 -> "${m / 60} hr"
            else -> "${m / 60} hr ${m % 60} min"
        }
    }
}
