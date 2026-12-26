package com.favlib.tv.ui.watch

import androidx.compose.foundation.layout.fillMaxWidth
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.MenuDialog
import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ImageSearch
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.NotInterested
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.RemoveDone
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.material.icons.filled.TravelExplore
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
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
import kotlinx.coroutines.delay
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
    /** «قيّمه» asked for this card. */
    var rating by mutableStateOf<BrowseEntry?>(null)
    /** The library work a card is, or the site video itself: only those can be rated. */
    fun canRate(e: BrowseEntry) = workOf(e) != null || e.siteHit != null
    private fun workOf(e: BrowseEntry) = e.workKey ?: e.link?.takeIf { e.full }
    fun stars(e: BrowseEntry): Double = workOf(e)?.let { Graph.library.work(it)?.rated } ?: e.siteHit?.let { com.favlib.tv.sites.SiteWorks.stars(it.page) } ?: 0.0
    fun rate(e: BrowseEntry, v: Double) {
        val wk = workOf(e)
        val h = e.siteHit
        if (wk != null) Graph.library.rateWork(wk, Math.round(v).toInt()) else if (h != null) com.favlib.tv.sites.SiteMarks.rate(h, e.performerIds, v)
        toast(if (v > 0) "انحفظ تقييمك" else "شلت التقييم")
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
                // what the sites gave so far is kept when the 22 s run out (before, a timeout threw every result away)
                val partial = java.util.concurrent.atomic.AtomicReference<List<com.favlib.tv.sites.SiteHit>>(emptyList())
                val hits = quietly { withTimeoutOrNull(22_000) { Sites.searchAll(q, onPartial = { partial.set(it) }) } } ?: partial.get()
                com.favlib.tv.sites.SitePlay.offer(q, hits)
                // among results that fit equally well: the whole one with the better picture
                val top = hits.firstOrNull()?.score ?: 0.0
                val best = hits.filter { it.score >= top - 0.06 }.maxByOrNull { com.favlib.tv.ui.sites.SiteFeed.grade(it) }
                if (best != null && Browse.pick(false, best.score) == Browse.Pick.SITE) nav.web(best.page, best.title)
                else { toast("ما لقيت رابط أكيد — اختر من المواقع"); nav.sites(q) }
            } finally {
                busy = null
            }
        }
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

    fun toggleQueue(e: BrowseEntry) {
        val wk = e.workKey
        val item = e.itemKey?.let { WatchCache.get(it) }
        when {
            item != null -> Graph.watch.toggleQueue(item)
            wk != null -> Graph.library.setWorkQueued(wk, !e.queued)
            e.siteHit != null -> {
                com.favlib.tv.sites.SiteMarks.toggleSaved(e.siteHit, e.performerIds)
                toast(if (com.favlib.tv.sites.SiteMarks.isSaved(e.siteHit.page)) "انحفظ في «المحفوظة» و«للمشاهدة»" else "شلته من المحفوظة")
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

    fun toggleSeen(e: BrowseEntry) {
        val wk = e.workKey
        val item = e.itemKey?.let { WatchCache.get(it) }
        when {
            wk != null -> Graph.library.setWorkSeen(wk, !e.seen)
            item != null -> Graph.watch.markDone(item, !e.seen)
            e.siteHit != null -> {
                com.favlib.tv.sites.SiteMarks.setSeen(e.siteHit, !e.seen, e.performerIds, e.link?.takeIf { e.full })
                e.link?.let { if (e.full) Graph.library.setWorkSeen(it, !e.seen) }   // the whole library work, not a clip of it
            }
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
    sp.menu?.let { e -> EntryMenu(e, sp, inQueue(e), suggested) }
    sp.rating?.let { e ->
        com.favlib.tv.ui.components.StarPickerDialog(e.title.ifBlank { "تقييمك للعمل" }, sp.stars(e), { sp.rating = null }, { v -> sp.rating = null; sp.rate(e, v) }, step = if (e.workKey == null && e.siteHit != null) 0.5 else 1.0)
    }
    com.favlib.tv.ui.sites.WhatIsDialog()
}

@Composable
private fun EntryMenu(e: BrowseEntry, sp: SmartPlay, queued: Boolean, suggested: Boolean) {
    val first = remember { FocusRequester() }
    fun close() { sp.menu = null }
    val options = remember(e.page, e.siteHit) {
        e.siteHit?.let { com.favlib.tv.sites.SitePlay.note(listOf(it)) }
        e.page?.let { com.favlib.tv.sites.SitePlay.options(it) }.orEmpty()
    }
    var choosing by remember { mutableStateOf(false) }
    if (choosing && options.isNotEmpty()) {
        com.favlib.tv.ui.sites.SourcePicker(options.first(), { choosing = false }, similar = { close(); sp.similar(e) }) {
            close(); sp.choose(options.first(), it)
        }
        return
    }
    MenuDialog({ close() }) {
        Column(
            Modifier.freshPress().width(460.dp).heightIn(max = 500.dp).background(Fav.surface, com.favlib.tv.ui.theme.Radius.panel).padding(horizontal = 12.dp, vertical = 10.dp)
                .verticalScroll(rememberScrollState()).padding(vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(e.title.ifBlank { "بدون عنوان" }, style = FavType.section, color = Fav.text, maxLines = 2, modifier = Modifier.padding(horizontal = 16.dp))
            if (e.why.isNotBlank()) Text(e.why.replace(" · ", "، "), style = FavType.meta, color = Fav.muted, maxLines = 2, modifier = Modifier.padding(horizontal = 16.dp))
            val w = Modifier.fillMaxWidth()
            // play actions first …
            FavButton("شغّل أفضل مصدر", { close(); sp.auto(e) }, w.focusRequester(first), icon = Icons.Filled.PlayArrow, primary = true)
            if (e.page == null || e.workKey != null || e.itemKey != null) {
                FavButton("من ريل ديبريد والإضافات", { close(); sp.addons(e) }, w, icon = Icons.Filled.Bolt, sub = "كل الروابط واختر بنفسك")
            }
            FavButton(if (options.size > 1) "كل المصادر (${options.size})" else "من المواقع", { if (options.size > 1) choosing = true else { close(); sp.sites(e) } }, w, icon = Icons.Filled.Language,
                sub = if (options.size > 1) options.joinToString("، ") { it.site.name } else if (e.page != null) "افتح الصفحة" else com.favlib.tv.ui.sites.enabledSitesLine())
            // a site video, or a work (or a «كمّل» entry of a site) to find others like it from
            if (e.siteHit != null || (e.workKey != null && e.performerIds.isNotEmpty()) || e.itemKey?.startsWith("site:") == true)
                FavButton("مثل هذا", { close(); sp.similar(e) }, w, icon = Icons.Filled.AutoAwesome, sub = "فيديوهات تشبهه من المواقع")
            e.siteHit?.takeIf { com.favlib.tv.sites.Rescue.lost(it.page) }?.let { h ->
                FavButton("دوّر له نسخة", { close(); sp.rescue(h) }, w, icon = Icons.Filled.TravelExplore, sub = com.favlib.tv.sites.Rescue.GONE)
            }
            // … then the list actions
            MenuDivider()
            if (e.page == null || e.siteHit != null) {
                FavButton(if (queued) "شيله من «للمشاهدة»" else "أضفه لـ«للمشاهدة»", { close(); sp.toggleQueue(e) }, w,
                    icon = if (queued) Icons.Filled.BookmarkRemove else Icons.Filled.BookmarkAdd, dense = true)
                FavButton(if (e.seen) "ما شفته" else "علّمه شفته", { close(); sp.toggleSeen(e) }, w,
                    icon = if (e.seen) Icons.Filled.RemoveDone else Icons.Filled.CheckCircle, dense = true)
                if (sp.canRate(e)) FavButton(if (sp.stars(e) > 0) "غيّر التقييم" else "قيّمه", { close(); sp.rating = e }, w, icon = Icons.Filled.Star, dense = true)
            }
            e.siteHit?.let { h ->
                FavButton("تابع القناة", { close(); sp.follow(h) }, w, icon = Icons.Filled.Subscriptions, dense = true)
                FavButton("وش هذا الفيديو؟", { close(); com.favlib.tv.ui.sites.WhatIsThis.open(h.page, h.title, e.performerIds) }, w, icon = Icons.Filled.ImageSearch, dense = true)
                FavButton("أخفه", { close(); com.favlib.tv.sites.SiteMarks.hide(h) }, w, icon = Icons.Filled.VisibilityOff, dense = true)
                e.performerIds.firstOrNull()?.let { pid ->
                    val who = remember(pid) { runCatching { Graph.library.performer(pid)?.name }.getOrNull().orEmpty() }
                    FavButton("مو $who", { close(); com.favlib.tv.sites.SiteMarks.notHer(h, pid) }, w, icon = Icons.Filled.PersonOff, dense = true)
                }
            }
            if (suggested) FavButton("لا تقترح لي هذا", {
                close()
                com.favlib.tv.sites.SiteMarks.ignore(com.favlib.tv.watch.Ignored.key(e), true, e.title)
                sp.say("ما عاد يطلع لك في الاقتراحات. ترجّعه من الإعدادات")
            }, w, icon = Icons.Filled.NotInterested, dense = true)
            if (e.page == null || e.link != null) FavButton("صفحة العمل", { close(); e.link?.let { sp.openWork(it) } ?: sp.openPage(e, null) }, w, icon = Icons.Filled.Info, dense = true)
        }
    }
    LaunchedEffect(Unit) { delay(60); first.tryFocus() }
}

/** Between the play actions and the list actions. */
@Composable
private fun MenuDivider() {
    androidx.compose.foundation.layout.Box(Modifier.padding(horizontal = 16.dp, vertical = 6.dp).fillMaxWidth().height(1.dp).background(Fav.line))
}
