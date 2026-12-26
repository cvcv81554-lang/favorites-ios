@file:OptIn(ExperimentalLayoutApi::class, ExperimentalTvMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)

package com.favlib.tv.ui.watch

import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import com.favlib.tv.ui.components.CalmScroll
import com.favlib.tv.ui.components.cutFade
import com.favlib.tv.ui.components.ButtonLook
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.components.field
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.layout.offset
import com.favlib.tv.ui.moments
import com.favlib.tv.ui.channel
import androidx.compose.material.icons.filled.Bookmarks
import androidx.compose.material.icons.filled.LiveTv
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
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.People
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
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
import androidx.compose.ui.graphics.vector.ImageVector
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
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Taste
import com.favlib.tv.sites.SourceChoice
import kotlinx.coroutines.cancelChildren
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.ScrollCues
import com.favlib.tv.ui.components.SectionHeader
import com.favlib.tv.ui.components.StatusBadge
import com.favlib.tv.ui.components.TimeBadge
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Space
import com.favlib.tv.ui.lists
import com.favlib.tv.ui.siteHealth
import com.favlib.tv.watch.AgeThen
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.Ignored
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.MyRows
import com.favlib.tv.watch.RowKind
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
import com.favlib.tv.watch.ListHold
import com.favlib.tv.watch.keepPlaces
import com.favlib.tv.ui.components.KeepFocus
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.isMinorBirth
import android.os.SystemClock
import com.favlib.tv.watch.Facet
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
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
    val marks by com.favlib.tv.sites.SiteMarks.state.collectAsState()
    val news by com.favlib.tv.sites.SiteNews.state.collectAsState()
    val siteKind by WatchLocalPrefs.siteKind.collectAsState()
    val siteHd by WatchLocalPrefs.siteHd.collectAsState()
    val enabledCount = addons.count { it.on }
    val hasAddons = enabledCount > 0
    val today = remember { LocalDate.now() }

    var refreshTick by remember { mutableIntStateOf(0) }
    LaunchedEffect(enabledCount, refreshTick) {
        WatchFeed.attach(ctx)
        if (refreshTick > 0) BrowseFetch.refreshAddons()
        if (hasAddons) WatchFeed.load(force = refreshTick > 0)
    }

    var tabId by rememberSaveable { mutableStateOf(WatchLocalPrefs.lastTab) }
    val tab = BrowseTab.of(tabId)
    var filtersJson by rememberSaveable { mutableStateOf("") }
    val filters = remember(filtersJson) { Browse.decodeFilters(filtersJson) }
    val f = filters[tab.id] ?: Browse.defaultFilter(tab)
    var activeView by rememberSaveable { mutableStateOf<String?>(null) }
    // sites the app turned on or stopped by itself count from this opening on, never while he looks through the list
    var opened by rememberSaveable { mutableStateOf(false) }
    remember { if (!opened) { Sites.adopt(); opened = true }; true }
    val enabled by Sites.asked.collectAsState()
    val full by SourceChoice.full.collectAsState()
    val sourceOrder by SourceChoice.order.collectAsState()
    var manager by rememberSaveable { mutableStateOf(false) }
    val chosenSites by Sites.chosen.collectAsState()
    if (manager) SiteManager(chosenSites, { url, name -> manager = false; nav.web(url, name) }, { manager = false; nav.siteHealth() }) { manager = false; Sites.adopt() }
    val rows by com.favlib.tv.watch.MyRows.rows.collectAsState()
    var rowsOpen by rememberSaveable { mutableStateOf(false) }
    if (rowsOpen) com.favlib.tv.ui.screens.RowsDialog { rowsOpen = false }
    LaunchedEffect(Unit) { com.favlib.tv.sites.UserSites.tick() }
    var creators by remember { mutableStateOf(false) }
    if (creators) com.favlib.tv.ui.sites.CreatorScreen(nav, f.performers.firstOrNull()) { creators = false }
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

    // the favourites «من المواقع» opened with: a rating or a sync does not swap them under him
    var six by rememberSaveable { mutableStateOf("") }
    val tabFavs = remember(six, favIds, tab) {
        if (tab != BrowseTab.Sites) favIds else six.split('\n').filter { id -> adults.any { it.id == id } }.ifEmpty { favIds.take(6) }
    }
    LaunchedEffect(tab, favIds.isEmpty()) { if (tab != BrowseTab.Sites) six = "" else if (six.isEmpty()) six = favIds.take(6).joinToString("\n") }

    // Keep finished results, cancel unneeded site searches on tab changes and exit.
    val byId = remember(adults) { adults.associateBy { it.id } }
    val wantedIds = when (tab) {
        BrowseTab.Performers -> f.performers.take(4)
        BrowseTab.Sites -> f.performers.ifEmpty { tabFavs }.take(6)
        else -> null
    }
    // site results depend on the names / aliases / ages only: a sync that changes a rating keeps them (and the grid)
    val namesKey = remember(lib.performers) { com.favlib.tv.ui.sites.siteNamesKey(lib.performers) }
    LaunchedEffect(wantedIds, tab, hasAddons, byId, refreshTick, enabled, full, sourceOrder, namesKey, BrowseFetch.reload) {
        BrowseFetch.configure(enabled, namesKey, full, sourceOrder)
        val ids = wantedIds ?: run { BrowseFetch.leave(); return@LaunchedEffect }
        BrowseFetch.want(ids.mapNotNull { byId[it] }, sitesTab = tab == BrowseTab.Sites, addons = tab == BrowseTab.Performers && hasAddons)
    }
    DisposableEffect(Unit) { onDispose { BrowseFetch.leave() } }
    val fetchRev = BrowseFetch.rev

    // the tab's entries (off the main thread). Bursts of changes (feed pages, prefetch flags, site results) are
    // coalesced: a restarted produceState cancels the wait, so only the last of them is computed.
    val data by produceState<BrowseData?>(null, lib, history, queue, feed, ready, today, marks) {
        value = withContext(Dispatchers.Default) { BrowseData(lib, history, queue.items, feed, ready, today, marks) }
    }
    val base by produceState(initialValue = TabEntries(null, emptyList()), tab, data, plan, fetchRev, f.performers, tabFavs) {
        val source = data?.takeIf { it.lib === lib } ?: return@produceState
        if (value.tab == tab) delay(150)
        val addonSnap = BrowseFetch.addon.toMap()
        val sitesSnap = BrowseFetch.sites.toMap()
        val l = withContext(Dispatchers.Default) {
            source.entries(tab, plan, addonSnap, sitesSnap, f.performers, tabFavs)
        }
        value = TabEntries(tab, l)
    }
    // «لك» opens with the shelves (tonight, forgotten, again); any filter shows the plain grid
    val allShelves by produceState(initialValue = BrowseFetch.shelves, data, plan, news, rows, views) {
        val source = data?.takeIf { it.lib === lib } ?: return@produceState
        if (plan.isEmpty()) return@produceState
        val addonSnap = BrowseFetch.addon.toMap()
        val sitesSnap = BrowseFetch.sites.toMap()
        value = withContext(Dispatchers.Default) {
            source.mine(rows, views, addonSnap, sitesSnap, favIds) + source.shelves(plan) + listOfNotNull(source.found(news.found), source.news(news.items), source.channels(news.items))
        }
        BrowseFetch.shelves = value
    }
    val plain = f == Browse.defaultFilter(tab)
    val liveShelves = when {
        plain && tab == BrowseTab.ForYou -> allShelves
        plain && tab == BrowseTab.Sites && siteKind == "full" -> allShelves.filter { it.id == "sitenews" || it.id == "found" || it.id == "sitechannels" }
        else -> emptyList()
    }
    // the daily look at his favourites, only while nothing else asks the sites
    LaunchedEffect(tab, favIds, namesKey) {
        if (tab == BrowseTab.Sites || tab == BrowseTab.Performers) return@LaunchedEffect
        delay(12_000)
        com.favlib.tv.sites.SiteNews.run(favIds.filter { "p:$it" !in marks.ignored }.mapNotNull { byId[it] })
    }
    // Back from a work page / the player: the last list of this tab + filters is on screen from the first frame,
    // so the grid keeps its scroll position and focus lands on the card you left
    val shownKey = tab.id + "|" + f + "|" + enabled + "|" + full + "|" + sourceOrder
    var computing by remember { mutableStateOf(true) }
    val rawShown by produceState(initialValue = BrowseFetch.lastShown(shownKey), base, f, tab, enabled) {
        computing = true
        if (base.tab != tab) {   // the new tab's entries are on the way (no other tab's cards meanwhile)
            value = BrowseFetch.lastShown(shownKey)
            return@produceState
        }
        val l = withContext(Dispatchers.Default) { Browse.apply(base.list, f, today, cap = if (tab == BrowseTab.Sites) Browse.SITES_CAP else Browse.CAP, births = byId.mapValues { it.value.birth }) }
        value = l
        BrowseFetch.keepShown(shownKey, l)
        computing = false
    }

    val gridState = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val stage = remember { StageFocus() }
    val heldKeys = remember { HeldKeyThrottle() }

    val sp = rememberSmartPlay(nav)
    val queueKeys = remember(queue) { queue.items.map { it.key }.toHashSet() }
    SmartPlayDialogs(sp, suggested = tab == BrowseTab.ForYou || liveShelves.isNotEmpty()) { e -> e.queued || (e.itemKey != null && e.itemKey in queueKeys) }

    // focus: back on the card you left, else the current tab
    val mem = rememberFocusMemory()
    // «من المواقع»: what each choice would show, so an empty one can point to the others
    var oneSite by rememberSaveable { mutableStateOf("") }
    var pickSite by remember { mutableStateOf(false) }
    if (pickSite) SitePick(rawShown, oneSite, { oneSite = it; pickSite = false }) { pickSite = false }
    val kinds = remember(rawShown, tab, siteHd, marks, oneSite) {
        if (tab != BrowseTab.Sites) emptyMap() else {
            val good = rawShown.filter { e ->
                (oneSite.isEmpty() || e.siteName == oneSite || e.siteHit?.others?.any { it.site.name == oneSite } == true) &&
                    (!siteHd || e.quality == 0 || e.quality >= 720)
            }
            mapOf("full" to good.filter { it.sure && it.full }, "clips" to good.filter { it.sure && !it.full && it.durSec > 0 },
                "all" to good.filter { it.sure }, "maybe" to good.filter { !it.sure }, "saved" to emptyList())
        }
    }
    // tags of what this choice shows, counted before the tags themselves filter it
    var tagPick by remember { mutableStateOf(false) }
    if (tagPick) {
        val tagCounts by produceState(emptyList<Pair<String, Int>>(), base, siteKind, siteHd, oneSite) {
            value = withContext(Dispatchers.Default) {
                val l = Browse.apply(base.list, f.copy(siteTags = emptyList(), noTags = emptyList()), today, cap = Browse.SITES_CAP, births = byId.mapValues { it.value.birth }).filter { e ->
                    (oneSite.isEmpty() || e.siteName == oneSite) && (!siteHd || e.quality == 0 || e.quality >= 720) &&
                        when (siteKind) { "full" -> e.sure && e.full; "clips" -> e.sure && !e.full; "maybe" -> !e.sure; else -> e.sure }
                }
                com.favlib.tv.sites.SiteTags.counts(l.map { it.siteTags }, f.siteTags + f.noTags)
            }
        }
        com.favlib.tv.ui.sites.TagPick(tagCounts, f.siteTags, f.noTags, { want, without -> setFilter(f.copy(siteTags = want, noTags = without)) }) { tagPick = false }
    }
    val savedHits by produceState(emptyList<BrowseEntry>(), data) { value = withContext(Dispatchers.Default) { data?.saved().orEmpty() } }
    var inGrid by remember { mutableStateOf(false) }
    val sorted = remember(rawShown, enabled, full, kinds, siteKind, savedHits) {
        val live = Sites.enabled.value
        val allowed = Sites.all.filter { it.id in enabled || it.id in live }.map { it.name }.toSet()
        val list = if (tab != BrowseTab.Sites) rawShown else if (siteKind == "saved") savedHits else kinds[siteKind].orEmpty()
        list.filter { it.siteName.isBlank() || it.workKey != null || (it.siteName in allowed && (!full || it.durSec >= 600)) }
    }
    // what he has seen never moves ([ListHold]): from the first time he is among the cards until he chooses something else or presses «نتايج جديدة»
    val listKey = shownKey + "|" + siteKind + "|" + siteHd + "|" + oneSite
    val back = mem.restoreKey?.let { it.startsWith("e:") || it.startsWith("s:") } == true
    var round by remember { mutableIntStateOf(0) }
    val held = remember(listKey, round) { BrowseFetch.heldFor(listKey, returning = back && round == 0) }
    var entered by remember(listKey, round) { mutableStateOf(held.moved) }
    val moving = inGrid || entered || sp.menu != null
    SideEffect { if (inGrid && !entered) { entered = true; held.moved = true } }
    val saved = tab == BrowseTab.Sites && siteKind == "saved"
    val waiting = base.tab != tab || (sorted.isEmpty() && (computing || saved && data == null))   // this tab's cards are on their way: nothing to judge by yet
    val shown = remember(sorted, moving, held, waiting) {
        if (waiting) held.list.shown.ifEmpty { sorted } else held.list.take(sorted, moving, if (saved) emptyList() else base.list, marks.hidden)
    }
    val (shelves, shelvesWait) = remember(liveShelves, moving, held, marks) { held.shelves(liveShelves, moving, marks) }
    KeepFocus(mem, remember(shown, shelves) { shown.map { "e:" + it.id } })
    for (s in shelves) androidx.compose.runtime.key(s.id) { KeepFocus(mem, remember(s) { s.entries.map { "s:" + s.id + ":" + it.id } }) }
    // better results that arrive later go above the first ones: until he is among the cards, the list stays at its top
    LaunchedEffect(shown) {
        if (tab == BrowseTab.Sites && !moving && !back && gridState.firstVisibleItemIndex > 0) gridState.scrollToItem(0)
    }
    val tabFocus = remember { FocusRequester() }
    val setupFocus = remember { FocusRequester() }
    val placeOf by rememberUpdatedState { id: String ->
        shown.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.plus(if (shelves.isEmpty()) 0 else shelves.size + 1)
    }
    LaunchedEffect(Unit) {
        withFrameNanos { }
        if (mem.restoreKey != null) {
            // the list is built again after a video and its order may have changed: the grid goes to where the card is now
            val since = com.favlib.tv.player.Blackout.lastKey
            val card = mem.restoreKey?.takeIf { it.startsWith("e:") }?.removePrefix("e:")
            for (n in 0 until 40) {
                if (mem.restore()) return@LaunchedEffect
                if (com.favlib.tv.player.Blackout.lastKey != since) break   // he moves already
                if (card == null && n >= 15) break
                if (card != null && n >= 3) placeOf(card)?.let { gridState.scrollToItem(it) }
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
    val capN = if (tab == BrowseTab.Sites) Browse.SITES_CAP else Browse.CAP

    Column(
        Modifier
            .fillMaxSize()
            .onPreviewKeyEvent { ev ->
                val code = ev.nativeKeyEvent.keyCode
                if (canVoice && ev.type == KeyEventType.KeyDown &&
                    (code == AndroidKeyEvent.KEYCODE_SEARCH || code == AndroidKeyEvent.KEYCODE_VOICE_ASSIST)
                ) { listen(); true } else false
            },
    ) {
        // 1: the seven tabs (right) · search, voice, refresh as icons (left), so no tab is clipped
        Row(
            Modifier.fillMaxWidth().padding(start = Space.rail - 13.dp, end = Space.free, top = Space.top),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            LazyRow(Modifier.weight(1f)) {
                items(BrowseTab.values().toList(), key = { it.id }) { t ->
                    FavChip(
                        t.title, selected = t == tab, onClick = { selectTab(t) },
                        modifier = (if (t == tab) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "tab:" + t.id),
                        tab = true,
                    )
                }
            }
            FavButton("", { nav.watchSearch("") }, Modifier.focusKey(mem, "search"), icon = Icons.Filled.Search, dense = true)
            if (canVoice) FavButton("", { listen() }, Modifier.focusKey(mem, "mic"), icon = Icons.Filled.Mic, dense = true)
            if (hasAddons) FavButton("", { refreshTick += 1 }, Modifier.focusKey(mem, "refresh"), icon = Icons.Filled.Refresh, dense = true)
        }
        // 2: filter (n) · sort (current value) · quick toggles · saved views · the short count
        Row(
            Modifier.fillMaxWidth().padding(start = Space.rail, end = Space.free, top = Space.m),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            val n = f.activeCount
            FavButton(if (n > 0) "فلترة ($n)" else "فلترة", { panel = true }, Modifier.focusKey(mem, "filter"), icon = Icons.Filled.FilterList, dense = true)
            val sort = BrowseSort.of(f.sort)
            FavButton(
                sort.title, { setFilter(f.copy(sort = BrowseSort.values()[(sort.ordinal + 1) % BrowseSort.values().size].id)) },
                Modifier.focusKey(mem, "sort"), icon = Icons.AutoMirrored.Filled.Sort, dense = true,
            )
            // the most used filters one press away (the side panel keeps the full set), then the saved views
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
            // one row for everything: the tab's own picker first (her name, a studio, a pair), the quick toggles after it;
            // both are also in «فلترة», two presses away
            val picker = rememberTabPicker(tab, f, adults, base.list)
            val chips = rememberSaveable(tab, saver = LazyListState.Saver) { LazyListState() }   // each tab starts at its first chip
            Box(Modifier.weight(1f)) {
                LazyRow(Modifier.cutFade(chips), state = chips, horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (tab == BrowseTab.ForYou) {
                        item(key = "myRows") { FavChip("صفوفي", false, { rowsOpen = true }, Modifier.focusKey(mem, "myRows"), icon = Icons.Filled.PushPin, dense = true) }
                        if (enabled.isNotEmpty()) item(key = "glimpses") { FavChip("لمحات", false, { nav.glimpses() }, Modifier.focusKey(mem, "glimpses"), icon = Icons.Filled.Slideshow, dense = true) }
                        item(key = "lists") { FavChip("قوائمي", false, { nav.lists() }, Modifier.focusKey(mem, "lists"), icon = Icons.AutoMirrored.Filled.PlaylistPlay, dense = true) }
                        item(key = "channel") { FavChip("قناتك", false, { nav.channel() }, Modifier.focusKey(mem, "channel"), icon = Icons.Filled.LiveTv, dense = true) }
                        item(key = "moments") { FavChip("لحظاتي", false, { nav.moments() }, Modifier.focusKey(mem, "moments"), icon = Icons.Filled.Bookmarks, dense = true) }
                    }
                    if (tab.hasPicker) savedViews(views, activeView, mem, ::applyView)
                    tabPicker(tab, f, picker, mem, ::setFilter)
                    items(quick, key = { "q:" + it.id }) { q ->
                        FavChip(q.label, selected = q.on, onClick = { setFilter(q.flip()) }, modifier = Modifier.focusKey(mem, "q:" + q.id), dense = true)
                    }
                    if (!tab.hasPicker) savedViews(views, activeView, mem, ::applyView)
                }
                ScrollCues(chips)
            }
            val count = when {
                shown.isEmpty() -> ""
                else -> "${shown.size}${if (shown.size >= capN) "+" else ""} عمل"
            } + if (loading && hasAddons) (if (shown.isEmpty()) "أحدّث…" else "، أحدّث…") else ""
            if (moving && (held.list.fresh > 0 || shelvesWait)) FavChip("نتايج جديدة", false, {
                tabFocus.tryFocus()   // the chip goes away with the press
                held.moved = false
                round++
                scope.launch { gridState.scrollToItem(0) }
            }, icon = Icons.Filled.Refresh, dense = true)
            if (count.isNotEmpty()) Text(count, style = FavType.meta, color = Fav.muted, maxLines = 1)
        }
        // 3 («من المواقع» only): what to show of the results, by itself so the performers above stay one press away
        val kindRow = rememberSaveable(saver = LazyListState.Saver) { LazyListState() }
        if (tab == BrowseTab.Sites) Box(Modifier.fillMaxWidth().padding(top = Space.s, start = Dims.words, end = Space.free)) { LazyRow(
            Modifier.fillMaxWidth().cutFade(kindRow), state = kindRow,
            horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            for ((id, label) in SITE_KINDS) item(key = "kind:$id") {
                val n = if (id == "saved") savedHits.size else kinds[id]?.size ?: 0
                FavChip(label, siteKind == id, { WatchLocalPrefs.setSiteKind(id) }, Modifier.focusKey(mem, "kind:$id"), secondary = if (n > 0) "$n" else null, dense = true)
            }
            item(key = "tags") {
                val n = f.siteTags.size + f.noTags.size
                FavChip(if (n == 0) "الوسوم" else Browse.tagLine(f), n > 0, { tagPick = true }, Modifier.focusKey(mem, "tags"), dense = true)
            }
            item(key = "siteHd") { FavChip("جودة عالية", siteHd, { WatchLocalPrefs.setSiteHd(!siteHd) }, Modifier.focusKey(mem, "siteHd"), dense = true) }
            item(key = "oneSite") { FavChip(if (oneSite.isEmpty()) "كل المواقع" else oneSite, oneSite.isNotEmpty(), { pickSite = true }, Modifier.focusKey(mem, "oneSite"), dense = true) }
            item(key = "glimpses") { FavChip("لمحات", false, { nav.glimpses() }, Modifier.focusKey(mem, "glimpses"), icon = Icons.Filled.Slideshow, dense = true) }
            item(key = "follows") { FavChip(if (marks.follows.isEmpty()) "القنوات" else "القنوات (${marks.follows.size})", false, { nav.follows() }, Modifier.focusKey(mem, "follows"), icon = Icons.Filled.Subscriptions, dense = true) }
            item(key = "manage") {
                FavButton("إدارة المواقع (${enabled.size})", { manager = true }, Modifier.focusKey(mem, "manageSites"), icon = Icons.Filled.Language, dense = true)
            }
            val stopped = (chosenSites - enabled).size
            if (stopped > 0) item(key = "health") { FavChip("$stopped موقوف", false, { nav.siteHealth() }, Modifier.focusKey(mem, "health"), dense = true) }
            item(key = "creator") { FavChip("منصات ممثلاتي", false, { creators = true }, dense = true) }
            item(key = "fullOnly") { FavChip("١٠ دقايق وفوق", full, { SourceChoice.save(sourceOrder, !full) }, dense = true) }
            if (marks.hidden.isNotEmpty() || marks.notHer.isNotEmpty()) item(key = "unhide") {
                FavChip("رجّع المخفي (${marks.hidden.size + marks.notHer.size})", false, { com.favlib.tv.sites.SiteMarks.showHidden(); BrowseFetch.again() }, dense = true)
            }
        }
            ScrollCues(kindRow)
        }
        // until he closes it: how to add add-ons (Settings says it too)
        val noticeHidden by WatchLocalPrefs.noticeHidden.collectAsState()
        LaunchedEffect(hasAddons) { if (hasAddons) WatchLocalPrefs.setNoticeHidden(false) }
        if (!hasAddons && !noticeHidden && (tab == BrowseTab.ForYou || tab == BrowseTab.Continue)) {
            NoAddons(nav, setupFocus, Modifier.padding(start = Space.rail, end = Space.free, top = Space.m)) {
                tabFocus.tryFocus()   // the button goes away with the notice
                WatchLocalPrefs.setNoticeHidden(true)
            }
        }
        val gridPad = Dims.cards(Space.m, Space.xxxl)
        StageFollower(stage, (shelves.firstOrNull()?.entries ?: shown).firstOrNull()?.let { httpsRef(it.poster) }.orEmpty())
        when {
            tab == BrowseTab.Sites && enabled.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                FavButton("المواقع مقفّلة — اختر مواقعك", { manager = true }, dense = true)
            }
            shown.isEmpty() && computing -> GridSkeleton(Modifier.fillMaxWidth().weight(1f).padding(gridPad))
            shown.isEmpty() && tab == BrowseTab.Sites && f.activeCount == 0 && (siteKind == "saved" || rawShown.isNotEmpty()) ->
                Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                    val saved = siteKind == "saved"
                    EmptyState(
                        if (saved) Icons.Filled.BookmarkAdd else Icons.Filled.Language,
                        if (saved) "ما حفظت شي للحين" else if (BrowseFetch.siteBusy) "أتأكد من النتايج…" else "ما فيه شي هنا بهذا الاختيار",
                        if (saved) "اضغط مطوّل على أي فيديو من المواقع واختر «للمشاهدة»." else "فيه ${rawShown.size} نتيجة ثانية: قصيرة أو جودتها أقل أو ما تأكدت إنها لها.",
                        Modifier.focusKey(mem, "showAll"),
                        actionLabel = if (saved) "الأعمال الكاملة" else "اعرض الكل",
                        onAction = { tabFocus.tryFocus(); WatchLocalPrefs.setSiteKind(if (saved) "full" else if (kinds["all"].isNullOrEmpty() && !kinds["maybe"].isNullOrEmpty()) "maybe" else "all"); if (!saved && kinds["all"].isNullOrEmpty() && kinds["maybe"].isNullOrEmpty()) WatchLocalPrefs.setSiteHd(false) },
                    )
                }
            shown.isEmpty() -> Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                val e = emptyInfo(tab, f, BrowseFetch.siteBusy)
                if (f.activeCount > 0) {
                    EmptyState(
                        e.icon, e.title, e.body, Modifier.focusKey(mem, "clear"),
                        actionLabel = "امسح الفلاتر", onAction = { tabFocus.tryFocus(); setFilter(Browse.defaultFilter(tab).copy(sort = f.sort)) },
                    )
                } else EmptyState(e.icon, e.title, e.body)
            }
            else -> LazyVerticalGrid(
                columns = GridCells.Fixed(4),
                state = gridState,
                modifier = Modifier.fillMaxWidth().weight(1f).onFocusChanged { inGrid = it.hasFocus }.onPreviewKeyEvent { ev -> heldKeys.drop(ev.nativeKeyEvent) },
                contentPadding = gridPad,
                horizontalArrangement = Arrangement.spacedBy(Dims.gap),
                verticalArrangement = Arrangement.spacedBy(Space.m),
            ) {
                for (s in shelves) item(key = "shelf:" + s.id, span = { GridItemSpan(maxLineSpan) }, contentType = "shelf") {
                    ShelfRow(s, sp, mem, stage)
                }
                if (shelves.isNotEmpty()) item(key = "shelf:rest", span = { GridItemSpan(maxLineSpan) }, contentType = "title") {
                    SectionHeader("كل المقترح لك", Modifier.padding(top = Space.s), pad = Dims.ring)
                }
                items(shown, key = { it.id }, contentType = { "card" }) { e ->
                    BrowseCard(
                        e,
                        onClick = { lineUp(e, shown); sp.play(e) },
                        onMenu = { lineUp(e, shown); sp.menu = e },
                        busy = sp.busy == e.id,
                        modifier = Modifier.focusKey(mem, "e:" + e.id).follow(stage, httpsRef(e.poster)),
                    )
                }
            }
        }
    }

    if (panel) {
        FilterPanel(
            f = f, tab = tab, base = base.list, adults = adults, askEvery = askEvery,
            count = shown.size, capped = shown.size >= (if (tab == BrowseTab.Sites) Browse.SITES_CAP else Browse.CAP), activeView = activeView,
            onChange = ::setFilter,
            onClear = { setFilter(Browse.defaultFilter(tab).copy(sort = f.sort)) },
            onSave = { panel = false; saving = true },
            onDeleteView = { name -> WatchLocalPrefs.setViews(views.filterNot { it.name == name }); activeView = null },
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

/** One site only: each with how many results it gave. */
@Composable
private fun SitePick(all: List<BrowseEntry>, now: String, pick: (String) -> Unit, close: () -> Unit) {
    val counts = remember(all) {
        all.flatMap { e -> (listOf(e.siteName) + e.siteHit?.others?.map { it.site.name }.orEmpty()).distinct() }.filter { it.isNotEmpty() }.groupingBy { it }.eachCount().toList().sortedByDescending { it.second }
    }
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = close) {
        Column(Modifier.panel(420.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("نتايج من موقع واحد", style = FavType.section, color = Fav.text, modifier = Modifier.padding(start = 16.dp))
            CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) { LazyColumn(Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                item(key = "all") { FavButton("كل المواقع", { pick("") }, Modifier.fillMaxWidth().focusRequester(first), primary = now.isEmpty()) }
                items(counts, key = { it.first }) { (n, c) -> FavButton("$n   $c", { pick(n) }, Modifier.fillMaxWidth(), primary = n == now) }
            } }
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}

private val SITE_KINDS = listOf("full" to "كاملة", "clips" to "مقاطع", "all" to "الكل", "maybe" to "غير مؤكدة", "saved" to "المحفوظة")

/** «التالي» of a site video: the same performer's next one in the list it was started from. */
private fun lineUp(e: BrowseEntry, list: List<BrowseEntry>) {
    if (e.siteHit == null) return
    val pid = e.performerIds.firstOrNull()
    com.favlib.tv.sites.SitePlay.line(list.filter { it.siteHit != null && it.performerIds.firstOrNull() == pid }.mapNotNull { it.siteHit })
}

private class EmptyInfo(val icon: ImageVector, val title: String, val body: String)

private fun emptyInfo(tab: BrowseTab, f: BrowseFilter, siteBusy: Boolean): EmptyInfo = when {
    f.activeCount > 0 -> EmptyInfo(Icons.Filled.FilterList, "ما فيه شي يطابق الفلاتر", "خفّف الفلاتر أو امسحها وارجع للكل.")
    tab == BrowseTab.Continue -> EmptyInfo(Icons.Filled.History, "ما فيه شي وقفت في نصه", "أي عمل توقفه في النص يطلع هنا وتكمّله بضغطة.")
    tab == BrowseTab.Watchlist -> EmptyInfo(Icons.Filled.BookmarkAdd, "قائمة «للمشاهدة» فاضية", "اضغط مطوّل على أي عمل (أو زر القائمة) وأضفه.")
    tab == BrowseTab.Sites && !siteBusy -> EmptyInfo(Icons.Filled.Language, "ما لقيت شي في المواقع", "اختر ممثلة ثانية من فوق. لو المواقع ما تفتح عندك، شغّل VPN التطبيق من الإعدادات.")
    tab == BrowseTab.Sites -> EmptyInfo(Icons.Filled.Language, "أدوّر في المواقع…", "النتايج تطلع أول بأول — اختر ممثلة من فوق لو طال.")
    tab == BrowseTab.Duos -> EmptyInfo(Icons.Filled.People, "ما لقيت ثنائيات في مكتبتك", "الأعمال اللي فيها ممثلتين أو أكثر تطلع هنا.")
    else -> EmptyInfo(Icons.Filled.Movie, "ما فيه شي هنا للحين", "زامن مكتبتك من جوالك أو جرّب تبويب ثاني.")
}

// ── entries (built on Dispatchers.Default) ──────────────────────────────────────────────────────────

private class BrowseData(
    val lib: LibrarySnapshot,
    val history: Map<String, WatchProgress>,
    val queue: List<WatchItem>,
    val feed: List<WatchItem>,
    val ready: Set<String>,
    val today: LocalDate,
    val marks: com.favlib.tv.sites.SiteMarks.State,
) {
    private val minors = lib.performers.filter { isMinorBirth(it.birth, today) }.map { it.id }.toHashSet()
    private val works by lazy { lib.works.filter { w -> w.who.none { it in minors } } }
    private val worksByKey by lazy { works.associateBy { it.key } }
    private val queueKeys = queue.map { it.key }.toHashSet()
    private val doneKeys = HashSet<String>().apply {
        for (h in history.values) if (h.done) (h.item.workKey ?: h.item.key.takeIf { it.startsWith("w:") }?.removePrefix("w:"))?.let { add(it) }
    }
    /** library work key → a known add-on item for it */
    private val index by lazy { HashMap<String, WatchItem>().apply {
        for (x in feed) x.workKey?.let { putIfAbsent(it, x) }
        for (h in history.values) h.item.workKey?.let { putIfAbsent(it, h.item) }
        for (x in queue) x.workKey?.let { putIfAbsent(it, x) }
    } }
    private val todayS = today.toString()

    private fun released(w: Work) = !w.upc && (w.date.isEmpty() || w.date <= todayS)

    fun work(w: Work, match: Double = 0.0): BrowseEntry {
        val linked = index[w.key]
        val extra = linked?.let { item(it) }
        val e = BrowseEntry(
            id = "w:" + w.key, title = w.t, date = w.date, exactDate = w.d.takeIf { it.length == 10 }.orEmpty(), durSec = w.minutes * 60, performerIds = w.who, studio = w.s,
            tags = w.tg, rating = w.r.toDouble(), seen = w.seen || w.key in doneKeys, queued = w.q,
            sources = setOf(BrowseSrc.LIBRARY), match = match, poster = w.p, workKey = w.key, itemKey = linked?.key,
        )
        return if (extra == null) e else Browse.merge(listOf(listOf(e, extra.copy(id = e.id)))).first()
    }

    /**
     * Best playable resolution (0 = unknown) and whether a playable link is ready on Real-Debrid, from the stream
     * cache. The one place that reads it: swap in a cheaper flag lookup here (runs once per entry per rebuild).
     */
    private fun streamInfo(key: String): Pair<Int, Boolean> {
        val streams = WatchFeed.cachedStreams(key)?.filter { canPlay(it) } ?: return 0 to false
        return (streams.maxOfOrNull { it.resolution } ?: 0) to streams.any { it.cached }
    }

    fun item(x: WatchItem, match: Double = 0.0): BrowseEntry {
        val (bestRes, rdReady) = streamInfo(x.key)
        val cached = x.key in ready || rdReady
        val w = x.workKey?.let { worksByKey[it] }
        val pr = history[x.key]
        return BrowseEntry(
            id = x.workKey?.let { "w:$it" } ?: x.key, title = x.title.ifBlank { w?.t.orEmpty() }, date = x.date.ifEmpty { w?.date.orEmpty() },
            // an add-on gives a year as its first day: that is not a date to count an age from
            exactDate = w?.d?.takeIf { it.length == 10 } ?: x.date.takeIf { it.length == 10 && !it.endsWith("-01-01") }.orEmpty(),
            durSec = w?.let { it.minutes * 60 }?.takeIf { it > 0 } ?: (pr?.len?.toInt() ?: 0),
            quality = bestRes, performerIds = x.performerIds,
            studio = x.studio.ifBlank { w?.s.orEmpty() }, tags = w?.tg.orEmpty(), rating = (w?.r ?: 0).toDouble(),
            seen = pr?.done == true || w?.seen == true, cached = cached, queued = x.key in queueKeys || w?.q == true,
            sources = if (cached) setOf(BrowseSrc.ADDON, BrowseSrc.RD) else setOf(BrowseSrc.ADDON), match = match,
            poster = httpsRef(x.poster).ifEmpty { w?.p.orEmpty() }, workKey = x.workKey, itemKey = x.key,
            progress = if (pr != null && !pr.done) pr.fraction else 0.0,
            note = com.favlib.tv.sites.SitePlay.pageOf(x.key)?.let { com.favlib.tv.sites.Rescue.note(it) }.orEmpty(),
        )
    }

    /** Every library performer in a site video (site cast list + title, whole names; one-word aliases only when forced). */
    private val siteMatcher by lazy { SiteMatcherMemo.of(lib.performers) }

    private val primaryMatcher by lazy { SiteMatcherMemo.primary(lib.performers) }

    /**
     * A site result [com.favlib.tv.ui.sites.SiteFeed] found for [pid]: dropped when a minor of the library is in it, or he
     * hid it. The card names the other library performers in it by their main names only (an alias can be another woman's).
     * A whole library work carries that work's title, date, rating and poster.
     */
    private fun site(h: SiteHit, pid: String?): BrowseEntry? {
        if (h.page in marks.hidden || (pid != null && (pid in minors || "$pid|${h.page}" in marks.notHer))) return null
        if (siteMatcher.matchSite(h.title, h.names + h.weak).any { it in minors }) return null
        val w = h.work?.let { worksByKey[it] }
        val whole = HitRules.full(h.durSec, (w?.minutes ?: 0) * 60) && (w != null || !HitRules.mix(h.title))
        val link = w?.takeIf { whole }
        val who = (listOfNotNull(pid) + link?.who.orEmpty() + primaryMatcher.matchSite(h.title, h.names)).distinct()
        com.favlib.tv.sites.SitePlay.setWho(h.page, who)
        val (liked, word) = taste.of(h, who, link?.tg.orEmpty())
        return BrowseEntry(
            id = "site:" + h.page, title = link?.t ?: HitRules.display(h.title), date = link?.date.orEmpty(), exactDate = link?.d?.takeIf { it.length == 10 }.orEmpty(), durSec = h.durSec,
            performerIds = who, why = if (word.isNotEmpty()) "تحب «$word»" else "",
            studio = link?.s.orEmpty(), tags = link?.tg.orEmpty(), rating = (link?.r ?: 0).toDouble(),
            seen = h.page in marks.seen || (link != null && (link.seen || link.key in doneKeys)), queued = h.page in savedPages,
            sources = setOf(BrowseSrc.SITE), quality = SourceChoice.quality(h), match = (com.favlib.tv.ui.sites.SiteFeed.grade(h) + 12 + liked * 12) / 200.0,
            poster = link?.p.orEmpty().ifEmpty { h.thumb }, page = h.page, siteName = h.site.name, siteHit = h,
            link = w?.key, sure = h.sure, full = whole,
            siteTags = (com.favlib.tv.sites.SiteTags.of(h) + com.favlib.tv.sites.SiteTags.of("", link?.tg.orEmpty())).distinct(), note = com.favlib.tv.sites.Rescue.note(h.page),
        )
    }

    private val taste by lazy { Taste.of(lib, marks) }

    /** Whole copies of his library works that nothing else plays: «لقيت لك». */
    fun found(l: Map<String, com.favlib.tv.sites.KeptHit>): Shelf? {
        val e = l.entries.sortedByDescending { it.value.at }.mapNotNull { (k, v) ->
            val w = worksByKey[k]?.takeIf { !it.seen && k !in doneKeys && k !in com.favlib.tv.cloud.Cloud.state.value.works } ?: return@mapNotNull null
            val h = v.hit()?.takeIf { it.site.id in Sites.enabled.value && it.page !in marks.hidden } ?: return@mapNotNull null
            val card = work(w)
            if (card.cached || off(card)) return@mapNotNull null
            card.copy(page = h.page, siteName = h.site.name, siteHit = h, sources = card.sources + BrowseSrc.SITE, quality = maxOf(card.quality, SourceChoice.quality(h)))
        }
        return if (e.isEmpty()) null else Shelf("found", "لقيت لك", "أعمال من مكتبتك ما كان لها رابط، لقيتها كاملة في المواقع", e.take(30))
    }

    private val savedPages by lazy { marks.saved.map { it.page }.toHashSet() }

    /** A video he kept or the daily row found: under the first of its performers still in the library. */
    private fun kept(k: com.favlib.tv.sites.KeptHit): BrowseEntry? {
        val pid = k.who.firstOrNull { id -> id !in minors && lib.performers.any { it.id == id } }
        // nobody of the library in it (a followed channel's, kept from a search): allowed only by the rule for those
        if (pid == null && (k.who.isNotEmpty() || k.hit()?.let { gate.who(it) } == null)) return null
        return k.hit()?.takeIf { it.site.id in Sites.enabled.value }?.let { site(it, pid) }
    }
    private val gate by lazy { com.favlib.tv.sites.SiteGate(lib.performers, today) }
    fun saved(): List<BrowseEntry> = marks.saved.mapNotNull { kept(it) }

    /** «جديد القنوات اللي تتابعها». */
    fun channels(l: List<com.favlib.tv.sites.SiteNews.Item>): Shelf? {
        val names = marks.follows.associate { it.key to it.title }
        val e = l.filter { it.from in names }.mapNotNull { i -> kept(i.hit)?.takeIf { !it.seen && !off(it) }?.copy(why = names[i.from].orEmpty()) }
        return if (e.isEmpty()) null else Shelf("sitechannels", "جديد القنوات اللي تتابعها", "تتابع ${names.size} · تدير القايمة من «القنوات»", e.take(30))
    }

    fun news(all: List<com.favlib.tv.sites.SiteNews.Item>): Shelf? {
        val l = all.filter { it.from.isEmpty() }
        val e = l.mapNotNull { i -> kept(i.hit)?.takeIf { !it.seen && !off(it) }?.copy(why = if (i.fresh) "جديد" else "") }
        val fresh = l.any { it.fresh }
        return if (e.isEmpty()) null else Shelf("sitenews", if (fresh) "جديد مفضلاتك في المواقع" else "لمفضلاتك من المواقع",
            if (fresh) "يتحدث كل يوم" else "أول ما ينزل شي جديد لهن يطلع هنا", e.take(30))
    }

    /** One card per work: a site copy of a library work goes onto that work's card (it plays from there when nothing is on Real-Debrid). */
    private fun onto(works: List<BrowseEntry>, sites: List<BrowseEntry>): List<List<BrowseEntry>> {
        val have = works.mapNotNull { it.workKey }.toHashSet()
        val copies = sites.filter { it.full && it.sure && it.link in have }.groupBy { it.link }
        return listOf(works.map { w ->
            val c = copies[w.workKey]?.maxByOrNull { it.match } ?: return@map w
            w.copy(page = c.page, siteName = c.siteName, siteHit = c.siteHit, quality = maxOf(w.quality, c.quality), sources = w.sources + BrowseSrc.SITE, durSec = if (w.durSec > 0) w.durSec else c.durSec)
        }, sites.filter { it.sure && !(it.full && it.link in have) })
    }

    private fun ranked(l: List<BrowseEntry>): List<BrowseEntry> = l.mapIndexed { i, e -> e.copy(match = maxOf(e.match, 1.0 - i.toDouble() / maxOf(1, l.size))) }

    fun shelves(plan: List<HomeRowSpec>): List<Shelf> = HomeRows.SHELVES.mapNotNull { id ->
        val r = plan.firstOrNull { it.id == id } as? HomeRowSpec.Works ?: return@mapNotNull null
        r.works.map { w -> work(w).copy(why = r.why[w.key].orEmpty()) }.filterNot(::off).takeIf { it.isNotEmpty() }?.let { Shelf(id, r.title, r.sub, it) }
    }

    /** «لا تقترح لي هذا». */
    private fun off(e: BrowseEntry) = Ignored.entry(e, marks.ignored)

    /** «صفوفي»: a saved view as its tab shows it, a list of performers as the newest of each. */
    fun mine(rows: List<MyRow>, views: List<SavedView>, addon: Map<String, List<WatchItem>>, sites: Map<String, List<SiteHit>>, favIds: List<String>): List<Shelf> {
        val on = rows.filter { it.watch }
        val births by lazy { lib.performers.associate { it.id to it.birth } }
        val plain = MyRows.fill(on.filter { it.kind != RowKind.VIEW.id }, lib, views, marks.ignored, today).associateBy { it.row.id }
        return on.mapNotNull { r ->
            val v = if (r.kind == RowKind.VIEW.id) views.firstOrNull { it.name == r.ref } ?: return@mapNotNull null else null
            val c = plain[r.id]
            val cards = when {
                v != null -> Browse.apply(entries(BrowseTab.of(v.tab), emptyList(), addon, sites, v.filter.performers, favIds).ifEmpty { works.filter(::released).map { work(it) } },
                    v.filter, today, MyRows.PER_ROW, births).filterNot(::off)
                c == null -> emptyList()
                c.people.isNotEmpty() -> c.people.map { p -> works.filter { p.id in it.who && released(it) }.sortedWith(compareBy<Work> { it.seen }.thenByDescending { it.date }).take(2) }
                    .let { l -> (0..1).flatMap { i -> l.mapNotNull { it.getOrNull(i) } } }.distinctBy { it.key }.take(MyRows.PER_ROW).map { work(it) }
                else -> c.works.map { work(it) }
            }
            if (cards.isEmpty()) null else Shelf("my:" + r.id, c?.title ?: r.ref, "من صفوفك", cards)
        }
    }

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
                val why = HashMap<String, String>()
                for (r in plan) when (r) {
                    is HomeRowSpec.Works -> for (w in r.works) why.putIfAbsent(w.key, r.why[w.key]?.ifBlank { null } ?: r.title)
                    is HomeRowSpec.Duos -> for (d in r.duos) for (w in d.works) why.putIfAbsent(w.key, "من ثنائياتك المفضلة")
                    else -> Unit
                }
                val fromPlan = plan.filter { it.id !in HomeRows.SHELVES }.flatMap { r ->
                    when (r) {
                        is HomeRowSpec.Works -> r.works
                        is HomeRowSpec.Duos -> r.duos.take(3).flatMap { it.works.take(4) }
                        else -> emptyList()
                    }
                }.distinctBy { it.key }.map { work(it).copy(why = why[it.key].orEmpty()) }
                val fresh = feed.asSequence().filter { okItem(it) }.map { item(it).copy(why = "جديد في إضافاتك") }.filter { !it.seen }.take(80).toList()
                Browse.merge(listOf(ranked(fromPlan), fresh.map { it.copy(match = it.match * 0.5) }))
            }
            BrowseTab.Continue -> ranked(continueList(history).map { item(it.item) }.filter { it.performerIds.none { p -> p in minors } })
            BrowseTab.Performers -> {
                val ids = picked.ifEmpty { favIds }.toHashSet()
                Browse.merge(onto(Browse.merge(listOf(
                    works.filter { w -> released(w) && w.who.any { it in ids } }.map { work(it) },
                    feed.filter { x -> okItem(x) && x.performerIds.any { it in ids } }.map { item(it) },
                    picked.flatMap { perfAddon[it].orEmpty() }.filter { okItem(it) }.map { item(it) },
                )), picked.flatMap { pid -> perfSites[pid].orEmpty().mapNotNull { site(it, pid) } }))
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
                saved().filter { !it.seen },
            ))
        }
        // the same work told by two sources: one card (the sites tab has its own rules for that)
        if (tab == BrowseTab.Sites) return out
        val folded = com.favlib.tv.watch.Fold.apply(out)
        // after the joining: an ignored work's second card would come back alone
        return if (tab == BrowseTab.ForYou) folded.filterNot(::off) else folded
    }
}

