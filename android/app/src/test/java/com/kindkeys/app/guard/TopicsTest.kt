package com.kindkeys.app.guard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class TopicsTest {
    private fun about(text: String) = Topics.find(text)?.first

    @Test
    fun findsWhatAMessageIsAbout() {
        assertEquals("grooming", about("don't tell your parents we talk"))
        assertEquals("grooming", about("you're so mature for your age"))
        assertEquals("grooming", about("send me a pic of you in your bed"))
        assertEquals("grooming", about("i can get you robux if you want"))
        assertEquals("violence", about("im gonna stab him tomorrow"))
        assertEquals("violence", about("bringing a knife to school"))
        assertEquals("sexual", about("send nudes"))
        assertEquals("sexual", about("ur so horny lol"))
        assertEquals("drugs", about("wanna smoke a blunt later"))
        assertEquals("drugs", about("where can i buy xans"))
        assertEquals("drugs", about("my plug has carts"))
    }

    @Test
    fun leavesEverydayMessagesAlone() {
        for (ok in listOf("can you pick me up at 5?", "that method works", "the cocoa was nice", "what are you doing later",
            "send me a pic of the homework", "my dad is home", "this game is killing me", "i got a new knife set for cooking",
            "lets play smash", "the secret garden is a good book", "coke or pepsi?")) {
            assertNull("'$ok' was taken for ${about(ok)}", about(ok))
        }
    }
}
