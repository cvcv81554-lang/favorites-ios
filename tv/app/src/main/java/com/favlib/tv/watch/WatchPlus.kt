package com.favlib.tv.watch

import com.favlib.tv.data.Work
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.RescueRules
import com.favlib.tv.sites.SiteFact
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SourceChoice
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.roundToInt

// The rules of «على قد وقتك», the question after a quick exit, «كمّلها لي», a better copy and «أعمالها بالترتيب» (docs/PLAN-V5.md, part S).
// Pure; FavCore/WatchPlus.swift is the same with the same tests (WatchPlusTest): change both.

// ── «على قد وقتك» ───────────────────────────────────────────────────────────

/** Works that end near the time he has: what plays now first, then the nearest to his taste. */
object SessionPlan {
    val CHOICES = listOf(20, 40, 60, 90)
    const val MOST = 8
    private const val POOL = 60
    private const val PER_HER = 2

    /** [score] 0…1. */
    class Item(val id: String, val minutes: Int, val score: Double, val ready: Boolean, val who: List<String> = emptyList()) {
        internal val worth = (score.coerceIn(0.0, 1.0) * 1000).roundToInt() + if (ready) 2000 else 0
    }

    /** The ids in playing order. [without]: the session before («غيّرها»). Never more than a tenth over the time. */
    fun build(items: List<Item>, target: Int, without: Set<String> = emptySet()): List<String> {
        val out = pick(items.filter { it.id !in without }, target)
        return if (out.isEmpty() && without.isNotEmpty()) pick(items, target) else out
    }

    private class Sum(val value: Int, val picks: List<Int>)

    private fun pick(items: List<Item>, target: Int): List<String> {
        val top = target + target / 10
        val ids = HashSet<String>()
        val hers = HashMap<String, Int>()
        val l = ArrayList<Item>()
        for (x in items.filter { it.minutes in 3..top }.sortedWith(compareByDescending<Item> { it.worth }.thenBy { it.id })) {
            if (l.size >= POOL) break
            val her = x.who.firstOrNull().orEmpty()
            if (her.isNotEmpty() && (hers[her] ?: 0) >= PER_HER) continue
            if (!ids.add(x.id)) continue
            hers[her] = (hers[her] ?: 0) + 1
            l += x
        }
        // the best set for every sum of minutes
        val best = arrayOfNulls<Sum>(top + 1)
        best[0] = Sum(0, emptyList())
        l.forEachIndexed { i, x ->
            for (t in top downTo x.minutes) {
                val was = best[t - x.minutes]?.takeIf { it.picks.size < MOST } ?: continue
                val v = was.value + x.minutes * x.worth
                if (v > (best[t]?.value ?: -1)) best[t] = Sum(v, was.picks + i)
            }
        }
        val t = (1..top).filter { best[it] != null }.maxByOrNull { best[it]!!.value - abs(it - target) * 6000 } ?: return emptyList()
        return best[t]!!.picks.map { l[it].id }
    }
}

// ── the small questions ─────────────────────────────────────────────────────

/** One budget for every question of the app: one in a visit, three in a day, whatever they ask. */
@Serializable
data class AskBudget(/** When the last ones were. */ val times: List<Long> = emptyList(), /** The visit that had one. */ val visit: Long = 0) {
    private fun recent(now: Long) = times.filter { it <= now && now - it < DAY }
    fun free(now: Long, visit: Long) = visit != this.visit && recent(now).size < PER_DAY
    /** null = don't ask. */
    fun take(now: Long, visit: Long): AskBudget? = if (free(now, visit)) AskBudget(recent(now) + now, visit) else null
    companion object { const val PER_DAY = 3; private const val DAY = 86_400_000L }
}

/** «ليش طلعت؟»: a video closed within two minutes at its start. Once for a video; five times ignored in a row = never again. */
@Serializable
data class QuickExit(val asked: Map<String, Long> = emptyMap(), val ignored: Int = 0) {
    enum class Answer(val title: String) { QUALITY("الجودة"), TASTE("مو ذوقي"), LATER("بعدين") }
    val off: Boolean get() = ignored >= LIMIT
    fun may(key: String) = key.isNotEmpty() && !off && key !in asked
    fun ask(key: String, now: Long): QuickExit {
        val m = asked + (key to now)
        return copy(asked = if (m.size <= KEEP) m else m.entries.sortedWith(compareByDescending<Map.Entry<String, Long>> { it.value }.thenBy { it.key }).take(KEEP).associate { it.key to it.value })
    }
    fun answered() = copy(ignored = 0)
    fun dismissed() = copy(ignored = ignored + 1)

