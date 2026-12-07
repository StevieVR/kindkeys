package com.kindkeys.app.ui

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.view.View
import android.view.ViewOutlineProvider
import kotlin.math.abs

/**
 * A small QR code encoder for the codes that link a child's phone: byte mode, error correction level M, versions 1 to
 * 40, as ISO/IEC 18004 describes (the level the iPhone app uses). The website has the same encoder in JavaScript
 * (server/public/qr.js): QrTest checks the two draw identical codes, and GitHub reads the website's back with a real QR
 * reader (.github/workflows/server.yml).
 */
object Qr {
    /** A finished code: [size] modules square, [isDark] for each. */
    class Code(val size: Int, private val dark: Array<BooleanArray>) {
        fun isDark(x: Int, y: Int) = dark[y][x]
    }

    // Level M: error correction codewords per block, and the number of blocks, for versions 1 to 40.
    private val ECC = intArrayOf(-1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26, 26, 28,
        28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28)
    private val BLOCKS = intArrayOf(-1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16, 17, 17, 18, 20, 21,
        23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49)

    /** Modules left for data and error correction once the fixed patterns are drawn. */
    private fun rawModules(v: Int): Int {
        var r = (16 * v + 128) * v + 64
        if (v >= 2) {
            val n = v / 7 + 2
            r -= (25 * n - 10) * n - 55
            if (v >= 7) r -= 36
        }
        return r
    }

    private fun dataCodewords(v: Int) = rawModules(v) / 8 - ECC[v] * BLOCKS[v]

    private fun alignmentPositions(v: Int): IntArray {
        if (v == 1) return IntArray(0)
        val n = v / 7 + 2
        val size = v * 4 + 17
        val step = (v * 8 + n * 3 + 5) / (n * 4 - 4) * 2
        val out = IntArray(n)
        out[0] = 6
        var pos = size - 7
        for (i in n - 1 downTo 1) {
            out[i] = pos
            pos -= step
        }
        return out
    }

    // Reed-Solomon over GF(256) with the polynomial x^8 + x^4 + x^3 + x^2 + 1.
    private fun mul(x: Int, y: Int): Int {
        var z = 0
        for (i in 7 downTo 0) {
            z = (z shl 1) xor ((z ushr 7) * 0x11d)
            z = z xor (((y ushr i) and 1) * x)
        }
        return z
    }

    private fun divisor(degree: Int): IntArray {
        val r = IntArray(degree)
        r[degree - 1] = 1
        var root = 1
        repeat(degree) {
            for (j in 0 until degree) {
                r[j] = mul(r[j], root)
                if (j + 1 < degree) r[j] = r[j] xor r[j + 1]
            }
            root = mul(root, 2)
        }
        return r
    }

    private fun remainder(data: IntArray, div: IntArray): IntArray {
        val r = IntArray(div.size)
        for (b in data) {
            val factor = b xor r[0]
            System.arraycopy(r, 1, r, 0, r.size - 1)
            r[r.size - 1] = 0
            for (i in div.indices) r[i] = r[i] xor mul(div[i], factor)
        }
        return r
    }

    private fun masked(mask: Int, x: Int, y: Int) = when (mask) {
        0 -> (x + y) % 2 == 0
        1 -> y % 2 == 0
        2 -> x % 3 == 0
        3 -> (x + y) % 3 == 0
        4 -> (x / 3 + y / 2) % 2 == 0
        5 -> x * y % 2 + x * y % 3 == 0
        6 -> (x * y % 2 + x * y % 3) % 2 == 0
        else -> ((x + y) % 2 + x * y % 3) % 2 == 0
    }

    // Dark-light-dark-dark-dark-light-dark beside four light modules looks like a finder pattern.
    private val FINDER_LIKE = intArrayOf(1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0)
    private val FINDER_LIKE_REVERSED = FINDER_LIKE.reversedArray()

