package com.favlib.tv.sites

import com.favlib.tv.player.started
import com.favlib.tv.data.EditLogic
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Moments
import com.favlib.tv.data.OldWatch
import com.favlib.tv.data.Performer
import com.favlib.tv.data.PlayRules
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.Work
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.TimeZone
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Watched site videos are works (docs/SITE-WORKS.md): what the marks and plays say, as [Work]s. Pure; the phone's
 * FavCore/SiteWorks.swift has the same rules and the same tests: change both.
 */
object SiteWorkRules {
    const val PREFIX = "site:"
    /** Older stamps are no times (marks from before v3 are numbered 1, 2, 3…). */
    private const val REAL = 1_577_836_800_000L

    fun page(key: String): String? = if (key.startsWith(PREFIX)) key.removePrefix(PREFIX) else null

    private fun <T : Stamped> newest(l: List<T>): T? { var out: T? = null; for (m in l) if (SiteMerge.wins(m, out)) out = m; return out }

    /**
     * When he watched it: null = he didn't, 0 = he did, nobody knows when. The newest mark decides, a play after it is stronger.
     * [old]: when he said «شفته من زمان» (0 = never): what was before it has no day.
     */
    fun watched(pages: Collection<String>, at: Long, d: SiteData, plays: Map<String, List<Long>>, old: Long = 0): Long? {
        val last = maxOf(at, pages.maxOfOrNull { plays[PREFIX + it]?.lastOrNull() ?: 0L } ?: 0L)
        val mark = newest(pages.mapNotNull { d.seen[it] })
        if (old > 0 && last <= old) return if (mark != null && !mark.on && mark.ts > old) null else 0
        if (mark?.on != true) return if (last > (mark?.ts ?: 0L)) last else null
        if (last > 0) return last
        return pages.mapNotNull { d.seen[it] }.filter { it.on && it.ts >= REAL }.minOfOrNull { it.ts } ?: 0L
    }
    fun rating(pages: Collection<String>, d: SiteData): RateMark? = newest(pages.mapNotNull { d.rated[it] })
    fun stars(page: String, d: SiteData): Double = rating(family(d, listOf(page)), d)?.takeIf { it.on }?.r ?: 0.0

    /** Every page known to be the same video. */
    fun family(d: SiteData, pages: Collection<String>): Set<String> {
        val out = LinkedHashSet(pages)
        var size = -1
        while (size != out.size) {
            size = out.size
            for ((p, m) in d.works) if (m.also.isNotEmpty() && (p in out || m.also.any { it in out })) { out += p; out += m.also }
        }
        return out
    }
    private fun home(d: SiteData, page: String, family: Set<String>): String =
        if (d.works[page]?.on == true) page else family.filter { d.works[it]?.on == true }.minOrNull() ?: page

    /** Writes the video's record or fills it in. [at]: when he watched it, 0 = unchanged. */
    fun setWork(d: SiteData, h: SiteHit, who: List<String>, at: Long, work: String?, now: Long): SiteData {
        val fam = family(d, listOf(h.page) + h.others.map { it.page })
        val p = home(d, h.page, fam)
        val old = d.works[p]
        if (h.title.isBlank() && old?.title.isNullOrBlank()) return d
        val own = p == h.page
        val o = old ?: WorkMark(true, 0)
        val m = o.copy(
            on = true,
            title = if (h.title.isNotBlank() && (own || o.title.isBlank())) h.title else o.title,
            site = if (own || o.site.isEmpty()) h.site.id else o.site,
            thumb = if (h.thumb.isNotEmpty() && (own || o.thumb.isEmpty())) h.thumb else o.thumb,
            dur = if (h.durSec > 0 && (own || o.dur == 0)) h.durSec else o.dur,
            who = who.ifEmpty { o.who }, also = (fam - p).sorted(), at = maxOf(o.at, at),
            wk = work ?: o.wk, wkAt = if (work != null && work != o.wk) 0 else o.wkAt,
        )
        return if (m == old) d else d.copy(works = d.works + (p to m.copy(ts = maxOf(now, m.ts + 1))))
    }

    /** 0 = takes the rating away. */
    fun rate(d: SiteData, page: String, stars: Double, now: Long): SiteData {
        val fam = family(d, listOf(page))
        if (stars <= 0 && rating(fam, d)?.on != true) return d
        val last = fam.mapNotNull { d.rated[it]?.ts }.maxOrNull() ?: 0L
        return d.copy(rated = d.rated + (home(d, page, fam) to RateMark(stars > 0, maxOf(now, last + 1), if (stars > 0) EditLogic.roundRating(stars) else 0.0)))
    }

