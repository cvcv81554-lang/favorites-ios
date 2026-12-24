package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.MenuDialog
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.theme.FavType
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.Bookmarks
import androidx.compose.material.icons.filled.PlayArrow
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.MomentAt
import com.favlib.tv.data.MomentRules
import com.favlib.tv.data.Moments
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.player.StartAt
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.TimeBadge
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.moments
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.fmtTime
import com.favlib.tv.ui.watch.performerNames
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

private fun id(m: MomentAt) = "${m.item.key}@${m.sec}"

/** Newest first, only videos whose performers are confirmed adults; null until read. */
@Composable
private fun rememberMoments(): List<MomentAt>? {
    val all by Moments.all.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val l by produceState<List<MomentAt>?>(null, all, lib.performers) { value = withContext(Dispatchers.Default) { MomentRules.list(all, Moments::adult) } }
    return l
}

/** Plays the video from a little before the moment. */
fun playMoment(nav: AppNav, m: MomentAt) {
    val at = (m.sec - 3).coerceAtLeast(0).toDouble()
    val page = SitePlay.pageOf(m.item.key)
    if (page != null) { StartAt.ask(page, at); SitePlay.setWho(page, m.item.performerIds); nav.web(page, m.item.title) }
    else { if (m.item.metas.isNotEmpty() || WatchCache.get(m.item.key) == null) WatchCache.put(m.item); nav.play(PlayRequest(m.item.key, startAt = at)) }
}

@Composable
private fun MomentCard(m: MomentAt, nav: AppNav, menu: (MomentAt) -> Unit, modifier: Modifier, width: androidx.compose.ui.unit.Dp?) =
    MediaCard(httpsRef(m.item.poster), m.item.title, listOf(performerNames(m.item), m.label.ifBlank { m.item.studio }).filter { it.isNotBlank() }, { playMoment(nav, m) },
        modifier, width = width, onLongClick = { menu(m) }) { TimeBadge(fmtTime(m.sec.toDouble())) }

/** «لحظاتي» on the home page. Nothing while there are none. */
@Composable
fun MomentsRow(nav: AppNav, mem: FocusMemory?) {
    val l = rememberMoments()
    var menu by remember { mutableStateOf<MomentAt?>(null) }
    if (l.isNullOrEmpty()) return
    menu?.let { MomentMenu(it, nav) { menu = null } }
    Shelf("لحظاتي", l.take(20), ::id, onAll = { nav.moments() }, allSize = Dims.workW to Dims.workW * 0.5625f) { m ->
        MomentCard(m, nav, { menu = it }, Modifier.focusKey(mem, "mo:" + id(m)), Dims.workW)
    }
}

@Composable
fun MomentsScreen(nav: AppNav) {
    val l = rememberMoments()
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    var menu by remember { mutableStateOf<MomentAt?>(null) }
    InitialFocus(mem, first, ready = l != null)
    menu?.let { MomentMenu(it, nav) { menu = null; first.tryFocus() } }
    StageFollower(stage, l?.firstOrNull()?.item?.poster?.let(::httpsRef).orEmpty())
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("لحظاتي", subtitle = l?.size?.takeIf { it > 0 }?.let { Fmt.count(it.toLong(), "لحظة وحدة", "لحظتين", "لحظات", "لحظة") })
        when {
            l == null -> Unit
            l.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.Filled.Bookmarks, "ما حفظت لحظات للحين", "وأنت تتفرج اضغط ▲ واختر «احفظ هذي اللحظة»، وترجع لها من هنا أو من جوالك.",
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(Dims.workW), Modifier.fillMaxSize(), contentPadding = Dims.cards(18.dp, 48.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(l, key = ::id) { m ->
                    MomentCard(m, nav, { menu = it }, (if (m === l.first()) Modifier.focusRequester(first) else Modifier).fillMaxWidth().focusKey(mem, "mo:" + id(m)).follow(stage, httpsRef(m.item.poster)), null)
                }
            }
        }
    }
}

@Composable
private fun MomentMenu(m: MomentAt, nav: AppNav, close: () -> Unit) {
    val first = remember { FocusRequester() }
    MenuDialog(close) {
        Column(
            Modifier.freshPress().panel(420.dp), verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(m.item.title, style = FavType.section, color = Fav.text, maxLines = 2, modifier = Modifier.padding(start = 16.dp, bottom = 6.dp))
            val w = Modifier.fillMaxWidth()
            FavButton("شغّل من ${fmtTime(m.sec.toDouble())}", { close(); playMoment(nav, m) }, w.focusRequester(first), icon = Icons.Filled.PlayArrow, primary = true)
            FavButton("شيل اللحظة", { Moments.set(m.item, m.sec, false); close() }, w, icon = Icons.Filled.BookmarkRemove)
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}
