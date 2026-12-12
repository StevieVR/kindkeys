package com.kindkeys.app.data

import com.kindkeys.app.data.Usage.Shown
import org.junit.Assert.assertEquals
import org.junit.Test

class UsageTest {
    private val min = 60_000L
    private fun shown(pkg: String, screen: String, kind: Int, minute: Long) = Shown(pkg, screen, kind, minute * min)

    @Test fun movingBetweenAnAppsScreensKeepsItsMinutes() {
        // The game's menu, then its level: Android shows the level before it stops the menu.
        val list = listOf(
            shown("com.game", "Menu", Shown.RESUMED, 0),
            shown("com.game", "Menu", Shown.PAUSED, 5),
            shown("com.game", "Level", Shown.RESUMED, 5),
            shown("com.game", "Menu", Shown.PAUSED, 5), // the menu's "stopped", after the level is showing
            shown("com.game", "Level", Shown.PAUSED, 25),
        )
        assertEquals(mapOf("com.game" to 25), Usage.count(list, 0, 60 * min, emptySet()).minutes)
    }

    @Test fun stillOpenCountsUntilNowAndScreenOffStopsIt() {
        val list = listOf(
            shown("com.video", "Player", Shown.RESUMED, 0),
            Shown("android", null, Shown.SCREEN_OFF, 10 * min),
            shown("com.chat", "Chat", Shown.RESUMED, 20),
        )
        assertEquals(mapOf("com.video" to 10, "com.chat" to 10), Usage.count(list, 0, 30 * min, emptySet()).minutes)
    }

    @Test fun timeUnderReThinksBlockOrLockScreenDoesntCount() {
        // The video app stays "on screen" behind a 20-minute lock, from minute 5 to 25.
        val list = listOf(
            shown("com.video", "Player", Shown.RESUMED, 0),
            shown("com.video", "Player", Shown.PAUSED, 30),
        )
        val lock = listOf(5 * min..25 * min)
        assertEquals(mapOf("com.video" to 10), Usage.count(list, 0, 60 * min, emptySet(), lock).minutes)
    }

    @Test fun openSinceBeforeMidnightCountsFromMidnight() {
        val list = listOf(shown("com.video", "Player", Shown.PAUSED, 7))
        assertEquals(mapOf("com.video" to 7), Usage.count(list, 0, 30 * min, emptySet()).minutes)
    }

    @Test fun homeScreensDontCountAndOpensAreCounted() {
        val list = listOf(
            shown("com.launcher", "Home", Shown.RESUMED, 0),
            shown("com.launcher", "Home", Shown.PAUSED, 2),
            shown("com.game", "Level", Shown.RESUMED, 2),
            shown("com.game", "Level", Shown.PAUSED, 4),
            shown("com.launcher", "Home", Shown.RESUMED, 4),
            shown("com.launcher", "Home", Shown.PAUSED, 5),
            shown("com.game", "Level", Shown.RESUMED, 5),
            shown("com.game", "Level", Shown.PAUSED, 8),
        )
        val day = Usage.count(list, 0, 30 * min, setOf("com.launcher"))
        assertEquals(mapOf("com.game" to 5), day.minutes)
        assertEquals(2, day.opens["com.game"])
    }
}
