package com.favlib.tv.sites

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.RemoteBus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import java.io.File

/** A site video kept by the owner or by the daily row: enough to show and play it later. */
@Serializable
data class KeptHit(val site: String, val title: String, val page: String, val thumb: String = "", val dur: Int = 0, val q: Int = 0,
                   val who: List<String> = emptyList(), val at: Long = 0, /** The dead page it replaced. */ val was: String = "",
                   val clip: String = "", val tags: List<String> = emptyList()) {
    fun hit(): SiteHit? = Sites.byId(site)?.let { SiteHit(it, title, page, thumb, dur, q = q, clip = clip, tags = tags) }
}
fun SiteHit.keep(who: List<String>) = KeptHit(site.id, title, page, thumb, durSec, q, who, System.currentTimeMillis(), clip = clip, tags = tags)
/** A followed channel or studio ([FollowMark]). */
data class Follow(val key: String, val site: String, val page: String, val title: String, val thumb: String, val at: Long)

/** His stars for a site video ([Taste] learns from it). */
data class SiteRated(val title: String, val who: List<String>, val stars: Double)

/** One play of a site video: how long it was really watched ([Taste] learns from it). */
@Serializable
data class SitePlayed(val page: String = "", val title: String = "", val site: String = "", val watched: Int = 0, val dur: Int = 0, val who: List<String> = emptyList(), val at: Long = 0)

/**
 * «للمشاهدة»، «شفته»، «أخفه»، «مو لها»، «لا تقترح لي هذا» for site videos and suggestions, shared with the phone (`siteData`, tv/SYNC.md v3).
 * [data] holds the stamped entries, [state] is what the screens read.
 */
object SiteMarks {
    /** The entries that are on, as the screens use them. Also the shape of the file before v3 (site_marks.json). */
    @Serializable
    data class State(val saved: List<KeptHit> = emptyList(), val seen: Set<String> = emptySet(), val hidden: Set<String> = emptySet(),
                     /** "performer id|page" */ val notHer: Set<String> = emptySet(),
                     /** performer → titles he said are not her ([Taste.rejected] learns from them) */ val wrong: Map<String, List<String>> = emptyMap(),
                     val hiddenTitles: List<String> = emptyList(), val played: List<SitePlayed> = emptyList(),
                     /** `w:` / `p:` / `s:` keys: not in suggestions */ val ignored: Set<String> = emptySet(),
                     @kotlinx.serialization.Transient val follows: List<Follow> = emptyList(),
                     @kotlinx.serialization.Transient val rated: List<SiteRated> = emptyList(),
                     /** Page → the worse copy it took the place of ([Upgrades]). */ @kotlinx.serialization.Transient val upgraded: Map<String, SiteUpgrade> = emptyMap(),
                     /** Titles of what he doesn't want suggested: the taste learns from them. */ @kotlinx.serialization.Transient val refused: List<String> = emptyList(),
                     /** Grows with every change, those included the lists above don't show ([SiteWorks] listens). */ @kotlinx.serialization.Transient val rev: Long = 0)

    /** site_data.json. [oldWrong] / [oldTitles]: titles learned before the entries carried their own. */
    @Serializable
    internal data class Store(val data: SiteData = SiteData(), val oldWrong: Map<String, List<String>> = emptyMap(), val oldTitles: List<String> = emptyList(),
                              /** The phone speaks `siteData`. */ val peer: Boolean = false)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var store = Store()
    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state
    private var file: JsonFile<Store>? = null
    private var saver: DebouncedSaver? = null

