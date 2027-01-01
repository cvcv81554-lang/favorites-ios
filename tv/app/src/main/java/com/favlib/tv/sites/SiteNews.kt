package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.sites.SiteFeed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import java.time.LocalDate

/**
 * «نزل جديد في المواقع»: each favourite is looked up about once a day (her main names, a dozen sites) while the watch section is
 * open. New is a work its own studio released in the last [RECENT] days, the first time a whole copy of it is met on a site; an old
 * work uploaded today is not ([Item.fresh] = false, a row of its own, no alert). On this TV only.
 */
object SiteNews {
    @Serializable
    data class Item(val hit: KeptHit, val fresh: Boolean, /** Key of the followed channel it came from ([Follow]), "" = a favourite's. */ val from: String = "",
                    /** The library work it is and the day its studio released it, "" = not known. */ val work: String = "", val orig: String = "")
    @Serializable
    data class State(val items: List<Item> = emptyList(), /** performer → last look */ val at: Map<String, Long> = emptyMap(),
                     /** performer → hashes of the pages already met */ val known: Map<String, Set<Int>> = emptyMap(),
                     /** performer → last full preparation ([SitePrep]) */ val prep: Map<String, Long> = emptyMap(),
                     /** library work → the whole copy found of it */ val found: Map<String, KeptHit> = emptyMap(),
                     /** library work → last search for it */ val tried: Map<String, Long> = emptyMap(),
                     /** new work → when it was first met on a site: told once, whatever site has it next */ val told: Map<String, Long> = emptyMap())

