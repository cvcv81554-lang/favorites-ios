package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.channel
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.data.Performer
import com.favlib.tv.data.SmartList
import com.favlib.tv.data.SmartLists
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavCard
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.PinButton
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.list
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.RowKind

private class ListCard(val list: SmartList, val covers: List<String>)

private fun countLine(l: SmartList): String = maxOf(l.count, l.ids.size).let { if (l.people) Fmt.count(it.toLong(), "ممثلة وحدة", "ممثلتين", "ممثلات", "ممثلة") else Fmt.works(it) }

/** «قوائمي»: his smart, saved and hand-made lists from the phone. */
@Composable
fun ListsScreen(nav: AppNav) {
    val snap by rememberSnapshot()
    val lists by rememberDerived(snap) { x ->
        val works = x.snap.works.associateBy { it.key }
        SmartLists.of(x.snap).map { l ->
            ListCard(l, l.ids.asSequence().mapNotNull { if (l.people) x.byId[it]?.cover else works[it]?.p }.filter { it.isNotEmpty() }.take(3).toList())
        }
    }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val l = lists
    InitialFocus(mem, first, ready = l != null)
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("قوائمي", subtitle = l?.size?.takeIf { it > 0 }?.let { Fmt.count(it.toLong(), "قائمة وحدة", "قائمتين", "قوائم", "قائمة") })
        when {
            l == null -> Unit
            l.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.AutoMirrored.Filled.PlaylistPlay, "ما وصلت قوائم للحين", "القوائم الذكية واللي تسويها بيدك في الجوال تطلع هنا بعد المزامنة.",
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(Dims.workW), Modifier.fillMaxSize(), contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, top = 14.dp, bottom = 48.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(Dims.gap),
            ) {
                items(l, key = { it.list.id }) { c ->
                    FavCard({ nav.list(c.list.id) }, (if (c === l.first()) Modifier.focusRequester(first) else Modifier).fillMaxWidth().focusKey(mem, "l:" + c.list.id)) {
                        Row(Modifier.fillMaxWidth().height(120.dp)) {
                            if (c.covers.isEmpty()) FavImage("", 120.dp, 120.dp, Modifier.fillMaxSize(), placeholder = c.list.name.take(1))
                            for (p in c.covers) FavImage(p, if (c.list.people) 80.dp else 200.dp, 120.dp, Modifier.weight(1f).height(120.dp))
                        }
                        Column(Modifier.padding(horizontal = 12.dp, vertical = 8.dp)) {
                            Text(c.list.name, style = FavType.cardTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(countLine(c.list), style = FavType.meta, color = Fav.muted, maxLines = 1)
                        }
                    }
                }
            }
        }
    }
}

private class ListItems(val works: List<Work>, val people: List<Performer>, val today: String)

/** One list, in the phone's order. */
@Composable
fun ListScreen(id: String, nav: AppNav) {
    val snap by rememberSnapshot()
    val l = remember(snap, id) { SmartLists.find(snap, id) }
    val data by rememberDerived(snap, id) { x ->
        val s = SmartLists.find(x.snap, id)
        val works = if (s == null || s.people) emptyMap() else x.snap.works.associateBy { it.key }
        ListItems(s?.ids?.mapNotNull { works[it] }.orEmpty(), if (s?.people == true) s.ids.mapNotNull { x.byId[it] } else emptyList(), x.today)
    }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val d = data
    InitialFocus(mem, first, ready = d != null)
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            ScreenTitle(l?.name ?: "القائمة", Modifier.weight(1f), subtitle = l?.let { countLine(it) + if (it.count > it.ids.size) " · أول ${it.ids.size}" else "" })
            if (l != null) FavButton("شغّلها قناة", { nav.channel(com.favlib.tv.player.Channel.LIST, l.id) }, Modifier.padding(end = 10.dp).focusKey(mem, "channel"), icon = Icons.Filled.LiveTv, dense = true)
            if (l != null) PinButton(MyRow(RowKind.SMART.id, l.id, l.name), Modifier.padding(end = Dims.padH).focusKey(mem, "pin"), dense = true)
        }
        when {
            d == null -> Unit
            d.works.isEmpty() && d.people.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.AutoMirrored.Filled.PlaylistPlay, if (l == null) "ما عاد فيه هالقائمة" else "القائمة فاضية", "تتحدّث من جوالك مع كل مزامنة.",
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(if (d.people.isNotEmpty()) Dims.perfW else Dims.workW), Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, top = 14.dp, bottom = 48.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(Dims.gap),
            ) {
                items(d.people, key = { "p:" + it.id }) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, (if (p === d.people.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "p:" + p.id), fill = true)
                }
                items(d.works, key = { "w:" + it.key }) { w ->
                    WorkCard(w, { nav.work(w.key) }, (if (w === d.works.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "w:" + w.key), width = null, today = d.today)
                }
            }
        }
    }
}
