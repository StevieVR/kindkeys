package com.kindkeys.app.ui

import org.junit.Assert.assertTrue
import org.junit.Test

class GreetingTest {
    private val others = listOf("Welcome back", "Hi", "Nice to see you")

    /** Every line it could pick, many times over: the time of day's hello or one of the others. */
    private fun lines(name: String?, hour: Int) = (1..200).map { Greeting.line(name, hour) }.toSet()

    @Test fun saysHelloForTheTimeOfDayWithTheirFirstName() {
        for ((hour, time) in listOf(3 to "Hello", 9 to "Good morning", 14 to "Good afternoon", 20 to "Good evening")) {
            val said = lines("Sam Rivera", hour)
            assertTrue(said.toString(), said.all { line -> (others + time).any { line == "$it, Sam" } })
            assertTrue("$hour: $said", "$time, Sam" in said)
        }
    }

    @Test fun noNameNoComma() {
        val said = lines(null, 9) + lines("  ", 9)
        assertTrue(said.toString(), said.all { it in others + "Good morning" })
    }
}
