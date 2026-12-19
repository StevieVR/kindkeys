package com.kindkeys.app.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class RulesTest {
    private val sunday = 0
    private val monday = 1
    private val tuesday = 2
    private fun at(hhmm: String) = Schedule.minutes(hhmm)!!

    private fun rules(json: String) = Rules(JSONObject(json))

    private val family = rules(
        """
        {"screenTime": {"enabled": true, "dailyMinutes": [180, 120, 120, 120, 120, 120, 180],
                        "downtime": {"enabled": true, "start": "21:00", "end": "07:00", "days": [0,1,2,3,4,5,6]},
                        "schoolTime": {"enabled": true, "start": "08:30", "end": "15:00", "days": [1,2,3,4,5]}},
         "apps": {"limits": {"com.game": 30}, "blocked": ["com.bad"], "alwaysAllowed": ["com.school"], "approveNew": true},
         "web": {"safeSearch": true, "blockAdult": true, "allowListOnly": false, "allowed": ["kids.example.org"], "blocked": ["bad.example.com"]}}
        """
    )

    @Test fun overnightDowntimeBelongsToTheDayItStarts() {
        val s = Schedule(true, at("21:00"), at("07:00"), setOf(monday))
        assertTrue(s.activeAt(monday, at("22:00")))
        assertTrue(s.activeAt(tuesday, at("06:59")))
        assertFalse(s.activeAt(tuesday, at("07:00")))
        assertFalse(s.activeAt(monday, at("06:00"))) // Sunday night isn't on
        assertFalse(s.activeAt(tuesday, at("22:00")))
    }

    @Test fun daytimeScheduleAndSwitchedOff() {
        val s = Schedule(true, at("08:30"), at("15:00"), setOf(monday))
        assertTrue(s.activeAt(monday, at("08:30")))
        assertFalse(s.activeAt(monday, at("15:00")))
        assertFalse(s.activeAt(sunday, at("10:00")))
        assertFalse(Schedule(false, at("08:30"), at("15:00"), setOf(monday)).activeAt(monday, at("10:00")))
    }

    @Test fun clockTimes() {
        assertEquals(at("07:05"), 425)
        assertNull(Schedule.minutes("24:00"))
        assertNull(Schedule.minutes("7pm"))
        assertEquals("7:05", Schedule.clock(425))
        assertEquals("2 hr 5 min", Rules.duration(125))
        assertEquals("1 hr", Rules.duration(60))
    }

    @Test fun whatBlocksAnApp() {
        fun block(pkg: String, day: Int, time: String, used: Map<String, Int> = emptyMap(), bonus: Int = 0,
                  locked: Boolean = false, waiting: Set<String> = emptySet()) =
            family.appBlock(pkg, "App", day, at(time), used, bonus, locked, waiting)?.kind

        assertNull(block("com.ok", sunday, "12:00"))
        assertEquals(BlockKind.DOWNTIME, block("com.ok", sunday, "23:00"))
        assertEquals(BlockKind.SCHOOL, block("com.ok", monday, "10:00"))
        assertNull(block("com.ok", sunday, "10:00")) // no school on Sunday
        assertEquals(BlockKind.BLOCKED_APP, block("com.bad", sunday, "12:00"))
        assertEquals(BlockKind.NEW_APP, block("com.new", sunday, "12:00", waiting = setOf("com.new")))
        assertEquals(BlockKind.LOCKED, block("com.ok", sunday, "12:00", locked = true))
        // Always-allowed apps work even when locked or in downtime, and don't count towards the limit.
        assertNull(block("com.school", sunday, "23:00", locked = true))
        assertNull(block("com.ok", sunday, "12:00", used = mapOf("com.school" to 500)))
        // The daily limit (180 on Sunday), and extra time from a parent.
        assertEquals(BlockKind.DAILY_LIMIT, block("com.ok", sunday, "12:00", used = mapOf("com.ok" to 180)))
        assertNull(block("com.ok", sunday, "12:00", used = mapOf("com.ok" to 180), bonus = 15))
        // One app's own limit.
        assertEquals(BlockKind.APP_LIMIT, block("com.game", sunday, "12:00", used = mapOf("com.game" to 30)))
        assertNull(block("com.ok", sunday, "12:00", used = mapOf("com.game" to 30)))
    }

    @Test fun screenTimeOffMeansNoTimeRules() {
        val r = rules("""{"screenTime": {"enabled": false, "dailyMinutes": [1,1,1,1,1,1,1]}, "apps": {"blocked": ["com.bad"]}}""")
        assertNull(r.appBlock("com.ok", "App", sunday, at("23:00"), mapOf("com.ok" to 600), 0, false, emptySet()))
        assertEquals(BlockKind.BLOCKED_APP, r.appBlock("com.bad", "App", sunday, at("12:00"), emptyMap(), 0, false, emptySet())?.kind)
    }

    @Test fun downtimeWorksWithoutDailyLimits() {
        val r = rules("""{"screenTime": {"enabled": false, "downtime": {"enabled": true, "start": "21:00", "end": "07:00"}}}""")
        assertEquals(BlockKind.DOWNTIME, r.appBlock("com.ok", "App", sunday, at("22:00"), emptyMap(), 0, false, emptySet())?.kind)
        assertNull(r.appBlock("com.ok", "App", sunday, at("12:00"), mapOf("com.ok" to 600), 0, false, emptySet()))
    }

    @Test fun noAskButtonsWhenRequestsAreOff() {
        val r = rules("""{"apps": {"blocked": ["com.bad"]}, "phone": {"requests": false, "sos": false}}""")
        assertNull(r.appBlock("com.bad", "App", sunday, at("12:00"), emptyMap(), 0, false, emptySet())!!.ask)
        assertEquals("Ask to Use It", family.appBlock("com.bad", "App", sunday, at("12:00"), emptyMap(), 0, false, emptySet())!!.ask)
        assertFalse(r.sosOn)
        assertTrue(family.sosOn && family.requestsOn && family.warnings && family.uninstallProtection)
    }

    @Test fun websites() {
        assertNull(family.siteBlock("www.wikipedia.org"))
        assertEquals(BlockKind.WEBSITE, family.siteBlock("bad.example.com")?.kind)
        assertEquals(BlockKind.WEBSITE, family.siteBlock("www.sub.bad.example.com")?.kind)
        assertEquals(BlockKind.WEBSITE, family.siteBlock("pornhub.com")?.kind)
        assertNull(family.siteBlock("kids.example.org"))
        assertNull(family.siteBlock("localhost"))

        val onlyChosen = rules("""{"web": {"allowListOnly": true, "allowed": ["kids.example.org"]}}""")
        assertNull(onlyChosen.siteBlock("games.kids.example.org"))
        assertEquals(BlockKind.WEBSITE, onlyChosen.siteBlock("wikipedia.org")?.kind)
    }

    @Test fun safeSearch() {
        assertEquals("https://google.com/search?q=cats&safe=active", family.safeSearchUrl("google.com/search?q=cats"))
        assertEquals("https://www.google.co.uk/search?q=cats&safe=active", family.safeSearchUrl("https://www.google.co.uk/search?q=cats"))
        assertNull(family.safeSearchUrl("google.com/search?q=cats&safe=active"))
        assertEquals("https://bing.com/search?q=cats&adlt=strict", family.safeSearchUrl("bing.com/search?q=cats"))
        assertEquals("https://duckduckgo.com/?q=cats&kp=1", family.safeSearchUrl("duckduckgo.com/?q=cats"))
        assertNull(family.safeSearchUrl("google.com/maps?q=cats"))
        assertNull(family.safeSearchUrl("example.com/search?q=cats"))
        assertNull(rules("""{"web": {"safeSearch": false}}""").safeSearchUrl("google.com/search?q=cats"))
    }

    @Test fun categoryLimitsCountTheCategoryTogether() {
        val r = rules("""{"apps": {"categoryLimits": {"game": 60}, "alwaysAllowed": ["com.school"]}}""")
        val cat = mapOf("com.a" to "game", "com.b" to "game", "com.video" to "video")
        val used = mapOf("com.a" to 40, "com.b" to 25, "com.video" to 200)
        val block = r.appBlock("com.a", "A", monday, at("16:00"), used, 0, false, emptySet()) { cat[it] }
        assertEquals(BlockKind.CATEGORY_LIMIT, block?.kind)
        assertEquals("You've used your 1 hr for games today.", block?.message)
        assertNull(r.appBlock("com.video", "V", monday, at("16:00"), used, 0, false, emptySet()) { cat[it] })
        assertNull(r.appBlock("com.a", "A", monday, at("16:00"), used, 10, false, emptySet()) { cat[it] }) // extra time
    }

    @Test fun anAppsOwnLimitComesBeforeItsCategorys() {
        val r = rules("""{"apps": {"categoryLimits": {"video": 60}, "limits": {"com.tube": 120}}}""")
        val cat = mapOf("com.tube" to "video", "com.flix" to "video")
        // Its own 2 hours, not the category's hour; and its minutes don't use up the category's hour for the rest.
        assertNull(r.appBlock("com.tube", "Tube", monday, at("16:00"), mapOf("com.tube" to 90), 0, false, emptySet()) { cat[it] })
        assertNull(r.appBlock("com.flix", "Flix", monday, at("16:00"), mapOf("com.tube" to 90, "com.flix" to 30), 0, false, emptySet()) { cat[it] })
        assertEquals(BlockKind.APP_LIMIT, r.appBlock("com.tube", "Tube", monday, at("16:00"), mapOf("com.tube" to 120), 0, false, emptySet()) { cat[it] }?.kind)
        assertEquals(BlockKind.CATEGORY_LIMIT, r.appBlock("com.flix", "Flix", monday, at("16:00"), mapOf("com.flix" to 60), 0, false, emptySet()) { cat[it] }?.kind)
    }

    @Test fun extraTimeGivenNowWorksThroughDowntimeAndRoutines() {
        val r = rules("""{"screenTime": {"downtime": {"enabled": true, "start": "21:00", "end": "07:00", "days": [0,1,2,3,4,5,6]},
            "routines": [{"id": "r1", "name": "Homework", "icon": "book", "enabled": true, "start": "16:00", "end": "18:00", "days": [1], "block": []}]}}""")
        assertEquals(BlockKind.DOWNTIME, r.appBlock("com.ok", "App", monday, at("22:00"), emptyMap(), 0, false, emptySet())?.kind)
        assertNull(r.appBlock("com.ok", "App", monday, at("22:00"), emptyMap(), 15, false, emptySet(), extraNow = true))
        assertEquals(BlockKind.ROUTINE, r.appBlock("com.ok", "App", monday, at("17:00"), emptyMap(), 0, false, emptySet())?.kind)
        assertNull(r.appBlock("com.ok", "App", monday, at("17:00"), emptyMap(), 15, false, emptySet(), extraNow = true))
        // Still not a way round a locked phone.
        assertEquals(BlockKind.LOCKED, r.appBlock("com.ok", "App", monday, at("22:00"), emptyMap(), 15, true, emptySet(), extraNow = true)?.kind)
    }

    @Test fun searchesAreReadFromResultsPages() {
        val r = rules("{}")
        assertEquals("how to cut myself", r.searchQuery("https://www.google.com/search?q=how+to+cut+myself&oq=x"))
        assertEquals("sad songs", r.searchQuery("m.youtube.com/results?search_query=sad%20songs"))
        assertNull(r.searchQuery("https://www.google.com/maps?q=dublin"))
        assertNull(r.searchQuery("https://example.com/search?q=x"))
    }
}