    /** The spec's penalty for a finished grid; the mask with the lowest is used. */
    private fun penalty(dark: Array<BooleanArray>, size: Int): Int {
        var score = 0
        for (rows in booleanArrayOf(true, false)) {
            fun at(b: Int, a: Int) = if (rows) dark[a][b] else dark[b][a]
            for (a in 0 until size) {
                // Runs of five or more of the same colour.
                var run = 1
                for (b in 1 until size) {
                    if (at(b, a) == at(b - 1, a)) {
                        run++
                        if (run == 5) score += 3 else if (run > 5) score++
                    } else {
                        run = 1
                    }
                }
                for (b in 0..size - 11) {
                    var like = true
                    var likeReversed = true
                    for (k in 0 until 11) {
                        val d = if (at(b + k, a)) 1 else 0
                        if (d != FINDER_LIKE[k]) like = false
                        if (d != FINDER_LIKE_REVERSED[k]) likeReversed = false
                    }
                    if (like || likeReversed) score += 40
                }
            }
        }
        // 2×2 blocks of one colour.
        for (y in 0 until size - 1) {
            for (x in 0 until size - 1) {
                val c = dark[y][x]
                if (c == dark[y][x + 1] && c == dark[y + 1][x] && c == dark[y + 1][x + 1]) score += 3
            }
        }
        // Far from half dark.
        var darkCount = 0
        for (row in dark) for (d in row) if (d) darkCount++
        val total = size * size
        val k = (abs(darkCount * 20 - total * 10) + total - 1) / total - 1
        score += maxOf(0, k) * 10
        return score
    }

