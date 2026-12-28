package com.favlib.tv.ui.watch

import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.upNext
import com.favlib.tv.ui.components.CardRow
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.SkeletonShelf
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.HomeCat
import com.favlib.tv.watch.HomeInput
import com.favlib.tv.watch.HomeRowSpec
import com.favlib.tv.watch.HomeRows
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.isMinorBirth
import com.favlib.tv.watch.sortedByDate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.util.concurrent.atomic.AtomicBoolean

/** Process-wide visit counter: each visit of the watch home rotates the performer rows. */
private object HomeVisits { var n = 0 }

/**
 * «المشاهدة» home: one header line («ابحث», categories, «حدّث») over the focused card's blurred poster with its
 * title and performers; below it continue watching, my list, then rows ordered by relevance
 * (new for your performers, because you watched…, suggestions, add-on news, performer / studio / duo rows,
 * top rated). At most ~14 rows; rows with fewer than 3 items are skipped. Planned off the main thread and cached.
 */
@Composable
fun WatchHomeScreen(nav: AppNav) {
    val ctx = LocalContext.current
    val light = remember { ctx.getSharedPreferences("display_options", 0).getBoolean("light", false) }
    val addons by Graph.watch.addons.collectAsState()
    val items by WatchFeed.items.collectAsState()
    val loading by WatchFeed.loading.collectAsState()
    val message by WatchFeed.message.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val history by Graph.watch.history.collectAsState()
    val queue by Graph.watch.queue.collectAsState()
    val enabledCount = addons.count { it.on }
    var refreshTick by remember { mutableIntStateOf(0) }
    var cat by rememberSaveable { mutableStateOf<String?>(null) }
    val selectedCat = cat?.let { c -> HomeCat.values().firstOrNull { it.name == c } }
    val visit = rememberSaveable { HomeVisits.n++ }

    LaunchedEffect(enabledCount, refreshTick) {
        WatchFeed.attach(ctx)
        if (enabledCount > 0) WatchFeed.load(force = refreshTick > 0)
    }
    // Back from an item lands on the same card; otherwise the first card of the first row («ابحث» is one press up),
    // or the settings call to action without add-ons.
    val mem = rememberFocusMemory()
    val searchFocus = remember { FocusRequester() }
    val setupFocus = remember { FocusRequester() }
    val firstFocus = remember { FocusRequester() }
    val screenFocused = remember { AtomicBoolean(false) }
    RestoreFocus(mem, firstFocus, if (enabledCount > 0) searchFocus else setupFocus, preferFallback = enabledCount == 0, screenFocused)

    val fresh = remember(items, history) { items.asSequence().filter { !isSeen(it, history) }.take(40).toList() }
    val continueCount = remember(history) { continueList(history).size }
    // row plan: computed on a background thread, cached per (library, history, day, visit)
    val today = remember { LocalDate.now() }
    val lean = com.favlib.tv.ui.screens.rememberLean(visit)
    val input = remember(lib, history, visit, lean) { HomeInput(lib, history, today, visit, lean.redo, lean.never, lean.extra) }
    val plan by produceState(initialValue = HomeRows.cached(input) ?: emptyList(), input) {
        value = withContext(Dispatchers.Default) { HomeRows.planCached(input) }
    }
    val hidden = remember(continueCount, queue, fresh, loading, message, selectedCat, enabledCount) {
        buildSet {
            // no add-ons: no add-on feed (the library rows below still show)
            if (enabledCount == 0) add("feed")
            // «أكمل المشاهدة» shows even one item (it is where you left off); browse rows need 3
            if (continueCount == 0) add("continue")
            if (queue.items.isEmpty() || (queue.items.size < 3 && selectedCat != HomeCat.Watchlist)) add("queue")
            if (fresh.size < 3 && !loading && message.isEmpty()) add("feed")
        }
    }
    val rows = remember(plan, selectedCat, hidden, enabledCount) {
        // performer rows come from the add-ons; the library rows (new for your performers, studios, duos,
        // suggestions, top rated, library watchlist) need none
        HomeRows.visible(plan, selectedCat, hidden).filter { enabledCount > 0 || it !is HomeRowSpec.PerformerRow }
    }
    // first focus goes to the first row that surely has cards (performer rows and a loading feed may stay empty)
    val firstId = remember(rows, fresh) {
        rows.firstOrNull { r ->
            when (r) {
                is HomeRowSpec.PerformerRow -> false
                is HomeRowSpec.Fixed -> r.id != "feed" || fresh.size >= 3
                else -> true
            }
        }?.id
    }
    fun firstOf(id: String): FocusRequester? = if (id == firstId) firstFocus else null
    val opener = rememberWorkOpener(nav)

    // header backdrop: the first card until something has focus, then the focused card
    val hero = remember { HeroState() }
    val seed = remember(rows, history, queue, fresh) { seedHero(rows, history, queue.items, fresh) }
    LaunchedEffect(seed) { seed?.let { hero.seed(it) } }

    CompositionLocalProvider(LocalHero provides hero) {
        Box(
            Modifier
                .fillMaxSize()
                    .onFocusChanged { screenFocused.set(it.hasFocus) },
        ) {
            if (!light) {
                HeroDebounce(hero)
                HeroBackdrop(hero, Modifier.fillMaxWidth().height(250.dp))
            }
            Column(Modifier.fillMaxSize()) {
                // one header line: «ابحث» first, the categories, «حدّث» at the far end
                Row(
                    Modifier.fillMaxWidth().padding(start = Dims.padH, end = Dims.padH, top = Dims.padTop),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (enabledCount > 0) {
                        FavButton(
                            "ابحث", { nav.watchSearch("") },
                            Modifier.focusRequester(searchFocus).focusKey(mem, "search"), icon = Icons.Filled.Search,
                        )
                    }
                    CategoryBar(selectedCat, { c -> cat = c?.name }, mem, Modifier.weight(1f))
                    if (enabledCount > 0) {
                        FavButton(
                            if (loading) "أحدّث…" else "", { refreshTick += 1 },
                            Modifier.focusKey(mem, "refresh"), icon = Icons.Filled.Refresh,
                        )
                    }
                }
                HeroInfo(hero, Modifier.padding(start = Dims.padH, end = Dims.padH, top = 14.dp))
                LazyColumn(
                    modifier = Modifier.fillMaxWidth().weight(1f),
                    contentPadding = PaddingValues(top = 6.dp, bottom = 56.dp),
                    verticalArrangement = Arrangement.spacedBy(26.dp),
                ) {
                    if (enabledCount == 0) {
                        item(key = "empty") { NoAddons(nav, setupFocus) }
                    }
                    if (plan.isEmpty()) {
                        item(key = "planning") { ContinueWatchingRow(nav, mem, firstFocus) }
                    }
                    for (spec in rows) {
                        when (spec) {
                            is HomeRowSpec.Fixed -> when (spec.id) {
                                "continue" -> item(key = "continue") { ContinueWatchingRow(nav, mem, firstOf("continue")) }
                                "queue" -> item(key = "queue") {
                                    ItemRow("قائمتي", queue.items, nav, history = history, mem = mem, rowKey = "queue", first = firstOf("queue"))
                                }
                                "feed" -> item(key = "feed") {
                                    when {
                                        fresh.size >= 3 -> ItemRow("الجديد في إضافاتك", fresh, nav, history = history, mem = mem, rowKey = "fresh", first = firstOf("feed"))
                                        loading -> RowSkeleton()
                                        message.isNotEmpty() -> InfoLine(message)
                                    }
                                }
                            }
                            is HomeRowSpec.Works -> item(key = spec.id) {
                                WorksRow(spec.title, null, spec.works, opener, mem, spec.id, first = firstOf(spec.id))
                            }
                            is HomeRowSpec.PerformerRow -> {
                                item(key = spec.id) { PerformerWatchRow(spec.performerId, nav, mem) }
                                // her works on the video sites too (not only what the add-ons / Real-Debrid have)
                                item(key = spec.id + "|sites") { com.favlib.tv.ui.sites.SitePerformerRow(spec.name, nav, mem, aliases = Graph.library.performer(spec.performerId)?.aliases.orEmpty()) }
                            }
                            is HomeRowSpec.Duos -> item(key = spec.id) { DuoSection(spec.duos, opener, mem, firstOf(spec.id)) }
                        }
                    }
                    // Favourite performers' works on the video sites (also when the add-ons have little for them).
                    if (selectedCat == null || selectedCat == HomeCat.Performers) {
                        val shown = rows.filterIsInstance<HomeRowSpec.PerformerRow>().map { it.performerId }.toSet()
                        val today = java.time.LocalDate.now()
                        val favs = lib.performers
                            .filter { it.fav && it.id !in shown && it.name.isNotBlank() && !com.favlib.tv.watch.isMinorBirth(it.birth, today) }
                            .sortedByDescending { it.rating }
                            .take(8)
                        for (fp in favs) item(key = "sites|" + fp.id) { com.favlib.tv.ui.sites.SitePerformerRow(fp.name, nav, mem, aliases = fp.aliases) }
                    }
                    val spoken = com.favlib.tv.data.Captions.ready
                    if (spoken.isNotEmpty() && selectedCat == null) item(key = "captioned") {
                        Column(Modifier.padding(top = 22.dp)) {
                            RowTitle("مترجمة وجاهزة", "ترجمتها العربية كاملة")
                            CardRow {
                                itemsIndexed(spoken.values.toList().asReversed(), key = { _, r -> r.item.key }) { _, r ->
                                    WatchCard(r.item, { WatchCache.put(r.item); nav.upNext(r.item, "", queued = false) }, Modifier.focusKey(mem, "captioned|" + r.item.key), seen = isSeen(r.item, history), progress = history[r.item.key])
                                }
                            }
                        }
                    }
                    if (rows.isEmpty() && plan.isNotEmpty()) {
                        item(key = "none") {
                            Text(
                                "ما فيه شي هنا للحين — اختر «الكل».",
                                style = MaterialTheme.typography.bodyLarge, color = Fav.muted,
                                modifier = Modifier.padding(horizontal = Dims.padH),
                            )
                        }
                    }
                }
            }
        }
    }
}

