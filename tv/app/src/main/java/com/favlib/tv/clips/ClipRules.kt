package com.favlib.tv.clips

import com.favlib.tv.data.MomentItem
import com.favlib.tv.data.MomentRules
import com.favlib.tv.data.Work
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Match
import com.favlib.tv.sites.PicHash
import com.favlib.tv.sites.SiteGate
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteTags
import com.favlib.tv.ui.minutes
import com.favlib.tv.watch.norm
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import kotlin.math.abs
import kotlin.math.ceil

// The rules of the clips (v5): no network, no screen. The same as FavCore `ClipRules.swift` with the same tests (ClipRulesTest): change both.

/** What is known about a clip, wherever it came from. */
data class ClipFacts(
    val key: String,
    /** Its description as it is, links and hashtags included. */
    val text: String = "",
    /** Ids of the library's performers in it. */
    val who: List<String> = emptyList(),
    val studio: String = "",
    /** Its source's tags, beside those in the description. */
    val tags: List<String> = emptyList(),
    /** Seconds, 0 = not known. */
    val dur: Double = 0.0,
    /** When it was posted (seconds), 0 = not known. */
    val ts: Double = 0.0,
    /** Fingerprint of its picture ([PicHash]). */
    val hash: Long? = null,
    /** The shorter side in pixels, 0 = not known. */
    val height: Int = 0,
)

object ClipPicture {
    /** A plain picture (black, «loading») has the same print for any video. */
    fun flat(h: Long): Boolean = java.lang.Long.bitCount(h).let { it <= 3 || it >= 61 }
    fun distance(a: Long?, b: Long?): Int? = if (a == null || b == null || flat(a) || flat(b)) null else PicHash.distance(a, b)
}

/** The words of a clip: its tags, and what the sites are searched with. */
object ClipText {
    private val HASH = Regex("""#([\p{L}\p{N}_]{2,40})""")
    private val CAMEL = Regex("(?<=[a-z])(?=[A-Z])")
    private val ADDRESS = Regex("""https?://\S+|\b[\w-]+\.(?:com|net|xxx|org|tv)\S*|[@#][\p{L}\p{N}_.]+""")
    private val QUOTED = Regex("""["“«]([^"”»\n]{4,80})["”»]""")
    private val PARTS = charArrayOf('\n', '.', '!', '?', '|', '•', '–', '—', ':')
    private val promo = ("out now today tonight tomorrow watch link bio clip trailer teaser preview subscribe follow live check available coming soon just dropped " +
        "release released exclusive here this our your get join free site page more see").split(' ').toSet()

    /** «#BeachDay #solo» → [beach day, solo] */
    fun hashtags(text: String): List<String> = HASH.findAll(text).map { CAMEL.replace(it.groupValues[1].replace('_', ' '), " ").lowercase() }.distinct().toList()

    /** The known tags ([SiteTags]) of its source and its description. */
    fun known(c: ClipFacts, names: List<String> = emptyList()): List<String> = SiteTags.of(plain(c.text), c.tags + hashtags(c.text), names)

    /** Without links, accounts and hashtags. */
    internal fun plain(text: String): String = ADDRESS.replace(text, " ")

    /** What the sites can be searched with: the words in quotes, else the first sentence without names and advertising. "" = nothing to search. */
    fun query(text: String, names: List<String>): String {
        val own = names.flatMapTo(HashSet()) { Match.words(it) }
        fun words(s: String) = Match.words(s).filter { it !in own && it !in promo }
        QUOTED.find(text)?.let { m -> words(m.groupValues[1]).let { if (it.size >= 2) return it.take(8).joinToString(" ") } }
        for (part in plain(text).split(*PARTS)) words(part).let { if (it.size >= 2) return it.take(6).joinToString(" ") }
        return ""
    }
}

/** «العمل كامل»: which work of the library, or which whole video of a site, a clip is from. */
object ClipMatch {
    data class Target(
        val id: String, val title: String, val studio: String = "", val who: List<String> = emptyList(),
        /** yyyy-mm-dd, anything else doesn't count. */ val date: String = "",
        val hash: Long? = null, val sec: Int = 0,
    )
    fun target(w: Work, hash: Long? = null) = Target(w.key, w.t, w.s, w.who, w.d, hash, w.minutes * 60)
    /** [who]: those proven to be in it. */
    fun target(h: SiteHit, who: List<String>) = Target(h.page, h.title, who = who, sec = h.durSec)

    /** [sure]: opens and plays. Else [near]: he chooses, three at most, maybe none. */
    data class Verdict(val sure: String? = null, val near: List<String> = emptyList())