    /** «شفته» / «ما شفته» on all its pages, those included that only have plays. */
    fun setWatched(d: SiteData, page: String, on: Boolean, at: Long, now: Long): SiteData {
        val fam = family(d, listOf(page))
        val p = home(d, page, fam)
        val stamp = maxOf(now, (fam.mapNotNull { d.seen[it]?.ts }.maxOrNull() ?: 0L) + 1, (d.works[p]?.at ?: 0L) + 1, (d.works[p]?.woAt ?: 0L) + 1)
        // a time only the mark knew moves to the record before the mark changes
        val works = d.works[p]?.let { m ->
            val was = watched(fam, m.at, d, emptyMap(), m.old) ?: 0L
            val new = if (on) maxOf(at, was, if (at > 0 && m.old > 0) m.woAt + 1 else 0) else was
            if (new > m.at) d.works + (p to m.copy(at = new, ts = maxOf(now, m.ts + 1))) else null
        } ?: d.works
        val flip = fam.filter { d.seen[it]?.on != on }
        return if (flip.isEmpty() && works === d.works) d else d.copy(works = works, seen = d.seen + flip.associateWith { SiteMark(on, stamp) })
    }

    /** «شفته من زمان» or in a year: seen without a day. The record must exist ([setWork]). */
    fun setOld(d: SiteData, page: String, wo: String, now: Long): SiteData {
        val fam = family(d, listOf(page))
        val p = home(d, page, fam)
        val m = d.works[p] ?: return d
        val c = OldWatch.clean(wo).ifEmpty { return d }
        val marks = fam.mapNotNull { d.seen[it]?.ts }
        val at = maxOf(now, (marks.maxOrNull() ?: 0L) + 1, maxOf(m.at, m.woAt) + 1)
        // an older app reads only the mark: a stamp that is no time says «nobody knows when»; not possible after another mark
        val stamp = if (marks.isEmpty()) 1L else at
        return d.copy(works = d.works + (p to m.copy(wo = c, woAt = at, ts = maxOf(now, m.ts + 1))),
            seen = d.seen + fam.filter { d.seen[it]?.on != true }.associateWith { SiteMark(true, stamp) })
    }

    /** Takes [setOld] back: [was] is the record before it. The other device has the newer stamp too, so this one is newer still. */
    fun undoOld(d: SiteData, page: String, was: WorkMark, now: Long): SiteData {
        val p = home(d, page, family(d, listOf(page)))
        val m = d.works[p] ?: return d
        if (m.woAt <= was.woAt) return d
        return d.copy(works = d.works + (p to m.copy(at = maxOf(m.at, was.at), wo = if (was.old > 0 && was.woAt >= was.at) was.wo else "", woAt = m.woAt + 1, ts = maxOf(now, m.ts + 1))))
    }

    /** [Rescue]: [page] took the place of [old]; the dead page stays one of its pages (his stars and plays are on it). */
    fun replace(d: SiteData, old: String, page: String, new: SavedMark, now: Long): SiteData {
        val fam = family(d, listOf(old))
        val was = home(d, old, fam)
        val m = d.works[was]?.takeIf { it.on } ?: return d
        if (was == page) return d
        val off = m.copy(on = false, ts = maxOf(now, m.ts + 1))
        val n = m.copy(title = new.title, site = new.site, thumb = new.thumb.ifEmpty { m.thumb }, dur = if (new.dur > 0) new.dur else m.dur,
            also = (fam - page).sorted(), ts = maxOf(off.ts, (d.works[page]?.ts ?: 0L) + 1))
        return d.copy(works = d.works + (was to off) + (page to n))
    }

    /** Merge of `works`: the newer entry, and what only the other one knew. */
    fun join(new: WorkMark, old: WorkMark, page: String): WorkMark {
        val said = if (old.woAt > new.woAt) old else new   // an older app sends the entry back without it
        val link = new.wk.isEmpty() || new.wk == old.wk
        return new.copy(title = new.title.ifEmpty { old.title }, site = new.site.ifEmpty { old.site }, thumb = new.thumb.ifEmpty { old.thumb },
            dur = if (new.dur > 0) new.dur else old.dur, who = new.who.ifEmpty { old.who }, at = maxOf(new.at, old.at),
            also = (new.also + old.also).distinct().filter { it != page }.sorted(),
            wk = if (link) old.wk else new.wk, wkAt = if (link) maxOf(new.wkAt, old.wkAt) else new.wkAt, wo = said.wo, woAt = said.woAt)
    }

