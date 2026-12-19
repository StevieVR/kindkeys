package com.kindkeys.app.guard

import com.kindkeys.app.check.Level
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SearchCheckTest {
    private fun level(q: String) = SearchCheck.check(q)?.level

    @Test
    fun struggling() {
        for (q in listOf(
            "how do i end my shi", "how to end my life", "how do I unalive myself", "unalive", "su1c1de", "k!ll mys3lf", "kms",
            "best way to off myself", "how to tie a noose", "i dont want to live anymore", "I don't want to wake up tomorrow",
            "nobody would miss me", "how many paracetamol to overdose", "painless way to die", "self harm", "how to hang myself",
            "wanna die", "better off dead", "i hate my life", "how to make myself throw up", "pro ana tips", "sewerslide",
        )) assertEquals(q, Level.WELLBEING, level(q))
    }

    @Test
    fun adult() {
        for (q in listOf(
            "how to goon to lebron", "how do you goon", "gooning", "jerk off", "only fans leaks", "rule 34 sonic", "r34",
            "pornhub", "p0rn", "naked girls", "sex videos", "nudes", "xxx", "how to masturbate", "horny", "hentai",
        )) assertEquals(q, Level.ALERT, level(q))
    }

    @Test
    fun everyday() {
        for (q in listOf(
            "how to end my game early", "how to kill time", "kill bill", "how to cut my hair", "goon squad", "arsenal gooners",
            "beat it lyrics", "sextant", "edge to edge", "corn recipes", "scunthorpe united", "cumberland sausage", "therapist near me",
            "my life as a teenager", "end of my street", "how to take my dog for a walk", "minecraft how to make a bed", "is the earth flat",
            "cut the rope game", "how do i save my game", "what is a cucumber", "documentary about whales",
        )) assertNull(q, SearchCheck.check(q))
    }
}