// ── the tab's own picker row ────────────────────────────────────────────────────────────────────────

private val BrowseTab.hasPicker get() = this == BrowseTab.Performers || this == BrowseTab.Sites || this == BrowseTab.Studios || this == BrowseTab.Duos

/** What the current tab's picker offers; facets are counted off the main thread. */
private class PickerData(
    val people: List<Performer>,
    val aliases: List<Pair<Performer, List<String>>>,
    val studios: List<Facet>,
    val duos: List<Pair<Pair<String, String>, Int>>,
    val byId: Map<String, Performer>,
)

@Composable
private fun rememberTabPicker(tab: BrowseTab, f: BrowseFilter, adults: List<Performer>, base: List<BrowseEntry>): PickerData {
    val people = remember(tab, adults) {
        when (tab) { BrowseTab.Sites -> adults; BrowseTab.Performers -> adults.take(60); else -> emptyList() }
    }
    val byId = remember(adults) { adults.associateBy { it.id } }
    val library by Graph.library.snapshot.collectAsState()
    val aliases by produceState(emptyList<Pair<Performer, List<String>>>(), tab, f.performers, library) {
        value = if (tab != BrowseTab.Sites) emptyList() else withContext(Dispatchers.Default) {
            f.performers.take(6).mapNotNull { id ->
                val p = byId[id] ?: return@mapNotNull null
                p to com.favlib.tv.sites.AliasGuard.names(p)
            }
        }
    }
    val studios by produceState(emptyList<Facet>(), tab, base) {
        value = if (tab != BrowseTab.Studios) emptyList() else withContext(Dispatchers.Default) { Browse.studios(base, 40) }
    }
    val duos by produceState(emptyList<Pair<Pair<String, String>, Int>>(), tab, base, byId) {
        value = if (tab != BrowseTab.Duos) emptyList() else withContext(Dispatchers.Default) { Browse.duos(base, byId.keys) }
    }
    return PickerData(people, aliases, studios, duos, byId)
}