/** The header's first content: the first card of the first row that has one. */
private fun seedHero(
    rows: List<HomeRowSpec>,
    history: Map<String, WatchProgress>,
    queue: List<WatchItem>,
    fresh: List<WatchItem>,
): Hero? {
    for (r in rows) {
        val h = when (r) {
            is HomeRowSpec.Fixed -> when (r.id) {
                "continue" -> continueList(history).firstOrNull()?.item?.let { Hero.of(it) }
                "queue" -> queue.firstOrNull()?.let { Hero.of(it) }
                "feed" -> fresh.takeIf { it.size >= 3 }?.firstOrNull()?.let { Hero.of(it) }
                else -> null
            }
            is HomeRowSpec.Works -> r.works.firstOrNull()?.let { Hero.of(it) }
            is HomeRowSpec.Duos -> r.duos.firstOrNull()?.works?.firstOrNull()?.let { Hero.of(it) }
            is HomeRowSpec.PerformerRow -> null
        }
        if (h != null) return h
    }
    return null
}

/**
 * Restores the remembered card, else focuses [first] (the first card; its row may still be planning or loading,
 * so it gets ~2 s), else [fallback]. Stops as soon as the viewer has moved focus into the screen.
 */
@Composable
private fun RestoreFocus(
    mem: FocusMemory,
    first: FocusRequester,
    fallback: FocusRequester,
    preferFallback: Boolean,
    screenFocused: AtomicBoolean,
) {
    LaunchedEffect(preferFallback) {
        withFrameNanos { }
        if (mem.restoreKey != null) {
            repeat(10) {
                if (mem.restore()) return@LaunchedEffect
                delay(100)
            }
        }
        if (!preferFallback) {
            repeat(20) {
                if (first.tryFocus()) return@LaunchedEffect
                delay(100)
                if (screenFocused.get()) return@LaunchedEffect
            }
        }
        fallback.tryFocus()
    }
}