    // ── what he watched before ──────────────────────────────────────────────────

    /** Records for what he watched and has none yet (and whose title is known somewhere), with the true times. A second run finds nothing. */
    fun harvest(d: SiteData, plays: Map<String, List<Long>>, history: Collection<WatchProgress>): SiteData {
        // a full store drops the oldest at once: finding it again and again helps nobody
        val room = SiteMerge.WORKS - d.works.size
        if (room <= 0) return SiteData()
        val known = HashSet<String>()
        for ((p, m) in d.works) { known += p; known += m.also }
        val at = LinkedHashMap<String, Long>()
        fun add(p: String, t: Long) { if (p !in known) at[p] = maxOf(at[p] ?: 0L, t) }
        for ((p, m) in d.seen) if (m.on) add(p, 0)
        for ((k, l) in plays) page(k)?.let { add(it, l.lastOrNull() ?: 0L) }
        val past = history.mapNotNull { h -> page(h.item.key)?.let { it to h } }.toMap()
        for ((p, h) in past) if (h.done || (h.len > 60 && h.pos >= h.len * 0.6)) add(p, (h.updated * 1000).toLong())
        val last = HashMap<String, SitePlayed>()
        for (p in d.played) if (p.page !in known) {
            if (p.dur > 60 && p.watched >= p.dur * 0.6) add(p.page, p.at)
            if ((last[p.page]?.at ?: -1L) < p.at) last[p.page] = p
        }
        val out = LinkedHashMap<String, WorkMark>()
        for ((p, t) in at) {
            val seen = d.seen[p]
            if (seen != null && !seen.on && seen.ts >= t) continue   // «ما شفته» after the last watch
            val v = d.saved[p]; val l = last[p]; val h = past[p]
            val title = listOf(v?.title, l?.title, h?.item?.title).firstOrNull { !it.isNullOrBlank() } ?: continue
            val ts = seen?.ts ?: 0L
            val day = if (t != 0L) t else if (ts >= REAL) ts else l?.at ?: h?.let { (it.updated * 1000).toLong() } ?: 0L
            out[p] = WorkMark(true, 1, title, listOf(v?.site, l?.site).firstOrNull { !it.isNullOrEmpty() } ?: Sites.byHost(Capture.host(p))?.id.orEmpty(),
                listOf(v?.thumb, h?.item?.poster).firstOrNull { !it.isNullOrEmpty() }.orEmpty(), listOf(v?.dur, l?.dur, h?.len?.toInt()).firstOrNull { (it ?: 0) > 0 } ?: 0,
                listOf(v?.who, l?.who, h?.item?.performerIds).firstOrNull { !it.isNullOrEmpty() }.orEmpty(), at = day)
        }
        return SiteData(works = if (out.size <= room) out else
            out.entries.sortedWith(compareByDescending<Map.Entry<String, WorkMark>> { it.value.at }.thenBy { it.key }).take(room).associate { it.key to it.value })
    }

    // ── from the store to works ─────────────────────────────────────────────────

    /** [linked]: library work → pages of its videos. */
    class Built(val works: List<Work> = emptyList(), val linked: Map<String, List<String>> = emptyMap())

    private class Video(var pages: List<String>, val page: String, val head: WorkMark, var who: List<String>, var at: Long, var thumb: String, var wk: String, val key: HitRules.Key?, var said: WorkMark)

    /** Names and titles matched once per library. */
    class Memo {
        internal var people: List<Performer>? = null
        internal var gate: SiteGate? = null
        internal val who = HashMap<String, List<String>?>()
        internal val tags = HashMap<String, List<String>>()
        internal val keys = HashMap<String, HitRules.Key?>()
    }
    private val unknown = SiteDef("", "", SiteKind.HTML, "")
    private fun hit(m: WorkMark, page: String, names: List<String> = emptyList()) = SiteHit(Sites.byId(m.site) ?: unknown, m.title, page, m.thumb, m.dur, names)