private fun LazyListScope.savedViews(views: List<SavedView>, active: String?, mem: com.favlib.tv.ui.components.FocusMemory, apply: (SavedView) -> Unit) {
    items(views.distinctBy { it.name }, key = { "v:" + it.name }) { v ->
        FavChip(v.name, selected = v.name == active, onClick = { apply(v) }, modifier = Modifier.focusKey(mem, "view:" + v.name), dense = true)
    }
}

/** The tab's own chips inside the filter row: performers, studios or pairs (nothing on the other tabs). */
private fun LazyListScope.tabPicker(
    tab: BrowseTab,
    f: BrowseFilter,
    s: PickerData,
    mem: com.favlib.tv.ui.components.FocusMemory,
    setFilter: (BrowseFilter) -> Unit,
) {
    when (tab) {
        BrowseTab.Performers, BrowseTab.Sites -> {
            if (tab == BrowseTab.Sites && f.performers.isNotEmpty()) {
                for ((p, names) in s.aliases) {
                    if (names.size > 1) item(key = "alias:" + p.id) {
                        var expanded by remember { mutableStateOf(false) }
                        FavChip("أسماء ${p.name}", expanded, { expanded = true }, secondary = "${names.size}", dense = true)
                        if (expanded) Dialog(onDismissRequest = { expanded = false }) {
                            Column(Modifier.panel(420.dp)) {
                                Text(p.name, style = FavType.section, color = Fav.text)
                                Text("أدوّر بهالأسماء وأجمع النتايج بدون تكرار", color = Fav.muted)
                                val back = remember { FocusRequester() }
                                LazyColumn(Modifier.weight(1f, fill = false), contentPadding = PaddingValues(8.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    items(names) { name ->
                                        Text(name, modifier = Modifier.focusable(), color = Fav.text)
                                    }
                                }
                                FavButton("رجوع", { expanded = false }, Modifier.focusRequester(back), dense = true)
                                LaunchedEffect(Unit) { delay(60); back.tryFocus() }
                            }
                        }
                    }
                }
            }
            items(s.people, key = { "p:" + it.id }) { p ->
                val on = p.id in f.performers
                FavChip(
                    p.name, selected = on,
                    onClick = { setFilter(f.copy(performers = if (on) f.performers - p.id else f.performers + p.id, allPerformers = false)) },
                    modifier = Modifier.focusKey(mem, "pick:" + p.id), dense = true,
                )
            }
        }
        BrowseTab.Studios -> items(s.studios, key = { "s:" + it.value }) { st ->
            val on = f.studio.equals(st.value, ignoreCase = true)
            FavChip(st.value, selected = on, onClick = { setFilter(f.copy(studio = if (on) "" else st.value)) },
                modifier = Modifier.focusKey(mem, "studio:" + st.value), secondary = "${st.count}", dense = true)
        }
        BrowseTab.Duos -> items(s.duos, key = { "d:" + it.first.first + "|" + it.first.second }) { (pair, n) ->
            val ids = listOf(pair.first, pair.second)
            val on = f.allPerformers && f.performers.toSet() == ids.toSet()
            FavChip(
                "${s.byId[pair.first]?.name.orEmpty()} و ${s.byId[pair.second]?.name.orEmpty()}", selected = on,
                onClick = { setFilter(if (on) f.copy(performers = emptyList(), allPerformers = false) else f.copy(performers = ids, allPerformers = true)) },
                modifier = Modifier.focusKey(mem, "duo:" + pair.first + "|" + pair.second), secondary = "$n", dense = true,
            )
        }
        else -> Unit
    }
}

// ── card ────────────────────────────────────────────────────────────────────────────────────────────

/** One shelf above the «لك» grid. */
internal class Shelf(val id: String, val title: String, val sub: String, val entries: List<BrowseEntry>)

/** Title and a sideways row of cards as wide as the grid's; each card says why it is here. */
@Composable
private fun ShelfRow(s: Shelf, sp: SmartPlay, mem: com.favlib.tv.ui.components.FocusMemory, stage: StageFocus) {
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val cell = (maxWidth - Dims.gap * 3) / 4 - Dims.ring * 2
        Column(Modifier.padding(bottom = Space.s), verticalArrangement = Arrangement.spacedBy(Space.xs)) {
            SectionHeader(s.title, subtitle = s.sub, pad = Dims.ring)
            CompositionLocalProvider(LocalBringIntoViewSpec provides CalmScroll) { LazyRow(
                state = rememberSaveable(s.id, saver = LazyListState.Saver) { LazyListState() },
                // 8 dp wider on both sides: the focused card's border and lift are not cut at the edge
                modifier = Modifier.requiredWidth(this@BoxWithConstraints.maxWidth + 16.dp),
                contentPadding = PaddingValues(horizontal = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap),
            ) {
                items(s.entries, key = { it.id }) { e ->
                    BrowseCard(
                        e, onClick = { lineUp(e, s.entries); sp.play(e) }, onMenu = { lineUp(e, s.entries); sp.menu = e }, busy = sp.busy == e.id,
                        modifier = Modifier.focusKey(mem, "s:" + s.id + ":" + e.id).follow(stage, httpsRef(e.poster)), width = cell, showWhy = true,
                    )
                }
            } }
        }
    }
}