    private const val DAY = 22 * 3600_000L
    /** Days since the studio released it. */
    const val RECENT = 60L
    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_news.json")
        file = f
        if (f.isFile) runCatching { _state.value = honest(json.decodeFromString(State.serializer(), f.readText())) }
    }

    /** Kept before the studio's date was asked for: a new upload, nothing says it is a new work. */
    private fun honest(s: State) = s.copy(items = s.items.map { if (it.fresh && it.orig.isEmpty()) it.copy(fresh = false) else it })

    /** The day the studio released [w], when it is a whole date in the last [RECENT] days. A year alone is no date. */
    internal fun released(date: String, today: LocalDate): String? {
        if (date.length != 10) return null
        val d = runCatching { LocalDate.parse(date) }.getOrNull() ?: return null
        return date.takeIf { !d.isAfter(today) && !d.isBefore(today.minusDays(RECENT)) }
    }
    private fun new(w: Work?, h: SiteHit, today: LocalDate): String? =
        w?.takeIf { !it.seen && !it.upc && HitRules.full(h.durSec, it.minutes * 60) }?.let { released(it.d, today) }

    /**
     * One look at one performer's results. The ones that are a new work of hers ([works], by key) are news, once for each work; of the
     * rest, what was not there before goes to the row of old works (her first look only fills it a little).
     */
    internal fun step(s: State, pid: String, hits: List<SiteHit>, now: Long, full: Boolean = false, works: Map<String, Work> = emptyMap(), today: LocalDate = LocalDate.now()): State {
        val old = s.known[pid].orEmpty()
        val good = hits.filter { it.sure && it.durSec >= HitRules.FULL_SEC && !HitRules.mix(it.title) && SourceChoice.quality(it).let { q -> q == 0 || q >= 720 } }
        // the first full search meets everything the quick looks never reached: not news
        val first = pid !in s.known || (full && pid !in s.prep)
        val news = good.mapNotNull { h -> new(works[h.work], h, today)?.let { Item(h.keep(listOf(pid)).copy(at = now), true, "", h.work.orEmpty(), it) } }
        val isNew = news.mapTo(HashSet()) { it.hit.page }
        val add = news.filter { it.work !in s.told }.distinctBy { it.work } + good.filter { it.page !in isNew }.let { l -> if (first) l.take(2) else l.filter { h -> (listOf(h) + h.others).none { it.page.hashCode() in old } }.take(4) }
            .map { Item(it.keep(listOf(pid)).copy(at = now), false, "", it.work.orEmpty(), works[it.work]?.d.orEmpty()) }
        return s.copy(items = join(add, s.items, now), told = told(s, add, now), at = s.at + (pid to now), known = s.known + (pid to met(old, hits)))
    }

    private fun met(old: Set<Int>, hits: List<SiteHit>) = (old + hits.flatMap { listOf(it) + it.others }.map { it.page.hashCode() }).let { if (it.size > 1500) it.drop(it.size - 1500).toSet() else it }
    private fun join(add: List<Item>, had: List<Item>, now: Long): List<Item> {
        val all = (add + had.filter { now - it.hit.at < (if (it.fresh) 21 else 3) * 24 * 3600_000L }).distinctBy { it.hit.page }
            .sortedWith(compareByDescending<Item> { it.fresh }.thenByDescending { if (it.fresh) it.orig else "" })
        val (chan, favs) = all.partition { it.from.isNotEmpty() }
        return favs.take(60) + chan.take(60)
    }

    private fun told(s: State, add: List<Item>, now: Long) = s.told.filterValues { now - it < 200 * 24 * 3600_000L } + add.filter { it.fresh }.associate { it.work to now }

    /**
     * One look at a followed channel: what was not there before goes to its row, the first look only shows its three newest. [who] = the
     * library performers in a video, null = not allowed ([SiteGate]). [find]: the library work a video is. Only a new work of its studio is
     * news (an alert); one known to be old doesn't go to the row at all.
     */
    internal fun channelStep(s: State, key: String, hits: List<SiteHit>, now: Long, find: (SiteHit, List<String>) -> Work? = { _, _ -> null }, today: LocalDate = LocalDate.now(), who: (SiteHit) -> List<String>?): State {
        val k = "c:$key"
        val old = s.known[k].orEmpty()
        val first = k !in s.known
        val good = hits.filter { it.durSec == 0 || it.durSec >= 300 }.filterNot { HitRules.mix(it.title) }.mapNotNull { h -> who(h)?.let { h to it } }
        val add = (if (first) good.take(3) else good.filter { it.first.page.hashCode() !in old }.take(8)).mapNotNull { (h, w) ->
            val k = find(h, w)
            val day = new(k, h, today)
            if (k != null && k.d.length == 10 && released(k.d, today) == null) null
            else Item(h.keep(w).copy(at = now), day != null && k!!.key !in s.told, key, k?.key.orEmpty(), day.orEmpty())
        }
        return s.copy(items = join(add, s.items, now), told = told(s, add, now), at = s.at + (k to now), known = s.known + (k to met(old, hits)))
    }

    /** A channel he no longer follows: its videos leave the row. */
    internal fun forget(s: State, follows: Set<String>): State {
        fun gone(k: String) = k.startsWith("c:") && k.removePrefix("c:") !in follows
        return s.copy(items = s.items.filter { it.from.isEmpty() || it.from in follows }, at = s.at.filterKeys { !gone(it) }, known = s.known.filterKeys { !gone(it) })
    }

    /** «شف الجديد الحين»: every followed channel, whenever it was looked at. */
    suspend fun checkAll() {
        val keys = SiteMarks.state.value.follows.map { "c:" + it.key }
        save(_state.value.let { it.copy(at = it.at - keys.toSet()) })
        channels(keys.size)
    }

    /** The followed channels whose turn has come, longest ago first. [max] looks, one at a time. false = none was due. */
    internal suspend fun channels(max: Int = 1): Boolean {
        val follows = SiteMarks.state.value.follows
        val keys = follows.mapTo(HashSet()) { it.key }
        if (_state.value.items.any { it.from.isNotEmpty() && it.from !in keys }) save(forget(_state.value, keys))
        val now = System.currentTimeMillis()
        val due = follows.filter { it.site in Sites.enabled.value && now - (_state.value.at["c:" + it.key] ?: 0) > DAY }.sortedBy { _state.value.at["c:" + it.key] ?: 0 }.take(max)
        if (due.isEmpty()) return false
        val lib = com.favlib.tv.data.Graph.library.snapshot.value
        val gate = withContext(Dispatchers.Default) { SiteGate(lib.performers) }
        val books = HashMap<String, HitRules.Works>()
        fun find(h: SiteHit, who: List<String>): Work? = who.firstNotNullOfOrNull { id ->
            books.getOrPut(id) { HitRules.Works(lib.works.filter { id in it.who }, lib.performers.filter { it.id == id }.map { it.name }) }.find(h)
        }
        for (f in due) {
            val got = Sites.byId(f.site)?.let { Sites.channelLimited(it, f.page) }
            val t = System.currentTimeMillis()
            save(if (got == null || got.first.isEmpty()) _state.value.let { it.copy(at = it.at + ("c:" + f.key to t - DAY + 3 * 3600_000L)) }
                else withContext(Dispatchers.Default) { channelStep(_state.value, f.key, got.first, t, ::find) { gate.who(it) } })
        }
        return true
    }

    /** Looks up those whose turn has come, longest ago first, one at a time. Cancelled when the screen goes. */
    suspend fun run(favs: List<Performer>) {
        if (Sites.enabled.value.isEmpty()) return
        channels(6)
        val now = System.currentTimeMillis()
        val due = favs.filter { now - (_state.value.at[it.id] ?: 0) > DAY }.sortedBy { _state.value.at[it.id] ?: 0 }.take(12)
        for (p in due) {
            val hits = try { SiteFeed.forPerformer(p.name, limit = Int.MAX_VALUE, aliases = p.aliases, first = true) }
                catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
            val t = System.currentTimeMillis()
            // nothing at all: the network was down or she has nothing; asked again in two hours
            save(if (hits.isEmpty()) _state.value.let { it.copy(at = it.at + (p.id to t - DAY + 2 * 3600_000L)) } else step(_state.value, p.id, hits, t, works = worksOf(p.id)))
        }
    }

    private fun worksOf(pid: String) = com.favlib.tv.data.Graph.library.snapshot.value.works.filter { pid in it.who }.associateBy { it.key }

    /** New uploads nobody could name by their title: their pictures are asked about first ([Recognize.idle]). */
    internal fun unnamed(): List<KeptHit> = _state.value.items.filter { it.work.isEmpty() && it.hit.who.isNotEmpty() && it.hit.dur >= HitRules.FULL_SEC }.map { it.hit }

    /** StashDB knows a video of the rows by its pictures: [scene] and the day it was released. */
    internal suspend fun recognised(page: String, scene: String, title: String, date: String, sec: Int) = save(named(_state.value, page, scene, title, date, sec,
        com.favlib.tv.data.Graph.library.snapshot.value.works.firstOrNull { SceneCredits.sceneId(it.u) == scene.lowercase() }, System.currentTimeMillis(), LocalDate.now()))
    internal fun named(s: State, page: String, scene: String, title: String, date: String, sec: Int, w: Work?, now: Long, today: LocalDate): State {
        val i = s.items.firstOrNull { it.hit.page == page && it.work.isEmpty() } ?: return s
        val key = w?.key ?: "stash:$scene"
        val fresh = w?.seen != true && HitRules.full(i.hit.dur, if (sec > 0) sec else (w?.minutes ?: 0) * 60) && released(date, today) != null && key !in s.told
        val x = i.copy(hit = if (w == null && title.isNotBlank()) i.hit.copy(title = title, at = now) else i.hit.copy(at = now), fresh = fresh, work = key, orig = date)
        return s.copy(items = join(listOf(x), s.items, now), told = told(s, listOf(x), now))
    }

    internal suspend fun prepared(pid: String, hits: List<SiteHit>) {
        val now = System.currentTimeMillis()
        // nothing at all: tried again in two hours
        if (hits.isEmpty()) save(_state.value.let { it.copy(prep = it.prep + (pid to now - 18 * 3600_000L)) })
        else save(step(_state.value, pid, hits, now, full = true, works = worksOf(pid)).let { it.copy(prep = it.prep + (pid to now)) })
    }

    internal suspend fun tried(key: String, hit: SiteHit?, who: List<String>) {
        val now = System.currentTimeMillis()
        save(_state.value.let { s -> s.copy(tried = s.tried.filterValues { now - it < 30 * 24 * 3600_000L } + (key to now),
            found = if (hit == null) s.found else s.found + (key to hit.keep(who))) })
    }

    /** Whole copies of library works met in any search of a performer. */
    internal suspend fun found(hits: List<SiteHit>, pid: String) {
        val works = com.favlib.tv.data.Graph.library.snapshot.value.works.associateBy { it.key }
        val add = HashMap<String, SiteHit>()
        for (h in hits) {
            val w = works[h.work ?: continue] ?: continue
            if (!h.sure || w.key in _state.value.found || !HitRules.full(h.durSec, w.minutes * 60) || SourceChoice.quality(h) in 1..719) continue
            if (add[w.key]?.let { SiteFeed.grade(it) >= SiteFeed.grade(h) } != true) add[w.key] = h
        }
        if (add.isNotEmpty()) save(_state.value.let { s -> s.copy(found = (s.found + add.mapValues { it.value.keep(listOf(pid)) }).entries.sortedByDescending { it.value.at }.take(400).associate { it.key to it.value }) })
    }

    /** For [com.favlib.tv.sync.TvBackup]: what was found, not the hashes of everything met (a first look fills those again). */
    internal fun export(): String = json.encodeToString(State.serializer(), _state.value.let { State(items = it.items, found = it.found, tried = it.tried, told = it.told) })
    internal fun import(s: String) {
        val b = honest(json.decodeFromString(State.serializer(), s))
        val now = _state.value
        write(now.copy(items = (now.items + b.items).distinctBy { it.hit.page }.take(120), found = b.found + now.found, tried = b.tried + now.tried, told = b.told + now.told))
    }

    private suspend fun save(s: State) = withContext(Dispatchers.IO) {
        val before = _state.value
        write(s)
        // the phone hears of it at once (`alerts`)
        if (s.found.keys != before.found.keys || s.items.any { it.fresh && it !in before.items }) com.favlib.tv.data.RemoteBus.touch()
    }

    private fun write(s: State) {
        _state.value = s
        val f = file ?: return
        runCatching {
            com.favlib.tv.data.JsonFile.writeAtomic(f, json.encodeToString(State.serializer(), s).toByteArray())
        }
    }
}
