package com.favlib.tv.ui.watch

import android.content.Context
import android.widget.Toast
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.studioWorks
import com.favlib.tv.watch.Addons
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.WatchApi
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.WatchLocalPrefs
import com.favlib.tv.watch.canPlay
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.cancellation.CancellationException

/**
 * [block] or null on a failure — but a cancellation (the screen was left) is rethrown, never turned into «nothing
 * found»: `runCatching` swallowed it, and the job went on to open the site results on a screen you had already left.
 */
internal suspend inline fun <T> quietly(block: () -> T): T? = try {
    block()
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    null
}

/**
 * One-tap play: a link that works (Real-Debrid / add-on stream) first, else the best site match when it is a
 * strong one, else the site results to choose from. «اسألني كل مرة» (off by default) brings back the old question.
 */
class SmartPlay(private val nav: AppNav, private val scope: CoroutineScope, private val ctx: Context) {
    /** Entry id being resolved (its card shows a spinner). */
    var busy by mutableStateOf<String?>(null)
        private set
    var ask by mutableStateOf<BrowseEntry?>(null)
    var menu by mutableStateOf<BrowseEntry?>(null)
    /** The library work a card is, or the site video itself: only those can be rated. */
    fun canRate(e: BrowseEntry) = workOf(e) != null || e.siteHit != null
    private fun workOf(e: BrowseEntry) = e.workKey ?: e.link?.takeIf { e.full }
    fun stars(e: BrowseEntry): Double = workOf(e)?.let { Graph.library.work(it)?.rated } ?: e.siteHit?.let { com.favlib.tv.sites.SiteWorks.stars(it.page) } ?: 0.0
    /** The rating dialog's subject: the library work the card is, or the site video. */
    fun rateOn(e: BrowseEntry): com.favlib.tv.ui.menus.RateOn {
        val wk = workOf(e)?.let { Graph.library.work(it) }
        val h = e.siteHit
        if (wk != null || h == null) return com.favlib.tv.ui.menus.RateOn.of(wk ?: com.favlib.tv.data.Work(workOf(e).orEmpty(), e.title))
        val key = com.favlib.tv.sites.SiteWorkRules.PREFIX + h.page
        fun now() = com.favlib.tv.sites.SiteWorks.work(key)
        return com.favlib.tv.ui.menus.RateOn(e.title, true, ::now, { stars(e) }, { com.favlib.tv.sites.SiteMarks.rate(h, e.performerIds, it) }, { setSeen(e, it) },
            { now()?.let { com.favlib.tv.ui.menus.RateOn.keysOf(it) } ?: listOf(key) })
    }

    fun play(e: BrowseEntry) {
        if (WatchLocalPrefs.askSource.value) { ask = e; return }
        auto(e)
    }

    fun say(t: String) = toast(t)
    private fun toast(t: String) = Toast.makeText(ctx.applicationContext, t, Toast.LENGTH_SHORT).show()

    /** The add-on item for an entry: known, or searched for its library work (≤ 8 s). */
    private suspend fun item(e: BrowseEntry): WatchItem? {
        e.itemKey?.let { k -> WatchCache.get(k)?.let { return it } }
        val wk = e.workKey ?: return null
        if (Addons.enabled().isEmpty()) return null
        val w = runCatching { Graph.library.work(wk) }.getOrNull() ?: return null
        return quietly { withTimeoutOrNull(8_000) { WatchApi.findForWork(w) } }
    }

    private suspend fun hasStream(item: WatchItem): Boolean {
        if (WatchFeed.cachedStreams(item.key)?.any { canPlay(it) } == true) return true
        return quietly {
            withTimeoutOrNull(12_000) { WatchFeed.streams(item).first { l -> l.any { canPlay(it) } } } != null
        } ?: false
    }

    /** Site query for an entry; null when a performer is not a confirmed adult (no site search then). */
    fun siteQuery(e: BrowseEntry): SiteQuery? {
        val ps = e.performerIds.map { id -> runCatching { Graph.library.performer(id) }.getOrNull() }
        if (ps.isEmpty() || ps.any { it == null || isMinorBirth(it.birth) }) return null
        val w = e.workKey?.let { k -> runCatching { Graph.library.work(k) }.getOrNull() }
        return com.favlib.tv.ui.sites.siteQueryFor(e.title.ifBlank { w?.t.orEmpty() }, ps.mapNotNull { it?.name }, e.studio.ifBlank { w?.s.orEmpty() }, w?.du ?: (e.durSec / 60), w?.u.orEmpty())
    }

