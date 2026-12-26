package com.favlib.tv.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.FormatListNumbered
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Moments
import com.favlib.tv.data.SeriesRuns
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.returning
import com.favlib.tv.ui.menus.entryOf
import com.favlib.tv.ui.menus.rememberCardMenu
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberWorks
import com.favlib.tv.ui.watch.SavedToWatch
import com.favlib.tv.ui.watch.rememberSmartPlay
import com.favlib.tv.watch.isMinorBirth

/** The tabs of «محفوظاتي», as on the phone. */
internal enum class SavedTab(val id: String, val title: String) { WATCH("watch", "للمشاهدة"), LISTS("lists", "القوائم"), MOMENTS("moments", "اللحظات") }

/** «محفوظاتي»: what he keeps for later, his lists and his moments on one page with one filter. «قوائمي» and «لحظاتي» open their tab of it. */
@Composable
fun SavedScreen(nav: AppNav, start: String) {
    var tab by rememberSaveable { mutableStateOf((SavedTab.entries.firstOrNull { it.id == start } ?: SavedTab.WATCH).id) }
    var who by rememberSaveable { mutableStateOf("") }
    var picking by remember { mutableStateOf(false) }
    // a tab he chose himself keeps the focus; the page opens on its first card
    var auto by remember { mutableStateOf(true) }
    val snap by rememberWorks()
    val moments by Moments.all.collectAsState()
    val marks by SiteMarks.state.collectAsState()
    val queue by Graph.watch.queue.collectAsState()
    /** Who has something here, the most first. */
    val people by rememberDerived(snap, moments, marks, queue) { x ->
        val n = HashMap<String, Int>()
        fun add(l: List<String>) { for (id in l) n[id] = (n[id] ?: 0) + 1 }
        for (w in x.snap.works) if (w.q && !w.seen) add(w.who)
        for (q in queue.items) add(q.performerIds)
        for (k in marks.saved) add(k.who)
        for (m in moments.values) if (m.m.values.any { it.on }) add(m.i.performerIds)
        n.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            .mapNotNull { (id, _) -> x.byId[id]?.takeIf { !isMinorBirth(it.birth) }?.let { Choice(id, it.name) } }.take(40)
    }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    StageFollower(stage, "")
    val one = who.ifEmpty { null }
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("محفوظاتي")
        Row(Modifier.fillMaxWidth().padding(start = Dims.start - 13.dp, end = Dims.padH, top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (t in SavedTab.entries) FavChip(t.title, t.id == tab, { auto = false; tab = t.id }, Modifier.focusKey(mem, "tab:" + t.id), tab = true)
            Spacer(Modifier.weight(1f))
            FavButton(people?.firstOrNull { it.id == who }?.label ?: "الممثلة", { picking = true }, Modifier.focusKey(mem, "who"), icon = Icons.Filled.Person, dense = true)
        }
        Box(Modifier.fillMaxWidth().weight(1f)) {
            when (tab) {
                SavedTab.LISTS.id -> ListsBody(nav, one, mem, first, auto, stage)
                SavedTab.MOMENTS.id -> MomentsBody(nav, one, mem, first, auto, stage)
                else -> SavedToWatch(nav, one, mem, first, auto, stage)
            }
        }
    }
    if (picking) ChoiceDialog("الممثلة", people.orEmpty(), who, allLabel = "كلهن", onPick = { c -> picking = false; auto = false; who = c?.id.orEmpty() }, onDismiss = { picking = false })
}

/** «أعمالها بالترتيب»: from her first work to the last by date. OK on a card plays from there and goes on with the line; the place is remembered. */
@Composable
fun HerLineScreen(id: String, nav: AppNav) {
    val snap by rememberWorks()
    val runs by SeriesRuns.all.collectAsState()
    val plays by Moments.plays.collectAsState()
    val p = remember(snap, id) { Graph.library.performer(id)?.takeIf { !isMinorBirth(it.birth) } }
    val line by rememberDerived(snap, id, runs, plays) { x -> SeriesRuns.line(id, x.worksOf(id).filter { w -> w.who.all { x.byId[it]?.let { h -> !isMinorBirth(h.birth) } == true } }, x.today, runs, plays) }
    val sp = rememberSmartPlay(nav)
    val menu = rememberCardMenu(nav)
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    val grid = rememberLazyGridState()
    val l = line
    StageFollower(stage, p?.cover.orEmpty())
    if (p == null || (l != null && l.works.isEmpty())) {
        InitialFocus(null, first)
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(Icons.Filled.FormatListNumbered, "ما لها أعمال مرتبة", "حدّث بياناتها من جوالك وزامن.", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
        }
        return
    }
    if (l == null) { Box(Modifier.fillMaxSize()); return }
    val n = l.next ?: 0
    val done = n >= l.works.size
    LaunchedEffect(Unit) { if (!mem.returning && n in 4 until l.works.size) grid.scrollToItem(n) }
    InitialFocus(mem, first)
    fun play(i: Int) = l.works.getOrNull(i)?.let { sp.line(id, entryOf(it), snap.works) }
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            ScreenTitle("أعمال ${p.name} بالترتيب", Modifier.weight(1f), subtitle = when {
                l.next == null -> "${Fmt.works(l.works.size)}، من أول ما بدت"
                done -> "خلصتها كلها"
                else -> "وصلت $n من ${l.works.size}"
            })
            FavButton(
                if (sp.busy != null) "أدوّر على رابط…" else if (l.next == null || done) "ابدأ من أولها" else "كمّل", { if (sp.busy == null) play(if (done) 0 else n) },
                Modifier.focusRequester(first).focusKey(mem, "play").then(if (l.next == null) Modifier.padding(end = Dims.padH) else Modifier), icon = Icons.Filled.PlayArrow, primary = true, dense = true,
            )
            if (l.next != null) FavButton("وقّف", { SeriesRuns.stop(id) }, Modifier.padding(end = Dims.padH).focusKey(mem, "stop"), icon = Icons.Filled.Stop, dense = true)
        }
        LazyVerticalGrid(
            GridCells.Adaptive(Dims.workW), Modifier.fillMaxWidth().weight(1f), state = grid, contentPadding = Dims.cards(18.dp, 48.dp),
            horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            itemsIndexed(l.works, key = { _, w -> w.key }) { i, w ->
                val at = "${i + 1}" + (if (i == l.next) "، الجاي" else "") + if (w.date.isEmpty()) "، بلا تاريخ" else ""
                WorkCard(w, { play(i) }, Modifier.focusKey(mem, "w:" + w.key).follow(stage, w.p), width = null, cast = at, busy = if (sp.busy == "w:" + w.key) "أدوّر على رابط…" else null, onLongClick = { menu.work(w) })
            }
        }
    }
}
