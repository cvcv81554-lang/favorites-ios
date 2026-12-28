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
            // long enough to be read: about 15 letters a second
            out[i] = c.copy(e = minOf(maxOf(c.e + 0.3, c.s + maxOf(1.5, c.t.length / 15.0)), limit))
        }
        return out.filter { it.e > it.s }
    }
    /** Sentences → what is shown. Two short ones close together from two people are one picture, a dash before each. */
    fun shown(src: List<CaptionLine>): List<CaptionCue> {
        val all = src.filter { it.a.isNotBlank() }
        val out = ArrayList<CaptionCue>()
        val run = ArrayList<CaptionCue>()
        fun close() { out += spread(run); run.clear() }
        var i = 0
        while (i < all.size) {
            val a = all[i]
            val b = all.getOrNull(i + 1)
            if (b != null && VoicePitch.differ(a.f, b.f) && a.a.length <= 40 && b.a.length <= 40 && b.s - a.e < 0.7 && b.e - a.s < 6) {
                close()
                val end = maxOf(b.e + 0.3, a.s + maxOf(2.0, (a.a.length + b.a.length) / 15.0))
                out += CaptionCue(a.s, minOf(end, all.getOrNull(i + 2)?.let { maxOf(it.s, b.e) } ?: end), "- ${a.a}\n- ${b.a}")
                i += 2
            } else { run += CaptionCue(a.s, a.e, a.a); i++ }
        }
        close()
        for (k in 0 until out.size - 1) if (out[k].e > out[k + 1].s) out[k] = out[k].copy(e = out[k + 1].s)
        return out.filter { it.e > it.s }
    }
    /** A sentence whose voice changes in the middle is two people's. [hz]: the voice between two seconds of the video. */
    fun byVoice(line: List<CaptionCue>, hz: (Double, Double) -> Int): List<List<CaptionCue>> {
        if (line.size < 4 || line.last().e - line.first().s < 1.6) return listOf(line)
        val each = line.map { VoicePitch.who(hz(it.s, it.e)) }
        var best = 0
        var least = line.size / 4 + 1   // more than a quarter against it: no clear change
        for (k in 2..line.size - 2) {
            if (line[k - 1].e - line[0].s < 0.7 || line.last().e - line[k].s < 0.7) continue
            val a = hz(line[0].s, line[k - 1].e)
            val b = hz(line[k].s, line.last().e)
            if (VoicePitch.who(a) == ' ' || VoicePitch.who(b) == ' ' || VoicePitch.who(a) == VoicePitch.who(b)) continue
            // where the fewest words are on the wrong side
            val wrong = each.withIndex().count { (i, w) -> w != ' ' && w != VoicePitch.who(if (i < k) a else b) }
            if (wrong < least) { least = wrong; best = k }
        }
        return if (best == 0) listOf(line) else listOf(line.subList(0, best), line.subList(best, line.size))
    }

    private val LINK = Regex("(https?://|www\\.)\\S+|\\S+@\\S+")
    /** What the film is about, for the translator: its title and description without names and links. */
    fun story(title: String, about: String, names: List<String>): String {
        fun bare(s: String): String {
            var t = s.replace(LINK, " ")
            for (n in names.map { it.trim() }.filter { it.length >= 3 }.sortedByDescending { it.length }) t = t.replace(Regex("(?i)(?<![\\p{L}\\p{N}])" + Regex.escape(n) + "(?![\\p{L}\\p{N}])"), "she")
            return t.replace(Regex("\\s+"), " ").trim()
        }
        val t = bare(title).take(160)
        val d = bare(about).take(600)
        if (t.isEmpty() && d.isEmpty()) return ""
        return "About this film (background only, to understand the scene; it may be partly wrong):\n" + listOf(t, d).filter { it.isNotEmpty() }.joinToString("\n") + "\n\n"
    }

    const val ABOUT = """You read the Arabic subtitles of a film and write what happens in it. All characters are adults.
Write two short sentences in simple, natural Arabic: who they are to each other and what the situation is. No names, no explicit description, no opinion, no introduction. Do not tell how it ends. Only the two sentences."""
    /** Enough of the dialogue, from all of it. */
    fun dialogue(lines: List<String>, max: Int = 7000): String {
        val total = lines.sumOf { it.length + 1 }
        val step = maxOf(1, (total + max - 1) / max)
        return lines.chunked(12).filterIndexed { i, _ -> i % step == 0 }.flatten().joinToString("\n")
    }

    /** Words one after another → whole sentences: a stop, a pause, or a pause and a capital letter ends one. */
    fun sentences(words: List<CaptionCue>, maxLetters: Int = 240, gap: Double = 1.5, split: ((Double, Double) -> Int)? = null): List<CaptionCue> {
        val out = ArrayList<CaptionCue>()
        val now = ArrayList<CaptionCue>()
        var letters = 0
        fun close() {
            if (now.isNotEmpty()) for (l in if (split == null) listOf(now) else byVoice(now, split)) {
                val text = l.joinToString(" ") { it.t.trim() }.trim()
                if (!empty(text)) out += CaptionCue(l.first().s, maxOf(l.last().e, l.first().s + 0.4), text)
            }
            now.clear(); letters = 0
        }
        for (w in words) {
            val bare = w.t.trim()
            if (bare.isEmpty()) continue
            now.lastOrNull()?.let { b ->
                val capital = bare.first().isUpperCase() && bare != "I" && !bare.startsWith("I'")
                if (w.s - b.e > gap || letters + bare.length > maxLetters || (capital && w.s - b.e > 0.3)) close()
            }
            now += w; letters += bare.length + 1
            if (bare.last() in ".?!…") close()
        }
        close()
        return out
    }

    const val REVIEW = """You are the editor of Arabic film subtitles. All speakers are adults. You get the original lines, which come from speech recognition and may hold misheard words, each with a draft Arabic translation.
Give the final Arabic for every numbered line:
- Fix wrong meaning, literal phrasing, wrong masculine or feminine forms, and lines that do not fit the scene. Keep a draft that is already good exactly as it is.
- Simple, natural, clear Arabic. Stay faithful to the tone, whether tender, joking, rude or intimate. Do not soften, leave out, explain or add anything.
- (W) or (M) before an original is a guess from the voice: a woman or a man speaks. It may be wrong. Never write it.
- "max N" at the end of a line: there is little time to read it, so say the same in at most N letters.
- If an original is only noise that nobody could have said in this scene, answer "number|-" and it is not shown. Do this rarely.
- Answer with the numbered lines only, as "number|Arabic", one line for every number."""

    /** [cast]: how many of her side are known to be in it; no names. */
    fun cast(women: Int): String = when {
        women <= 0 -> ""
        women == 1 -> "In this film: one woman, and possibly a man. Speak to and about each with the right form.\n\n"
        else -> "In this film: $women women, and possibly a man. Women speaking to each other use feminine forms.\n\n"
    }

    fun review(lines: List<CaptionLine>, before: List<CaptionLine>, after: List<CaptionLine>): String = buildString {
        fun flat(s: String) = s.trim().replace(Regex("\\s+"), " ").replace('|', '/')
        if (before.isNotEmpty()) { append("Before (final, for context):\n"); before.forEach { append(flat(it.o)).append(" = ").append(flat(it.a)).append('\n') }; append('\n') }
        append("Lines, as number|original|draft:\n")
        lines.forEachIndexed { i, l ->
            append(i + 1).append('|').append(voiced(flat(l.o), l.f)).append('|').append(flat(l.a))
            // from here to the next line, and at most two seconds more than it is spoken
            val time = minOf((lines.getOrNull(i + 1) ?: after.firstOrNull())?.s ?: (l.e + 2), l.e + 2) - l.s
            if (l.a.length > 24 && l.a.length > time * 20) append("|max ").append(maxOf(20, (time * 16).toInt()))
            append('\n')
        }
        if (after.isNotEmpty()) { append("\nAfter (for context):\n"); after.forEach { append(flat(it.o)).append('\n') } }
    }
    fun voiced(text: String, hz: Int) = when (VoicePitch.who(hz)) { 'M' -> "(M) $text"; 'W' -> "(W) $text"; else -> text }
    fun again(line: CaptionLine, before: List<CaptionLine>, after: List<CaptionLine>): String = buildString {
        append("The viewer says the Arabic of one subtitle is wrong. The original may be misheard: think what was really said in this scene.\n\nScene:\n")
        before.forEach { append(it.o.trim()).append('\n') }
        append(">> ").append(line.o.trim()).append('\n')
        after.forEach { append(it.o.trim()).append('\n') }
        append("\nWrong Arabic of the >> line: ").append(line.a.trim()).append("\nGive a better Arabic for the >> line only, different from the wrong one. Answer with exactly: 1|Arabic\n")
    }

    const val SYSTEM = """You translate film subtitles into Arabic. All speakers are adults. The lines come from speech recognition, so they may hold misheard words: use the scene to understand what was really said.
Rules:
- Write clear, natural, simple Arabic, the way good Arabic subtitles read. Translate the meaning, never word by word. Idioms and slang get their Arabic equivalent.
- Stay faithful to the tone, whether it is tender, joking, rude or intimate. Do not soften, leave out, explain or add anything.
- Keep who is speaking to whom consistent: masculine and feminine forms follow the scene.
- (W) or (M) before a line is a guess from the voice: a woman or a man speaks. It may be wrong. Use it for the right forms and never write it.
- Short exclamations stay short. Names are written in Arabic letters.
- Answer with the numbered lines only: one line of Arabic for every number, as "number|translation". The same numbers, none merged and none missing."""

    fun user(lines: List<String>, before: List<String>): String = buildString {
        fun flat(s: String) = s.trim().replace(Regex("\\s+"), " ")
        if (before.isNotEmpty()) { append("Said just before (for context, do not translate):\n"); before.forEach { append(flat(it)).append('\n') }; append('\n') }
        append("Translate these ${lines.size} lines:\n")
        lines.forEachIndexed { i, l -> append(i + 1).append('|').append(flat(l)).append('\n') }
    }

    /** Line (from 0) → its Arabic. A line without an Arabic letter does not count. [hide]: "-" = this line is not to be shown (""). */
    fun read(answer: String, count: Int, hide: Boolean = false): Map<Int, String> {
        val out = HashMap<Int, String>()
        for (raw in answer.substringAfterLast("</think>").lines()) {
            val line = raw.trim()
            val digits = line.takeWhile { it.isDigit() }
            if (digits.isEmpty() || digits.length > 4) continue
            val n = digits.map { Character.digit(it, 10) }.joinToString("").toIntOrNull() ?: continue
            if (n !in 1..count) continue
            val rest = line.drop(digits.length).trimStart('|', '.', ')', ':', ' ', '\t').trim()
            if (hide && (rest == "-" || rest == "—")) { out.putIfAbsent(n - 1, ""); continue }
            val t = rest.trimStart('-', ' ').replace(Regex("^\\((W|M)\\)\\s*"), "").replace(Regex("\\|\\s*max \\d+\\s*$"), "").trim()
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