    /**
     * «Sure» needs two proofs: one of its performers, and a whole title of three words in a row, or of two words with another proof, or the
     * same picture with another proof; the numbers (which part) must agree. Two that are sure = none is.
     */
    fun judge(c: ClipFacts, targets: List<Target>, names: List<String>): Verdict {
        val said = Said(c, names)
        val sure = ArrayList<String>()
        val close = ArrayList<Pair<String, Double>>()
        for (t in targets) {
            if (t.sec > 0 && c.dur > 0 && t.sec < c.dur) continue
            val (yes, score) = weigh(said, c, t)
            if (yes) sure += t.id
            if (score > 0) close += t.id to score + (if (yes) 10 else 0)
        }
        if (sure.size == 1) return Verdict(sure[0])
        return Verdict(near = close.sortedByDescending { it.second }.take(3).map { it.first })
    }

    private class Said(c: ClipFacts, names: List<String>) {
        val own: Set<String> = names.flatMapTo(HashSet()) { Match.words(it) }
        val list = Match.words(ClipText.plain(c.text) + " " + ClipText.hashtags(c.text).joinToString(" "))
        val set = list.toSet()
        val glued = (Match.words(c.text) + Match.words(c.studio)).joinToString("")
        val numbers = HitRules.numbers(ClipText.plain(c.text))
        fun inARow(l: List<String>) = l.isNotEmpty() && list.size >= l.size && (0..list.size - l.size).any { list.subList(it, it + l.size) == l }
    }

    private fun weigh(said: Said, c: ClipFacts, t: Target): Pair<Boolean, Double> {
        val hers = c.who.any { it in t.who }
        if (!hers && c.who.isNotEmpty() && t.who.isNotEmpty()) return false to 0.0
        val title = Match.words(Match.cleanTitle(t.title)).filter { w -> w !in said.own && !w.all { it.isDigit() } }
        val words = title.toSet()
        val shared = words.count { it in said.set }
        val glued = Match.words(t.studio).joinToString("")
        val studio = glued.length >= 4 && glued in said.glued
        val apart = ClipPicture.distance(c.hash, t.hash)
        val picture = apart != null && apart <= 4
        val near = days(c.ts, t.date)?.let { abs(it) <= 45 } ?: false
        if (shared == 0 && !studio && !picture) return false to 0.0
        val row = said.inARow(title)
        val all = shared == words.size
        val numbers = said.numbers == HitRules.numbers(t.title)
        val sure = hers && ((numbers && ((row && title.size >= 3) || (row && title.size == 2 && (studio || picture || near)) || (all && title.size >= 3 && studio))) ||
            (picture && (studio || shared >= 1 || near)))
        var s = if (title.isEmpty()) 0.0 else 2.0 * shared / words.size + 0.5 * minOf(3, shared)
        if (studio) s += 1.5
        if (picture) s += 3.0 else if (apart != null && apart <= 8) s += 1.5
        if (near) s += 0.75
        if (!hers) s -= 1.0
        return sure to (if (s >= 1) s else 0.0)
    }

    private val DAY = Regex("""\d{4}-\d{2}-\d{2}""")
    /** How many days after its release it was posted (negative = before); null when one of them is not known. */
    internal fun days(ts: Double, date: String): Int? {
        if (ts <= 0 || !DAY.matches(date)) return null
        val d = runCatching { LocalDate.parse(date) }.getOrNull() ?: return null
        return (Math.floorDiv(ts.toLong(), 86_400L) - d.toEpochDay()).toInt()
    }
}

/** What is never shown, the same for every source (his hidden clips and words live on the phone, which doesn't send those). */
object ClipGate {
    /** [ignored]: performers he said not to suggest. [focus]: the one whose clips he opened himself. */
    fun allows(c: ClipFacts, ignored: Set<String> = emptySet(), focus: String? = null): Boolean =
        !SiteGate.minor(c.text) && c.who.none { it != focus && it in ignored }
}

/** Where a clip of the feed came from. */
enum class ClipLane { ACCOUNTS, LIBRARY, GLIMPSE, MOMENT }

/** The sources take turns, each in its own order. */
object ClipMix {
    data class Card(val key: String, val lane: ClipLane, val who: List<String> = emptyList())
    private val share = mapOf(ClipLane.ACCOUNTS to 4.0, ClipLane.LIBRARY to 3.0, ClipLane.GLIMPSE to 3.0)
    /** The first moment comes after so many clips, then one after every so many. */
    const val FIRST_MOMENT = 5
    const val EVERY_MOMENT = 12

