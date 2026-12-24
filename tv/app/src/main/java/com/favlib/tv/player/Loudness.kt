package com.favlib.tv.player

import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.JsonFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.Serializable
import java.io.File
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * How loud a video is, in dB under full scale, measured while it plays: 0.1 s blocks without the deep bass, silence left out,
 * then everything 10 dB under the average left out too (the way broadcast meters do it), so quiet talk doesn't count as «quiet video».
 */
internal class LoudnessMeter {
    private val hist = IntArray(BINS)
    private var blocks = 0
    val seconds: Float get() = blocks / 10f

    fun clear() { hist.fill(0); blocks = 0 }

    /** One block's mean square (1.0 = full scale). */
    fun block(energy: Double) {
        val db = if (energy <= 1e-9) return else 10 * log10(energy)
        if (db < FLOOR) return
        hist[(db - FLOOR).toInt().coerceIn(0, BINS - 1)]++
        blocks++
    }

    /** null until [least] seconds with sound were heard. */
    fun level(least: Float = 2f): Float? {
        if (seconds < least) return null
        val all = mean(0) ?: return null
        return (mean((all - 10 - FLOOR).toInt().coerceIn(0, BINS - 1)) ?: all).toFloat()
    }

    private fun mean(from: Int): Double? {
        var e = 0.0; var n = 0
        for (i in from until BINS) if (hist[i] > 0) { e += hist[i] * POWER[i]; n += hist[i] }
        return if (n == 0) null else 10 * log10(e / n)
    }

    companion object {
        private const val FLOOR = -50.0
        private const val BINS = 50
        private val POWER = DoubleArray(BINS) { 10.0.pow((FLOOR + it + 0.5) / 10) }
    }
}

/**
 * The one sound chain of both players, on decoded 16-bit sound: the same loudness for every video ([even]), «صوت الليل» ([night])
 * and a limiter over both. The loudness gain moves slowly towards one level; night sound lifts whispers and holds loud parts
 * down around that level. Works in pieces of 4 ms: one multiplication per sample. Pure (LoudnessTest).
 */
internal class Leveler {
    @Volatile var even = false
    @Volatile var night = false
    private var ch = 2
    private var rate = 48_000
    private val meter = LoudnessMeter()
    private var known: Float? = null
    /** dB: the slow loudness gain, and what night sound takes away now. */
    var gain = 0f; private set
    private var held = 0f
    private var limit = 1f
    private var last = 1f
    private var low = FloatArray(8)
    private var energy = 0.0
    private var count = 0

    fun format(channels: Int, sampleRate: Int) {
        if (channels == ch && sampleRate == rate) return
        ch = channels.coerceAtLeast(1); rate = sampleRate.coerceAtLeast(8_000)
        low = FloatArray(maxOf(8, ch)); energy = 0.0; count = 0
    }

    /** Another video: [level] as measured before (of it, or usual for its site), null = never heard. */
    fun begin(level: Float?) {
        known = level; meter.clear(); energy = 0.0; count = 0
        gain = if (even && level != null) wanted(level) else 0f
        held = 0f; limit = 1f; last = 1f
    }

    /** What was measured of this video, and over how many seconds with sound. */
    fun measured(): Pair<Float, Float>? = meter.level(20f)?.let { it to meter.seconds }

    /** [n] interleaved samples, changed in place. */
    fun process(s: ShortArray, n: Int) {
        val piece = (rate / 250) * ch
        var i = 0
        while (i < n) { val end = minOf(n, i + piece); chunk(s, i, end); i = end }
    }

    private fun chunk(s: ShortArray, from: Int, to: Int) {
        val frames = (to - from) / ch
        if (frames <= 0) return
        var peak = 0
        var e = 0.0
        var c = 0
        // a gentle cut of the deep bass: ears hear it far less than a meter does
        val a = 600f / rate
        for (i in from until to) {
            val v = s[i].toInt()
            val m = if (v < 0) -v else v
            if (m > peak) peak = m
            val x = v / 32768f
            low[c] += a * (x - low[c])
            val y = x - low[c]
            e += y * y
            if (++c == ch) c = 0
        }
        // loudness: sound of more than two channels is left as it was mixed
        val surround = ch > 2
        energy += e; count += frames * ch
        if (count >= rate / 10 * ch) { if (!surround) meter.block(energy / count); energy = 0.0; count = 0 }
        val time = frames.toFloat() / rate
        val aim = if (even && !surround) aim() else 0f
        val fast = known == null && meter.seconds < 8f
        gain = if (surround) 0f else step(gain, aim, (if (fast) 6f else 1f) * time)
        var db = gain
        if (night) {
            val now = (10 * log10(e / (frames * ch) + 1e-9)).toFloat() + gain
            val want = if (now > NIGHT_FROM) (now - NIGHT_FROM) * 0.75f else 0f
            held += (want - held) * (if (want > held) 0.35f else 0.016f)
            db += NIGHT_LIFT - held
        } else held = 0f
        var g = if (db == 0f) 1f else 10f.pow(db / 20)
        val top = peak * g
        val need = if (top > CEILING) CEILING / top else 1f
        limit = if (need < limit) need else minOf(need, limit + (1f - limit) * 0.06f)
        if (limit > 0.999f) limit = minOf(1f, need)
        g *= limit
        apply(s, from, to, g, frames)
        last = g
    }

