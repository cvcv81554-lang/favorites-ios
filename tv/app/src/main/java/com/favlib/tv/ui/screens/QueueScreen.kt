package com.favlib.tv.ui.screens

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.DeleteSweep
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.QueuePlayNext
import androidx.compose.material.icons.filled.RemoveCircleOutline
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LineStore
import com.favlib.tv.data.PlayQueue
import com.favlib.tv.data.Tonight
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.Channel
import com.favlib.tv.player.PanelHeader
import com.favlib.tv.player.PanelRow
import com.favlib.tv.player.QueueRun
import com.favlib.tv.player.StillWatching
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.channelPlay
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.menus.MenuPanel
import com.favlib.tv.ui.menus.MenuRow
import com.favlib.tv.ui.playFound
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.upNext
import com.favlib.tv.ui.watch.Spinner
import com.favlib.tv.ui.watch.rememberSmartPlay
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext

/** What is shown of a list, again whenever it or the library changes. */
@Composable
internal fun rememberLine(store: LineStore): List<WatchItem> {
    val all by store.all.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val l by produceState(remember(store) { store.items }, all, lib.performers) { value = withContext(Dispatchers.Default) { store.items } }
    return l
}

/** Between two videos: finds a link for the next one, whatever kind it is, and opens the player that fits it in its own place. */
@Composable
fun NextScreen(nav: AppNav) {
    val item = remember { QueueRun.pending }
    val sp = rememberSmartPlay(nav)
    val ctx = LocalContext.current
    val owner = LocalLifecycleOwner.current
    BackHandler { nav.back() }
    LaunchedEffect(Unit) {
        // the page is only left once it is settled (the shell ignores a Back during the fade); the player before it is gone by then
        owner.lifecycle.currentStateFlow.first { it.isAtLeast(Lifecycle.State.RESUMED) }
        if (item == null) { nav.back(); return@LaunchedEffect }
        val found = sp.find(item)
        if (found != null) { QueueRun.became(found.key); StillWatching.found(); nav.playFound(found); return@LaunchedEffect }
        val queued = PlayQueue.contains(item.key)
        QueueRun.bad(item.key); PlayQueue.remove(item.key)
        Toast.makeText(ctx.applicationContext, "«${item.title}» ما له رابط يشتغل الحين" + if (queued) "، شلته من التالي" else "", Toast.LENGTH_LONG).show()
        val n = QueueRun.next(item.key, item.workKey)
        val line = if (n == null) QueueRun.line(item.key) else null
        when {
            n != null -> nav.upNext(n, item.key)
            line != null -> nav.upNext(QueueRun.item(line), item.key, queued = false)
            QueueRun.onChannel(item.key) -> Channel.next()?.let { nav.channelPlay(it) } ?: nav.back()
            else -> nav.back()
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        Column(Modifier.widthIn(max = 620.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp)) {
            if (item != null && item.poster.isNotEmpty()) FavImage(httpsRef(item.poster), 320.dp, 180.dp, Modifier.width(320.dp).height(180.dp).clip(RoundedCornerShape(14.dp)))
            Spinner(40.dp)
            Text("أجهّز التالي…", style = FavType.lead, color = Color.White)
            Text(item?.title.orEmpty(), style = FavType.cardTitle, color = Fav.muted, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
        }
    }
}

/** What OK does on one of the list: now, up, down, out. */
@Composable
internal fun QueueItemMenu(item: WatchItem, items: List<WatchItem>, store: LineStore, play: (WatchItem) -> Unit, close: () -> Unit) {
    val at = items.indexOfFirst { it.key == item.key }
    MenuPanel(item.title.ifBlank { "بدون عنوان" }, close) { first ->
        MenuRow("شغّله الحين", Icons.Filled.PlayArrow, Modifier.focusRequester(first), primary = true) { close(); play(item) }
        if (store === PlayQueue && at > 0) MenuRow("قدّمه", Icons.Filled.ArrowUpward) { store.move(item.key, at - 1); close() }
        if (store === PlayQueue && at >= 0 && at < items.lastIndex) MenuRow("أخّره", Icons.Filled.ArrowDownward) { store.move(item.key, at + 1); close() }
        MenuRow("شيله", Icons.Filled.RemoveCircleOutline, danger = true) { store.remove(item.key); close() }
    }
}

/** «التالي» in the panel of both players. */
internal fun LazyListScope.queueRows(items: List<WatchItem>, pick: (WatchItem) -> Unit) {
    if (items.isEmpty()) return
    item(key = "h-queue") { PanelHeader("التالي   ${items.size}") }
    itemsIndexed(items.take(12), key = { _, x -> "q:" + x.key }) { i, x -> PanelRow("${i + 1}   ${x.title}", false, { pick(x) }, sub = x.studio.ifBlank { null }) }
}

/** «التالي»: his list and tonight's, from the watch section. */
@Composable
fun QueueScreen(nav: AppNav) {
    val items = rememberLine(PlayQueue)
    val night = rememberLine(Tonight)
    val first = remember { FocusRequester() }
    var pick by remember { mutableStateOf<Pair<WatchItem, LineStore>?>(null) }
    var had by remember { mutableStateOf(false) }
    val empty = items.isEmpty() && night.isEmpty()
    LaunchedEffect(empty) { delay(if (empty && !had) 400 else 60); had = true; first.tryFocus() }
    pick?.let { (x, s) -> QueueItemMenu(x, if (s === PlayQueue) items else night, s, { nav.upNext(it, "") }) { pick = null; if (!s.contains(x.key)) first.tryFocus() } }   // moved: he stays on it
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("التالي", subtitle = PlayQueue.title.ifEmpty { if (items.isNotEmpty()) Fmt.works(items.size) else null })
        if (empty) Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(Icons.Filled.QueuePlayNext, "ما فيه شي بعده", "اضغط مطوّل على أي بطاقة واختر «شغّله بعده»، من هنا أو من جوالك.", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
        } else LazyColumn(Modifier.fillMaxSize(), contentPadding = Dims.cards(14.dp, 48.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (items.isNotEmpty()) item(key = "do") {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("شغّلها بالترتيب", { items.firstOrNull()?.let { nav.upNext(it, "") } }, Modifier.focusRequester(first), icon = Icons.Filled.PlayArrow, primary = true)
                    FavButton("فضّها", { PlayQueue.clear() }, icon = Icons.Filled.DeleteSweep)
                }
            }
            itemsIndexed(items, key = { _, x -> x.key }) { i, x -> QueueLine("${i + 1}", x, Modifier) { pick = x to PlayQueue } }
            if (night.isNotEmpty()) {
                item(key = "h-night") { Text("موعد الليلة", style = FavType.section, color = Fav.text, modifier = Modifier.padding(top = 12.dp)) }
                itemsIndexed(night, key = { _, x -> "n:" + x.key }) { i, x -> QueueLine("", x, if (items.isEmpty() && i == 0) Modifier.focusRequester(first) else Modifier) { pick = x to Tonight } }
            }
        }
    }
}

@Composable
private fun QueueLine(n: String, x: WatchItem, modifier: Modifier, onClick: () -> Unit) = PlainCard(onClick, modifier.fillMaxWidth().height(84.dp).background(Fav.glass, RoundedCornerShape(12.dp))) {
    Row(Modifier.fillMaxSize().padding(horizontal = 14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        if (n.isNotEmpty()) Text(n, style = FavType.number, color = Fav.muted, modifier = Modifier.width(30.dp))
        FavImage(httpsRef(x.poster), 120.dp, 68.dp, Modifier.width(120.dp).height(68.dp).clip(RoundedCornerShape(8.dp)))
        Column(Modifier.weight(1f)) {
            Text(x.title.ifBlank { "بدون عنوان" }, style = FavType.cardTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (x.studio.isNotBlank()) Text(x.studio, style = FavType.meta, color = Fav.muted, maxLines = 1)
        }
    }
}