    companion object {
        const val LIMIT = 5
        const val KEEP = 500
        /** [open]: seconds the video was on the screen and playing. Under 5: opened by mistake, or it didn't play. */
        fun left(open: Double, pos: Double, len: Double) = open in 5.0..120.0 && len >= 300 && pos < len * 0.1
    }
}

// ── «كمّلها لي» ─────────────────────────────────────────────────────────────

object StaleRules {
    private const val DAY = 86_400_000L
    const val AFTER = 21 * DAY
    const val EVERY = 7 * DAY
    /** [updated] ms. */
    class Item(val key: String, val pos: Double, val len: Double, val done: Boolean, val updated: Long)
    /** Stopped in the middle and not touched for 21 days, the oldest first. Same condition as «كمّل»: past 20 seconds, more than a minute left. */
    fun stale(l: List<Item>, now: Long): List<String> =
        l.filter { !it.done && it.pos >= 20 && it.len - it.pos > 60 && it.updated > 0 && now - it.updated >= AFTER }.sortedWith(compareBy<Item> { it.updated }.thenBy { it.key }).map { it.key }
    /** One card a week. */
    fun due(last: Long, now: Long) = last <= 0 || last > now || now - last >= EVERY
}

// ── a better copy ───────────────────────────────────────────────────────────

/** When a better copy of a video was last looked for, and how often. */
@Serializable
data class UpgradeMark(val at: Long = 0, val tries: Int = 0)

object UpgradeRules {
    private const val DAY = 86_400_000L
    /** Every look asks all the sites: two a day, and the same video at growing distances (a week, two, a month, two). */
    const val PER_DAY = 2
    const val GOOD = 1080
    private val GAPS = longArrayOf(7, 14, 30, 60)
    /** «رجّع القديمة» stays for a day, «صار 1080» on the card for two weeks. */
    const val UNDO = DAY
    const val NOTE = 14 * DAY

    fun low(q: Int) = q in 1 until GOOD
    private fun due(m: UpgradeMark?, now: Long) = m == null || now - m.at >= GAPS[m.tries.coerceIn(1, GAPS.size) - 1] * DAY
    /** The next whose turn it is: never looked for first, then the oldest look. */
    fun next(pages: List<String>, marks: Map<String, UpgradeMark>, now: Long): String? {
        if (marks.values.count { it.at / DAY == now / DAY } >= PER_DAY) return null
        return pages.filter { due(marks[it], now) }.minByOrNull { marks[it]?.at ?: 0L }
    }

    private fun slack(sec: Int) = maxOf(2, sec / 200)

    /**
     * Surely the same video in 1080 or better. Stricter than [RescueRules.replacement]: the old one still plays, so only certainty replaces it.
     * [work]: the library work it is, if known, with the names in it: the copy must be that for certain ([HitRules.certain]).
     */
    fun better(have: SiteHit, hits: List<SiteHit>, work: Pair<Work, Collection<String>>? = null, hers: (SiteHit) -> Boolean, dead: (String) -> Boolean = { false }): List<SiteHit> {
        if (have.durSec < 120 || HitRules.mix(have.title)) return emptyList()
        val all = hits.flatMap { listOf(it.copy(others = emptyList())) + it.others }.distinctBy { it.page }
        val noise = HitRules.noise(all)
        val key = HitRules.Key(have, noise, false)
        val round = have.durSec % 60 == 0 || have.durSec % 60 == 30
        return all.filter { h ->
            val q = SourceChoice.quality(h)
            if (h.page == have.page || q < GOOD || q <= SourceChoice.quality(have) || dead(h.page)) return@filter false
            if (h.durSec <= 0 || abs(h.durSec - have.durSec) > slack(have.durSec) || HitRules.mix(h.title) || !hers(h)) return@filter false
            val k = HitRules.Key(h, noise, false)
            // a round length repeats in many videos: it takes more words
            if (!RescueRules.sameTitle(key, k) || (round && key.words.count { it in k.words } < 3)) return@filter false
            work == null || HitRules.certain(h, work.first, work.second)
        }.sortedWith(compareByDescending<SiteHit> { SourceChoice.quality(it) }.thenByDescending { it.score }.thenBy { it.page }).take(3)
    }

