package com.favlib.tv.data

import kotlin.math.sqrt

/** How high a voice is, in Hz: a hint of who speaks (a man about 85–155, a woman about 165–255). Only a guess: a whisper has none, and a shout is higher. */
object VoicePitch {
    private const val W = 400   // 50 ms at 8 kHz

    /** The middle pitch of samples [from]…[to] (16 kHz); 0 = no clear voice. */
    fun hz(s: ShortArray, from: Int, to: Int): Int {
        val a0 = maxOf(0, from) / 2
        val n = minOf(s.size, to) / 2 - a0
        if (n < W + 120) return 0
        val x = FloatArray(n) { (s[(a0 + it) * 2] + s[(a0 + it) * 2 + 1]) / 2f }
        val got = ArrayList<Int>()
        val r = FloatArray(115)
        var a = 0
        while (a + W + 115 <= n && got.size < 150) {
            var mean = 0f
            for (i in 0 until W) mean += x[a + i]
            mean /= W
            var e0 = 0.0
            for (i in 0 until W) { val v = x[a + i] - mean; e0 += v * v }
            if (e0 / W > 200 * 200) {
                var top = 0f
                for (l in 20 until 115) {
                    var c = 0.0; var e = 1.0
                    for (i in 0 until W) { val g = x[a + l + i] - mean; c += (x[a + i] - mean) * g; e += g * g }
                    r[l] = (c / sqrt(e0 * e)).toFloat()
                    if (r[l] > top) top = r[l]
                }
                if (top >= 0.6f) for (l in 21 until 114) if (r[l] >= 0.88f * top && r[l] >= r[l - 1] && r[l] >= r[l + 1]) { got += 8000 / l; break }
            }
            a += 160
        }
        return if (got.size > 5) got.sorted()[got.size / 2] else 0
    }
    /** 'M', 'W', or ' ' when it is in between or unknown. */
    fun who(hz: Int): Char = when (hz) { in 60..150 -> 'M'; in 175..330 -> 'W'; else -> ' ' }
    /** Surely two people. */
    fun differ(a: Int, b: Int): Boolean = a > 0 && b > 0 && (setOf(who(a), who(b)) == setOf('M', 'W') || maxOf(a, b) > 1.4 * minOf(a, b))
}
