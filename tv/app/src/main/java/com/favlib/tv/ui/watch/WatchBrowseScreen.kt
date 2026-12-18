@file:OptIn(ExperimentalLayoutApi::class, ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.watch

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.speech.RecognizerIntent
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.Work
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.BrowseFilter
import com.favlib.tv.watch.BrowseSort
import com.favlib.tv.watch.BrowseSrc
import com.favlib.tv.watch.BrowseTab
import com.favlib.tv.watch.DateRange
import com.favlib.tv.watch.DurRange
import com.favlib.tv.watch.HomeInput
import com.favlib.tv.watch.HomeRowSpec
import com.favlib.tv.watch.HomeRows
import com.favlib.tv.watch.Prefetch
import com.favlib.tv.watch.SavedView
import com.favlib.tv.watch.SourceFilter
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.WatchLocalPrefs
import com.favlib.tv.watch.canPlay
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.LocalDate

/** Process-wide visit counter (rotates «لك» like the old home did). */
private object BrowseVisits { var n = 0 }

/**
 * «المشاهدة»: a browser instead of endless rows. Top: search (keyboard / voice), the seven tabs, «حدّث».
 * Then «فلترة» (side panel), sort, saved views. Each tab is a lazy grid; the entries and the filtering are
 * computed off the main thread and capped ([Browse.CAP]). OK plays the best source, long-press / menu key opens
 * the card's menu (choose the source, «للمشاهدة», seen, the work page).
 */
@Composable
fun WatchBrowseScreen(nav: AppNav) {
    val ctx = LocalContext.current
    remember { WatchLocalPrefs.attach(ctx); true }
    val addons by Graph.watch.addons.collectAsState()
    val feed by WatchFeed.items.collectAsState()
    val loading by WatchFeed.loading.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val history by Graph.watch.history.collectAsState()
    val queue by Graph.watch.queue.collectAsState()
    val ready by Prefetch.readyKeys.collectAsState()
    val views by WatchLocalPrefs.views.collectAsState()
    val askEvery by WatchLocalPrefs.askSource.collectAsState()
    val enabledCount = addons.count { it.on }
    val hasAddons = enabledCount > 0
    val today = remember { LocalDate.now() }

    var refreshTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(enabledCount, refreshTick) {
        WatchFeed.attach(ctx)
        if (hasAddons) WatchFeed.load(force = refreshTick > 0)
    }

    var tabId by rememberSaveable { mutableStateOf(WatchLocalPrefs.lastTab) }
    val tab = BrowseTab.of(tabId)
    var filtersJson by rememberSaveable { mutableStateOf("") }
    val filters = remember(filtersJson) { Browse.decodeFilters(filtersJson) }
    val f = filters[tab.id] ?: Browse.defaultFilter(tab)
    var activeView by rememberSaveable { mutableStateOf<String?>(null) }
    var panel by rememberSaveable { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
    fun setFilter(nf: BrowseFilter) {
        filtersJson = Browse.encodeFilters(filters + (tab.id to nf))
        activeView = null
    }
    fun selectTab(t: BrowseTab) {
        tabId = t.id
        WatchLocalPrefs.lastTab = t.id
        activeView = null
    }
    fun applyView(v: SavedView) {
        val t = BrowseTab.of(v.tab)
        tabId = t.id
        WatchLocalPrefs.lastTab = t.id
        filtersJson = Browse.encodeFilters(filters + (t.id to v.filter))
        activeView = v.name
    }

    // the «لك» order comes from the old home planning (relevance; cached per library / history / day / visit)
    val visit = rememberSaveable { BrowseVisits.n++ }
    val input = remember(lib, history, visit) { HomeInput(lib, history, today, visit) }
    val plan by produceState(initialValue = HomeRows.cached(input) ?: emptyList(), input) {
        value = withContext(Dispatchers.Default) { HomeRows.planCached(input) }
    }

    // only confirmed adults are offered or searched
    val adults = remember(lib) {
        lib.performers.filter { it.name.isNotBlank() && !isMinorBirth(it.birth, today) }
            .sortedWith(compareByDescending<Performer> { it.fav }.thenByDescending { it.rating })
    }
    val favIds = remember(adults) { adults.filter { it.fav || it.rating >= 4.0 }.map { it.id } }

    // per-performer results from the add-ons and the sites (fetched when a tab needs them)
    val perfAddon = remember { mutableStateMapOf<String, List<WatchItem>>() }
    val perfSites = remember { mutableStateMapOf<String, List<SiteHit>>() }
    val wideDone = remember { HashSet<String>() }   // performers already searched on ALL sites (the «من المواقع» tab)
    val deepDone = remember { HashSet<String>() }   // … and their following result pages
    val wanted = when (tab) {
        BrowseTab.Performers -> f.performers.take(4)
        BrowseTab.Sites -> f.performers.ifEmpty { favIds }.take(6)
        else -> emptyList()
    }
    LaunchedEffect(wanted, hasAddons, tab) {
        val firstPass = ArrayList<kotlinx.coroutines.Job>()
        for (pid in wanted) {
            val perf = adults.firstOrNull { it.id == pid } ?: continue
            val name = perf.name
            if (tab == BrowseTab.Performers && hasAddons && pid !in perfAddon) launch {
                val l = runCatching { withTimeoutOrNull(25_000) { WatchFeed.forPerformer(pid) } }.getOrNull().orEmpty()
                WatchCache.putAll(l)
                perfAddon[pid] = l
            }
            // site results stream in as each site answers (at most ~1.5 updates a second; marked done only when complete)
            val wide = tab == BrowseTab.Sites
            if (pid !in perfSites || (wide && pid !in wideDone)) firstPass += launch {
                try {
                    com.favlib.tv.ui.sites.SiteFeed.stream(name, wide = wide, limit = if (wide) Int.MAX_VALUE else 20, aliases = perf.aliases)
                        .collect { perfSites[pid] = it; kotlinx.coroutines.delay(700) }
                    if (wide) wideDone.add(pid)
                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { if (pid !in perfSites) perfSites[pid] = emptyList() }
            }
        }
        // «من المواقع»: once every first page is in, the following result pages, one performer at a time
        if (tab == BrowseTab.Sites) {
            firstPass.joinAll()
            for (pid in wanted) {
                if (pid in deepDone) continue
                val perf = adults.firstOrNull { it.id == pid } ?: continue
                try {
                    com.favlib.tv.ui.sites.SiteFeed.stream(perf.name, wide = true, limit = Int.MAX_VALUE, aliases = perf.aliases, deep = true)
                        .collect { perfSites[pid] = it; kotlinx.coroutines.delay(1_000) }
                    deepDone.add(pid)
                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { }
            }
        }
    }
    val addonSnap = perfAddon.toMap()
    val sitesSnap = perfSites.toMap()

    val base by produceState(initialValue = emptyList<BrowseEntry>(), tab, lib, history, queue, feed, ready, plan, addonSnap, sitesSnap, f.performers, favIds) {
        value = withContext(Dispatchers.Default) {
            BrowseData(lib, history, queue.items, feed, ready, today).entries(tab, plan, addonSnap, sitesSnap, f.performers, favIds)
        }
    }
    var computing by remember { mutableStateOf(true) }
    val shown by produceState(initialValue = emptyList<BrowseEntry>(), base, f, tab) {
        computing = true
        value = withContext(Dispatchers.Default) { Browse.apply(base, f, today, cap = if (tab == BrowseTab.Sites) Browse.SITES_CAP else Browse.CAP) }
        computing = false
    }

    val sp = rememberSmartPlay(nav)
    val queueKeys = remember(queue) { queue.items.map { it.key }.toHashSet() }
    SmartPlayDialogs(sp) { e -> e.queued || (e.itemKey != null && e.itemKey in queueKeys) }

    // focus: back on the card you left, else the current tab
    val mem = rememberFocusMemory()
    val tabFocus = remember { FocusRequester() }
    val setupFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        withFrameNanos { }
        if (mem.restoreKey != null) {
            repeat(15) {
                if (mem.restore()) return@LaunchedEffect
                kotlinx.coroutines.delay(100)
            }
        }
        if (!tabFocus.tryFocus()) setupFocus.tryFocus()
    }

    // voice search: the system recognizer, results go to the search screen
    val canVoice = remember { hasVoice(ctx) }
    val voice = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { res ->
        val heard = res.data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull { it.isNotBlank() }?.trim()
        if (res.resultCode == Activity.RESULT_OK && heard != null) nav.watchSearch(heard)
    }
    fun listen() { runCatching { voice.launch(voiceIntentAr()) } }

    Column(
        Modifier
            .fillMaxSize()
            .background(Fav.bg)
            .onPreviewKeyEvent { ev ->
                val code = ev.nativeKeyEvent.keyCode
                if (canVoice && ev.type == KeyEventType.KeyDown &&
                    (code == AndroidKeyEvent.KEYCODE_SEARCH || code == AndroidKeyEvent.KEYCODE_VOICE_ASSIST)
                ) { listen(); true } else false
            },
    ) {
        // 1: search · tabs · refresh
        Row(
            Modifier.fillMaxWidth().padding(start = Dims.padH, end = Dims.padH, top = Dims.padTop),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            FavButton("ابحث", { nav.watchSearch("") }, Modifier.focusKey(mem, "search"), icon = Icons.Filled.Search)
            if (canVoice) FavButton("", { listen() }, Modifier.focusKey(mem, "mic"), icon = Icons.Filled.Mic)
            LazyRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(BrowseTab.values().toList(), key = { it.id }) { t ->
                    FavChip(
                        t.title, selected = t == tab, onClick = { selectTab(t) },
                        modifier = (if (t == tab) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "tab:" + t.id),
                        dense = true,
                    )
                }
            }
            if (hasAddons) FavButton(if (loading) "أحدّث…" else "", { refreshTick += 1 }, Modifier.focusKey(mem, "refresh"), icon = Icons.Filled.Refresh)
        }
        // 2: filter · sort · saved views · save
        Row(
            Modifier.fillMaxWidth().padding(start = Dims.padH, end = Dims.padH, top = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            val n = f.activeCount
            FavButton(if (n > 0) "فلترة ($n)" else "فلترة", { panel = true }, Modifier.focusKey(mem, "filter"), icon = Icons.Filled.FilterList, primary = n > 0)
            val sort = BrowseSort.of(f.sort)
            FavButton(
                sort.title, { setFilter(f.copy(sort = BrowseSort.values()[(sort.ordinal + 1) % BrowseSort.values().size].id)) },
                Modifier.focusKey(mem, "sort"), icon = Icons.AutoMirrored.Filled.Sort,
            )
            LazyRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(views, key = { "v:" + it.name }) { v ->
                    FavChip(v.name, selected = v.name == activeView, onClick = { applyView(v) }, modifier = Modifier.focusKey(mem, "view:" + v.name), dense = true)
                }
            }
            val cur = activeView
            if (cur != null) {
                FavButton("احذف العرض", { WatchLocalPrefs.setViews(views.filterNot { it.name == cur }); activeView = null }, Modifier.focusKey(mem, "delview"), icon = Icons.Filled.Delete)
            } else {
                FavButton("احفظ العرض", { saving = true }, Modifier.focusKey(mem, "save"), icon = Icons.Filled.BookmarkAdd)
            }
        }
        // 2b: quick toggles — the most used filters one press away (the side panel keeps the full set)
        LazyRow(
            contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, top = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val quick = listOf(
                QuickF("unseen", "ما شفته", f.unseen) { f.copy(unseen = !f.unseen) },
                QuickF("cached", "جاهز في ريل ديبريد", f.cached) { f.copy(cached = !f.cached) },
                QuickF("rd", "ريل ديبريد", f.source == SourceFilter.RD.id) { f.copy(source = if (f.source == SourceFilter.RD.id) SourceFilter.ALL.id else SourceFilter.RD.id) },
                QuickF("sites", "المواقع", f.source == SourceFilter.SITES.id) { f.copy(source = if (f.source == SourceFilter.SITES.id) SourceFilter.ALL.id else SourceFilter.SITES.id) },
                QuickF("hd", "1080 وفوق", f.quality >= 1080) { f.copy(quality = if (f.quality >= 1080) 0 else 1080) },
                QuickF("4k", "4K", f.quality >= 2160) { f.copy(quality = if (f.quality >= 2160) 0 else 2160) },
                QuickF("short", "قصير", f.dur == DurRange.SHORT.id) { f.copy(dur = if (f.dur == DurRange.SHORT.id) DurRange.ANY.id else DurRange.SHORT.id) },
                QuickF("long", "أكثر من ساعة", f.dur == DurRange.XL.id) { f.copy(dur = if (f.dur == DurRange.XL.id) DurRange.ANY.id else DurRange.XL.id) },
                QuickF("week", "آخر أسبوع", f.date == DateRange.WEEK.id) { f.copy(date = if (f.date == DateRange.WEEK.id) DateRange.ANY.id else DateRange.WEEK.id) },
                QuickF("month", "آخر شهر", f.date == DateRange.MONTH.id) { f.copy(date = if (f.date == DateRange.MONTH.id) DateRange.ANY.id else DateRange.MONTH.id) },
            )
            items(quick, key = { "q:" + it.id }) { q ->
                FavChip(q.label, selected = q.on, onClick = { setFilter(q.flip()) }, modifier = Modifier.focusKey(mem, "q:" + q.id), dense = true)
            }
        }
        // 3: the tab's own picker
        TabPicker(tab, f, adults, base, mem, ::setFilter)
        if (!hasAddons) NoAddons(nav, setupFocus)
        // status line
        val status = when {
            computing && shown.isEmpty() -> "أجهّز…"
            shown.isEmpty() -> emptyText(tab, f)
            else -> "${shown.size}${if (shown.size >= (if (tab == BrowseTab.Sites) Browse.SITES_CAP else Browse.CAP)) "+" else ""} عمل" + (if (askEvery) " · يسألك قبل التشغيل" else " · اضغط وأشغّل لك أفضل مصدر، مطوّل للخيارات")
        }
        Text(status, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(start = Dims.padH, end = Dims.padH, top = 8.dp))
        if (shown.isEmpty() && f.activeCount > 0 && !computing) {
            FavButton("امسح الفلاتر", { setFilter(Browse.defaultFilter(tab).copy(sort = f.sort)) }, Modifier.padding(start = Dims.padH, top = 8.dp).focusKey(mem, "clear"), icon = Icons.Filled.FilterList)
        }
        LazyVerticalGrid(
            columns = GridCells.Fixed(4),
            modifier = Modifier.fillMaxWidth().weight(1f),
            contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, top = 12.dp, bottom = 48.dp),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            items(shown, key = { it.id }) { e ->
                BrowseCard(
                    e,
                    onClick = { sp.play(e) },
                    onMenu = { sp.menu = e },
                    busy = sp.busy == e.id,
                    modifier = Modifier.focusKey(mem, "e:" + e.id),
                )
            }
        }
    }

    if (panel) {
        FilterPanel(
            f = f, tab = tab, base = base, adults = adults, askEvery = askEvery,
            onChange = ::setFilter,
            onClear = { setFilter(Browse.defaultFilter(tab).copy(sort = f.sort)) },
            onClose = { panel = false },
        )
    }
    if (saving) {
        SaveViewDialog(
            suggested = Browse.autoName(tab, f),
            onSave = { name ->
                val v = SavedView(name, tab.id, f)
                WatchLocalPrefs.setViews(Browse.saveView(views, v))
                saving = false
                activeView = name.trim()
            },
            onDismiss = { saving = false },
        )
    }
}

private fun emptyText(tab: BrowseTab, f: BrowseFilter): String = when {
    f.activeCount > 0 -> "ما فيه شي يطابق الفلاتر"
    tab == BrowseTab.Continue -> "ما فيه شي وقفت في نصه"
    tab == BrowseTab.Watchlist -> "قائمة «للمشاهدة» فاضية — اضغط مطوّل على أي عمل وأضفه"
    tab == BrowseTab.Sites -> "أدوّر في المواقع… اختر ممثلة من فوق لو طال"
    tab == BrowseTab.Duos -> "ما لقيت ثنائيات في مكتبتك"
    else -> "ما فيه شي هنا للحين"
}

// ── entries (built on Dispatchers.Default) ──────────────────────────────────────────────────────────

private class BrowseData(
    val lib: LibrarySnapshot,
    val history: Map<String, WatchProgress>,
    val queue: List<WatchItem>,
    val feed: List<WatchItem>,
    val ready: Set<String>,
    val today: LocalDate,
) {
    private val minors = lib.performers.filter { isMinorBirth(it.birth, today) }.map { it.id }.toHashSet()
    private val works = lib.works.filter { w -> w.who.none { it in minors } }
    private val worksByKey = works.associateBy { it.key }
    private val queueKeys = queue.map { it.key }.toHashSet()
    private val doneKeys = HashSet<String>().apply {
        for (h in history.values) if (h.done) (h.item.workKey ?: h.item.key.takeIf { it.startsWith("w:") }?.removePrefix("w:"))?.let { add(it) }
    }
    /** library work key → a known add-on item for it */
    private val index = HashMap<String, WatchItem>().apply {
        for (x in feed) x.workKey?.let { putIfAbsent(it, x) }
        for (h in history.values) h.item.workKey?.let { putIfAbsent(it, h.item) }
        for (x in queue) x.workKey?.let { putIfAbsent(it, x) }
    }
    private val todayS = today.toString()

    private fun released(w: Work) = !w.upc && (w.date.isEmpty() || w.date <= todayS)

    fun work(w: Work, match: Double = 0.0): BrowseEntry {
        val linked = index[w.key]
        val extra = linked?.let { item(it) }
        val e = BrowseEntry(
            id = "w:" + w.key, title = w.t, date = w.date, durSec = w.minutes * 60, performerIds = w.who, studio = w.s,
            tags = w.tg, rating = w.r.toDouble(), seen = w.seen || w.key in doneKeys, queued = w.q,
            sources = setOf(BrowseSrc.LIBRARY), match = match, poster = w.p, workKey = w.key, itemKey = linked?.key,
        )
        return if (extra == null) e else Browse.merge(listOf(listOf(e, extra.copy(id = e.id)))).first()
    }

    fun item(x: WatchItem, match: Double = 0.0): BrowseEntry {
        val streams = WatchFeed.cachedStreams(x.key)?.filter { canPlay(it) }
        val cached = x.key in ready || streams?.any { it.cached } == true
        val w = x.workKey?.let { worksByKey[it] }
        val pr = history[x.key]
        return BrowseEntry(
            id = x.workKey?.let { "w:$it" } ?: x.key, title = x.title.ifBlank { w?.t.orEmpty() }, date = x.date.ifEmpty { w?.date.orEmpty() },
            durSec = w?.let { it.minutes * 60 }?.takeIf { it > 0 } ?: (pr?.len?.toInt() ?: 0),
            quality = streams?.maxOfOrNull { it.resolution } ?: 0, performerIds = x.performerIds,
            studio = x.studio.ifBlank { w?.s.orEmpty() }, tags = w?.tg.orEmpty(), rating = (w?.r ?: 0).toDouble(),
            seen = pr?.done == true || w?.seen == true, cached = cached, queued = x.key in queueKeys || w?.q == true,
            sources = if (cached) setOf(BrowseSrc.ADDON, BrowseSrc.RD) else setOf(BrowseSrc.ADDON), match = match,
            poster = httpsRef(x.poster).ifEmpty { w?.p.orEmpty() }, workKey = x.workKey, itemKey = x.key,
            progress = if (pr != null && !pr.done) pr.fraction else 0.0,
        )
    }

    /** Every library performer in a site video (site cast list + title, whole names; one-word aliases only when forced). */
    private val siteMatcher by lazy { com.favlib.tv.watch.PerformerMatcher(lib.performers, strictAliases = true) }

    /**
     * A site result found for [pid]: dropped when she isn't really in it (or a minor of the library is); otherwise it
     * carries every library performer in it, [pid] first, so the card can name them all.
     */
    private fun site(h: SiteHit, pid: String): BrowseEntry? {
        val ids = siteMatcher.matchSite(h.title, h.names)
        if (pid !in ids || ids.any { it in minors }) return null
        return BrowseEntry(
            id = "site:" + h.page, title = h.title, durSec = h.durSec, performerIds = listOf(pid) + ids.filter { it != pid },
            sources = setOf(BrowseSrc.SITE), match = h.score.coerceIn(0.0, 1.0), poster = h.thumb, page = h.page, siteName = h.site.name,
        )
    }

    private fun ranked(l: List<BrowseEntry>): List<BrowseEntry> = l.mapIndexed { i, e -> e.copy(match = maxOf(e.match, 1.0 - i.toDouble() / maxOf(1, l.size))) }

    private fun okItem(x: WatchItem) = x.performerIds.none { it in minors }

    fun entries(
        tab: BrowseTab,
        plan: List<HomeRowSpec>,
        perfAddon: Map<String, List<WatchItem>>,
        perfSites: Map<String, List<SiteHit>>,
        picked: List<String>,
        favIds: List<String>,
    ): List<BrowseEntry> {
        val out: List<BrowseEntry> = when (tab) {
            BrowseTab.ForYou -> {
                val fromPlan = plan.flatMap { r ->
                    when (r) {
                        is HomeRowSpec.Works -> r.works
                        is HomeRowSpec.Duos -> r.duos.take(3).flatMap { it.works.take(4) }
                        else -> emptyList()
                    }
                }.distinctBy { it.key }.map { work(it) }
                val fresh = feed.asSequence().filter { okItem(it) }.map { item(it) }.filter { !it.seen }.take(80).toList()
                Browse.merge(listOf(ranked(fromPlan), fresh.map { it.copy(match = it.match * 0.5) }))
            }
            BrowseTab.Continue -> ranked(continueList(history).map { item(it.item) }.filter { it.performerIds.none { p -> p in minors } })
            BrowseTab.Performers -> {
                val ids = picked.ifEmpty { favIds }.toHashSet()
                Browse.merge(listOf(
                    works.filter { w -> released(w) && w.who.any { it in ids } }.map { work(it) },
                    feed.filter { x -> okItem(x) && x.performerIds.any { it in ids } }.map { item(it) },
                    picked.flatMap { perfAddon[it].orEmpty() }.filter { okItem(it) }.map { item(it) },
                    picked.flatMap { pid -> perfSites[pid].orEmpty().mapNotNull { site(it, pid) } },
                ))
            }
            BrowseTab.Studios -> Browse.merge(listOf(
                works.filter { released(it) && it.s.isNotBlank() }.map { work(it) },
                feed.filter { okItem(it) && it.studio.isNotBlank() }.map { item(it) },
            ))
            BrowseTab.Duos -> Browse.merge(listOf(
                works.filter { w -> released(w) && w.who.distinct().size >= 2 }.map { work(it) },
                feed.filter { okItem(it) && it.performerIds.size >= 2 }.map { item(it) },
            ))
            BrowseTab.Sites -> {
                val ids = picked.ifEmpty { favIds }.take(6)
                Browse.merge(ids.map { pid -> perfSites[pid].orEmpty().mapNotNull { site(it, pid) } })
            }
            BrowseTab.Watchlist -> Browse.merge(listOf(
                queue.filter { okItem(it) }.map { item(it) },
                works.filter { it.q && !it.seen }.map { work(it) },
            ))
        }
        return out
    }
}

// ── the tab's own picker row ────────────────────────────────────────────────────────────────────────

@Composable
private fun TabPicker(
    tab: BrowseTab,
    f: BrowseFilter,
    adults: List<Performer>,
    base: List<BrowseEntry>,
    mem: com.favlib.tv.ui.components.FocusMemory,
    setFilter: (BrowseFilter) -> Unit,
) {
    val pad = Modifier.fillMaxWidth().padding(top = 10.dp)
    val rowPad = PaddingValues(horizontal = Dims.padH)
    when (tab) {
        BrowseTab.Performers, BrowseTab.Sites -> {
            val list = remember(adults) { adults.take(60) }
            LazyRow(pad, contentPadding = rowPad, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(list, key = { it.id }) { p ->
                    val on = p.id in f.performers
                    FavChip(
                        p.name, selected = on,
                        onClick = { setFilter(f.copy(performers = if (on) f.performers - p.id else f.performers + p.id, allPerformers = false)) },
                        modifier = Modifier.focusKey(mem, "pick:" + p.id), dense = true,
                    )
                }
            }
        }
        BrowseTab.Studios -> {
            val studios = remember(base) { Browse.studios(base, 40) }
            LazyRow(pad, contentPadding = rowPad, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(studios, key = { it.value }) { s ->
                    val on = f.studio.equals(s.value, ignoreCase = true)
                    FavChip(s.value, selected = on, onClick = { setFilter(f.copy(studio = if (on) "" else s.value)) },
                        modifier = Modifier.focusKey(mem, "studio:" + s.value), secondary = "${s.count}", dense = true)
                }
            }
        }
        BrowseTab.Duos -> {
            val byId = remember(adults) { adults.associateBy { it.id } }
            val duos = remember(base, byId) { Browse.duos(base, byId.keys) }
            LazyRow(pad, contentPadding = rowPad, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                items(duos, key = { it.first.first + "|" + it.first.second }) { (pair, n) ->
                    val ids = listOf(pair.first, pair.second)
                    val on = f.allPerformers && f.performers.toSet() == ids.toSet()
                    FavChip(
                        "${byId[pair.first]?.name.orEmpty()} و ${byId[pair.second]?.name.orEmpty()}", selected = on,
                        onClick = { setFilter(if (on) f.copy(performers = emptyList(), allPerformers = false) else f.copy(performers = ids, allPerformers = true)) },
                        modifier = Modifier.focusKey(mem, "duo:" + pair.first + "|" + pair.second), secondary = "$n", dense = true,
                    )
                }
            }
        }
        else -> Unit
    }
}

// ── card ────────────────────────────────────────────────────────────────────────────────────────────

@Composable
internal fun BrowseCard(e: BrowseEntry, onClick: () -> Unit, onMenu: () -> Unit, busy: Boolean, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(12.dp)
    val sub = remember(e.id) {
        val names = e.performerIds.take(2).mapNotNull { id -> runCatching { Graph.library.performer(id)?.name }.getOrNull() }.joinToString(" · ")
        listOf(isolate(names), e.date.take(10)).filter { it.isNotBlank() }.joinToString(" · ")
    }
    Card(
        onClick = onClick,
        onLongClick = onMenu,
        modifier = modifier.onPreviewKeyEvent { ev ->
            if (ev.type == KeyEventType.KeyDown && ev.nativeKeyEvent.keyCode == AndroidKeyEvent.KEYCODE_MENU) { onMenu(); true } else false
        },
        shape = CardDefaults.shape(shape = shape),
        colors = CardDefaults.colors(containerColor = Fav.surface, contentColor = Fav.text, focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape)),
    ) {
        Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f)) {
            FavImage(httpsRef(e.poster), 220.dp, 124.dp, Modifier.fillMaxSize(), alignment = Alignment.Center)
            if (e.seen && !busy) {
                Box(Modifier.fillMaxSize().background(Color(0x59000000)))
                SeenBadge(Modifier.align(Alignment.TopEnd).padding(6.dp))
            }
            Row(Modifier.align(Alignment.TopStart).padding(6.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                if (e.cached) Pill("جاهز", bg = Fav.gold, fg = Color.Black)
                if (e.quality > 0) Pill(Browse.qualityLabel(e.quality), bg = Color(0xB3000000))
                if (BrowseSrc.SITE in e.sources) {
                    // «Eporner · Ana, Mia»: the site and every one of my performers in the video
                    val label = remember(e.siteName, e.performerIds) {
                        Browse.siteLabel(e.siteName, e.performerIds.mapNotNull { id -> runCatching { Graph.library.performer(id)?.name }.getOrNull() })
                    }
                    Pill(isolate(label), bg = Color(0xB3000000))
                }
            }
            if (e.durSec > 0) {
                Pill(fmtTime(e.durSec.toDouble()), bg = Color(0xB3000000), modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp))
            }
            if (e.progress > 0) ProgressLine(e.progress.toFloat(), Modifier.align(Alignment.BottomCenter).fillMaxWidth())
            if (busy) {
                Box(Modifier.fillMaxSize().background(Color(0x99000000)), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Spinner(30.dp)
                        Text("أدوّر على أفضل مصدر…", style = MaterialTheme.typography.bodySmall, color = Color.White)
                    }
                }
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            Text(e.title.ifBlank { "بدون عنوان" }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (sub.isNotEmpty()) Text(sub, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// ── filter side panel ───────────────────────────────────────────────────────────────────────────────

@Composable
private fun FilterPanel(
    f: BrowseFilter,
    tab: BrowseTab,
    base: List<BrowseEntry>,
    adults: List<Performer>,
    askEvery: Boolean,
    onChange: (BrowseFilter) -> Unit,
    onClear: () -> Unit,
    onClose: () -> Unit,
) {
    val first = remember { FocusRequester() }
    val studios = remember(base) { Browse.studios(base, 24) }
    val tags = remember(base) { Browse.tags(base, 30) }
    val perf = remember(base, adults) {
        val count = HashMap<String, Int>()
        for (e in base) for (id in e.performerIds) count[id] = (count[id] ?: 0) + 1
        adults.filter { it.id in count }.sortedByDescending { count[it.id] ?: 0 }.take(30).map { it to (count[it.id] ?: 0) }
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize()) {
            LazyColumn(
                Modifier.align(Alignment.CenterStart).width(470.dp).fillMaxHeight().background(Fav.surface),
                contentPadding = PaddingValues(horizontal = 26.dp, vertical = 24.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                item { Text("فلترة «${tab.title}»", style = MaterialTheme.typography.headlineSmall, color = Fav.text) }
                item {
                    Section("المصدر") {
                        for ((i, s) in SourceFilter.values().withIndex()) {
                            FavChip(s.title, f.source == s.id, { onChange(f.copy(source = s.id)) },
                                if (i == 0) Modifier.focusRequester(first) else Modifier, dense = true)
                        }
                    }
                }
                item {
                    Section("الجودة") {
                        for (q in listOf(0, 720, 1080, 2160)) FavChip(Browse.qualityLabel(q), f.quality == q, { onChange(f.copy(quality = q)) }, dense = true)
                    }
                }
                item { Section("المدة") { for (d in DurRange.values()) FavChip(d.title, f.dur == d.id, { onChange(f.copy(dur = d.id)) }, dense = true) } }
                item { Section("التاريخ") { for (d in DateRange.values()) FavChip(d.title, f.date == d.id, { onChange(f.copy(date = d.id)) }, dense = true) } }
                item {
                    Section("خيارات") {
                        FavChip("ما شفته بس", f.unseen, { onChange(f.copy(unseen = !f.unseen)) }, dense = true)
                        FavChip("جاهز في ريل ديبريد", f.cached, { onChange(f.copy(cached = !f.cached)) }, dense = true)
                    }
                }
                item { Section("الترتيب") { for (s in BrowseSort.values()) FavChip(s.title, f.sort == s.id, { onChange(f.copy(sort = s.id)) }, dense = true) } }
                if (perf.isNotEmpty()) item {
                    Section("الممثلات") {
                        for ((p, n) in perf) {
                            val on = p.id in f.performers
                            FavChip(p.name, on, { onChange(f.copy(performers = if (on) f.performers - p.id else f.performers + p.id)) }, secondary = "$n", dense = true)
                        }
                        if (f.performers.size >= 2) {
                            FavChip(if (f.allPerformers) "كلهن مع بعض" else "أي وحدة منهن", f.allPerformers, { onChange(f.copy(allPerformers = !f.allPerformers)) }, dense = true)
                        }
                    }
                }
                if (studios.isNotEmpty()) item {
                    Section("الاستديو") {
                        FavChip("الكل", f.studio.isBlank(), { onChange(f.copy(studio = "")) }, dense = true)
                        for (s in studios) {
                            val on = f.studio.equals(s.value, ignoreCase = true)
                            FavChip(s.value, on, { onChange(f.copy(studio = if (on) "" else s.value)) }, secondary = "${s.count}", dense = true)
                        }
                    }
                }
                if (tags.isNotEmpty()) item {
                    Section("الوسوم") {
                        for (t in tags) {
                            val on = f.tags.any { it.equals(t.value, ignoreCase = true) }
                            FavChip("#" + t.value, on, { onChange(f.copy(tags = if (on) f.tags.filterNot { it.equals(t.value, ignoreCase = true) } else f.tags + t.value)) }, dense = true)
                        }
                    }
                }
                item {
                    Section("التشغيل") {
                        FavChip("اسألني كل مرة", askEvery, { WatchLocalPrefs.setAskSource(!askEvery) }, icon = Icons.Filled.Settings, dense = true)
                    }
                }
                item {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        FavButton("تم", onClose, primary = true)
                        FavButton("امسح الفلاتر", onClear, icon = Icons.Filled.FilterList)
                    }
                }
            }
        }
    }
    LaunchedEffect(Unit) { kotlinx.coroutines.delay(60); first.tryFocus() }
}

@Composable
private fun Section(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, style = MaterialTheme.typography.titleMedium, color = Fav.gold)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) { content() }
    }
}

