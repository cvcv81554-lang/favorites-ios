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
import androidx.compose.foundation.layout.width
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
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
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
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.isMinorBirth
import com.favlib.tv.watch.sortedByDate
import kotlinx.coroutines.delay

/** «المشاهدة» home: continue watching, my list, new for your performers, then one row per favourite performer. */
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

    LaunchedEffect(enabledCount, refreshTick) {
        WatchFeed.attach(ctx)
        if (enabledCount > 0) WatchFeed.load(force = refreshTick > 0)
    }
    val topFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        delay(80)
        topFocus.tryFocus()
    }

    val fresh = remember(items, history) { items.filter { !isSeen(it, history) }.take(40) }
    val favs = remember(lib) {
        lib.performers.filter { it.fav && !isMinorBirth(it.birth) }.sortedByDescending { it.rating }.take(20)
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize().background(Fav.bg),
        contentPadding = PaddingValues(top = 32.dp, bottom = 56.dp),
        verticalArrangement = Arrangement.spacedBy(26.dp),
    ) {
        item(key = "head") {
            Row(Modifier.fillMaxWidth().padding(horizontal = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text("المشاهدة", style = MaterialTheme.typography.displaySmall, color = Fav.text)
                    val sub = buildList {
                        add(if (enabledCount > 0) "$enabledCount إضافة مفعّلة" else "بدون إضافات")
                        if (rdKey.isNotBlank()) add("الريل ديبريد متصل")
                    }.joinToString(" · ")
                    Text(sub, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                }
                FavButton("ابحث", { nav.watchSearch("") }, modifier = Modifier.focusRequester(topFocus), icon = Icons.Filled.Search)
                Spacer(Modifier.width(14.dp))
                if (enabledCount > 0) {
                    FavButton(if (loading) "أحدّث…" else "حدّث", { refreshTick += 1 }, icon = Icons.Filled.Refresh)
                }
            }
        }
        if (enabledCount == 0) {
            item(key = "empty") { NoAddons(nav) }
            return@LazyColumn
        }
        item(key = "continue") { ContinueWatchingRow(nav) }
        if (queue.items.isNotEmpty()) {
            item(key = "queue") { ItemRow("قائمتي", queue.items, nav, sub = "اللي حطيته للمشاهدة", history = history) }
        }
        item(key = "fresh") {
            when {
                fresh.isNotEmpty() -> ItemRow("جديد لممثلاتك", fresh, nav, sub = "من كتالوجات إضافاتك", history = history)
                loading -> InfoLine("أجيب الجديد من إضافاتك…")
                message.isNotEmpty() -> InfoLine(message)
                else -> InfoLine("ما لقيت جديد لممثلاتك في كتالوجات إضافاتك — جرّب «ابحث».")
            }
        }
        items(favs, key = { "p:" + it.id }) { p -> PerformerWatchRow(p.id, nav) }
    }
}

@Composable
private fun InfoLine(t: String) {
    Column(Modifier.padding(horizontal = 48.dp)) {
        Text("جديد لممثلاتك", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text(t, style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
    }
}

@Composable
private fun NoAddons(nav: AppNav) {
    Column(
        Modifier
            .padding(horizontal = 48.dp)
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
        FavButton("الإعدادات والمزامنة", { nav.settings() }, icon = Icons.Filled.Settings, primary = true)
    }
}

/** «أكمل المشاهدة»: OK resumes right away, long-press opens the item. Shows nothing when empty. */
@Composable
fun ContinueWatchingRow(nav: AppNav) {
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
            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            items(list, key = { it.item.key }) { e ->
                WatchCard(
                    item = e.item,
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
fun PerformerWatchRow(performerId: String, nav: AppNav) {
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
    if (list.isEmpty()) {
        if (found == null) {
            Text(
                "أدوّر على أعمال ${p.name}…",
                style = MaterialTheme.typography.bodyMedium,
                color = Fav.muted,
                modifier = Modifier.padding(horizontal = 48.dp),
            )
        }
        return
    }
    ItemRow(p.name, list, nav, sub = "${list.size} عمل من إضافاتك", history = history)
}