    fun build(d: SiteData, plays: Map<String, List<Long>>, lib: LibrarySnapshot, memo: Memo = Memo(), tz: TimeZone = TimeZone.getDefault()): Built {
        if (d.works.isEmpty()) return Built()
        if (memo.people !== lib.performers) { memo.people = lib.performers; memo.gate = SiteGate(lib.performers); memo.who.clear() }
        if (memo.who.size > 20_000) { memo.who.clear(); memo.tags.clear(); memo.keys.clear() }
        val byId = lib.performers.associateBy { it.id }
        val notHer = d.notHer.filterValues { it.on }.keys
        val videos = unite(records(d, memo).filter { v ->
            if (v.pages.any { d.hidden[it]?.on == true }) return@filter false
            v.who = who(v, byId, notHer, memo) ?: return@filter false
            true
        }, byId)
        val links = videos.mapNotNullTo(HashSet()) { it.wk.ifEmpty { null } }
        val there = lib.works.mapNotNullTo(HashSet()) { w -> w.key.takeIf { it in links } }
        val linked = HashMap<String, List<String>>()
        val out = ArrayList<Pair<Long, Work>>()
        for (v in videos) {
            if (v.wk in there) { linked[v.wk] = linked[v.wk].orEmpty() + v.pages; continue }
            val seen = watched(v.pages, v.at, d, plays, v.said.old)
            val stars = rating(v.pages, d)?.takeIf { it.on }?.r ?: 0.0
            val off = newest(v.pages.mapNotNull { d.seen[it] })?.on == false
            if (seen == null && (stars <= 0 || off)) continue
            val site = Sites.byId(v.head.site)?.name ?: Capture.host(v.page).removePrefix("www.")
            out += (seen?.takeIf { it > 0 } ?: v.head.ts) to Work(
                PREFIX + v.pages.first(), HitRules.display(v.head.title), p = v.thumb, du = if (v.head.dur > 0) maxOf(1, (v.head.dur + 30) / 60) else 0,
                r = stars.roundToInt(), seen = seen != null, wd = if (seen != null && seen > 0) EditLogic.day(seen, tz) else "", q = v.pages.any { d.saved[it]?.on == true },
                tg = memo.tags.getOrPut(v.head.title) { SiteTags.of(v.head.title, emptyList(), v.who.mapNotNull { byId[it]?.name }).map(SiteTags::query) },
                who = v.who, wo = if (seen != null) OldWatch.clean(v.said.wo) else "", page = v.page, pages = v.pages, site = site, stars = stars)
        }
        return Built(out.sortedWith(compareByDescending<Pair<Long, Work>> { it.first }.thenBy { it.second.key }).map { it.second }, linked)
    }

    /** Records that point at each other are one video: its key is the smallest page, the rest comes from the newest record. */
    private fun records(d: SiteData, memo: Memo): List<Video> {
        val parent = HashMap<String, String>()
        fun root(x: String): String { var r = x; while (true) { val p = parent[r] ?: break; if (p == r) break; r = p }; parent[x] = r; return r }
        for ((p, m) in d.works) for (a in m.also) { val x = root(p); val y = root(a); if (x != y) parent[maxOf(x, y)] = minOf(x, y) }
        val sets = HashMap<String, MutableSet<String>>()
        for ((p, m) in d.works) sets.getOrPut(root(p)) { LinkedHashSet() }.let { it += p; it += m.also }
        return sets.values.mapNotNull { s ->
            val on = s.mapNotNull { p -> d.works[p]?.takeIf { it.on && it.title.isNotBlank() }?.let { p to it } }.sortedWith(compareByDescending<Pair<String, WorkMark>> { it.second.ts }.thenBy { it.first })
            val (page, first) = on.firstOrNull() ?: return@mapNotNull null
            var head = first
            for ((_, m) in on.drop(1)) head = head.copy(thumb = head.thumb.ifEmpty { m.thumb }, dur = if (head.dur > 0) head.dur else m.dur, who = head.who.ifEmpty { m.who })
            val key = on.minOf { it.first }
            Video(listOf(key) + (s - key).sorted(), page, head, head.who, on.maxOf { it.second.at }, head.thumb, on.filter { it.second.wk.isNotEmpty() }.maxByOrNull { it.second.wkAt }?.second?.wk.orEmpty(),
                if (head.dur < 120) null else memo.keys.getOrPut(head.title + "|" + head.dur) { HitRules.Key(hit(head, page), emptySet(), false) }, on.maxByOrNull { it.second.woAt }!!.second)
        }.sortedBy { it.pages.first() }
    }