    /** Local changes the phone has not confirmed → a number that grows with every change of the entry. */
    private val outbox = LinkedHashMap<String, Long>()
    private var seq = 0L
    /** The whole data went over and was confirmed in this process. */
    private var fullDone = false
    /** The last reply: its `change` counter, what it carried, and whether that was everything. */
    private class Sent(val change: Long, val upTo: Long, val full: Boolean)
    private var sent: Sent? = null
    /** The file couldn't be read: the phone is asked for everything, whatever was found instead. */
    private var lost = false

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = JsonFile(File(dir, "site_data.json"), Store.serializer())
        file = f
        saver = DebouncedSaver(scope, 700, "site_data.json") { f.write(synchronized(this) { store }) }
        val old = File(dir, "site_marks.json")
        val was = File(dir, "site_data.json").isFile
        val kept = f.read()
        lost = was && kept == null
        store = kept ?: if (old.isFile) runCatching { migrate(DataJson.json.decodeFromString(State.serializer(), old.readText())) }.getOrNull()
            ?.also { saver?.schedule() } ?: Store() else Store()   // the old file stays where it is
        _state.value = view(store)
    }

    /** The file before v3 as stamped entries: no times were kept, so they get the smallest stamps, in their order. */
    internal fun migrate(o: State): Store {
        fun set(s: Collection<String>) = s.withIndex().associate { (i, k) -> k to SiteMark(true, i + 1L) }
        return Store(SiteMerge.merge(SiteData(), SiteData(
            o.saved.associate { it.page to SavedMark(true, it.at.coerceAtLeast(1), it.site, it.title, it.thumb, it.dur, it.q, it.who) },
            set(o.seen), set(o.hidden), set(o.notHer), set(o.ignored), o.played,
        )), o.wrong, o.hiddenTitles)
    }

    internal fun view(s: Store): State {
        val d = s.data
        fun <T : Stamped> on(m: Map<String, T>) = m.entries.asSequence().filter { it.value.on }
        val wrong = HashMap<String, MutableList<String>>()
        for ((p, l) in s.oldWrong) wrong[p] = l.toMutableList()
        for ((k, v) in on(d.notHer).sortedBy { it.value.ts }) if (v.title.isNotBlank()) wrong.getOrPut(k.substringBefore('|')) { ArrayList() }.add(v.title)
        return State(
            SiteMerge.kept(d.saved).map { (p, v) -> KeptHit(v.site, v.title, p, v.thumb, v.dur, v.q, v.who, v.ts, v.was) },
            on(d.seen).mapTo(LinkedHashSet()) { it.key }, on(d.hidden).mapTo(LinkedHashSet()) { it.key }, on(d.notHer).mapTo(LinkedHashSet()) { it.key },
            wrong.mapValues { it.value.distinct().takeLast(80) },
            (s.oldTitles + on(d.hidden).sortedBy { it.value.ts }.map { it.value.title }.filter { it.isNotBlank() }).distinct().takeLast(300),
            d.played, on(d.ignored).mapTo(LinkedHashSet()) { it.key },
            on(d.follows).sortedByDescending { it.value.ts }.map { (k, v) -> Follow(k, k.substringBefore('|'), k.substringAfter('|'), v.title, v.thumb, v.ts) }.toList(),
            on(d.rated).mapNotNull { (p, v) -> d.works[p]?.let { SiteRated(it.title, it.who, v.r) } }.toList(),
            SiteMerge.upgrades(d), on(d.ignored).filter { it.key.startsWith("w:") && it.value.title.isNotBlank() }.sortedByDescending { it.value.ts }.take(300).map { it.value.title }.toList(),
        )
    }

    private fun put(s: Store) { store = s; _state.value = view(s).copy(rev = _state.value.rev + 1); saver?.schedule() }

    /** A change made on this TV. */
    @Synchronized private fun edit(change: (SiteData) -> SiteData) {
        val before = store.data
        val d = SiteMerge.merge(change(before), SiteData())   // the caps
        val keys = SiteMerge.changed(before, d)
        if (keys.isEmpty()) return
        for (k in keys) outbox[k] = ++seq
        put(store.copy(data = d))
        RemoteBus.touch()
    }
    /** After the entry it replaces, even when this TV's clock is behind. */
    private fun after(old: Stamped?) = maxOf(System.currentTimeMillis(), (old?.ts ?: 0) + 1)
    private fun Map<String, SiteMark>.mark(keys: Collection<String>, on: Boolean, title: String = ""): Map<String, SiteMark> {
        val add = keys.filter { (this[it]?.on ?: false) != on }
        return if (add.isEmpty()) this else this + add.withIndex().associate { (i, k) -> k to SiteMark(on, after(this[k]), title.takeIf { i == 0 } ?: "") }
    }
    private fun pages(h: SiteHit) = (listOf(h.page) + h.others.map { it.page }).distinct()

    fun isSaved(page: String) = synchronized(this) { store.data.saved[page]?.on == true }
    fun toggleSaved(h: SiteHit, who: List<String>) = edit { d ->
        val old = d.saved[h.page]
        d.copy(saved = d.saved + (h.page to if (old?.on == true) old.copy(on = false, ts = after(old)) else SavedMark(true, after(old), h.site.id, h.title, h.thumb, h.durSec, h.q, who)))
    }
    /** The copies on other sites are the same video. Seen = one of his works ([SiteWorks]); [work]: the library work it is as a whole. */
    fun setSeen(h: SiteHit, on: Boolean, who: List<String> = emptyList(), work: String? = null) = edit { d ->
        val now = System.currentTimeMillis()
        val a = if (on) SiteWorkRules.setWork(d, h, who, now, work, now) else d
        val b = SiteWorkRules.setWatched(a, h.page, on, if (on) now else 0, now)
        b.copy(seen = b.seen.mark(pages(h), on))
    }
    /** From the page of a site work. */
    fun setWatched(page: String, on: Boolean) = edit { d -> System.currentTimeMillis().let { SiteWorkRules.setWatched(d, page, on, if (on) it else 0, it) } }
    /** «تراجع»: the day it had before «من زمان». */
    fun backTo(page: String, was: WorkMark) = edit { SiteWorkRules.undoOld(it, page, was, System.currentTimeMillis()) }
    /** «شفته من زمان» or in a year. */
    fun setOld(page: String, wo: String) = edit { SiteWorkRules.setOld(it, page, wo, System.currentTimeMillis()) }
    fun setOld(h: SiteHit, who: List<String>, work: String?, wo: String) = edit { d ->
        val now = System.currentTimeMillis()
        val b = SiteWorkRules.setOld(SiteWorkRules.setWork(d, h, who, 0, work, now), h.page, wo, now)
        val more = pages(h).filter { b.seen[it]?.on != true }   // no title: no record, only the mark
        if (more.isEmpty()) b else b.copy(seen = b.seen + more.associateWith { SiteMark(true, if (b.seen[it] == null) 1 else after(b.seen[it])) })
    }
    fun rate(h: SiteHit, who: List<String>, stars: Double) = edit { d -> System.currentTimeMillis().let { SiteWorkRules.rate(SiteWorkRules.setWork(d, h, who, 0, null, it), h.page, stars, it) } }
    fun rate(page: String, stars: Double) = edit { SiteWorkRules.rate(it, page, stars, System.currentTimeMillis()) }
    /** The library work was turned to «ما شفته»: its videos follow. */
    fun unseen(pages: List<String>) { if (pages.isNotEmpty()) edit { d -> val now = System.currentTimeMillis(); pages.fold(d) { x, p -> if (x.seen[p]?.on == true) SiteWorkRules.setWatched(x, p, false, 0, now) else x } } }
    /** What he watched before site videos were works, or on an older phone. */
    internal fun adopt(old: SiteData) = edit { SiteMerge.merge(it, old) }
    val data: SiteData get() = synchronized(this) { store.data }
    fun seen(page: String) = edit { it.copy(seen = it.seen.mark(listOf(page), true)) }
    fun hide(h: SiteHit) = edit { d ->
        val off = pages(h).mapNotNull { p -> d.saved[p]?.takeIf { it.on }?.let { p to it.copy(on = false, ts = after(it)) } }
        d.copy(hidden = d.hidden.mark(pages(h), true, h.title), saved = d.saved + off)
    }
    fun notHer(h: SiteHit, pid: String) = edit { it.copy(notHer = it.notHer.mark(pages(h).map { p -> "$pid|$p" }, true, h.title)) }

    /** «لا تقترح لي هذا»: [key] = `w:` / `p:` / `s:` + id. [title] is only for the list in Settings. */
    fun ignore(key: String, on: Boolean = true, title: String = "") = edit { it.copy(ignored = it.ignored.mark(listOf(key), on, title)) }
    fun ignoredTitle(key: String): String = synchronized(this) { store.data.ignored[key]?.title.orEmpty() }

    /** «تابع»: a channel or studio of a site. */
    fun follow(site: SiteDef, c: SiteChannel, thumb: String = "", on: Boolean = true) = edit { d ->
        val key = site.id + "|" + c.url
        val old = d.follows[key]
        d.copy(follows = d.follows + (key to FollowMark(on, after(old), c.title.ifEmpty { old?.title.orEmpty() }, site.name, thumb.ifEmpty { old?.thumb.orEmpty() })))
    }
    /** Of a site this TV doesn't have. */
    fun unfollow(key: String) = edit { d -> val old = d.follows[key] ?: return@edit d; d.copy(follows = d.follows + (key to old.copy(on = false, ts = after(old)))) }
    fun follows(site: String, url: String) = synchronized(this) { store.data.follows["$site|$url"]?.on == true }

    /** [Rescue]: [h] is the same video as the dead page [old]. */
    internal fun replace(old: String, h: SiteHit) = edit { SiteMerge.replace(it, old, h.page, SavedMark(true, 0, h.site.id, h.title, h.thumb, h.durSec, SourceChoice.quality(h)), System.currentTimeMillis()) }

    /** [Upgrades]: [h] is [old] in a better picture. */
    internal fun upgrade(old: SiteHit, who: List<String>, h: SiteHit, q: Int) = edit { SiteMerge.upgrade(it, old, who, h, q, System.currentTimeMillis()) }
    internal fun undoUpgrade(page: String) = edit { SiteMerge.undoUpgrade(it, page, System.currentTimeMillis()) }

    /** Added up over one day's visits to the same video. */
    fun played(h: SiteHit, watched: Int, dur: Int, who: List<String>) {
        if (watched < 5) return
        edit { d ->
            val p = SitePlayed(h.page, h.title, h.site.id, watched, maxOf(dur, h.durSec), who, System.currentTimeMillis())
            val last = d.played.lastOrNull { SiteMerge.playKey(it) == SiteMerge.playKey(p) }
            d.copy(played = d.played.filterNot { it === last } + if (last == null) p else p.copy(watched = watched + last.watched, who = who.ifEmpty { last.who }))
        }
    }

    /** «رجّع المخفي». */
    fun showHidden() {
        edit { d -> d.copy(hidden = d.hidden.mark(d.hidden.keys, false), notHer = d.notHer.mark(d.notHer.keys, false)) }
        synchronized(this) { if (store.oldWrong.isNotEmpty() || store.oldTitles.isNotEmpty()) put(store.copy(oldWrong = emptyMap(), oldTitles = emptyList())) }
    }

    // ── sync (SyncHandler) ──────────────────────────────────────────────────────

    /** [siteData] / [empty] of the reply; both null for a phone that doesn't speak it. */
    class Reply(val siteData: SiteData?, val empty: Boolean?)

    /**
     * One `/v1/state` round. [remote]: what the phone sent, [peerEmpty]: it holds nothing. The reply carries everything until
     * a reply is confirmed, then only what changed here since; [change] is the counter this reply will carry (see [confirmed]).
     */
    @Synchronized internal fun exchange(remote: SiteData?, peerEmpty: Boolean, change: Long): Reply {
        if (file == null || (remote == null && !peerEmpty && !store.peer)) return Reply(null, null)
        val wasEmpty = store.data.isEmpty || lost
        if (remote != null) lost = false
        val merged = if (remote == null) store.data else SiteMerge.merge(store.data, remote)
        if (merged != store.data || !store.peer) put(store.copy(data = merged, peer = true))
        val full = peerEmpty || !fullDone
        val give = SiteMerge.give(merged, remote, if (full) null else outbox.keys)
        sent = Sent(change, seq, full)
        return Reply(give.takeIf { !it.isEmpty }, if (wasEmpty) true else null)
    }

    /** The phone waits with the counter of our last reply: it arrived. */
    @Synchronized internal fun confirmed(since: Long) {
        val s = sent?.takeIf { it.change == since } ?: return
        sent = null
        if (s.full) fullDone = true
        outbox.values.removeAll { it <= s.upTo }
    }

    fun flush() { saver?.flush() }

    /** Unit tests: forgets everything. */
    @Synchronized internal fun reset(dir: File?) {
        file = null; saver = null; outbox.clear(); seq = 0; fullDone = false; sent = null; store = Store(); _state.value = State()
        if (dir != null) init(dir)
    }
}