    private fun aim(): Float {
        val heard = meter.level()
        val k = known
        val level = when {
            heard == null -> k ?: return gain
            k == null -> heard
            else -> { val w = meter.seconds.coerceAtMost(600f); (k * KNOWN_WEIGHT + heard * w) / (KNOWN_WEIGHT + w) }
        }
        return wanted(level)
    }

    /** Down at once (within a fraction of the piece), up along the whole piece, so nothing clicks and no peak gets through. */
    private fun apply(s: ShortArray, from: Int, to: Int, g: Float, frames: Int) {
        if (g == 1f && last == 1f) return
        val over = if (g < last) minOf(frames, 24) else frames
        val d = (g - last) / over
        var v = last
        var i = from
        for (f in 0 until frames) {
            v = if (f < over) v + d else g
            for (c in 0 until ch) {
                val x = s[i] * v
                s[i] = (if (x > 32767f) 32767f else if (x < -32768f) -32768f else x).toInt().toShort()
                i++
            }
        }
    }

    companion object {
        /** The common level, dB under full scale. */
        const val LEVEL = -20f
        const val MOST = 12f
        private const val KNOWN_WEIGHT = 60f
        private const val NIGHT_FROM = -32f
        private const val NIGHT_LIFT = 9f
        private const val CEILING = 29_200f
        fun wanted(level: Float) = (LEVEL - level).coerceIn(-MOST, MOST)
        private fun step(now: Float, to: Float, by: Float) = if (abs(to - now) <= by) to else if (to > now) now + by else now - by
        /** For the tests. */
        internal fun rms(s: ShortArray, from: Int, to: Int): Double { var e = 0.0; for (i in from until to) e += (s[i] / 32768.0).pow(2); return 20 * log10(sqrt(e / (to - from)) + 1e-9) }
    }
}

/** What is remembered of the loudness: of each video, and what is usual on its site / for its studio. Pure. */
@Serializable
internal data class LevelBook(val items: Map<String, Kept> = emptyMap(), val groups: Map<String, Kept> = emptyMap()) {
    @Serializable
    data class Kept(val db: Float = 0f, val n: Int = 1, val at: Long = 0)

    /** The video itself, else its site once a few videos of it agree on something. */
    fun start(item: String, group: String): Float? = items[item]?.db ?: groups[group]?.takeIf { it.n >= 2 }?.db

    fun learn(item: String, group: String, db: Float, now: Long): LevelBook {
        val old = items[item]
        val mine = Kept(if (old == null) db else (old.db + db) / 2, (old?.n ?: 0) + 1, now)
        val g = groups[group]
        // the same video again says nothing new about its site
        val theirs = if (group.isBlank() || old != null) groups else groups + (group to if (g == null) Kept(db, 1, now) else {
            val n = g.n.coerceAtMost(19); Kept((g.db * n + db) / (n + 1), n + 1, now)
        })
        return LevelBook(cap(items + (item to mine), 500), cap(theirs, 150))
    }
    private fun cap(m: Map<String, Kept>, max: Int) = if (m.size <= max) m else m.entries.sortedByDescending { it.value.at }.take(max).associate { it.key to it.value }
}

internal object Levels {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var book = LevelBook()
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "levels.json"), LevelBook.serializer())
        f.read()?.let { book = it }
        saver = DebouncedSaver(scope, 2_000, "levels.json") { f.write(book) }
    }
    fun start(item: String, group: String): Float? = book.start(item, group)
    @Synchronized fun learn(item: String, group: String, db: Float) { book = book.learn(item, group, db, System.currentTimeMillis()); saver?.schedule() }
}
