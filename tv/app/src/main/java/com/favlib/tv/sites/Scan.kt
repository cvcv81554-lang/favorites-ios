package com.favlib.tv.sites

/**
 * [Regex.findAll] with one matcher for the whole scan.
 *
 * Kotlin's findAll makes a new java.util.regex.Matcher for every next match over the whole input, and on Android
 * every Matcher copies its input into native memory (ICU, 2 bytes a char) until the garbage collector finalizes it.
 * Over a 400 KB search page with 300 links that is ~240 MB of native memory per page while the Java heap stays small,
 * so no GC comes: the TV's 32-bit process grew to 750 MB RSS / 2.9 GB address space on «المشاهدة» and aborted.
 * Here one Matcher copies the input once; each result is a snapshot (offsets + group texts).
 */
fun Regex.scan(input: CharSequence): Sequence<MatchResult> = sequence {
    val m = toPattern().matcher(input)
    while (m.find()) yield(Snap(this@scan, input, m))
}

private class Snap(private val rx: Regex, private val input: CharSequence, m: java.util.regex.Matcher) : MatchResult {
    private val starts = IntArray(m.groupCount() + 1) { m.start(it) }
    private val ends = IntArray(m.groupCount() + 1) { m.end(it) }
    override val groupValues: List<String> = List(starts.size) { i -> if (starts[i] < 0) "" else input.substring(starts[i], ends[i]) }
    override val range: IntRange get() = starts[0] until ends[0]
    override val value: String get() = groupValues[0]
    override val groups: MatchGroupCollection = object : MatchGroupCollection, AbstractCollection<MatchGroup?>() {
        override val size: Int get() = starts.size
        override fun iterator(): Iterator<MatchGroup?> = (0 until size).map { get(it) }.iterator()
        override fun get(index: Int): MatchGroup? =
            if (index !in 0 until size || starts[index] < 0) null else MatchGroup(groupValues[index], starts[index] until ends[index])
    }
    // only for callers that walk by hand (findAll users don't): one fresh search from the end of this match
    override fun next(): MatchResult? {
        val from = ends[0] + if (ends[0] == starts[0]) 1 else 0
        return if (from <= input.length) rx.find(input, from) else null
    }
}
