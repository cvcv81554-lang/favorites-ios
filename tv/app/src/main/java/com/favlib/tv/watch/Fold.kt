package com.favlib.tv.watch

import com.favlib.tv.sites.Match
import com.favlib.tv.sites.scan
import java.time.LocalDate
import kotlin.math.abs

/**
 * One card for one work when two sources tell it differently (an add-on's title and the library's, the same scene filed
 * twice): performers + date + length + title together, never parts or other scenes of a series. Pure (FoldTest).
 */
object Fold {
    private val NUMBER = Regex("""\d+""")
    private val PART = setOf("part", "pt", "vol", "volume", "episode", "ep", "ii", "iii", "iv", "bts", "bonus", "trailer", "teaser", "preview", "compilation", "behind", "scenes", "remastered", "cut")

    /** Titles already taken apart: a tab is rebuilt more than once a second while results come in. */
    private val titles = object : LinkedHashMap<String, Pair<Set<String>, Set<String>>>(512, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Pair<Set<String>, Set<String>>>?) = size > 6_000
    }
    private fun read(t: String): Pair<Set<String>, Set<String>> = synchronized(titles) {
        titles.getOrPut(t) {
            Match.words(Match.cleanTitle(t)).filterTo(LinkedHashSet()) { w -> !w.all { it.isDigit() } } to
                NUMBER.scan(t.take(160)).map { it.value.trimStart('0') }.toSet()
        }
    }

    internal class Key(val e: BrowseEntry) {
        private val title = read(e.title)
        val words: Set<String> get() = title.first
        /** Every number of the title as it was written: «Scene 1» and «Scene 2» are two works. */
        val numbers: Set<String> get() = title.second
        val who: Set<String> = e.performerIds.toSet()
        val day: Long? = e.exactDate.takeIf { it.length == 10 }?.let { runCatching { LocalDate.parse(it).toEpochDay() }.getOrNull() }
        val studio: String = normTitle(e.studio)
    }

    internal fun same(a: Key, b: Key): Boolean {
        if (a.who.isEmpty() || b.who.isEmpty() || a.words.isEmpty() || b.words.isEmpty() || a.numbers != b.numbers) return false
        if (!a.who.containsAll(b.who) && !b.who.containsAll(a.who)) return false
        val days = if (a.day != null && b.day != null) abs(a.day - b.day) else null
        if (days != null && days > 3) return false
        val x = a.e.durSec; val y = b.e.durSec
        val length = if (x > 0 && y > 0) abs(x - y) <= maxOf(90, maxOf(x, y) / 12) else null
        if (length == false) return false
        val studio = if (a.studio.isEmpty() || b.studio.isEmpty()) null else a.studio == b.studio || a.studio in b.studio || b.studio in a.studio
        // two library works are two entries of his: only a plain double is one card
        if (a.e.workKey != null && b.e.workKey != null) return a.words == b.words && a.who == b.who && days != null && days <= 1 && studio != false
        if (a.words == b.words) return listOf(days != null, length == true, studio == true).count { it } >= (if (a.words.size >= 2) 1 else 2)
        val (small, big) = if (a.words.size <= b.words.size) a.words to b.words else b.words to a.words
        return days != null && small.size >= 2 && big.containsAll(small) && (big - small).none { it in PART } && (length == true || studio == true)
    }

    /** [l] with the doubles on the first card of each (order kept). */
    fun apply(l: List<BrowseEntry>): List<BrowseEntry> {
        if (l.size < 2) return l
        val out = ArrayList<BrowseEntry>(l.size)
        val keys = ArrayList<Key>(l.size)
        // candidates: the same performer with the same title, or the same performer within three days
        val byTitle = HashMap<String, MutableList<Int>>()
        val byDay = HashMap<String, MutableList<Int>>()
        for (e in l) {
            val k = Key(e)
            val title = k.words.sorted().joinToString(" ")
            val near = LinkedHashSet<Int>()
            for (p in k.who) {
                byTitle["$p|$title"]?.let { near.addAll(it) }
                if (k.day != null) for (d in k.day - 3..k.day + 3) byDay["$p|$d"]?.let { near.addAll(it) }
            }
            val hit = near.firstOrNull { same(keys[it], k) }
            if (hit != null) { out[hit] = Browse.combine(out[hit], e); continue }
            val at = out.size
            out += e; keys += k
            for (p in k.who) {
                byTitle.getOrPut("$p|$title") { ArrayList(1) }.add(at)
                if (k.day != null) byDay.getOrPut("$p|${k.day}") { ArrayList(1) }.add(at)
            }
        }
        return out
    }
}