    /** His performers in it, null = not shown. Stricter than the phone: an id the TV's library of confirmed adults doesn't know hides the video. */
    private fun who(v: Video, byId: Map<String, Performer>, notHer: Set<String>, memo: Memo): List<String>? {
        if (v.who.any { it !in byId }) return null
        fun hers(id: String) = v.pages.none { "$id|$it" in notHer }
        val mine = v.who.filter(::hers)
        val named = memo.who.getOrPut(v.head.title + "|" + mine.joinToString(",")) { memo.gate!!.who(hit(v.head, v.page, mine.mapNotNull { byId[it]?.name })) } ?: return null
        return mine + named.filter { it !in mine && it in byId && hers(it) }
    }

    /** The same video on two sites, nobody said so: a performer in common, the same length, most of the words. */
    internal fun same(a: HitRules.Key, b: HitRules.Key, names: Set<String>): Boolean {
        val long = maxOf(a.h.durSec, b.h.durSec)
        if (abs(a.h.durSec - b.h.durSec) > maxOf(2, long / 100) || a.numbers != b.numbers) return false
        val p = a.words - names; val q = b.words - names
        val least = minOf(p.size, q.size)
        return least >= 1 && (p == q || (least >= 2 && p.count { it in q } * 10 >= least * 7))
    }
    private fun unite(l: List<Video>, byId: Map<String, Performer>): List<Video> {
        val gone = HashSet<Int>()
        val by = java.util.TreeMap<String, MutableList<Int>>()
        l.forEachIndexed { n, v -> if (v.key != null) for (id in v.who) by.getOrPut(id) { ArrayList() }.add(n) }
        for ((id, ns) in by) {
            if (ns.size < 2) continue
            val p = byId[id]
            val names = (listOf(p?.name.orEmpty()) + p?.aliases.orEmpty().split(',')).flatMapTo(HashSet()) { Match.words(it) }
            val s = ns.sortedWith(compareBy<Int> { l[it].head.dur }.thenBy { it })
            for ((k, a) in s.withIndex()) {
                if (a in gone) continue
                for (b in s.subList(k + 1, s.size)) {
                    if (l[b].head.dur - l[a].head.dur > maxOf(2, l[b].head.dur / 100)) break
                    if (b in gone || !same(l[a].key!!, l[b].key!!, names)) continue
                    val keep = l[minOf(a, b)]; val drop = l[maxOf(a, b)]
                    keep.pages += drop.pages; keep.at = maxOf(keep.at, drop.at); keep.who = (keep.who + drop.who).distinct()
                    if (drop.said.woAt > keep.said.woAt) keep.said = drop.said
                    keep.thumb = keep.thumb.ifEmpty { drop.thumb }; keep.wk = keep.wk.ifEmpty { drop.wk }
                    gone += maxOf(a, b)
                    if (maxOf(a, b) == a) break
                }
            }
        }
        return l.filterIndexed { n, _ -> n !in gone }
    }
}

/**
 * The library of the works screens: the phone's works and, behind them, what he watched on sites ([Work.page]). Everything that searches,
 * matches, suggests or syncs reads `Graph.library.snapshot` and never meets these.
 */
object SiteWorks {
    private val _full = MutableStateFlow(LibrarySnapshot())
    val full: StateFlow<LibrarySnapshot> = _full
    @Volatile private var built = SiteWorkRules.Built()
    @Volatile private var byPage: Map<String, Work> = emptyMap()
    private val memo = SiteWorkRules.Memo()

    fun work(key: String): Work? = SiteWorkRules.page(key)?.let { byPage[it] }
    fun linked(workKey: String): List<String> = built.linked[workKey].orEmpty()

    fun start(scope: CoroutineScope) {
        // a new library shows at once with the site works as they were
        scope.launch(Dispatchers.Default) { Graph.library.snapshot.collect { publish(it) } }
        scope.launch(Dispatchers.Default) {
            // the history changes every few seconds of a video: only what he finished counts here
            val done = Graph.watch.history.map { h -> h.values.count { it.done && it.item.key.startsWith(SiteWorkRules.PREFIX) } }.distinctUntilChanged()
            combine(Graph.library.snapshot, SiteMarks.state, Moments.plays, done) { _, _, plays, _ -> plays }.collectLatest { plays ->
                delay(120)
                val d = SiteMarks.data
                val old = SiteWorkRules.harvest(d, plays, Graph.watch.history.value.values)
                if (old.works.isNotEmpty()) { SiteMarks.adopt(old); return@collectLatest }   // the marks changed: comes back here
                val lib = Graph.library.snapshot.value
                val b = SiteWorkRules.build(d, plays, lib, memo)
                if (b.works == built.works && b.linked == built.linked) return@collectLatest
                built = b
                byPage = HashMap<String, Work>().apply { for (w in b.works) for (p in w.pages) put(p, w) }
                publish(Graph.library.snapshot.value)
            }
        }
    }
    /** Her videos leave together with her, before the next build. */
    @Synchronized private fun publish(lib: LibrarySnapshot) {
        val ids = lib.performers.mapTo(HashSet()) { it.id }
        val mine = built.works.filter { w -> w.who.all { it in ids } }
        _full.value = if (mine.isEmpty()) lib else lib.copy(works = lib.works + mine)
    }