    /**
     * [before]: what is in the feed already (this goes on after it). No clip twice, no source three times in a row, nobody of the last
     * two clips, as long as there is something else.
     */
    fun order(lanes: Map<ClipLane, List<Card>>, before: List<Card> = emptyList()): List<Card> {
        val used = before.mapTo(HashSet()) { it.key }
        val out = ArrayList<Card>()
        val left = ClipLane.entries.associateWith { l -> lanes[l].orEmpty().filterTo(ArrayList()) { used.add(it.key) } }
        val took = HashMap<ClipLane, Double>()
        var hadMoment = before.any { it.lane == ClipLane.MOMENT }
        var since = if (hadMoment) before.size - 1 - before.indexOfLast { it.lane == ClipLane.MOMENT } else before.size
        fun last(n: Int): List<Card> = if (out.size >= n) out.takeLast(n) else before.takeLast(n - out.size) + out
        while (true) {
            val moments = left.getValue(ClipLane.MOMENT)
            if (moments.isNotEmpty() && since >= (if (hadMoment) EVERY_MOMENT else FIRST_MOMENT)) {
                out += moments.removeAt(0); since = 0; hadMoment = true
                continue
            }
            val two = last(2)
            val recent = two.flatMapTo(HashSet()) { it.who }
            val open = ClipLane.entries.filter { it != ClipLane.MOMENT && left.getValue(it).isNotEmpty() }.sortedBy { (took[it] ?: 0.0) / share.getValue(it) }
            if (open.isEmpty()) break
            val tired = if (two.size == 2 && two[0].lane == two[1].lane) two[0].lane else null
            val turns = if (open.size > 1) open.filter { it != tired } else open
            var lane = turns[0]
            var at = 0
            for (l in turns) {
                val i = left.getValue(l).take(8).indexOfFirst { c -> c.who.none { it in recent } }
                if (i >= 0) { lane = l; at = i; break }
            }
            out += left.getValue(lane).removeAt(at)
            took[lane] = (took[lane] ?: 0.0) + 1
            since++
        }
        // nothing else is left
        return if (out.isEmpty() && before.isEmpty()) left.getValue(ClipLane.MOMENT) else out
    }
}

/** «من لحظاتك»: twenty seconds around a moment he kept. */
object MomentClips {
    data class Cut(val item: String, val second: Int, val start: Int, val len: Int, val label: String) { val id: String get() = id(item, second) }
    const val SECONDS = 20
    private const val REST = 5 * 86_400.0
    fun id(item: String, second: Int) = "mom:$item@$second"

    /** FNV-1a over UTF-8, the phone's `SiteNews.mark`: both draw the same moments on the same day. */
    internal fun mark(s: String): UInt = s.toByteArray(Charsets.UTF_8).fold(2_166_136_261u) { h, x -> (h xor (x.toInt() and 255).toUInt()) * 16_777_619u }

    /** One moment of each video, those not met for longest first, the same order all day. [shown]: when each was met last (seconds); within five days none of that video comes back. */
    fun pick(all: Map<String, MomentItem>, shown: Map<String, Double>, now: Double, limit: Int = 12, allowed: (String) -> Boolean = { true }): List<Cut> {
        val day = (now / 86_400).toLong()
        fun met(item: String, s: Int) = shown[id(item, s)] ?: 0.0
        fun draw(item: String, s: Int): UInt = mark("$day|${id(item, s)}")
        val l = ArrayList<Pair<Cut, Double>>()
        for ((item, e) in all) {
            val secs = MomentRules.on(e)
            if (secs.isEmpty() || !allowed(item) || secs.any { now - met(item, it) < REST }) continue
            val s = secs.minWith(compareBy<Int> { met(item, it) }.thenBy { draw(item, it) }.thenBy { it })
            l += Cut(item, s, maxOf(0, s - 4), SECONDS, e.m[s.toString()]?.t.orEmpty()) to met(item, s)
        }
        return l.sortedWith(compareBy<Pair<Cut, Double>> { it.second }.thenBy { draw(it.first.item, it.first.second) }).take(limit).map { it.first }
    }
}

/**
 * His taste in clips and in whole videos teach each other a little, no sign counted twice: the order of the clips reads its own signs and
 * his ratings of works; the watch section reads the ratings and [clips]. Neither reads the mixed result.
 */
