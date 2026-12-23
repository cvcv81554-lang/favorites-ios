package com.favlib.tv.sites

import com.favlib.tv.data.Performer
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

/**
 * «جديد مفضلاتك في المواقع»: each favourite is looked up about once a day (her main names, a dozen sites) while the watch
 * section is open; whole videos in good quality that were not there before go to the row. On this TV only.
 */
object SiteNews {
    @Serializable
    data class Item(val hit: KeptHit, val fresh: Boolean, /** Key of the followed channel it came from ([Follow]), "" = a favourite's. */ val from: String = "")
    @Serializable
    data class State(val items: List<Item> = emptyList(), /** performer → last look */ val at: Map<String, Long> = emptyMap(),
                     /** performer → hashes of the pages already met */ val known: Map<String, Set<Int>> = emptyMap(),
                     /** performer → last full preparation ([SitePrep]) */ val prep: Map<String, Long> = emptyMap(),
                     /** library work → the whole copy found of it */ val found: Map<String, KeptHit> = emptyMap(),
                     /** library work → last search for it */ val tried: Map<String, Long> = emptyMap())

    private const val DAY = 22 * 3600_000L
    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_news.json")
        file = f
        if (f.isFile) runCatching { _state.value = json.decodeFromString(State.serializer(), f.readText()) }
    }

    /** One look at one performer's results: her first look only fills the row (nothing can be called new yet). */
    internal fun step(s: State, pid: String, hits: List<SiteHit>, now: Long, full: Boolean = false): State {
        val old = s.known[pid].orEmpty()
        val good = hits.filter { it.sure && it.durSec >= HitRules.FULL_SEC && !HitRules.mix(it.title) && SourceChoice.quality(it).let { q -> q == 0 || q >= 720 } }
        // the first full search meets everything the quick looks never reached: not news
        val first = pid !in s.known || (full && pid !in s.prep)
        val add = (if (first) good.take(2) else good.filter { h -> (listOf(h) + h.others).none { it.page.hashCode() in old } }.take(4))
            .map { Item(it.keep(listOf(pid)).copy(at = now), !first) }
        return s.copy(items = join(add, s.items, now), at = s.at + (pid to now), known = s.known + (pid to met(old, hits)))
    }

    private fun met(old: Set<Int>, hits: List<SiteHit>) = (old + hits.flatMap { listOf(it) + it.others }.map { it.page.hashCode() }).let { if (it.size > 1500) it.drop(it.size - 1500).toSet() else it }
    private fun join(add: List<Item>, had: List<Item>, now: Long): List<Item> {
        val all = (add + had.filter { now - it.hit.at < (if (it.fresh) 10 else 3) * 24 * 3600_000L }).distinctBy { it.hit.page }.sortedByDescending { it.fresh }
        val (chan, favs) = all.partition { it.from.isNotEmpty() }
        return favs.take(60) + chan.take(60)
    }

    /**
     * One look at a followed channel: what was not there before is new, the first look only shows its three newest. [who] = the
     * library performers in a video, null = not allowed ([SiteGate]).
     */
    internal fun channelStep(s: State, key: String, hits: List<SiteHit>, now: Long, who: (SiteHit) -> List<String>?): State {
        val k = "c:$key"
        val old = s.known[k].orEmpty()
        val first = k !in s.known
        val good = hits.filter { it.durSec == 0 || it.durSec >= 300 }.filterNot { HitRules.mix(it.title) }.mapNotNull { h -> who(h)?.let { h to it } }
        val add = (if (first) good.take(3) else good.filter { it.first.page.hashCode() !in old }.take(8)).map { (h, w) -> Item(h.keep(w).copy(at = now), !first, key) }
        return s.copy(items = join(add, s.items, now), at = s.at + (k to now), known = s.known + (k to met(old, hits)))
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
        val gate = withContext(Dispatchers.Default) { SiteGate(com.favlib.tv.data.Graph.library.snapshot.value.performers) }
        for (f in due) {
            val got = Sites.byId(f.site)?.let { Sites.channelLimited(it, f.page) }
            val t = System.currentTimeMillis()
            save(if (got == null || got.first.isEmpty()) _state.value.let { it.copy(at = it.at + ("c:" + f.key to t - DAY + 3 * 3600_000L)) }
                else channelStep(_state.value, f.key, got.first, t) { gate.who(it) })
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
            save(if (hits.isEmpty()) _state.value.let { it.copy(at = it.at + (p.id to t - DAY + 2 * 3600_000L)) } else step(_state.value, p.id, hits, t))
        }
    }

    internal suspend fun prepared(pid: String, hits: List<SiteHit>) {
        val now = System.currentTimeMillis()
        // nothing at all: tried again in two hours
        if (hits.isEmpty()) save(_state.value.let { it.copy(prep = it.prep + (pid to now - 18 * 3600_000L)) })
        else save(step(_state.value, pid, hits, now, full = true).let { it.copy(prep = it.prep + (pid to now)) })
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
    internal fun export(): String = json.encodeToString(State.serializer(), _state.value.let { State(items = it.items, found = it.found, tried = it.tried) })
    internal fun import(s: String) {
        val b = json.decodeFromString(State.serializer(), s)
        val now = _state.value
        write(now.copy(items = (now.items + b.items).distinctBy { it.hit.page }.take(120), found = b.found + now.found, tried = b.tried + now.tried))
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
            val tmp = File(f.path + ".tmp")
            tmp.writeText(json.encodeToString(State.serializer(), s))
            if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
        }
    }
}
