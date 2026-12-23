package com.favlib.tv.sites

import com.favlib.tv.watch.isMinorBirth
import java.time.LocalDate
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor

/**
 * The picture fingerprint of a whole video, the same as the «PHASH» people submit to StashDB. Written from its public
 * description: 25 frames from 5% of the length on, one every 3.6%, each 160 wide, side by side in a 5×5 sheet; the sheet in
 * grey at 64×64, its cosine transform, the 8×8 lowest frequencies, and one bit for each: above their median or not.
 * Pure (PictureHashTest).
 */
object PictureHash {
    const val FRAMES = 25
    const val FRAME_W = 160
    private const val GRID = 5
    private const val SIDE = 64
    private const val LOW = 8

    /** When each frame is taken, in ms. */
    fun times(durMs: Long): List<Long> = (0 until FRAMES).map { (durMs * (0.05 + it * 0.9 / FRAMES)).toLong() }

    /** Height of a frame [FRAME_W] wide; even, as video scalers make it. */
    fun frameHeight(w: Int, h: Int): Int = if (w <= 0 || h <= 0) 90 else (Math.round(FRAME_W.toDouble() * h / w / 2).toInt() * 2).coerceIn(2, 640)

    /** The sheet, in grey. */
    class Sheet(val frameH: Int) {
        val w = FRAME_W * GRID
        val h = frameH * GRID
        val grey = FloatArray(w * h)
        /** [rgb]: one frame, [FRAME_W]×[frameH], 0xRRGGBB. */
        fun put(i: Int, rgb: IntArray) {
            val x0 = i % GRID * FRAME_W
            val y0 = i / GRID * frameH
            for (y in 0 until frameH) for (x in 0 until FRAME_W) {
                val c = rgb[y * FRAME_W + x]
                grey[(y0 + y) * w + x0 + x] = 0.299f * (c shr 16 and 255) + 0.587f * (c shr 8 and 255) + 0.114f * (c and 255)
            }
        }
        /** A black or single-colour sheet has no fingerprint of its own. */
        fun flat(): Boolean {
            val mean = grey.average()
            return grey.sumOf { (it - mean) * (it - mean) } / grey.size < 64.0
        }
    }

    fun of(s: Sheet): Long = bits(low(shrink(s.grey, s.w, s.h)))

    /** To 64×64, each new pixel a weighted mean of all it covers (triangle filter). */
    internal fun shrink(src: FloatArray, w: Int, h: Int): FloatArray {
        val a = FloatArray(SIDE * h)
        for ((x, k) in weights(w).withIndex()) for (y in 0 until h) {
            var v = 0f
            for (i in k.second.indices) v += src[y * w + k.first + i] * k.second[i]
            a[y * SIDE + x] = v
        }
        val out = FloatArray(SIDE * SIDE)
        for ((y, k) in weights(h).withIndex()) for (x in 0 until SIDE) {
            var v = 0f
            for (i in k.second.indices) v += a[(k.first + i) * SIDE + x] * k.second[i]
            out[y * SIDE + x] = v
        }
        return out
    }

    private fun weights(n: Int): List<Pair<Int, FloatArray>> {
        val scale = n.toDouble() / SIDE
        val reach = maxOf(scale, 1.0)
        return (0 until SIDE).map { i ->
            val mid = (i + 0.5) * scale - 0.5
            val from = ceil(mid - reach).toInt().coerceIn(0, n - 1)
            val to = floor(mid + reach).toInt().coerceIn(from, n - 1)
            val k = FloatArray(to - from + 1) { (1.0 - abs(from + it - mid) / reach).coerceAtLeast(0.0).toFloat() }
            val sum = k.sum()
            from to (if (sum > 0f) FloatArray(k.size) { k[it] / sum } else FloatArray(k.size) { 1f / k.size })
        }
    }

    /** The 8×8 lowest frequencies of a 64×64 picture (DCT-II, not normalised), row by row. */
    private fun low(p: FloatArray): DoubleArray {
        val c = Array(LOW) { k -> DoubleArray(SIDE) { n -> cos(PI * k * (2 * n + 1) / (2.0 * SIDE)) } }
        val rows = Array(SIDE) { y -> DoubleArray(LOW) { k -> (0 until SIDE).sumOf { x -> p[y * SIDE + x] * c[k][x] } } }
        return DoubleArray(LOW * LOW) { i -> (0 until SIDE).sumOf { y -> rows[y][i % LOW] * c[i / LOW][y] } }
    }

    private fun bits(f: DoubleArray): Long {
        val s = f.sorted()
        val median = (s[31] + s[32]) / 2
        var out = 0L
        for (v in f) out = (out shl 1) or if (v > median) 1L else 0L
        return out
    }

    /** As StashDB writes it: hexadecimal without leading zeros. */
    fun text(h: Long): String = java.lang.Long.toHexString(h)
    fun read(s: String): Long? = s.trim().takeIf { it.length in 1..16 }?.toULongOrNull(16)?.toLong()
    fun distance(a: Long, b: Long): Int = (a xor b).countOneBits()
}