object OneTaste {
    /** How much a performer gains from the clips' own affinity (0…1.8, [ClipFeed.affinity]) and quick skips: at most ±0.2. */
    fun clips(affinity: Map<String, Double>): Map<String, Double> =
        affinity.mapValues { (_, v) -> if (v <= -1.99) -0.2 else (v * 0.1).coerceIn(-0.2, 0.2) }.filterValues { abs(it) >= 0.03 }

    /** Two signs about the same performer: the whole video opened from a clip and watched = one (the stronger); one for and one against add up. */
    fun joined(a: Double, b: Double): Double = if (a * b > 0) (if (abs(a) >= abs(b)) a else b) else a + b
    fun joined(a: Map<String, Double>, b: Map<String, Double>): Map<String, Double> = (a.keys + b.keys).associateWith { joined(a[it] ?: 0.0, b[it] ?: 0.0) }

    /** His ratings of her works, for the order of the clips: at most ±0.4. */
    fun works(works: List<Work>): Map<String, Double> {
        val sum = HashMap<String, Double>(); val n = HashMap<String, Int>()
        for (w in works) {
            val v = if (w.rated > 0) (w.rated - 3) / 2.0 else if (w.fav) 0.6 else continue
            for (id in w.who) { sum[id] = (sum[id] ?: 0.0) + v; n[id] = (n[id] ?: 0) + 1 }
        }
        return sum.mapValues { (id, v) -> (v / (n.getValue(id) + 2.0) * 0.8).coerceIn(-0.4, 0.4) }.filterValues { abs(it) >= 0.02 }
    }
}

/** The same clip from several accounts. */
object ClipDupes {
    data class Copy(val facts: ClipFacts, val video: String = "", val inLibrary: Boolean = false, val following: Boolean = false, val likes: Int = 0) {
        val stream get() = ".m3u8" in video.lowercase()
    }
    /** A small difference in pixels is none. */
    internal fun grade(h: Int): Int = when { h >= 1000 -> 4; h >= 700 -> 3; h >= 460 -> 2; h > 0 -> 1; else -> 0 }

    internal fun same(a: Copy, b: Copy): Boolean {
        if (a.video.isNotEmpty() && a.video == b.video) return true
        val d = ClipPicture.distance(a.facts.hash, b.facts.hash) ?: return false
        return if (a.facts.dur > 0 && b.facts.dur > 0) d <= 4 && abs(a.facts.dur - b.facts.dur) <= 1.5 else d <= 2
    }

    private val best = compareByDescending<Copy> { it.inLibrary }.thenByDescending { grade(it.facts.height) }.thenByDescending { it.following }
        .thenBy { it.stream }.thenByDescending { it.likes }

    /** Groups of the same video, the best copy first: a performer of the library, then the sharper, then one he follows, a file before a stream, more likes. */
    fun groups(l: List<Copy>): List<List<Copy>> {
        val out = ArrayList<ArrayList<Copy>>()
        for (c in l.sortedWith(best)) (out.firstOrNull { same(it[0], c) } ?: ArrayList<Copy>().also { out += it }) += c
        return out
    }
}

/** The shelf of a work's page: clips of its performers that name it (first), or were posted around its release (the nearest first). */
object ClipsAround {
    const val DAYS = 45
    fun shelf(work: ClipMatch.Target, clips: List<ClipFacts>, names: List<String>, limit: Int = 20): List<String> {
        class Near(val key: String, val named: Boolean, val far: Int)
        return clips.filter { c -> c.who.any { it in work.who } }.mapNotNull { c ->
            val named = ClipMatch.judge(c, listOf(work), names).sure == work.id
            val d = ClipMatch.days(c.ts, work.date)?.let { abs(it) }
            if (named || (d != null && d <= DAYS)) Near(c.key, named, d ?: 9999) else null
        }.sortedWith(compareByDescending<Near> { it.named }.thenBy { it.far }).take(limit).map { it.key }
    }
}

/** What he saved, in groups that make themselves. */
object ClipGroups {
    enum class By(val title: String) { WHO("الممثلة"), TAG("الوسم"), MOOD("المزاج") }
    /** [id] "" = the rest. */
    data class Group(val id: String, val keys: List<String>)
    class Mood(val id: String, val title: String, vararg val tags: String)
    val moods = listOf(
        Mood("calm", "هادي", "romantic", "massage", "solo", "shower", "lingerie"),
        Mood("wild", "حماسي", "rough", "bdsm", "group", "threesome", "anal", "squirt"),
        Mood("story", "قصة وأدوار", "story", "cosplay", "uniform", "office", "casting"),
        Mood("out", "برا البيت", "outdoor"),
    )
    fun moodTitle(id: String): String = moods.firstOrNull { it.id == id }?.title.orEmpty()
    /** The mood with most of its tags in it, the first of equals; null = not known. */
    fun mood(tags: List<String>): String? = moods.map { m -> m.id to tags.count { it in m.tags } }.filter { it.second > 0 }.maxByOrNull { it.second }?.first

