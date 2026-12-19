package com.kindkeys.app.check

import android.content.Context
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.sqrt

/** What the keyboard should do with the current message. */
enum class Level { OK, WARN, ALERT, WELLBEING }

/** [category]: what it's about, when the phone knows (Topics), for the parent's alert; null lets the server decide. */
data class Verdict(val level: Level, val score: Double, val reason: String, val category: String? = null) {
    val showWarning get() = level != Level.OK
    /** Only confident "hurtful" and "wellbeing" messages are reported to the parent when sent. */
    val notifyParent get() = level == Level.ALERT || level == Level.WELLBEING
    val apiLevel get() = level.name.lowercase()

    companion object {
        val OK = Verdict(Level.OK, 0.0, "")
    }
}

/**
 * On-device "inappropriate / hurtful message" classifier.
 * A port of checks/features.py (the spec): hashed word, word-pair and character n-gram
 * features + logistic regression, plus phrase lists from model.json.
 * Runs in well under a millisecond, entirely on the phone.
 */
class ToxicityClassifier(
    private val weights: FloatArray,
    private val bias: Double,
    val warnThreshold: Double,
    val alertThreshold: Double,
    private val wellbeingPhrases: List<String>,
    private val alertPhrases: List<String>,
    private val warnPhrases: List<String>,
    private val maxWords: Int = 200,
    private val charGramCap: Int = 20,
    /** Everyday exaggerations ("want to die of embarrassment") taken out before looking for wellbeing phrases. */
    private val wellbeingExcept: List<String> = emptyList(),
) {
    private val dim = weights.size

    fun classify(text: String): Verdict {
        val words = normalizeWords(text, maxWords)
        if (words.isEmpty()) return Verdict.OK
        val kept = stripPhrases(words, wellbeingExcept)
        phraseMatch(kept, wellbeingPhrases)?.let { return Verdict(Level.WELLBEING, 1.0, it) }
        // An exaggeration ("dying of embarrassment") is left out of the score too, so the model's "die" doesn't warn.
        var s = score(if (kept == words) words else kept.filter { it != "|" })
        var reason = phraseMatch(words, alertPhrases)
        if (reason != null) {
            s = max(s, alertThreshold)
        } else {
            reason = phraseMatch(words, warnPhrases)
            if (reason != null) s = max(s, warnThreshold)
        }
        return when {
            s >= alertThreshold -> Verdict(Level.ALERT, s, reason ?: "")
            s >= warnThreshold -> Verdict(Level.WARN, s, reason ?: "")
            else -> Verdict(Level.OK, s, "")
        }
    }

    fun score(text: String): Double = score(normalizeWords(text, maxWords))

    private fun score(words: List<String>): Double {
        val feats = featureStrings(words, charGramCap)
        if (feats.isEmpty()) return sigmoid(bias)
        val crc = CRC32()
        var sum = 0.0
        for (f in feats) {
            crc.reset()
            crc.update(f.toByteArray(Charsets.US_ASCII))
            sum += weights[(crc.value % dim).toInt()]
        }
        return sigmoid(bias + sum * (1.0 / sqrt(feats.size.toDouble())))
    }

    companion object {
        private val LEET = mapOf(
            '0' to 'o', '1' to 'i', '3' to 'e', '4' to 'a', '5' to 's', '7' to 't', '@' to 'a', '$' to 's',
        )

        private fun sigmoid(z: Double) = 1.0 / (1.0 + exp(-z))

        fun normalizeWords(text: String, maxWords: Int = 200): List<String> {
            val sb = StringBuilder(text.length)
            for (ch in text) {
                val o = ch.code
                when (o) {
                    in 65..90 -> sb.append((o + 32).toChar())
                    in 33..126 -> sb.append(ch)
                    else -> sb.append(' ')
                }
            }
            val words = ArrayList<String>()
            for (raw in sb.split(' ')) {
                if (raw.isEmpty() || raw.startsWith("http") || raw.startsWith("www.") || raw.startsWith("@")) continue
                val hasAlpha = raw.any { it in 'a'..'z' }
                val buf = StringBuilder(raw.length)
                for (c0 in raw) {
                    val c = if (hasAlpha) LEET[c0] ?: c0 else c0
                    when {
                        c in 'a'..'z' || c in '0'..'9' -> buf.append(c)
                        c == '\'' || c == '*' -> Unit
                        else -> buf.append(' ')
                    }
                }
                for (part in buf.split(' ')) {
                    if (part.isNotEmpty()) {
                        words.add(collapse(part))
                        if (words.size >= maxWords) return words
                    }
                }
            }
            return words
        }

        private fun collapse(word: String): String {
            val out = StringBuilder(word.length)
            var prev = '\u0000'
            var run = 0
            for (c in word) {
                if (c == prev) run++ else { prev = c; run = 1 }
                if (run <= 2) out.append(c)
            }
            return out.toString()
        }

        fun featureStrings(words: List<String>, charGramCap: Int = 20): Set<String> {
            val feats = LinkedHashSet<String>()
            for (w in words) feats.add("w|$w")
            for (i in 0 until words.size - 1) feats.add("b|${words[i]} ${words[i + 1]}")
            for (w in words) {
                val p = "#" + w.take(charGramCap) + "#"
                for (n in 3..5) {
                    for (i in 0..p.length - n) feats.add("c|" + p.substring(i, i + n))
                }
            }
            return feats
        }

        /** The first phrase found as whole words. One ending in '$' only counts at the very end of the message. */
        fun phraseMatch(words: List<String>, phrases: List<String>): String? {
            val hay = " " + words.joinToString(" ") + " "
            for (p in phrases) {
                if (p.endsWith('$')) {
                    val body = p.dropLast(1)
                    if (hay.endsWith(" $body ")) return body
                } else if (hay.contains(" $p ")) return p
            }
            return null
        }

        /** The words with each of [phrases] (whole words, the first listed that fits wins) replaced by "|". */
        fun stripPhrases(words: List<String>, phrases: List<String>): List<String> {
            if (phrases.isEmpty()) return words
            val split = phrases.map { it.split(" ") }
            val out = ArrayList<String>(words.size)
            var i = 0
            while (i < words.size) {
                val p = split.firstOrNull { p -> i + p.size <= words.size && p.indices.all { words[i + it] == p[it] } }
                if (p != null) { out.add("|"); i += p.size } else { out.add(words[i]); i++ }
            }
            return out
        }

        fun fromBytes(bin: ByteArray, json: String): ToxicityClassifier {
            val meta = JSONObject(json)
            val dim = meta.getInt("dim")
            require(bin.size == dim * 4) { "model.bin is ${bin.size} bytes, expected ${dim * 4}" }
            val w = FloatArray(dim)
            ByteBuffer.wrap(bin).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(w)
            fun list(key: String): List<String> {
                val a = meta.getJSONArray(key)
                return List(a.length()) { a.getString(it) }
            }
            return ToxicityClassifier(
                weights = w,
                bias = meta.getDouble("bias"),
                warnThreshold = meta.getDouble("warn_threshold"),
                alertThreshold = meta.getDouble("alert_threshold"),
                wellbeingPhrases = list("wellbeing_phrases"),
                alertPhrases = list("alert_phrases"),
                warnPhrases = list("warn_phrases"),
                maxWords = meta.optInt("max_words", 200),
                charGramCap = meta.optInt("char_gram_word_cap", 20),
                wellbeingExcept = if (meta.has("wellbeing_except")) list("wellbeing_except") else emptyList(),
            )
        }

        @Volatile
        private var cached: ToxicityClassifier? = null

        fun get(context: Context): ToxicityClassifier = cached ?: synchronized(this) {
            cached ?: fromBytes(
                context.assets.open("model/model.bin").use { it.readBytes() },
                context.assets.open("model/model.json").bufferedReader().use { it.readText() },
            ).also { cached = it }
        }
    }
}