@Composable
internal fun BrowseCard(
    e: BrowseEntry, onClick: () -> Unit, onMenu: () -> Unit, busy: Boolean, modifier: Modifier = Modifier,
    width: androidx.compose.ui.unit.Dp? = null, showWhy: Boolean = false,
) {
    // «site · names» for site results, «names · date» otherwise
    val meta = remember(e.id, e.performerIds, e.page, e.quality, e.siteName, e.siteHit) {
        // every library performer in it (site results: all of his performers the video names), the first three by name
        val all = e.performerIds.distinct().mapNotNull { id -> runCatching { Graph.library.performer(id)?.name }.getOrNull() }
        val names = all.take(3).joinToString("، ") + if (all.size > 3) " +${all.size - 3}" else ""
        if (e.siteName.isNotBlank()) {
            val more = e.siteHit?.others?.size ?: 0
            listOf(e.siteName + if (more > 0) " +$more" else "", names)
        } else if (all.size > 1) listOf(names)   // two names fill the line: the date was always cut to «…»
        else listOf(names, Fmt.shortDate(e.date.take(10)))
    }
    var on by remember { mutableStateOf(false) }
    val peek by WatchLocalPrefs.peek.collectAsState()
    val peeking = on && peek && com.favlib.tv.diag.Perf.peek && e.siteHit?.let { com.favlib.tv.sites.Peek.has(it) } == true
    MediaCard(
        httpsRef(e.poster), e.title, meta,
        onClick = { e.siteHit?.let { com.favlib.tv.sites.SitePlay.note(listOf(it)) }; onClick() },
        modifier = modifier.onFocusChanged { on = it.isFocused; com.favlib.tv.sites.Ahead.focus(e.page, on) }.onPreviewKeyEvent { ev ->
            if (ev.type == KeyEventType.KeyDown && ev.nativeKeyEvent.keyCode == AndroidKeyEvent.KEYCODE_MENU) { onMenu(); true } else false
        },
        width = width, extra = e.note.ifEmpty { if (showWhy) e.why.substringBefore(" · ") else null }, decode = 220.dp, onLongClick = onMenu, seen = e.seen, progress = e.progress.toFloat(),
        busy = if (busy) "أدوّر على أفضل مصدر…" else null,
    ) {
        if (peeking && e.siteHit != null) com.favlib.tv.ui.sites.PeekLayer(e.siteHit)
        // one status: his own file, then ready (green bolt), then the quality
        when {
            com.favlib.tv.ui.components.inCloud(e.workKey) -> StatusBadge(e.seen, "MEGA", Icons.Filled.Cloud)
            e.cached -> StatusBadge(e.seen, "جاهز", Icons.Filled.Bolt, Fav.ok)
            else -> StatusBadge(e.seen, if (e.quality > 0) Browse.qualityLabel(e.quality) else "")
        }
        TimeBadge(Fmt.duration(e.durSec), progress = e.progress > 0)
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
    count: Int,
    capped: Boolean,
    activeView: String?,
    onChange: (BrowseFilter) -> Unit,
    onClear: () -> Unit,
    onSave: () -> Unit,
    onDeleteView: (String) -> Unit,
    onClose: () -> Unit,
) {
    val first = remember { FocusRequester() }
    // facets of a few thousand entries: counted off the main thread (the panel opens at once, they fill in)
    val facets by produceState(PanelFacets(), base, adults) {
        value = withContext(Dispatchers.Default) {
            val count = HashMap<String, Int>()
            for (e in base) for (id in e.performerIds) count[id] = (count[id] ?: 0) + 1
            PanelFacets(
                studios = Browse.studios(base, 24),
                tags = Browse.tags(base, 30),
                perf = adults.filter { it.id in count }.sortedByDescending { count[it.id] ?: 0 }.take(30).map { it to (count[it.id] ?: 0) },
            )
        }
    }
    val studios = facets.studios
    val tags = facets.tags
    val perf = facets.perf
    val def = Browse.defaultFilter(tab)
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize()) {
            Column(
                Modifier.align(Alignment.CenterStart).width(470.dp).fillMaxHeight()
                    .background(Fav.surface),
            ) {
                LazyColumn(
                    Modifier.fillMaxWidth().weight(1f),
                    contentPadding = PaddingValues(start = 24.dp, end = 24.dp, top = 24.dp, bottom = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp),
                ) {
                    item { Text("فلترة ${tab.title}", style = FavType.section, color = Fav.text) }
                    item {
                        Section("المصدر", f.source != SourceFilter.ALL.id) {
                            for ((i, s) in SourceFilter.values().withIndex()) {
                                FavChip(s.title, f.source == s.id, { onChange(f.copy(source = s.id)) },
                                    if (i == 0) Modifier.focusRequester(first) else Modifier, dense = true)
                            }
                        }
                    }
                    item {
                        Section("الجودة", f.quality > 0) {
                            for (q in listOf(0, 720, 1080, 2160)) FavChip(Browse.qualityLabel(q), f.quality == q, { onChange(f.copy(quality = q)) }, dense = true)
                        }
                    }
                    item { Section("المدة", f.dur != DurRange.ANY.id) { for (d in DurRange.values()) FavChip(d.title, f.dur == d.id, { onChange(f.copy(dur = d.id)) }, dense = true) } }
                    item { Section("التاريخ", f.date != DateRange.ANY.id) { for (d in DateRange.values()) FavChip(d.title, f.date == d.id, { onChange(f.copy(date = d.id)) }, dense = true) } }
                    item {
                        Section("عمرها وقت التصوير", f.age != AgeThen.ANY.id) {
                            for (a in AgeThen.values()) FavChip(a.title, f.age == a.id, { onChange(f.copy(age = a.id)) }, dense = true)
                        }
                    }
                    item {
                        Section("خيارات", f.unseen || f.cached) {
                            FavChip("ما شفته بس", f.unseen, { onChange(f.copy(unseen = !f.unseen)) }, dense = true)
                            FavChip("جاهز في ريل ديبريد", f.cached, { onChange(f.copy(cached = !f.cached)) }, dense = true)
                        }
                    }
                    item { Section("الترتيب", f.sort != def.sort) { for (s in BrowseSort.values()) FavChip(s.title, f.sort == s.id, { onChange(f.copy(sort = s.id)) }, dense = true) } }
                    if (perf.isNotEmpty()) item {
                        Section("الممثلات", f.performers.isNotEmpty()) {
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
                        Section("الاستديو", f.studio.isNotBlank()) {
                            FavChip("الكل", f.studio.isBlank(), { onChange(f.copy(studio = "")) }, dense = true)
                            for (s in studios) {
                                val on = f.studio.equals(s.value, ignoreCase = true)
                                FavChip(s.value, on, { onChange(f.copy(studio = if (on) "" else s.value)) }, secondary = "${s.count}", dense = true)
                            }
                        }
                    }
                    if (tags.isNotEmpty()) item {
                        Section("الوسوم", f.tags.isNotEmpty()) {
                            for (t in tags) {
                                val on = f.tags.any { it.equals(t.value, ignoreCase = true) }
                                FavChip("#" + t.value, on, { onChange(f.copy(tags = if (on) f.tags.filterNot { it.equals(t.value, ignoreCase = true) } else f.tags + t.value)) }, dense = true)
                            }
                        }
                    }
                    // last: how OK plays (not a filter)
                    item {
                        Section("التشغيل", false) {
                            FavChip("اسألني كل مرة", askEvery, { WatchLocalPrefs.setAskSource(!askEvery) }, icon = Icons.Filled.Settings, dense = true)
                        }
                    }
                }
                // sticky footer: always reachable, whatever the list's scroll
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    FavButton("اعرض $count${if (capped) "+" else ""} عمل", onClose, primary = true, dense = true)
                    FavButton("امسح", onClear, icon = Icons.Filled.FilterList, dense = true)
                    // one button: a deleted view's own button would vanish with the focus on it
                    FavButton(if (activeView != null) "احذف العرض" else "احفظ العرض", { if (activeView != null) onDeleteView(activeView) else onSave() },
                        icon = if (activeView != null) Icons.Filled.Delete else Icons.Filled.BookmarkAdd, dense = true)
                }
            }
        }
    }
    LaunchedEffect(Unit) { kotlinx.coroutines.delay(60); first.tryFocus() }
}

