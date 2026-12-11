package com.kindkeys.app.guard

import com.kindkeys.app.data.Rules
import java.io.ByteArrayOutputStream

/**
 * The website filter's answers to website-name lookups (DNS), worked out from the family's rules:
 * blocked websites get "no such website", SafeSearch sends Google, YouTube, Bing and DuckDuckGo to their
 * family-safe addresses, and everything else is looked up as asked (with Cloudflare's family service, which
 * leaves out adult websites, when "Block Adult Websites" is on).
 */
object Dns {
    const val A = 1
    const val AAAA = 28

    /** The one question in a lookup: the website's name, the kind of answer wanted, and where the question ends. */
    class Question(val name: String, val type: Int, val end: Int)

    fun question(q: ByteArray): Question? {
        if (q.size < 17 || u16(q, 4) != 1 || q[2].toInt() and 0x80 != 0) return null // one question, and a question
        var i = 12
        val labels = ArrayList<String>()
        while (true) {
            if (i >= q.size) return null
            val len = q[i].toInt() and 0xff
            if (len == 0) { i++; break }
            if (len and 0xc0 != 0 || i + 1 + len > q.size) return null
            labels += String(q, i + 1, len, Charsets.ISO_8859_1)
            i += 1 + len
        }
        if (i + 4 > q.size) return null
        return Question(labels.joinToString(".").lowercase(), u16(q, i), i + 4)
    }

    /** The family-safe name to look up instead of [host] when SafeSearch is on, or null. */
    fun safeName(host: String): String? = when {
        GOOGLE.matches(host) -> "forcesafesearch.google.com"
        host in YOUTUBE -> "restrictmoderate.youtube.com"
        host == "bing.com" || host == "www.bing.com" -> "strict.bing.com"
        host == "duckduckgo.com" || host == "www.duckduckgo.com" -> "safe.duckduckgo.com"
        else -> null
    }

    /**
     * The answer to lookup [q], asking [upstream] (which sends a lookup to the DNS service and returns its answer)
     * when it needs to. Null if it isn't a lookup this filter understands, or the service didn't answer.
     */
    fun answer(q: ByteArray, rules: Rules, upstream: (ByteArray) -> ByteArray?): ByteArray? {
        val question = question(q) ?: return null
        if (rules.dnsBlocked(question.name)) return reply(q, question, rcode = 3, answers = emptyList())
        val safe = if (rules.safeSearch) safeName(question.name) else null
        if (safe == null) return upstream(q)
        // Only addresses are rewritten; other kinds of record for these names get an empty answer, so apps use the address.
        if (question.type != A && question.type != AAAA) return reply(q, question, rcode = 0, answers = emptyList())
        val resp = upstream(lookup(u16(q, 0), safe, question.type)) ?: return null
        return reply(q, question, rcode = resp[3].toInt() and 0x0f, answers = records(resp, question.type))
    }

    /** A record from an answer: its type, how long it may be kept, and its data (an address). */
    class Record(val type: Int, val ttl: Long, val data: ByteArray)

    /** The answers of [type] in a DNS response (the addresses at the end of any CNAME chain). */
    fun records(resp: ByteArray, type: Int): List<Record> {
        if (resp.size < 12) return emptyList()
        var i = 12
        repeat(u16(resp, 4)) { i = skipName(resp, i) + 4 }
        val out = ArrayList<Record>()
        repeat(u16(resp, 6)) {
            i = skipName(resp, i)
            if (i + 10 > resp.size) return out
            val t = u16(resp, i)
            val ttl = (u16(resp, i + 4).toLong() shl 16) or u16(resp, i + 6).toLong()
            val len = u16(resp, i + 8)
            if (i + 10 + len > resp.size) return out
            if (t == type) out += Record(t, ttl, resp.copyOfRange(i + 10, i + 10 + len))
            i += 10 + len
        }
        return out
    }

    /** A lookup of [name] for records of [type]. */
    fun lookup(id: Int, name: String, type: Int): ByteArray {
        val b = ByteArrayOutputStream()
        b.write16(id); b.write16(0x0100); b.write16(1); b.write16(0); b.write16(0); b.write16(0)
        for (label in name.split('.')) { b.write(label.length); b.write(label.toByteArray(Charsets.ISO_8859_1)) }
        b.write(0); b.write16(type); b.write16(1)
        return b.toByteArray()
    }

    /** An answer to [q] with [answers], all for the name asked about. rcode 3 is "no such website". */
    fun reply(q: ByteArray, question: Question, rcode: Int, answers: List<Record>): ByteArray {
        val b = ByteArrayOutputStream()
        b.write16(u16(q, 0))
        b.write(0x80 or (q[2].toInt() and 0x79)) // a response, same kind of query, recursion as asked
        b.write(0x80 or rcode)                    // recursion available
        b.write16(1); b.write16(answers.size); b.write16(0); b.write16(0)
        b.write(q, 12, question.end - 12)
        for (r in answers) {
            b.write16(0xc00c) // the name in the question
            b.write16(r.type); b.write16(1)
            b.write16((r.ttl ushr 16).toInt()); b.write16((r.ttl and 0xffff).toInt())
            b.write16(r.data.size); b.write(r.data)
        }
        return b.toByteArray()
    }

    private fun skipName(b: ByteArray, start: Int): Int {
        var i = start
        while (i < b.size) {
            val len = b[i].toInt() and 0xff
            if (len == 0) return i + 1
            if (len and 0xc0 == 0xc0) return i + 2
            i += 1 + len
        }
        return b.size
    }

    fun u16(b: ByteArray, i: Int) = ((b[i].toInt() and 0xff) shl 8) or (b[i + 1].toInt() and 0xff)
    private fun ByteArrayOutputStream.write16(v: Int) { write(v ushr 8 and 0xff); write(v and 0xff) }

    private val GOOGLE = Regex("^(www\\.)?google\\.([a-z]{2,3}|co\\.[a-z]{2}|com\\.[a-z]{2})$")
    private val YOUTUBE = setOf(
        "youtube.com", "www.youtube.com", "m.youtube.com", "youtubei.googleapis.com", "youtube.googleapis.com", "www.youtube-nocookie.com",
    )
}
