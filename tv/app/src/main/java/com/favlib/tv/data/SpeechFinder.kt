package com.favlib.tv.data

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.exp
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Where somebody speaks: the Silero VAD network (MIT, github.com/snakers4/silero-vad, v6 16 kHz) written out in Kotlin,
 * its weights in assets/speech.bin. Only that sound is sent to be heard. One thread at a time; it remembers what came before.
 */
class SpeechFinder(weights: ByteArray) {
    private val w: FloatArray = FloatArray(weights.size / 4).also { ByteBuffer.wrap(weights).order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer().get(it) }
    private var at = 0
    private fun next(n: Int): FloatArray = w.copyOfRange(at, at + n).also { at += n }
    private val stft = next(258 * 256)
    private val c1 = Conv(129, 128, 1); private val c2 = Conv(128, 64, 2); private val c3 = Conv(64, 64, 2); private val c4 = Conv(64, 128, 1)
    private val wi = next(512 * 128); private val bi = next(512); private val wh = next(512 * 128); private val bh = next(512)
    private val wo = next(128); private val bo = next(1)[0]
    private val h = FloatArray(128); private val c = FloatArray(128)
    private val x = FloatArray(640)
    private val gates = FloatArray(512)

    private inner class Conv(val from: Int, val to: Int, val step: Int) {
        val k = next(to * from * 3); val b = next(to)
        /** [v]: channels × [t]; the result: channels × ((t − 1) / step + 1). */
        fun run(v: FloatArray, t: Int): FloatArray {
            val n = (t - 1) / step + 1
            val out = FloatArray(to * n)
            for (o in 0 until to) for (j in 0 until n) {
                var s = b[o]
                for (d in 0..2) {
                    val p = j * step + d - 1
                    if (p < 0 || p >= t) continue
                    var ki = (o * from) * 3 + d
                    var vi = p
                    for (i in 0 until from) { s += k[ki] * v[vi]; ki += 3; vi += t }
                }
                out[o * n + j] = if (s > 0) s else 0f
            }
            return out
        }
    }

    /** The next 512 samples, −1…1 → how sure it is that somebody speaks. */
    fun frame(s: FloatArray, from: Int): Float {
        System.arraycopy(s, from, x, 64, 512)
        for (i in 0 until 64) x[576 + i] = x[574 - i]
        var v = FloatArray(129 * 4)
        for (t in 0 until 4) for (f in 0 until 129) {
            var re = 0f; var im = 0f
            val a = f * 256; val b = (f + 129) * 256
            for (i in 0 until 256) { val y = x[t * 128 + i]; re += stft[a + i] * y; im += stft[b + i] * y }
            v[f * 4 + t] = sqrt(re * re + im * im)
        }
        v = c4.run(c3.run(c2.run(c1.run(v, 4), 4), 2), 1)
        for (g in 0 until 512) {
            var s2 = bi[g] + bh[g]
            val r = g * 128
            for (i in 0 until 128) s2 += wi[r + i] * v[i] + wh[r + i] * h[i]
            gates[g] = s2
        }
        var out = bo
        for (i in 0 until 128) {
            c[i] = sig(gates[128 + i]) * c[i] + sig(gates[i]) * tanh(gates[256 + i])
            h[i] = sig(gates[384 + i]) * tanh(c[i])
            if (h[i] > 0) out += wo[i] * h[i]
        }
        System.arraycopy(x, 512, x, 0, 64)
        return sig(out)
    }
    private fun sig(v: Float) = 1f / (1f + exp(-v))
    fun reset() { h.fill(0f); c.fill(0f); x.fill(0f) }

    /** Samples a…b of [part] where somebody speaks, with a little air around. */
    fun spans(part: SoundPart): List<IntRange> {
        val f = FloatArray(part.samples.size) { part.samples[it] / 32768f }
        val p = FloatArray(f.size / 512) { frame(f, it * 512) }
        return spans(p, part.samples.size)
    }

    companion object {
        fun spans(p: FloatArray, size: Int): List<IntRange> {
            val raw = ArrayList<IntArray>()
            var start = -1
            for (i in p.indices) {
                if (start < 0) { if (p[i] >= 0.5f) start = i } else if (p[i] < 0.35f) { raw += intArrayOf(start, i); start = -1 }
            }
            if (start >= 0) raw += intArrayOf(start, p.size)
            val out = ArrayList<IntArray>()
            for (r in raw) {
                if (r[1] - r[0] < 7) continue   // under 0.22 s: a click, or the network waking up
                val a = maxOf(0, r[0] * 512 - 4800); val b = minOf(size, r[1] * 512 + 4800)   // 0.3 s
                val last = out.lastOrNull()
                if (last != null && a - last[1] < 6400) last[1] = b else out += intArrayOf(a, b)
            }
            return out.map { it[0] until it[1] }
        }
    }
}

/** The speech of several parts put together, and the way back to the times of the video. */
class SpeechPack {
    private class Piece(val at: Int, val from: Double, val size: Int)
    private val pieces = ArrayList<Piece>()
    private var buf = ShortArray(SoundPart.RATE * 30)
    var size = 0; private set
    var start = Double.NaN; private set
    var end = 0.0; private set
    val seconds: Double get() = size.toDouble() / SoundPart.RATE
    val covers: Double get() = if (start.isNaN()) 0.0 else end - start

    fun add(part: SoundPart, spans: List<IntRange>) {
        if (start.isNaN()) start = part.from
        end = part.to
        for (r in spans) {
            val n = r.last - r.first + 1
            val gap = if (size > 0) SoundPart.RATE * 2 / 5 else 0
            while (size + gap + n > buf.size) buf = buf.copyOf(buf.size * 2)
            size += gap
            System.arraycopy(part.samples, r.first, buf, size, n)
            pieces += Piece(size, part.from + r.first.toDouble() / SoundPart.RATE, n)
            size += n
        }
    }
    /** Second [t] of the pack → second of the video. [closing]: the end of a word stays with the piece it was said in. */
    fun real(t: Double, closing: Boolean = false): Double {
        val s = t * SoundPart.RATE
        val p = pieces.lastOrNull { if (closing) it.at < s - 1 else it.at <= s + 1 } ?: pieces.firstOrNull() ?: return start + t
        return p.from + (s - p.at).coerceIn(0.0, p.size.toDouble()) / SoundPart.RATE
    }
    fun sound() = SoundPart(0.0, seconds, buf.copyOf(size))
}
