package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.CardText
import com.favlib.tv.ui.components.PictureCard
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.aspectRatio
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.channel
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Performer
import com.favlib.tv.data.SmartList
import com.favlib.tv.data.SmartLists
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.FocusMemory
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
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.RowKind

private class ListCard(val list: SmartList, val covers: List<String>)

private fun countLine(l: SmartList): String = maxOf(l.count, l.ids.size).let { if (l.people) Fmt.count(it.toLong(), "ممثلة وحدة", "ممثلتين", "ممثلات", "ممثلة") else Fmt.works(it) }

/** «القوائم» of «محفوظاتي»: his smart, saved and hand-made lists from the phone. [who]: only those with her or a work of hers. */
@Composable
internal fun ListsBody(nav: AppNav, who: String?, mem: FocusMemory, first: FocusRequester, auto: Boolean, stage: StageFocus) {
    val snap by rememberSnapshot()
    val lists by rememberDerived(snap, who) { x ->
        val works = x.snap.works.associateBy { it.key }
        SmartLists.of(x.snap).filter { l -> who == null || (if (l.people) who in l.ids else l.ids.any { k -> works[k]?.who?.contains(who) == true }) }.map { l ->
            ListCard(l, l.ids.asSequence().mapNotNull { if (l.people) x.byId[it]?.cover else works[it]?.p }.filter { it.isNotEmpty() }.take(3).toList())
        }
    }
    val l = lists
    InitialFocus(mem, if (auto) first else null, ready = l != null)
    Column(Modifier.fillMaxSize()) {
        when {
            l == null -> Unit
            l.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.AutoMirrored.Filled.PlaylistPlay, "ما وصلت قوائم للحين", "القوائم الذكية واللي تسويها بيدك في الجوال تطلع هنا بعد المزامنة.",
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(240.dp), Modifier.fillMaxSize(), contentPadding = Dims.cards(18.dp, 48.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(l, key = { it.list.id }) { c ->
                    PictureCard(
                        { nav.list(c.list.id) }, (if (c === l.first()) Modifier.focusRequester(first) else Modifier).fillMaxWidth().focusKey(mem, "l:" + c.list.id).follow(stage, c.covers.firstOrNull().orEmpty()),
                        frame = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
                        picture = {
                            Row(Modifier.fillMaxSize(), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                                if (c.covers.isEmpty()) FavImage("", 120.dp, 120.dp, Modifier.fillMaxSize(), placeholder = c.list.name.take(1))
                                // people side by side; of works one leads and two stand beside it
                                else if (c.list.people || c.covers.size < 3) for (p in c.covers) FavImage(p, if (c.list.people) 90.dp else 200.dp, 130.dp, Modifier.weight(1f).fillMaxHeight())
                                else {
                                    FavImage(c.covers[0], 200.dp, 130.dp, Modifier.weight(2f).fillMaxHeight(), alignment = Alignment.Center)
                                    Column(Modifier.weight(1f).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        for (p in c.covers.drop(1)) FavImage(p, 110.dp, 64.dp, Modifier.fillMaxWidth().weight(1f), alignment = Alignment.Center)
                                    }
                                }
                            }
                        },
                        text = { CardText(c.list.name, listOf(countLine(c.list))) },
                    )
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
    val menu = com.favlib.tv.ui.menus.rememberCardMenu(nav)
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    val d = data
    InitialFocus(mem, first, ready = d != null)
    StageFollower(stage, d?.people?.firstOrNull()?.cover ?: d?.works?.firstOrNull()?.p ?: "")
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            ScreenTitle(l?.name ?: "القائمة", Modifier.weight(1f), subtitle = l?.let { countLine(it) + if (it.count > it.ids.size) "، هذي أول ${it.ids.size}" else "" })
            if (l != null) FavButton("شغّلها كقناة", { nav.channel(com.favlib.tv.player.Channel.LIST, l.id) }, Modifier.padding(end = 10.dp).focusKey(mem, "channel"), icon = Icons.Filled.LiveTv, dense = true)
            if (l != null) PinButton(MyRow(RowKind.SMART.id, l.id, l.name), Modifier.padding(end = Dims.padH).focusKey(mem, "pin"), dense = true)
        }
        when {
            d == null -> Unit
            d.works.isEmpty() && d.people.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.AutoMirrored.Filled.PlaylistPlay, if (l == null) "ما عاد فيه هالقائمة" else "القائمة فاضية", "تتحدّث من جوالك مع كل مزامنة.",
                    actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
            }
            else -> LazyVerticalGrid(
                GridCells.Adaptive(if (d.people.isNotEmpty()) Dims.perfW - 4.dp else Dims.workW), Modifier.fillMaxSize(),
                contentPadding = Dims.cards(18.dp, 48.dp),
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(d.people, key = { "p:" + it.id }) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, (if (p === d.people.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "p:" + p.id).follow(stage, p.cover), fill = true, onLongClick = { menu.performer(p) })
                }
                items(d.works, key = { "w:" + it.key }) { w ->
                    WorkCard(w, { nav.work(w.key) }, (if (w === d.works.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "w:" + w.key).follow(stage, w.p), width = null, today = d.today, onLongClick = { menu.work(w) })
                }
            }
        }
    }
}