    fun cloud(e: BrowseEntry) = com.favlib.tv.cloud.Cloud.play(e.workKey,nav)
    fun auto(e: BrowseEntry, preferCloud: Boolean = true) {
        if (preferCloud && cloud(e)) return
        if (busy != null) return
        val direct = e.page
        if (e.itemKey == null && e.workKey == null && direct != null) { nav.web(direct, e.title); return }
        busy = e.id
        scope.launch {
            try {
                val found = item(e)
                if (found != null && hasStream(found)) {
                    WatchCache.put(found)
                    nav.play(PlayRequest(itemKey = found.key))
                    return@launch
                }
                val page = e.page
                if (page != null) { nav.web(page, e.title); return@launch }
                val q = siteQuery(e)
                if (q == null) { openPage(e, found); return@launch }
                val best = bestSite(q)
                if (best != null) nav.web(best.page, best.title)
                else { toast("ما لقيت رابط أكيد، اختر من المواقع"); nav.sites(q) }
            } finally {
                busy = null
            }
        }
    }

    /** The strongest match on the sites, null when none is sure enough to play by itself. */
    private suspend fun bestSite(q: SiteQuery): com.favlib.tv.sites.SiteHit? {
        // what the sites gave so far is kept when the 22 s run out (before, a timeout threw every result away)
        val partial = java.util.concurrent.atomic.AtomicReference<List<com.favlib.tv.sites.SiteHit>>(emptyList())
        val hits = quietly { withTimeoutOrNull(22_000) { Sites.searchAll(q, onPartial = { partial.set(it) }) } } ?: partial.get()
        com.favlib.tv.sites.SitePlay.offer(q, hits)
        // among results that fit equally well: the whole one with the better picture
        val top = hits.firstOrNull()?.score ?: 0.0
        return hits.filter { it.score >= top - 0.06 }.maxByOrNull { com.favlib.tv.ui.sites.SiteFeed.grade(it) }?.takeIf { Browse.pick(false, it.score) == Browse.Pick.SITE }
    }

    /** Where one of «التالي» plays: a site's page, or [req] for the main player. [key]: what it is called there. */
    internal class Found(val key: String, val title: String, val page: String? = null, val req: PlayRequest? = null)

    /** The best source for one of «التالي», the same order as [auto], without leaving the page; null = none now. */
    internal suspend fun find(x: WatchItem): Found? {
        if (!com.favlib.tv.data.Moments.adult(x.performerIds)) return null
        val play = com.favlib.tv.sites.SitePlay
        play.pageOf(x.key)?.let { page ->
            val def = Sites.byHost(android.net.Uri.parse(page).host.orEmpty())
            if (def != null && play.hit(page) == null) play.note(listOf(com.favlib.tv.sites.SiteHit(def, x.title, page, x.poster.takeIf { it.startsWith("https://") }.orEmpty())))
            if (x.performerIds.isNotEmpty()) play.setWho(page, x.performerIds)
            return Found(x.key, x.title, page = page)
        }
        fun main(i: WatchItem): Found {
            WatchCache.put(i)
            val h = Graph.watch.history.value[i.key]
            return Found(i.key, i.title, req = PlayRequest(i.key, startAt = if (h != null && !h.done && h.len > 0 && h.pos > 60 && h.pos / h.len < 0.95) h.pos else 0.0))
        }
        val w = x.workKey?.let { Graph.library.work(it) }
        if (x.key.startsWith("local:")) return main(x)
        if (w != null && w.key in com.favlib.tv.cloud.Cloud.state.value.works) return main(WatchItem("local:" + w.key, w.t, w.date, w.p, w.who, workKey = w.key, studio = w.s))
        if (x.metas.isNotEmpty()) WatchCache.put(x)
        val e = BrowseEntry(id = x.key, title = x.title, date = x.date, performerIds = x.performerIds, studio = x.studio, workKey = x.workKey)
        val found = if (x.metas.isNotEmpty()) x else item(e)
        if (found != null && hasStream(found)) return main(found)
        val best = siteQuery(e)?.let { bestSite(it) } ?: return null
        play.setWho(best.page, x.performerIds)
        return Found(play.historyKey(best.page), x.title.ifBlank { best.title }, page = best.page)
    }

    /** «شغّله بعده». false = the list is full. */
    fun playNext(x: WatchItem, first: Boolean): Boolean {
        val ok = if (first) com.favlib.tv.data.PlayQueue.addNext(x) else com.favlib.tv.data.PlayQueue.add(x)
        toast(if (ok) "انحط في «التالي»" else "«التالي» مليانة، شيل منها أول")
        return ok
    }