    /** What the copy's own page says: the badge of a card is not enough. */
    fun proven(have: SiteHit, f: SiteFact, hers: (List<String>) -> Boolean) =
        f.h >= GOOD && f.d >= 0 && (f.d == 0 || abs(f.d - have.durSec) <= slack(have.durSec)) && (f.cast.isEmpty() || hers(f.cast))
}

// ── «أعمالها بالترتيب» ──────────────────────────────────────────────────────

object Timeline {
    /** What works are ordered by: a year without a day is the end of its year, a month without one the end of its month, no date the very end. */
    fun order(day: String, year: String): String {
        val d = day.take(10)
        if (d.length == 10) return d
        if (d.length == 7) return "$d-99"
        val y = if (d.length == 4) d else year
        return if (y.length == 4 && y.all { it.isDigit() }) "$y-99" else "9999"
    }
    /** Her works that are out, from the first to the last. [today] yyyy-mm-dd. */
    fun line(works: List<Work>, pid: String, today: String): List<Work> =
        works.filter { w -> pid in w.who && (w.seen || !(w.upc || w.d > today || (w.d.isEmpty() && w.y > today.take(4)))) }
            .map { it to order(it.d, it.y) }.sortedWith(compareBy<Pair<Work, String>> { it.second }.thenBy { it.first.t }.thenBy { it.first.key }).map { it.first }
}

/** How far he is in the works of one performer. [k]: the last one he finished, [o] its [Timeline.order]; "" = from the first. */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class SeriesRun(val on: Boolean = true, val ts: Long = 0, @EncodeDefault(EncodeDefault.Mode.NEVER) val k: String = "", @EncodeDefault(EncodeDefault.Mode.NEVER) val o: String = "")

/** Shared with the phone (`runs` in tv/SYNC.md). */
object SeriesRules {
    const val MOST = 100
    private fun beats(a: SeriesRun, b: SeriesRun) = if (a.ts != b.ts) a.ts > b.ts else if (a.on != b.on) a.on else a.k > b.k

    /** Newest first. */
    fun running(m: Map<String, SeriesRun>): List<Pair<String, SeriesRun>> = m.entries.filter { it.value.on }.sortedWith(compareByDescending<Map.Entry<String, SeriesRun>> { it.value.ts }.thenBy { it.key }).map { it.key to it.value }
    /** Begins, or changes his place. [after]: the work before the one he plays, null = from the first. */
    fun start(m: Map<String, SeriesRun>, pid: String, after: Work?, now: Long) =
        cap(m + (pid to SeriesRun(true, maxOf(now, (m[pid]?.ts ?: 0) + 1), after?.key.orEmpty(), after?.let { Timeline.order(it.d, it.y) }.orEmpty())))
    fun stop(m: Map<String, SeriesRun>, pid: String, now: Long): Map<String, SeriesRun> {
        val r = m[pid]?.takeIf { it.on } ?: return m
        return m + (pid to r.copy(on = false, ts = maxOf(now, r.ts + 1)))
    }
    fun merge(a: Map<String, SeriesRun>, b: Map<String, SeriesRun>): Map<String, SeriesRun> {
        val out = LinkedHashMap(a)
        for ((k, r) in b) if (k.isNotEmpty() && r.ts > 0 && out[k]?.let { beats(r, it) } != false) out[k] = r
        return cap(out)
    }
    private fun cap(m: Map<String, SeriesRun>) = if (m.size <= MOST) m else
        m.entries.sortedWith(compareByDescending<Map.Entry<String, SeriesRun>> { it.value.ts }.thenBy { it.key }).take(MOST).associate { it.key to it.value }

    /** The place of the next work in [line] (its size = finished). [played]: when each was last watched; what he watched since he began moves it on. */
    fun next(line: List<Work>, r: SeriesRun, played: (Work) -> Long): Int {
        var i = 0
        if (r.k.isNotEmpty()) {
            val at = line.indexOfFirst { it.key == r.k }
            // gone from the library, or its key changed
            i = if (at >= 0) at + 1 else line.indexOfFirst { Timeline.order(it.d, it.y) > r.o }.let { if (it < 0) line.size else it }
        }
        while (i < line.size && played(line[i]) > r.ts) i++
        return i
    }
    /** He marked the next one «من زمان» (it has no time, [next] can't feel it): the last one it passes. null = the place stays. */
    fun passed(line: List<Work>, r: SeriesRun, marked: Set<String>, played: (Work) -> Long): Work? {
        val from = next(line, r, played)
        var i = from
        while (i < line.size && line[i].key in marked) i++
        return if (i > from) line[i - 1] else null
    }
}
