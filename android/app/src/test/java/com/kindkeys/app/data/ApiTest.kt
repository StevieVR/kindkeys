package com.kindkeys.app.data

import org.junit.Assert.assertEquals
import org.junit.Test

class ApiTest {
    private fun n(s: String) = Api.normalizeUrl(s)

    @Test fun addsHttpsAndDropsTheSlash() {
        assertEquals("https://rethink.example.workers.dev", n(" rethink.example.workers.dev/ "))
        assertEquals("https://rethink.example.workers.dev", n("https://rethink.example.workers.dev"))
        assertEquals("", n("  "))
    }

    @Test fun plainHttpOnlyForServersOnThisComputerOrHomeNetwork() {
        assertEquals("http://10.0.2.2:8787", n("10.0.2.2:8787"))
        assertEquals("http://192.168.1.20:8787", n("http://192.168.1.20:8787/"))
        assertEquals("http://localhost:8787", n("localhost:8787"))
        assertEquals("http://my-pc.local:8787", n("my-pc.local:8787"))
        // Anywhere else, even when typed or sent as http://, it's https.
        assertEquals("https://rethink.example.com", n("http://rethink.example.com"))
        assertEquals("https://10.evil.example.com", n("http://10.evil.example.com"))
        assertEquals("https://x.local.evil.example", n("http://x.local.evil.example"))
        assertEquals("https://evil.example@my-pc.local", n("http://evil.example@my-pc.local"))
    }
}