    /** «من ريل ديبريد والإضافات»: the item page with every link. */
    fun addons(e: BrowseEntry) {
        if (busy != null) return
        busy = e.id
        scope.launch {
            try {
                val found = item(e)
                if (found != null) { WatchCache.put(found); nav.watchItem(found.key) } else { toast("ما لقيته في إضافاتك"); openPage(e, null) }
            } finally { busy = null }
        }
    }

    fun choose(h: com.favlib.tv.sites.SiteHit, choice: com.favlib.tv.sites.SiteHit) {
        com.favlib.tv.sites.SitePlay.select(h, choice)
        nav.web(choice.page, choice.title)
    }

    fun sites(e: BrowseEntry) {
        val page = e.page
        if (page != null) { nav.web(page, e.title); return }
        val q = siteQuery(e)
        if (q != null) nav.sites(q) else toast("ما أدوّر في المواقع لعمل ممثلاته مو مؤكد عمرهن")
    }

    fun openPage(e: BrowseEntry, found: WatchItem?) {
        val wk = e.workKey
        val ik = e.itemKey
        val page = e.page
        when {
            wk != null -> nav.work(wk)
            found != null -> { WatchCache.put(found); nav.watchItem(found.key) }
            ik != null && WatchCache.get(ik) != null -> nav.watchItem(ik)
            page != null -> nav.web(page, e.title)
        }
    }

    fun openWork(key: String) = nav.work(key)
    fun performer(id: String) = nav.performer(id)
    fun studio(name: String) = nav.studioWorks(name)

    fun toggleQueue(e: BrowseEntry) {
        val wk = e.workKey
        val item = e.itemKey?.let { WatchCache.get(it) }
        when {
            item != null -> Graph.watch.toggleQueue(item)
            wk != null -> Graph.library.setWorkQueued(wk, !e.queued)
            e.siteHit != null -> {
                com.favlib.tv.sites.SiteMarks.toggleSaved(e.siteHit, e.performerIds)
                toast(if (com.favlib.tv.sites.SiteMarks.isSaved(e.siteHit.page)) "انحفظ في «للمشاهدة»" else "شلته من «للمشاهدة»")
            }
            else -> Unit
        }
    }

    fun similar(e: BrowseEntry) {
        e.siteHit?.let { com.favlib.tv.sites.SitePlay.setWho(it.page, e.performerIds) }
        val page = e.page ?: e.itemKey?.let { com.favlib.tv.sites.SitePlay.pageOf(it) }
        val key = page?.takeIf { e.workKey == null } ?: (e.workKey ?: e.link)?.let { "w:$it" } ?: page
        if (key != null) nav.similar(key)
    }
    fun follow(h: com.favlib.tv.sites.SiteHit) {
        toast("أشوف مين صاحب الفيديو…")
        com.favlib.tv.sites.Follows.fromVideo(h) { t -> scope.launch { toast(t) } }
    }
    /** «دوّر له نسخة»: its page is gone from the site. */
    fun rescue(h: com.favlib.tv.sites.SiteHit) {
        toast("أدوّر له نسخة ثانية…")
        scope.launch {
            val new = quietly { com.favlib.tv.sites.Rescue.search(h) }
            toast(if (new != null) "لقيت له نسخة ثانية في ${new.site.name}" else "ما لقيت نسخة أكيدة له")
        }
    }

