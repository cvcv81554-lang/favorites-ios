package com.favlib.tv.ui.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Settings
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.ScreenTitle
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

/** Process-wide visit counter: each visit of the watch home rotates the performer rows. */
private object HomeVisits { var n = 0 }

/**
 * «المشاهدة» home: a compact category bar, continue watching, my list, then rows ordered by relevance
 * (new for your performers, because you watched…, suggestions, add-on news, performer / studio / duo rows,
 * top rated). At most ~14 rows; rows with fewer than 3 items are skipped. Planned off the main thread and cached.
 */
@Composable
fun WatchHomeScreen(nav: AppNav) {
    val ctx = LocalContext.current
    val addons by Graph.watch.addons.collectAsState()
    val rdKey by Graph.watch.rdKey.collectAsState()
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
    // Back from an item lands on the same card; otherwise «ابحث» (or the settings call to action without add-ons).
    val mem = rememberFocusMemory()
    val searchFocus = remember { FocusRequester() }
    val setupFocus = remember { FocusRequester() }
    RestoreFocus(mem, if (enabledCount > 0) searchFocus else setupFocus)

    val fresh = remember(items, history) { items.filter { !isSeen(it, history) }.take(40) }
    val continueCount = remember(history) { history.values.count { !it.done && it.pos >= 20 && it.remaining > 60 } }
    // row plan: computed on a background thread, cached per (library, history, day, visit)
    val today = remember { LocalDate.now() }
    val input = remember(lib, history, visit) { HomeInput(lib, history, today, visit) }
    val plan by produceState(initialValue = HomeRows.cached(input) ?: emptyList(), input) {
        value = withContext(Dispatchers.Default) { HomeRows.planCached(input) }
    }
    val hidden = remember(continueCount, queue, fresh, loading, message, selectedCat) {
        buildSet {
            // «أكمل المشاهدة» shows even one item (it is where you left off); browse rows need 3
            if (continueCount == 0) add("continue")
            if (queue.items.isEmpty() || (queue.items.size < 3 && selectedCat != HomeCat.Watchlist)) add("queue")
            if (fresh.size < 3 && !loading && message.isEmpty()) add("feed")
        }
    }
    val rows = remember(plan, selectedCat, hidden) { HomeRows.visible(plan, selectedCat, hidden) }
    val opener = rememberWorkOpener(nav)

    LazyColumn(
        modifier = Modifier.fillMaxSize().background(Fav.bg),
        contentPadding = PaddingValues(bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(26.dp),
    ) {
        item(key = "head") {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                val sub = buildList {
                    add(if (enabledCount > 0) "$enabledCount إضافة مفعّلة" else "بدون إضافات")
                    if (rdKey.isNotBlank()) add("الريل ديبريد متصل")
                }.joinToString(" · ")
                ScreenTitle("المشاهدة", Modifier.weight(1f), subtitle = sub)
                if (enabledCount > 0) {
                    Row(Modifier.padding(end = Dims.padH), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        FavButton(
                            "ابحث", { nav.watchSearch("") },
                            Modifier.focusRequester(searchFocus).focusKey(mem, "search"), icon = Icons.Filled.Search,
                        )
                        FavButton(
                            if (loading) "أحدّث…" else "حدّث", { refreshTick += 1 },
                            Modifier.focusKey(mem, "refresh"), icon = Icons.Filled.Refresh,
                        )
                    }
                }
            }
        }
        if (enabledCount == 0) {
            item(key = "empty") { NoAddons(nav, setupFocus) }
            return@LazyColumn
        }
        item(key = "cats") { CategoryBar(selectedCat, { c -> cat = c?.name }, mem) }
        if (plan.isEmpty()) {
            item(key = "planning") { ContinueWatchingRow(nav, mem) }
        }
        for (spec in rows) {
            when (spec) {
                is HomeRowSpec.Fixed -> when (spec.id) {
                    "continue" -> item(key = "continue") { ContinueWatchingRow(nav, mem) }
                    "queue" -> item(key = "queue") {
                        ItemRow("قائمتي", queue.items, nav, sub = "اللي حطيته للمشاهدة", history = history, mem = mem, rowKey = "queue")
                    }
                    "feed" -> item(key = "feed") {
                        when {
                            fresh.size >= 3 -> ItemRow("الجديد في إضافاتك", fresh, nav, sub = "لممثلاتك من كتالوجات إضافاتك", history = history, mem = mem, rowKey = "fresh")
                            loading -> InfoLine("أجيب الجديد من إضافاتك…")
                            message.isNotEmpty() -> InfoLine(message)
                        }
                    }
                }
                is HomeRowSpec.Works -> item(key = spec.id) {
                    WorksRow(spec.title, spec.sub, spec.works, opener, mem, spec.id)
                }
                is HomeRowSpec.PerformerRow -> item(key = spec.id) { PerformerWatchRow(spec.performerId, nav, mem) }
                is HomeRowSpec.Duos -> item(key = spec.id) { DuoSection(spec.duos, opener, mem) }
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

/**
 * Restores the remembered card, else focuses [initial]. Performer rows load a moment later,
 * so the remembered card gets a few frames to appear before falling back.
 */
@Composable
private fun RestoreFocus(mem: FocusMemory, initial: FocusRequester) {
    LaunchedEffect(initial) {
        withFrameNanos { }
        if (mem.restoreKey != null) {
            repeat(10) {
                if (mem.restore()) return@LaunchedEffect
                delay(100)
            }
        }
        initial.tryFocus()
    }
}

@Composable
private fun InfoLine(t: String) {
    Column(Modifier.padding(horizontal = Dims.padH)) {
        Text("الجديد في إضافاتك", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text(t, style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
    }
}

@Composable
private fun NoAddons(nav: AppNav, focus: FocusRequester) {
    Column(
        Modifier
            .padding(horizontal = Dims.padH)
            .fillMaxWidth()
            .clip(RoundedCornerShape(20.dp))
            .background(Fav.surface)
            .padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(Icons.Filled.Extension, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(44.dp))
        Text("أضف إضافاتك من جوالك وزامن", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text(
            "في «المفضلة» بجوالك: المشاهدة ← الإضافات ← أضف روابطك. بعدين خلّ الجوال يزامن مع التلفزيون (نفس الواي فاي) — الإضافات ومفتاح الريل ديبريد ينتقلون لحالهم.",
            style = MaterialTheme.typography.bodyLarge,
            color = Fav.muted,
        )
        Spacer(Modifier.height(4.dp))
        FavButton("الإعدادات والمزامنة", { nav.settings() }, Modifier.focusRequester(focus), icon = Icons.Filled.Settings, primary = true)
    }
}

/** «أكمل المشاهدة»: OK resumes right away, long-press opens the item. Shows nothing when empty. */
@Composable
fun ContinueWatchingRow(nav: AppNav, mem: FocusMemory? = null) {
    val history by Graph.watch.history.collectAsState()
    val list = remember(history) {
        history.values
            .filter { !it.done && it.pos >= 20 && it.remaining > 60 }
            .sortedByDescending { it.updated }
            .distinctBy { it.item.key }
            .take(20)
    }
    if (list.isEmpty()) return
    Column {
        RowTitle("أكمل المشاهدة", "تكمل من نفس المكان — اضغط مطوّل لصفحة العمل")
        LazyRow(
            contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            items(list, key = { it.item.key }) { e ->
                WatchCard(
                    item = e.item,
                    modifier = Modifier.focusKey(mem, "continue|" + e.item.key),
                    onClick = { WatchCache.put(e.item); nav.play(PlayRequest(itemKey = e.item.key)) },
                    onLongClick = { WatchCache.put(e.item); nav.watchItem(e.item.key) },
                    progress = e,
                )
            }
        }
    }
}

/** Add-on results for one performer (newest first). Shows nothing when there are none. */
@Composable
fun PerformerWatchRow(performerId: String, nav: AppNav, mem: FocusMemory? = null) {
    val ctx = LocalContext.current
    val addons by Graph.watch.addons.collectAsState()
    val feed by WatchFeed.items.collectAsState()
    val history by Graph.watch.history.collectAsState()
    var found by remember(performerId) { mutableStateOf<List<WatchItem>?>(null) }
    val hasAddons = addons.any { it.on }
    LaunchedEffect(performerId, hasAddons) {
        if (hasAddons) {
            WatchFeed.attach(ctx)
            found = WatchFeed.forPerformer(performerId)
        }
    }
    if (!hasAddons) return
    val p = remember(performerId) { try { Graph.library.performer(performerId) } catch (e: Exception) { null } } ?: return
    val list = remember(feed, found, performerId) {
        sortedByDate((found.orEmpty() + feed.filter { performerId in it.performerIds }).distinctBy { it.key })
    }
    if (list.size < 3) {
        if (found == null) {
            Text(
                "أدوّر على أعمال ${p.name}…",
                style = MaterialTheme.typography.bodyMedium,
                color = Fav.muted,
                modifier = Modifier.padding(horizontal = Dims.padH),
            )
        }
        return
    }
    ItemRow("من " + isolate(p.name), list, nav, sub = Fmt.works(list.size) + " من إضافاتك", history = history, mem = mem, rowKey = "p:$performerId")
}
