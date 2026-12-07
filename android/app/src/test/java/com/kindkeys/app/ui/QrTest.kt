package com.kindkeys.app.ui

import org.json.JSONArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

/**
 * The Android app's QR codes must be the very same as the website's, which a real QR reader checks on GitHub.
 * qr_vectors.json is written by the website's encoder: node server/test/qr-check.mjs <folder> (it's vectors.json).
 */
class QrTest {
    @Test fun drawsTheSameCodesAsTheWebsite() {
        val vectors = JSONArray(javaClass.classLoader!!.getResource("qr_vectors.json")!!.readText(Charsets.UTF_8))
        assertEquals(11, vectors.length())
        for (i in 0 until vectors.length()) {
            val v = vectors.getJSONObject(i)
            val text = v.getString("text")
            val code = Qr.encode(text)
            assertEquals("size of code $i", v.getInt("size"), code.size)
            val rows = v.getJSONArray("rows")
            for (y in 0 until code.size) {
                val row = String(CharArray(code.size) { x -> if (code.isDark(x, y)) '1' else '0' })
                assertEquals("code $i, row $y", rows.getString(y), row)
            }
        }
    }

    @Test fun refusesTextTooLongForAnyCode() {
        assertThrows(IllegalArgumentException::class.java) { Qr.encode("Q".repeat(2332)) }
    }
}
