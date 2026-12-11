package com.kindkeys.app.guard

import com.kindkeys.app.data.Rules
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DnsTest {
    private val rules = Rules(JSONObject("""{"web": {"safeSearch": true, "blockAdult": true, "allowed": ["ok.example.com"], "blocked": ["example.com"]}}"""))

    /** A made-up DNS service: answers every lookup with a CNAME then an address, and remembers what it was asked. */
    private class Upstream {
        var asked: String? = null
        fun answer(q: ByteArray): ByteArray {
            val question = Dns.question(q)!!
            asked = question.name
            val reply = Dns.reply(q, question, 0, listOf(Dns.Record(question.type, 300, if (question.type == Dns.A) byteArrayOf(216.toByte(), 239.toByte(), 38, 120) else ByteArray(16))))
            // Put a CNAME record first, as real services do, to check it's skipped.
            val cname = byteArrayOf(0xc0.toByte(), 0x0c, 0, 5, 0, 1, 0, 0, 1, 44, 0, 2, 0xc0.toByte(), 0x0c)
            val out = reply.copyOf(question.end) + cname + reply.copyOfRange(question.end, reply.size)
            out[7] = 2 // two answers
            return out
        }
    }

    private fun ask(name: String, type: Int = Dns.A): Pair<ByteArray?, Upstream> {
        val up = Upstream()
        return Dns.answer(Dns.lookup(0x1234, name, type), rules) { up.answer(it) } to up
    }

    @Test fun blocksNeverAllowAndAdultSites() {
        for (name in listOf("example.com", "www.example.com", "a.b.example.com", "pornsite.net")) {
            val (r, up) = ask(name)
            assertEquals(name, 3, r!![3].toInt() and 0x0f) // no such website
            assertEquals(0x1234, Dns.u16(r, 0))
            assertNull("not looked up: $name", up.asked)
        }
        assertEquals("ok.example.com", ask("ok.example.com").second.asked)
    }

    @Test fun safeSearchLooksUpTheFamilyAddressButAnswersForTheNameAsked() {
        val (r, up) = ask("www.google.com")
        assertEquals("forcesafesearch.google.com", up.asked)
        val q = Dns.question(r!!)
        assertEquals(null, q) // a response, not a question
        assertEquals(1, Dns.u16(r, 6)) // just the address, not the CNAME
        val records = Dns.records(r, Dns.A)
        assertArrayEquals(byteArrayOf(216.toByte(), 239.toByte(), 38, 120), records.single().data)
        assertEquals("restrictmoderate.youtube.com", ask("m.youtube.com").second.asked)
        assertEquals("strict.bing.com", ask("www.bing.com").second.asked)
        assertEquals("mail.google.com", ask("mail.google.com").second.asked)
        // Other kinds of record for those names get an empty answer, so apps use the family address.
        val (https, up2) = ask("www.google.com", 65)
        assertNull(up2.asked)
        assertEquals(0, Dns.u16(https!!, 6))
    }

    @Test fun packetsAreWellFormed() {
        val p = FilterVpn.udp(byteArrayOf(10, 111, 222.toByte(), 2), byteArrayOf(10, 111, 222.toByte(), 1), 53, 40000, byteArrayOf(1, 2, 3))
        assertEquals(31, p.size)
        var sum = 0
        for (i in 0 until 20 step 2) sum += Dns.u16(p, i)
        while (sum ushr 16 != 0) sum = (sum and 0xffff) + (sum ushr 16)
        assertEquals(0xffff, sum) // header checksum checks out
        assertEquals(40000, Dns.u16(p, 22))
        assertTrue(Rules(JSONObject("{}")).dnsBlocked("xvideos.com"))
    }
}
