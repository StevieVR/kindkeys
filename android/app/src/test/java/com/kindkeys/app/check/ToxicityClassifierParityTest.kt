package com.kindkeys.app.check

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The phone must make exactly the same decisions as the Python training code.
 * parity_vectors.json is written by checks/train.py next to the exported model.
 */
class ToxicityClassifierParityTest {
    private val clf = ToxicityClassifier.fromBytes(
        File("src/main/assets/model/model.bin").readBytes(),
        File("src/main/assets/model/model.json").readText(),
    )

    @Test
    fun matchesPythonReference() {
        val vectors = JSONArray(javaClass.classLoader!!.getResource("parity_vectors.json")!!.readText())
        assertTrue(vectors.length() > 50)
        for (i in 0 until vectors.length()) {
            val v = vectors.getJSONObject(i)
            val text = v.getString("text")
            val words = v.getJSONArray("words").let { a -> List(a.length()) { a.getString(it) } }
            assertEquals("words for '$text'", words, ToxicityClassifier.normalizeWords(text))
            assertEquals("score for '$text'", v.getDouble("score"), clf.score(text), 1e-6)
            val verdict = clf.classify(text)
            assertEquals("level for '$text'", v.getString("level"), verdict.apiLevel)
            assertEquals("final score for '$text'", v.getDouble("final_score"), verdict.score, 1e-6)
            assertEquals("reason for '$text'", v.getString("reason"), verdict.reason)
        }
    }

    @Test
    fun obviousCases() {
        assertEquals(Level.ALERT, clf.classify("kys loser").level)
        assertEquals(Level.WELLBEING, clf.classify("i want to kill myself").level)
        assertEquals(Level.OK, clf.classify("can you pick me up at 5?").level)
        assertEquals(Level.OK, clf.classify("").level)
    }
}
