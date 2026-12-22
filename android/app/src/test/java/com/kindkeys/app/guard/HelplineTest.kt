package com.kindkeys.app.guard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HelplineTest {
    @Test fun eachCountryHasItsOwnNumber() {
        for (uk in listOf("gb", "GB", "je")) assertTrue(uk, "Childline free on 0800 1111" in Helpline.words(uk))
        assertTrue("1800 66 66 66" in Helpline.words("ie"))
        assertTrue("988" in Helpline.words("us"))
    }

    @Test fun elsewhereNoNumberFromAnotherCountry() {
        for (c in listOf("fr", "", null)) {
            assertEquals("or to a helpline near you.", Helpline.words(c))
            assertFalse(Helpline.words(c).any { it.isDigit() })
        }
    }
}