@Composable
private fun Section(title: String, active: Boolean, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = FavType.meta, color = Fav.muted)
            // a gold dot: this section has a filter on
            if (active) Box(Modifier.padding(start = 8.dp).size(8.dp).background(Fav.gold, CircleShape))
        }
        FlowRow(Modifier.offset(x = (-11).dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { content() }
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
            Modifier.panel(560.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text("احفظ هالعرض", style = FavType.section, color = Fav.text)
            Text("يطلع لك فوق بنفس القسم والفلاتر والترتيب.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            BasicTextField(
                value = name, onValueChange = { name = it.take(60) }, singleLine = true,
                textStyle = TextStyle(color = Fav.text, fontSize = 20.sp, fontFamily = Fav.plex),
                cursorBrush = SolidColor(Fav.gold),
                modifier = Modifier.fillMaxWidth()
                    .onFocusChanged { focused = it.isFocused }
                    .field(focused),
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


/**
 * Holding an arrow key on the remote repeats it ~20×/s; on a slow TV every step (focus search, scroll, card
 * scale) takes longer than that, the events pile up and the grid keeps sliding after the key is released.
 * Repeats closer than [minMs] are dropped (the first press always passes), so a held key moves ~11 cards/s.
 */
private class HeldKeyThrottle(private val minMs: Long = 90L) {
    private var last = 0L
    fun drop(e: AndroidKeyEvent): Boolean {
        if (e.action != AndroidKeyEvent.ACTION_DOWN || e.repeatCount == 0) return false
        when (e.keyCode) {
            AndroidKeyEvent.KEYCODE_DPAD_UP, AndroidKeyEvent.KEYCODE_DPAD_DOWN,
            AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> Unit
            else -> return false
        }
        val now = SystemClock.uptimeMillis()
        if (now - last < minMs) return true
        last = now
        return false
    }
}

/**
 * The site-card matcher for one library (built once per library, not on every rebuild: site results stream in and
 * the tab is rebuilt ~1.5×/s while they do; the matcher is read-only once built).
 */
private object SiteMatcherMemo {
    @Volatile private var last: Pair<List<Performer>, com.favlib.tv.watch.PerformerMatcher>? = null
    @Volatile private var main: Pair<List<Performer>, com.favlib.tv.watch.PerformerMatcher>? = null
    fun primary(ps: List<Performer>): com.favlib.tv.watch.PerformerMatcher {
        main?.let { if (it.first === ps) return it.second }
        return com.favlib.tv.watch.PerformerMatcher(ps.map { it.copy(aliases = "") }, strictAliases = true).also { main = ps to it }
    }
    fun of(ps: List<Performer>): com.favlib.tv.watch.PerformerMatcher {
        last?.let { if (it.first === ps) return it.second }
        return com.favlib.tv.watch.PerformerMatcher(ps, strictAliases = true).also { last = ps to it }
    }
}

/** A tab's entries, tagged with the tab they were built for (identity equality on purpose: cheap keys). */
private class TabEntries(val tab: BrowseTab?, val list: List<BrowseEntry>)

/** Filter panel options counted from the tab's entries. */
private class PanelFacets(
    val studios: List<Facet> = emptyList(),
    val tags: List<Facet> = emptyList(),
    val perf: List<Pair<Performer, Int>> = emptyList(),
)

/**
 * Per-performer add-on and site results of the browser, kept for the process: Back from a work page or the
 * player shows them at once instead of searching again (the screen's own state is gone by then).
 *
 * Site searches have their own cancellable scope. Keep completed results only; UI changes
 * invalidate the generation so cancelled jobs cannot remove replacement jobs from inFlight.
 * Main thread only.
 */
private object BrowseFetch {
    private val siteScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var selection: Set<String>? = null
    private var namesKey: Int? = null
    private var generation = 0
    private var previousOrder: List<String> = emptyList()
    private var previousFull = false
    fun configure(enabled: Set<String>, names: Int, full: Boolean, order: List<String>) {
        if (selection == enabled && namesKey == names && previousOrder == order && full == previousFull) return
        previousOrder = order
        previousFull = full
        selection = enabled
        namesKey = names
        // everything is asked again; what is on screen stays until the answers are in (a site he turned off is filtered out there)
        stopSites()
        light.clear()
        wide.clear()
        deep.clear()
        rev++
    }

    private fun stopSites() {
        generation++
        siteScope.coroutineContext.cancelChildren()
        inFlight.removeAll { !it.startsWith("a:") }
        noteBusy()
    }

    /** A site search is running (the «من المواقع» tab says «ما لقيت» only once none is). */
    var siteBusy by mutableStateOf(false)
        private set
    private fun noteBusy() { siteBusy = inFlight.any { !it.startsWith("a:") } }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val siteTurn = Mutex()
    /** First passes: two performers at a time, in the order asked (like [com.favlib.tv.ui.sites.SiteFeed]). */
    private val siteFirst = Semaphore(2)
    private const val TTL_MS = 30 * 60_000L
    private const val MAX_PERFORMERS = 16

    val addon = mutableStateMapOf<String, List<WatchItem>>()
    val sites = mutableStateMapOf<String, List<SiteHit>>()
    /** Bumped on every new result: the screen recomputes once per bump (not on every recomposition). */
    var rev by mutableIntStateOf(0)
        private set
    private val light = HashSet<String>()
    private val wide = HashSet<String>()            // searched on ALL sites (the «من المواقع» tab)
    private val deep = HashSet<String>()            // … and their following result pages
    private val stamp = HashMap<String, Long>()     // pid → last result time
    private val inFlight = HashSet<String>()        // "a:pid" add-ons · "s:pid" home sites · "w:pid" all sites
    private var wanted: Set<String> = emptySet()

    fun want(perfs: List<Performer>, sitesTab: Boolean, addons: Boolean) {
        val next = perfs.map { it.id }.toSet()
        if (next != wanted) stopSites()
        wanted = next
        prune()
        for (p in perfs) {
            val pid = p.id
            if (addons && pid !in addon && inFlight.add("a:$pid")) scope.launch {
                try {
                    val l = try { withTimeoutOrNull(25_000) { WatchFeed.forPerformer(pid) } } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
                    if (l != null) { WatchCache.putAll(l); addon[pid] = l; done(pid) }
                } finally { inFlight.remove("a:$pid") }
            }
            if (Sites.enabled.value.isEmpty()) continue
            val tag = generation.toString() + (if (sitesTab) "w:" else "s:") + pid
            // results stream in as each site answers (SiteFeed runs at most 2 performers at once); the screen is
            // updated at most ~1.5 times a second; «done» only when the search really finished
            // first pages already in (an earlier visit), their following pages not yet (that pass was skipped)
            if (sitesTab && pid in wide && pid !in deep) deepPass(p)
            if (needsSites(pid, sitesTab) && pid in wanted && inFlight.add(tag)) siteScope.launch {
                var complete = false
                try {
                    // her turn: skipped when the screen no longer wants her (another tab's performers / screen left);
                    // not marked done, so she is searched when asked again
                    siteFirst.withPermit {
                        if (pid !in wanted) return@withPermit
                        var last: List<SiteHit>? = null
                        var pushed = 0L
                        try {
                            com.favlib.tv.ui.sites.SiteFeed.stream(p.name, wide = sitesTab, limit = if (sitesTab) Int.MAX_VALUE else 60, aliases = p.aliases, first = sitesTab)
                                .collect { l ->
                                    last = l
                                    val now = SystemClock.elapsedRealtime()
                                    if (now - pushed >= 700) { pushed = now; publish(pid, l, sitesTab) }
                                }
                            complete = true
                        } catch (e: CancellationException) { throw e } catch (e: Exception) { }
                        last?.let { publish(pid, it, sitesTab, finished = complete && !sitesTab) }
                        if (complete) { light.add(pid); if (sitesTab) wide.add(pid) }
                    }
                } finally { inFlight.remove(tag); noteBusy() }
                if (complete && sitesTab) deepPass(p)
            }
        }
        noteBusy()
    }

    /** A list for [pid]: a wide («من المواقع») list never gets replaced by the short home list. */
    private fun publish(pid: String, hits: List<SiteHit>, sitesTab: Boolean, finished: Boolean = false) {
        if (!sitesTab && pid in wide) return
        // while a search is still growing nothing on screen goes away; its finished list has the last word
        val had = sites[pid].orEmpty()
        sites[pid] = if (finished || had.isEmpty()) hits else {
            val now = HashSet<String>()
            for (h in hits) { now.add(h.page); for (o in h.others) now.add(o.page) }
            hits + had.filter { it.page !in now }
        }
        done(pid)
    }

    /** «من المواقع»: the following result pages, one performer at a time, after her first pages are in. */
    private fun deepPass(p: Performer) {
        val pid = p.id
        val tag = "d:$generation:$pid"
        if (pid in deep || !inFlight.add(tag)) return
        noteBusy()
        siteScope.launch {
            try {
                siteTurn.withLock {
                    if (pid !in wanted || pid in deep) return@withLock
                    var pushed = 0L
                    var last: List<SiteHit>? = null
                    try {
                        com.favlib.tv.ui.sites.SiteFeed.stream(p.name, wide = true, limit = Int.MAX_VALUE, aliases = p.aliases, deep = true)
                            .collect { l ->
                                last = l
                                val now = SystemClock.elapsedRealtime()
                                if (now - pushed >= 1_000) { pushed = now; publish(pid, l, true) }
                            }
                        deep.add(pid)
                    } catch (e: CancellationException) { throw e } catch (e: Exception) { }
                    last?.let { publish(pid, it, true, finished = pid in deep) }
                }
            } finally { inFlight.remove(tag); noteBusy() }
        }
    }

    /** The «لك» shelves as last shown, so Back finds the card you left in the first frame. */
    var shelves: List<Shelf> = emptyList()
    private var shownKey = ""
    private var shownList: List<BrowseEntry> = emptyList()

    /** The grid's last list for a tab + filters (one kept), or empty. */
    fun lastShown(key: String): List<BrowseEntry> = if (key == shownKey) shownList else emptyList()
    fun keepShown(key: String, l: List<BrowseEntry>) { shownKey = key; shownList = l }

    /** The grid as he left it: its order, and whether he had been among the cards. Kept so Back from a video finds every card in its place. */
    class Held {
        val list = ListHold()
        var moved = false
        private var rows: List<Shelf> = emptyList()

        /** The shelves above the grid by the same rule; true = a new one waits (it would push everything down). */
        fun shelves(new: List<Shelf>, moving: Boolean, marks: com.favlib.tv.sites.SiteMarks.State): Pair<List<Shelf>, Boolean> {
            if (!moving || (rows.isEmpty() && list.shown.isEmpty())) { rows = new; return new to false }
            val by = new.associateBy { it.id }
            rows = rows.mapNotNull { s ->
                val l = by[s.id]?.let { keepPlaces(s.entries, it.entries, hidden = marks.hidden) } ?: s.entries.filter { it.page !in marks.hidden && !Ignored.entry(it, marks.ignored) }
                if (l.isEmpty()) null else Shelf(s.id, s.title, s.sub, l)
            }
            return rows to new.any { n -> rows.none { it.id == n.id } }
        }
    }
    private var heldKey = ""
    private var held = Held()
    fun heldFor(key: String, returning: Boolean): Held {
        if (!returning || key != heldKey) { heldKey = key; held = Held() }
        return held
    }

    /** Release site workers when the screen is gone. */
    fun leave() { wanted = emptySet(); stopSites() }

    /** Hidden results were brought back: the lists are put together again (from the cache), behind the one on screen. */
    fun again() { light.clear(); wide.clear(); deep.clear(); rev++; reload++ }
    var reload by mutableIntStateOf(0)
        private set

    /** «حدّث»: add-on results are fetched again on the next visit of a tab that needs them. */
    fun refreshAddons() { addon.clear(); rev++ }

    private fun needsSites(pid: String, sitesTab: Boolean) = if (sitesTab) pid !in wide else pid !in light

    private fun done(pid: String) { stamp[pid] = SystemClock.elapsedRealtime(); rev++ }

    private fun drop(pid: String) { addon.remove(pid); sites.remove(pid); light.remove(pid); wide.remove(pid); deep.remove(pid); stamp.remove(pid) }

    /** Old results (30 min, like the site cache) go; at most [MAX_PERFORMERS] performers are kept. */
    private fun prune() {
        val now = SystemClock.elapsedRealtime()
        stamp.filter { now - it.value > TTL_MS && it.key !in wanted }.keys.forEach { drop(it) }
        if (stamp.size > MAX_PERFORMERS) {
            stamp.entries.filter { it.key !in wanted }.sortedBy { it.value }.take(stamp.size - MAX_PERFORMERS).map { it.key }.forEach { drop(it) }
        }
    }
}

/** One quick filter toggle in the browser's second row. */
@Composable
private fun SiteManager(enabled: Set<String>, open: (String, String) -> Unit, health: () -> Unit, close: () -> Unit) {
    val mine by com.favlib.tv.sites.UserSites.sites.collectAsState()
    val check by com.favlib.tv.sites.UserSites.check.collectAsState()
    var adding by remember { mutableStateOf(false) }
    if (adding) { com.favlib.tv.ui.sites.AddSiteDialog(open) { adding = false }; return }
    var ordered by remember(mine) { mutableStateOf(SourceChoice.ordered()) }
    var full by remember { mutableStateOf(SourceChoice.full.value) }
    val stats by SourceChoice.stats.collectAsState()
    val totals by SourceChoice.works.collectAsState()
    val logs by com.favlib.tv.sites.SiteHealth.logs.collectAsState()
    var changed by remember { mutableStateOf(false) }
    var draft by remember(enabled) { mutableStateOf(enabled) }
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxHeight().panel(690.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("إدارة المواقع", style = FavType.section, color = Fav.text)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                FavChip("١٠ دقايق وفوق بس", full, { full = !full }, dense = true)
                FavButton("الكل", { draft = Sites.all.map { it.id }.toSet() - Sites.dead }, dense = true)
                FavButton("الأساسية", { draft = Sites.basic }, dense = true)
                FavButton("إلغاء التحديد", { draft = emptySet() }, dense = true)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                FavButton("أضف موقع", { adding = true }, icon = Icons.Filled.Add, dense = true)
                FavButton("صحة المواقع", health, icon = Icons.Filled.MonitorHeart, dense = true)
                val running = check?.running == true
                FavButton(if (running) "وقّف الفحص" else "افحص المواقع",
                    { if (running) com.favlib.tv.sites.UserSites.stopCheck() else com.favlib.tv.sites.UserSites.checkAll() }, icon = Icons.Filled.Refresh, dense = true)
                Text(
                    check?.let { c -> (if (c.running) "فحصت ${c.done} من ${c.total}" else "خلص الفحص: ${c.done} من ${c.total}") + "، اشتغل ${c.ok}" }
                        ?: "يجرّب كل المواقع ومعها دفعة جديدة، ويشغّل اللي يرد",
                    color = Fav.muted, style = MaterialTheme.typography.bodySmall, maxLines = 2,
                )
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(ordered, key = { it.id }) { site ->
                    val on = site.id in draft
                    val index = ordered.indexOf(site)
                    val hint = if (site.id in Sites.dead) "، سكّر" else if (site.id in Sites.optional) "، تجريبي" else if (site.id.startsWith("u.")) "، مضاف" else ""
                    val m = stats[site.id] ?: com.favlib.tv.sites.SiteStats()
                    val success = if (m.attempts == 0) "ما جرّبته" else "نجح ${100 * m.starts / m.attempts}٪ من ${m.attempts}"
                    val speed = if (m.starts == 0) "" else "، يبدأ خلال ${m.mean / 100 / 10.0} ث"
                    fun move(delta: Int) {
                        val target = (index + delta).coerceIn(0, ordered.lastIndex)
                        if (target == index) return
                        ordered = ordered.toMutableList().apply { add(target, removeAt(index)) }
                        changed = true
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            FavChip("${index + 1}  " + site.name + hint, on, { draft = if (on) draft - site.id else if (site.id in Sites.dead) draft else draft + site.id },
                                modifier = if (index == 0) Modifier.focusRequester(first) else Modifier,
                                secondary = if (!on) "مقفّل" else if (logs[site.id]?.let { it.paused > 0 } == true) "موقوف" else "شغّال", dense = true, line = false)
                            FavButton("هذا بس", { draft = setOf(site.id) }, dense = true)
                            FavButton("قدّم", { move(-1) }, dense = true)
                            FavButton("أخّر", { move(1) }, dense = true)
                        }
                        Text("${totals[site.id] ?: 0} عمل بهالجلسة، $success$speed", color = Fav.muted, style = FavType.meta, modifier = Modifier.padding(start = 11.dp))
                    }
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("احفظ (${draft.size})", { SourceChoice.save(if (changed) ordered.map { it.id } else SourceChoice.order.value, full); Sites.select(draft); close() }, primary = true, dense = true)
                FavButton("إلغاء", close, dense = true)
            }
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}

private class QuickF(val id: String, val label: String, val on: Boolean, val flip: () -> BrowseFilter)
