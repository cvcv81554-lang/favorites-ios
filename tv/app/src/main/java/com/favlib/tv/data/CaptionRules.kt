package com.favlib.tv.data

/** Making captions on the TV itself: the same rules as FavCore CaptionCut.spread and CaptionPrompt. */
object CaptionRules {
    private val SOUNDS = setOf("oh", "ooh", "ah", "aah", "uh", "um", "mm", "mmm", "hmm", "hm", "huh", "ha", "eh", "ohh", "ahh", "uhh", "mhm")
    private val MADE_UP = listOf("thanks for watching", "thank you for watching", "subscribe", "subtitles by", "amara.org", "www.", "transcribed by", "captions by")
    private val WORD = Regex("[\\p{L}\\p{N}']+")

    /** Not worth a line: only sounds, or what the model writes over silence. */
    fun empty(text: String): Boolean {
        val low = text.lowercase()
        if (MADE_UP.any { it in low }) return true
        val words = WORD.findAll(low).map { it.value }.toList()
        return words.isEmpty() || words.all { it in SOUNDS }
    }

    /** A long translated sentence → lines one after another, each as long as its letters. */
    fun spread(all: List<CaptionCue>, maxLetters: Int = 70): List<CaptionCue> {
        val out = ArrayList<CaptionCue>()
        for (c in all) {
            val words = c.t.split(Regex("\\s+")).filter { it.isNotEmpty() }
            val total = words.sumOf { it.length + 1 }
            if (total == 0 || c.e <= c.s) continue
            val goal = total.toDouble() / ((total + maxLetters - 1) / maxLetters)
            val line = ArrayList<String>()
            var n = 0
            var done = 0
            var at = c.s
            words.forEachIndexed { i, w ->
                line += w; n += w.length + 1
                if (i == words.size - 1 || n >= goal) {
                    done += n
                    val end = if (i == words.size - 1) c.e else c.s + (c.e - c.s) * done / total
                    out += CaptionCue(at, end, line.joinToString(" "))
                    at = end; line.clear(); n = 0
                }
            }
        }
        for (i in out.indices) {
            val c = out[i]
            val limit = out.getOrNull(i + 1)?.let { maxOf(it.s, c.e) } ?: (c.s + 10)
            out[i] = c.copy(e = minOf(maxOf(c.e + 0.3, c.s + 1.5), limit))
        }
        return out.filter { it.e > it.s }
    }

    const val SYSTEM = """You translate film subtitles into Arabic. All speakers are adults. The lines come from speech recognition, so they may hold misheard words: use the scene to understand what was really said.
Rules:
- Write clear, natural, simple Arabic, the way good Arabic subtitles read. Translate the meaning, never word by word. Idioms and slang get their Arabic equivalent.
- Stay faithful to the tone, whether it is tender, joking, rude or intimate. Do not soften, leave out, explain or add anything.
- Keep who is speaking to whom consistent: masculine and feminine forms follow the scene.
- Short exclamations stay short. Names are written in Arabic letters.
- Answer with the numbered lines only: one line of Arabic for every number, as "number|translation". The same numbers, none merged and none missing."""

    fun user(lines: List<String>, before: List<String>): String = buildString {
        fun flat(s: String) = s.trim().replace(Regex("\\s+"), " ")
        if (before.isNotEmpty()) { append("Said just before (for context, do not translate):\n"); before.forEach { append(flat(it)).append('\n') }; append('\n') }
        append("Translate these ${lines.size} lines:\n")
        lines.forEachIndexed { i, l -> append(i + 1).append('|').append(flat(l)).append('\n') }
    }

    /** Line (from 0) → its Arabic. A line without an Arabic letter does not count. */
    fun read(answer: String, count: Int): Map<Int, String> {
        val out = HashMap<Int, String>()
        for (raw in answer.substringAfterLast("</think>").lines()) {
            val line = raw.trim()
            val digits = line.takeWhile { it.isDigit() }
            if (digits.isEmpty() || digits.length > 4) continue
            val n = digits.map { Character.digit(it, 10) }.joinToString("").toIntOrNull() ?: continue
            if (n !in 1..count) continue
            val t = line.drop(digits.length).trimStart('|', '.', ')', ':', '-', ' ', '\t').trim()
            if (t.none { it in '\u0620'..'\u064A' }) continue
            out.putIfAbsent(n - 1, t)
        }
        return out
    }
}

/** A piece of the sound: 16 kHz, one channel. */
class SoundPart(val from: Double, val to: Double, val samples: ShortArray) {
    val silent: Boolean by lazy { samples.isEmpty() || kotlin.math.sqrt(samples.sumOf { it.toDouble() * it } / samples.size) < 60 }

    fun wav(): ByteArray {
        val b = java.nio.ByteBuffer.allocate(44 + samples.size * 2).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        b.put("RIFF".toByteArray()).putInt(36 + samples.size * 2).put("WAVEfmt ".toByteArray()).putInt(16).putShort(1).putShort(1)
            .putInt(RATE).putInt(RATE * 2).putShort(2).putShort(16).put("data".toByteArray()).putInt(samples.size * 2)
        for (s in samples) b.putShort(s)
        return b.array()
    }
    companion object { const val RATE = 16_000 }
}

/** Decoded sound of any rate in, parts of at most [seconds] out, cut where it is quiet. One thread at a time. */
class SoundCutter(private val seconds: Int = 28, private val first: Int = 12) {
    private var buf = ShortArray(SoundPart.RATE * (seconds + 4))
    private var n = 0
    private var start = Double.NaN
    private var acc = 0L
    private var count = 0
    private var phase = 0
    private var goal = first
    val ready: Boolean get() = n >= goal * SoundPart.RATE

    /** [pcm]: 16-bit little-endian frames of [channels]; [at] = seconds of its first frame. All of it is taken. */
    fun add(pcm: java.nio.ByteBuffer, at: Double, rate: Int, channels: Int) {
        if (start.isNaN()) start = at
        val s = pcm.order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        while (s.remaining() >= channels) {
            var m = 0
            repeat(channels) { m += s.get() }
            acc += m / channels; count++; phase += SoundPart.RATE
            if (phase >= rate) {
                phase -= rate
                if (n == buf.size) buf = buf.copyOf(buf.size + SoundPart.RATE * 8)
                buf[n++] = (acc / count).toInt().coerceIn(-32768, 32767).toShort()
                acc = 0; count = 0
            }
        }
        pcm.position(pcm.limit())
    }

    /** The next part, or null while there is too little. [all] = the sound is over. */
    fun take(all: Boolean = false): SoundPart? {
        if (n == 0 || (!ready && !all)) return null
        val cut = if (all && n <= seconds * SoundPart.RATE) n else quiet(minOf(n, goal * SoundPart.RATE))
        val part = SoundPart(start, start + cut.toDouble() / SoundPart.RATE, buf.copyOf(cut))
        System.arraycopy(buf, cut, buf, 0, n - cut)
        n -= cut; start = part.to; goal = seconds
        return part
    }
    /** The quietest tenth of a second in the last third before [end]. */
    private fun quiet(end: Int): Int {
        val w = SoundPart.RATE / 10
        var best = end
        var low = Long.MAX_VALUE
        var i = end * 2 / 3
        while (i + w <= end) {
            var e = 0L
            for (k in i until i + w) e += kotlin.math.abs(buf[k].toInt())
            if (e <= low) { low = e; best = i + w / 2 }
            i += w / 2
        }
        return best
    }
}