/** A scene of StashDB with the fingerprints people sent for it. */
internal data class StashScene(
    val id: String, val title: String, val date: String, val sec: Int, val studio: String,
    val people: List<Person>, val prints: List<Print>,
) {
    data class Person(val id: String, val name: String, val credited: String, val birth: String, val country: String)
    data class Print(val hash: Long, val sec: Int)
}

/** What a video is, by its picture. [sure] = certain enough to count as proof. */
internal data class PictureMatch(val scene: StashScene, val distance: Int, val sure: Boolean) {
    /** Performers whose age is known and adult: the only ones named. */
    val named: List<StashScene.Person> get() = scene.people.filter { !isMinorBirth(it.birth) }
    val unnamed: Int get() = scene.people.size - named.size

    companion object {
        /** More bits than this apart is another video. */
        const val FAR = 10

        /** No Japanese content, and nobody known to be under 18, today or on the scene's date. */
        fun allowed(s: StashScene): Boolean = !Match.isExcluded(s.title) && s.people.none { p ->
            p.country.equals("JP", true) || p.country.equals("Japan", true) ||
                p.birth.isNotBlank() && (isMinorBirth(p.birth) || day(s.date)?.let { isMinorBirth(p.birth, it) } == true)
        }
        private fun day(d: String): LocalDate? = runCatching { LocalDate.parse(d.take(10)) }.getOrNull()

        /**
         * The scene nearest to [hash] of a video [sec] long. Sure: at most 4 bits away and about as long, or 8 bits and
         * the same length; never when another scene with other performers is as near.
         */
        fun best(hash: Long, sec: Int, scenes: List<StashScene>): PictureMatch? {
            fun near(s: StashScene): Pair<Int, Boolean>? = s.prints.map { p ->
                val d = PictureHash.distance(hash, p.hash)
                val gap = if (p.sec > 0) abs(p.sec - sec) else if (s.sec > 0) abs(s.sec - sec) else Int.MAX_VALUE
                d to (d <= 4 && gap <= maxOf(5, sec * 3 / 100) || d <= 8 && gap <= maxOf(2, sec / 200))
            }.minWithOrNull(compareBy<Pair<Int, Boolean>> { !it.second }.thenBy { it.first })
            val l = scenes.distinctBy { it.id }.mapNotNull { s -> near(s)?.takeIf { it.first <= FAR }?.let { s to it } }
                .sortedWith(compareBy<Pair<StashScene, Pair<Int, Boolean>>> { !it.second.second }.thenBy { it.second.first })
            val (s, m) = l.firstOrNull() ?: return null
            if (!allowed(s)) return null
            val rival = l.drop(1).any { (o, n) -> n.first <= m.first + 1 && o.people.map { it.id }.toSet() != s.people.map { it.id }.toSet() }
            return PictureMatch(s, m.first, m.second && !rival)
        }
    }
}

/** The pieces of an HLS stream, enough to read one moment of it. */
internal class HlsParts(val init: String?, val parts: List<Part>) {
    class Part(val url: String, val from: Double, val sec: Double)
    val sec: Double get() = parts.lastOrNull()?.let { it.from + it.sec } ?: 0.0
    fun at(t: Double): Part = parts.lastOrNull { it.from <= t } ?: parts.first()

    companion object {
        private fun full(u: String, base: String) = runCatching { java.net.URI(base).resolve(u).toString() }.getOrDefault(u)

        /** The smallest picture of at least 240 lines in a master playlist; null = it is no master. */
        fun variant(text: String, base: String): String? {
            val l = text.lines()
            val all = l.indices.filter { l[it].startsWith("#EXT-X-STREAM-INF") }.mapNotNull { i ->
                val u = l.drop(i + 1).firstOrNull { it.isNotBlank() && !it.startsWith("#") } ?: return@mapNotNull null
                (Regex("""RESOLUTION=\d+x(\d+)""").find(l[i])?.groupValues?.get(1)?.toIntOrNull() ?: 0) to u.trim()
            }
            val best = all.filter { it.first >= 240 }.minByOrNull { it.first } ?: all.maxByOrNull { it.first }
            return best?.let { full(it.second, base) }
        }

        /** null = locked, live, or cut into byte ranges: not for us. */
        fun read(text: String, base: String): HlsParts? {
            if ("#EXT-X-ENDLIST" !in text || "#EXT-X-BYTERANGE" in text || Regex("""#EXT-X-KEY:.*METHOD=(?!NONE)""").containsMatchIn(text)) return null
            var t = 0.0
            var d = 0.0
            var init: String? = null
            val out = ArrayList<Part>()
            for (raw in text.lineSequence()) {
                val s = raw.trim()
                when {
                    s.startsWith("#EXTINF:") -> d = s.substringAfter(':').substringBefore(',').trim().toDoubleOrNull() ?: 0.0
                    s.startsWith("#EXT-X-MAP") -> {
                        if ("BYTERANGE" in s) return null
                        init = Regex("""URI="([^"]+)"""").find(s)?.groupValues?.get(1)?.let { full(it, base) }
                    }
                    s.isNotEmpty() && !s.startsWith("#") -> { out += Part(full(s, base), t, d); t += d; d = 0.0 }
                }
            }
            return if (out.isEmpty()) null else HlsParts(init, out)
        }
    }
}