    /**
     * The largest first; what has no group (or one smaller than [least]) goes to the last one with an empty id. Each in the order of [l].
     * What he put in a folder himself ([filed]) stays out: his folders come before these, as they are.
     */
    fun make(l: List<ClipFacts>, by: By, filed: Set<String> = emptySet(), names: List<String> = emptyList(), least: Int = 2): List<Group> {
        val keys = LinkedHashMap<String, ArrayList<String>>()
        val free = l.filter { it.key !in filed }
        for (c in free) {
            val mine = when (by) {
                By.WHO -> c.who.take(1)
                By.TAG -> ClipText.known(c, names)
                By.MOOD -> listOfNotNull(mood(ClipText.known(c, names)))
            }
            for (id in mine) keys.getOrPut(id) { ArrayList() } += c.key
        }
        val need = if (by == By.TAG) least else 1
        val shown = keys.filterValues { it.size >= need }.map { Group(it.key, it.value) }.sortedByDescending { it.keys.size }
        val placed = shown.flatMapTo(HashSet()) { it.keys }
        val rest = free.map { it.key }.filter { it !in placed }
        return shown + (if (rest.isEmpty()) emptyList() else listOf(Group("", rest)))
    }
}

/** «خلاصة الأسبوع» */
object ClipDigest {
    const val MAX_SECONDS = 300.0
    const val LONGEST = 120.0
    const val LEAST = 3
    /** The name of this week's digest (the date of its Friday), on Friday and Saturday only. */
    fun week(now: LocalDateTime): String? = when (now.dayOfWeek) {
        DayOfWeek.FRIDAY -> now.toLocalDate().toString()
        DayOfWeek.SATURDAY -> now.toLocalDate().minusDays(1).toString()
        else -> null
    }
    class Item(val facts: ClipFacts, val score: Double)
    /** A clip of unknown length counts as half a minute. */
    fun length(c: ClipFacts): Double = if (c.dur > 0) c.dur else 30.0

    /** The best clips of [hers] of the last seven days he has not seen, five minutes at most: two of each, a third if there is time. Fewer than three = no digest. */
    fun pick(l: List<Item>, hers: Set<String>, seen: Set<String>, now: Double): List<String> {
        val fresh = l.filter { i ->
            val f = i.facts
            f.ts > now - 7 * 86_400 && f.ts <= now + 3600 && f.key !in seen && f.who.any { it in hers } && length(f) <= LONGEST
        }.sortedByDescending { it.score }.map { it.facts }
        val out = ArrayList<ClipFacts>()
        val per = HashMap<String, Int>()
        val used = HashSet<String>()
        var total = 0.0
        for (round in 2..3) for (f in fresh) {
            if (f.key in used || total + length(f) > MAX_SECONDS || f.who.any { (per[it] ?: 0) >= round }) continue
            out += f; used += f.key; total += length(f)
            for (w in f.who) per[w] = (per[w] ?: 0) + 1
        }
        if (out.size < LEAST) return emptyList()
        return ClipMix.order(mapOf(ClipLane.ACCOUNTS to out.map { ClipMix.Card(it.key, ClipLane.ACCOUNTS, it.who) })).map { it.key }
    }
}

/** «جلسة»: clips of one performer, tag or studio that go on by themselves. */
data class ClipFocus(/** `pf`, `tg`, `st` as on the phone. */ val kind: String, val value: String, val title: String) {
    fun fits(c: ClipFacts, names: List<String> = emptyList()): Boolean = fits(c, kind, value, names)

    companion object {
        fun fits(c: ClipFacts, kind: String, value: String, names: List<String> = emptyList()): Boolean = when (kind) {
            "pf" -> value in c.who
            "tg" -> norm(value.removePrefix("#")).let { v -> (c.tags + ClipText.hashtags(c.text)).any { norm(it) == v } || v in ClipText.known(c, names) }
            "st" -> norm(c.studio) == norm(value)
            else -> true
        }
        /** How long a clip stays before the next one comes by itself: to its end, a short one again until ten seconds are full, a long one a minute and a half. */
        fun stay(dur: Double): Double = if (!dur.isFinite() || dur <= 0) 90.0 else if (dur < 10) dur * ceil(10 / dur) else minOf(90.0, dur)
    }
}