    /** The QR code for [text]. */
    fun encode(text: String): Code {
        val bytes = text.toByteArray(Charsets.UTF_8)
        var v = 1
        while (4 + (if (v < 10) 8 else 16) + bytes.size * 8 > dataCodewords(v) * 8) {
            v++
            require(v <= 40) { "Too long for a QR code" }
        }

        // The bits: byte mode, the length, the bytes, up to four zeros, then padding.
        val bits = ArrayList<Int>()
        fun put(value: Int, n: Int) {
            for (i in n - 1 downTo 0) bits.add((value ushr i) and 1)
        }
        put(4, 4)
        put(bytes.size, if (v < 10) 8 else 16)
        for (b in bytes) put(b.toInt() and 0xff, 8)
        val capacity = dataCodewords(v) * 8
        put(0, minOf(4, capacity - bits.size))
        put(0, (8 - bits.size % 8) % 8)
        var pad = 0xec
        while (bits.size < capacity) {
            put(pad, 8)
            pad = pad xor 0xec xor 0x11
        }
        val data = IntArray(bits.size / 8) { i ->
            var b = 0
            for (k in 0 until 8) b = (b shl 1) or bits[i * 8 + k]
            b
        }

        // Error correction for each block, then the blocks interleaved.
        val nBlocks = BLOCKS[v]
        val eccLen = ECC[v]
        val raw = rawModules(v) / 8
        val nShort = nBlocks - raw % nBlocks
        val shortLen = raw / nBlocks
        val div = divisor(eccLen)
        val blocks = ArrayList<IntArray>()
        var taken = 0
        for (i in 0 until nBlocks) {
            val len = shortLen - eccLen + if (i < nShort) 0 else 1
            val dat = data.copyOfRange(taken, taken + len)
            taken += len
            blocks.add(dat + (if (i < nShort) intArrayOf(0) else IntArray(0)) + remainder(dat, div))
        }
        val codewords = ArrayList<Int>()
        for (i in blocks[0].indices) {
            for (j in blocks.indices) if (i != shortLen - eccLen || j >= nShort) codewords.add(blocks[j][i])
        }

        // The grid: the fixed patterns, the data, then the best of the eight masks.
        val size = v * 4 + 17
        val dark = Array(size) { BooleanArray(size) }
        val fixed = Array(size) { BooleanArray(size) }
        fun set(x: Int, y: Int, d: Boolean) {
            dark[y][x] = d
            fixed[y][x] = true
        }
        for (i in 0 until size) {
            set(6, i, i % 2 == 0)
            set(i, 6, i % 2 == 0)
        }
        fun finder(cx: Int, cy: Int) {
            for (dy in -4..4) {
                for (dx in -4..4) {
                    val x = cx + dx
                    val y = cy + dy
                    val d = maxOf(abs(dx), abs(dy))
                    if (x in 0 until size && y in 0 until size) set(x, y, d != 2 && d != 4)
                }
            }
        }
        finder(3, 3)
        finder(size - 4, 3)
        finder(3, size - 4)
        val al = alignmentPositions(v)
        val last = al.size - 1
        for (i in al.indices) {
            for (j in al.indices) {
                if ((i == 0 && j == 0) || (i == 0 && j == last) || (i == last && j == 0)) continue
                for (dy in -2..2) for (dx in -2..2) set(al[i] + dx, al[j] + dy, maxOf(abs(dx), abs(dy)) != 1)
            }
        }
        fun format(mask: Int) {
            var r = mask // level M's two bits are 00
            repeat(10) { r = (r shl 1) xor ((r ushr 9) * 0x537) }
            val f = ((mask shl 10) or r) xor 0x5412
            fun bit(i: Int) = ((f ushr i) and 1) == 1
            for (i in 0..5) set(8, i, bit(i))
            set(8, 7, bit(6))
            set(8, 8, bit(7))
            set(7, 8, bit(8))
            for (i in 9 until 15) set(14 - i, 8, bit(i))
            for (i in 0 until 8) set(size - 1 - i, 8, bit(i))
            for (i in 8 until 15) set(8, size - 15 + i, bit(i))
            set(8, size - 8, true)
        }
        format(0)
        if (v >= 7) {
            var r = v
            repeat(12) { r = (r shl 1) xor ((r ushr 11) * 0x1f25) }
            val f = v * 4096 + r
            for (i in 0 until 18) {
                val d = ((f ushr i) and 1) == 1
                val a = size - 11 + i % 3
                val b = i / 3
                set(a, b, d)
                set(b, a, d)
            }
        }
        var n = 0
        var right = size - 1
        while (right >= 1) {
            if (right == 6) right = 5
            for (vert in 0 until size) {
                for (j in 0 until 2) {
                    val x = right - j
                    val y = if (((right + 1) and 2) == 0) size - 1 - vert else vert
                    if (!fixed[y][x] && n < codewords.size * 8) {
                        dark[y][x] = ((codewords[n ushr 3] ushr (7 - (n and 7))) and 1) == 1
                        n++
                    }
                }
            }
            right -= 2
        }
        fun applyMask(mask: Int) {
            for (y in 0 until size) for (x in 0 until size) if (!fixed[y][x] && masked(mask, x, y)) dark[y][x] = !dark[y][x]
        }
        var best = 0
        var bestScore = Int.MAX_VALUE
        for (mask in 0 until 8) {
            applyMask(mask)
            format(mask)
            val s = penalty(dark, size)
            if (s < bestScore) {
                best = mask
                bestScore = s
            }
            applyMask(mask)
        }
        applyMask(best)
        format(best)
        return Code(size, dark)
    }
}

/**
 * A QR code on a white card with rounded corners, like the iPhone app's (cameras need dark on light, even in dark
 * mode). Each module is a whole number of pixels, so they all come out the same size.
 */
class QrView(context: Context, text: String, label: String) : View(context) {
    private val code = Qr.encode(text)
    private val card = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val ink = Paint().apply { color = Color.BLACK }
    private val radius = context.dpf(26f)

    init {
        contentDescription = label
        elevation = context.dpf(2f)
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, view.width, view.height, radius)
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) = setMeasuredDimension(context.dp(228), context.dp(228))

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        canvas.drawRoundRect(0f, 0f, w, w, radius, radius, card)
        val modules = code.size + 8 // four light modules on each side
        val cell = maxOf(1, (width - context.dp(16)) / modules)
        val origin = (width - cell * code.size) / 2
        for (y in 0 until code.size) {
            for (x in 0 until code.size) {
                if (!code.isDark(x, y)) continue
                val left = (origin + x * cell).toFloat()
                val top = (origin + y * cell).toFloat()
                canvas.drawRect(left, top, left + cell, top + cell, ink)
            }
        }
    }
}