/** Fixed-height placeholder while a row is loading (same height as a card row: nothing jumps). */
@Composable
private fun RowSkeleton() {
    SkeletonShelf(Dims.card16x9, Dims.card16x9 * 9 / 16 + 56.dp, count = 3)
}

@Composable
private fun InfoLine(t: String) {
    Column(Modifier.padding(horizontal = Dims.padH)) {
        Text("الجديد في إضافاتك", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text(t, style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
    }
}

/** Compact call to action above the library rows when no add-on is set up yet. */
@Composable
internal fun NoAddons(nav: AppNav, focus: FocusRequester, modifier: Modifier = Modifier.padding(horizontal = Dims.padH), onClose: (() -> Unit)? = null) {
    // one slim line: the grid below stays the main thing on screen
    Row(
        modifier
            .fillMaxWidth()
            .height(44.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(Icons.Filled.Extension, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(20.dp))
        Text(
            "أضف إضافاتك من جوالك وزامن. للحين تشوف أعمال مكتبتك.",
            style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 1,
            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.weight(1f),
        )
        FavButton("الإعدادات والمزامنة", { nav.settings() }, Modifier.focusRequester(focus), icon = Icons.Filled.Settings, dense = true)
        if (onClose != null) FavButton("إخفاء", onClose, icon = Icons.Filled.Close, dense = true)
    }
}

/** In-progress items, newest first (≥ 20 s watched, > 1 min left). */
fun continueList(history: Map<String, WatchProgress>): List<WatchProgress> =
    history.values
        .filter { !it.done && it.pos >= 20 && it.remaining > 60 }
        .sortedByDescending { it.updated }
        .distinctBy { it.item.key }
        .take(20)

/** «أكمل المشاهدة»: OK resumes right away, held OK opens the card's menu. Shows nothing when empty. */
@Composable
fun ContinueWatchingRow(nav: AppNav, mem: FocusMemory? = null, first: FocusRequester? = null, menu: com.favlib.tv.ui.menus.CardMenu? = null) {
    val history by Graph.watch.history.collectAsState()
    val list = remember(history) { continueList(history) }
    if (list.isEmpty()) return
    Column(Modifier.padding(top = 22.dp).bringIntoViewOnFocus()) {
        RowTitle("كمّل")
        CardRow {
            itemsIndexed(list, key = { _, it -> it.item.key }) { i, e ->
                WatchCard(
                    item = e.item,
                    modifier = Modifier.focusKey(mem, "continue|" + e.item.key),
                    onClick = { WatchCache.put(e.item); nav.play(PlayRequest(itemKey = e.item.key)) },
                    onLongClick = { if (menu != null) menu.item(e.item) else { WatchCache.put(e.item); nav.watchItem(e.item.key) } },
                    progress = e,
                    focusRequester = if (i == 0) first else null,
                )
            }
        }
    }
}

/** Add-on results for one performer (newest first). A fixed-height placeholder while searching; nothing when none. */
@Composable
fun PerformerWatchRow(performerId: String, nav: AppNav, mem: FocusMemory? = null, menu: com.favlib.tv.ui.menus.CardMenu? = null) {
    val ctx = LocalContext.current
    val addons by Graph.watch.addons.collectAsState()
    val feed by WatchFeed.items.collectAsState()
    val history by Graph.watch.history.collectAsState()
    var found by remember(performerId) { mutableStateOf<List<WatchItem>?>(null) }
    val hasAddons = addons.any { it.on }
    LaunchedEffect(performerId, hasAddons) {
        if (hasAddons) {
            WatchFeed.attach(ctx)
            found = kotlinx.coroutines.withTimeoutOrNull(25_000) { WatchFeed.forPerformer(performerId) } ?: emptyList()
        }
    }
    if (!hasAddons) return
    val p = remember(performerId) { try { Graph.library.performer(performerId) } catch (e: Exception) { null } } ?: return
    val list = remember(feed, found, performerId) {
        sortedByDate((found.orEmpty() + feed.filter { performerId in it.performerIds }).distinctBy { it.key })
    }
    if (list.size < 3) {
        if (found == null) RowSkeleton()
        return
    }
    ItemRow("من " + isolate(p.name), list, nav, history = history, mem = mem, rowKey = "p:$performerId", menu = menu)
}