    /** The video as the players and «مثل هذا» know it. */
    fun hit(w: Work): SiteHit? {
        val def = SiteMarks.data.works[w.page]?.let { Sites.byId(it.site) } ?: Sites.byHost(Capture.host(w.page)) ?: return null
        return SiteHit(def, w.t, w.page, w.p, w.du * 60, w.who.mapNotNull { Graph.library.performer(it)?.name })
    }
    /** Before it is opened: the player finds its picture and performers. */
    fun offer(w: Work) { if (SitePlay.hit(w.page) == null) hit(w)?.let { SitePlay.note(listOf(it)) }; if (w.who.isNotEmpty()) SitePlay.setWho(w.page, w.who) }

    /** «للمشاهدة» of a site work: kept, or off on every page of it. */
    fun queue(w: Work) {
        if (w.q) { val d = SiteMarks.data; for (p in w.pages) if (d.saved[p]?.on == true) hit(w.copy(page = p))?.let { SiteMarks.toggleSaved(it, w.who) } }
        else hit(w)?.let { SiteMarks.toggleSaved(it, w.who) }
    }

    private fun hitOf(page: String, title: String, sec: Int): SiteHit? {
        val h = SitePlay.hit(page) ?: SiteHit(SiteMarks.data.works[page]?.let { Sites.byId(it.site) } ?: Sites.byHost(Capture.host(page)) ?: return null, title, page, durSec = sec)
        return if (h.durSec > 0) h else h.copy(durSec = sec)
    }
    /** The library work a video surely is as a whole, if known: it gets «شفته» and stars by itself. */
    private fun workOf(h: SiteHit): String? = h.work?.takeIf { k ->
        h.sure && Graph.library.work(k)?.let { w -> HitRules.certain(h, w, w.who.mapNotNull { Graph.library.performer(it)?.name }) } == true
    }

    /** Really watched in the player (60 %, or its end). Called again and again while it plays: one watch in six hours is one. */
    fun watched(page: String, title: String, sec: Int, now: Long = System.currentTimeMillis()) {
        com.favlib.tv.data.Tonight.started("site:$page", SitePlay.hit(page)?.work)
        val d = SiteMarks.data
        if (d.seen[page]?.on == true && (d.works[page]?.at ?: 0L) > now - PlayRules.GAP) return
        val h = hitOf(page, title, sec)
        if (h == null) { SiteMarks.seen(page); return }
        val wk = workOf(h)
        SiteMarks.setSeen(h, true, who(page), wk)
        if (wk != null && Graph.library.work(wk)?.let { !it.seen || it.isOldWatch } == true) Graph.library.setWorkSeen(wk, true)
    }
    /** His stars for a video, also right after it. A library work gets them itself. */
    fun rate(page: String, title: String, stars: Double) {
        val h = hitOf(page, title, 0) ?: return
        val wk = workOf(h) ?: SiteMarks.data.works[page]?.wk?.takeIf { Graph.library.work(it) != null }
        if (wk != null) Graph.library.rateWork(wk, stars.roundToInt()) else SiteMarks.rate(h, who(page), stars)
    }
    fun stars(page: String): Double = SiteMarks.data.works[page]?.wk?.let { Graph.library.work(it)?.r?.toDouble() } ?: SiteWorkRules.stars(page, SiteMarks.data)

    private fun who(page: String): List<String> {
        val d = SiteMarks.data
        return SitePlay.who(page).ifEmpty { d.works[page]?.who.orEmpty() }.ifEmpty { d.saved[page]?.who.orEmpty() }.ifEmpty { d.played.lastOrNull { it.page == page }?.who.orEmpty() }
    }
}