// ── save a view ─────────────────────────────────────────────────────────────────────────────────────

@Composable
private fun SaveViewDialog(suggested: String, onSave: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(suggested) }
    val saveFocus = remember { FocusRequester() }
    var focused by remember { mutableStateOf(false) }
    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.width(560.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(26.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("احفظ هالعرض", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
            Text("يطلع لك فوق كزر — بنفس التبويب والفلاتر والترتيب.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            val shape = RoundedCornerShape(12.dp)
            BasicTextField(
                value = name, onValueChange = { name = it.take(60) }, singleLine = true,
                textStyle = TextStyle(color = Fav.text, fontSize = 20.sp, fontFamily = Fav.plex),
                cursorBrush = SolidColor(Fav.gold),
                modifier = Modifier.fillMaxWidth()
                    .onFocusChanged { focused = it.isFocused }
                    .background(Fav.surface2, shape)
                    .border(if (focused) 3.dp else 1.dp, if (focused) Fav.gold else Fav.line, shape)
                    .padding(horizontal = 18.dp, vertical = 12.dp),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("احفظ", { if (name.isNotBlank()) onSave(name) }, Modifier.focusRequester(saveFocus), icon = Icons.Filled.BookmarkAdd, primary = true)
                FavButton("إلغاء", onDismiss)
            }
            Spacer(Modifier.height(2.dp))
        }
    }
    LaunchedEffect(Unit) { kotlinx.coroutines.delay(60); saveFocus.tryFocus() }
}

// ── voice ───────────────────────────────────────────────────────────────────────────────────────────

private fun voiceIntentAr(): Intent =
    Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ar-SA")
        .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
        .putExtra(RecognizerIntent.EXTRA_PROMPT, "قل اسم ممثلة أو عمل")

@Suppress("DEPRECATION")
private fun hasVoice(ctx: Context): Boolean = try {
    ctx.packageManager.queryIntentActivities(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH), 0).isNotEmpty()
} catch (e: Exception) { false }


/** One quick filter toggle in the browser's second row. */
private class QuickF(val id: String, val label: String, val on: Boolean, val flip: () -> BrowseFilter)