    /** A card as something «التالي» can hold. */
    private fun queueItem(e: BrowseEntry): WatchItem? {
        e.itemKey?.let { k -> WatchCache.get(k)?.let { return it } }
        (e.workKey ?: e.link)?.let { k -> Graph.library.work(k)?.let { return com.favlib.tv.data.LineStore.of(it) } }
        val h = e.siteHit ?: return null
        return WatchItem("site:" + h.page, com.favlib.tv.sites.HitRules.display(h.title), poster = h.thumb, performerIds = e.performerIds, studio = h.site.name)
    }
    /** Plays the first; the rest stands before everything else in «التالي». */
    fun run(l: List<BrowseEntry>, title: String) {
        val first = l.firstOrNull() ?: return
        for (e in l) e.siteHit?.let { com.favlib.tv.sites.SitePlay.note(listOf(it)); com.favlib.tv.sites.SitePlay.setWho(it.page, e.performerIds) }
        com.favlib.tv.data.PlayQueue.fill(l.drop(1).mapNotNull(::queueItem), title)
        auto(first)
    }
    /** «أعمالها بالترتيب» from the work [e]: the ones after it wait in «التالي». [works]: his library with the site works. */
    fun line(pid: String, e: BrowseEntry, works: List<com.favlib.tv.data.Work>) {
        val l = com.favlib.tv.data.SeriesRuns.line(pid, works, com.favlib.tv.ui.components.Fmt.today()).works
        val i = l.indexOfFirst { it.key == e.workKey || (it.fromSite && it.page == e.page) }
        if (i < 0) { auto(e); return }
        com.favlib.tv.data.SeriesRuns.start(pid, l.getOrNull(i - 1))
        val next = l.drop(i + 1).take(10)
        for (w in next) if (w.fromSite) com.favlib.tv.sites.SiteWorks.offer(w)
        com.favlib.tv.data.PlayQueue.fill(next.map { com.favlib.tv.data.LineStore.of(it) }, "أعمال ${Graph.library.performer(pid)?.name.orEmpty()} بالترتيب")
        auto(e)
    }
    /** From where he stopped, or from its start. */
    fun resume(x: WatchItem, fromStart: Boolean = false) {
        val page = com.favlib.tv.sites.SitePlay.pageOf(x.key)
        if (page != null) {
            if (fromStart) com.favlib.tv.player.StartAt.ask(page, 0.0)
            if (x.performerIds.isNotEmpty()) com.favlib.tv.sites.SitePlay.setWho(page, x.performerIds)
            nav.web(page, x.title)
        } else { WatchCache.put(x); nav.play(PlayRequest(itemKey = x.key, startAt = if (fromStart) 0.0 else -1.0, fromTop = fromStart)) }
    }

    /** [wo]: null = «ما شفته», "" = today, else «من زمان» or a year. */
    fun setSeen(e: BrowseEntry, wo: String?) {
        val wk = e.workKey
        val item = e.itemKey?.let { WatchCache.get(it) }
        when {
            wk != null -> com.favlib.tv.ui.menus.RateOn.mark(wk, wo)
            e.siteHit != null -> {
                // it may stand in «كمّل» too. «من زمان» is not a watch: its entry there is closed, not finished today
                val had = Graph.watch.history.value[e.itemKey ?: com.favlib.tv.sites.SitePlay.historyKey(e.siteHit.page)]
                if (wo.isNullOrEmpty()) { if (item != null) Graph.watch.markDone(item, wo != null) }
                else if (had != null) { if (had.done) Graph.watch.markDone(had.item, false); Graph.watch.removeProgress(had.item.key) }
                val full = e.link?.takeIf { e.full }
                if (wo.isNullOrEmpty()) com.favlib.tv.sites.SiteMarks.setSeen(e.siteHit, wo != null, e.performerIds, full)
                else {
                    com.favlib.tv.sites.SiteMarks.setOld(e.siteHit, e.performerIds, full, wo)
                    com.favlib.tv.sites.SiteWorks.work(com.favlib.tv.sites.SiteWorkRules.PREFIX + e.siteHit.page)?.let { com.favlib.tv.ui.menus.RateOn.goOn(it.key, com.favlib.tv.sites.SiteWorks.full.value.works) }
                }
                if (full != null) com.favlib.tv.ui.menus.RateOn.mark(full, wo)   // the whole library work, not a clip of it
            }
            item != null -> Graph.watch.markDone(item, wo != null)
            else -> Unit
        }
    }
}

@Composable
fun rememberSmartPlay(nav: AppNav): SmartPlay {
    val scope = rememberCoroutineScope()
    val ctx = LocalContext.current
    return remember(nav) { SmartPlay(nav, scope, ctx) }
}

/** The question («اسألني كل مرة») and the per-card menu (long-press / menu key). */
@Composable
fun SmartPlayDialogs(sp: SmartPlay, /** The cards are suggestions: the menu can turn one away. */ suggested: Boolean = false, inQueue: (BrowseEntry) -> Boolean) {
    sp.ask?.let { e ->
        com.favlib.tv.ui.sites.SourceChoiceDialog(
            title = e.title,
            onCloud = if (e.workKey in com.favlib.tv.cloud.Cloud.state.value.works) ({ sp.ask=null; sp.cloud(e); Unit }) else null,
            onRd = { sp.ask = null; sp.auto(e.copy(page = null),false) },
            onSites = { sp.ask = null; sp.sites(e) },
            onDismiss = { sp.ask = null },
        )
    }
    sp.menu?.let { e -> com.favlib.tv.ui.menus.EntryMenu(e, sp, inQueue(e), suggested, opensPage = false) { sp.menu = null } }
    com.favlib.tv.ui.sites.WhatIsDialog()
}
