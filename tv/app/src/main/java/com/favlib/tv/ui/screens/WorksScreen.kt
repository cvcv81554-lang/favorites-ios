package com.favlib.tv.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.MovieFilter
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.WorksTab
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import kotlinx.coroutines.launch

private class WorksData(val today: String, val tabs: List<List<Work>>)

private val tabNames = listOf(
    WorksTab.NEW to "الأحدث",
    WorksTab.QUEUE to "للمشاهدة",
    WorksTab.UPCOMING to "القادمة",
    WorksTab.SEEN to "شفتها",
    WorksTab.TOP to "الأعلى تقييمًا",
    5 to "ما شفتها",
    6 to "المفضّلة",
    7 to "بانتظار تقييمي",
)

private const val PAGE = 60

@Composable
fun WorksScreen(nav: AppNav, initialTab: Int = -1) {
    val snap by rememberSnapshot()
    var tab by rememberSaveable { mutableIntStateOf(if (initialTab in tabNames.indices) initialTab else WorksTab.NEW) }
    // All lists in one background pass, so switching tabs is instant.
    val data by rememberDerived(snap) { x ->
        val all = x.snap.works
        WorksData(
            today = x.today,
            tabs = listOf(
                all.filter { x.released(it) }.sortedByDescending { it.date },
                all.filter { it.q && !it.seen }.sortedByDescending { it.date },
                all.filter { x.upcoming(it) }.sortedBy { it.date.ifEmpty { "9999" } },
                all.filter { it.seen }.sortedByDescending { it.wd.ifEmpty { it.date } },
                all.filter { it.r > 0 }.sortedWith(compareByDescending<Work> { it.r }.thenByDescending { it.date }),
                all.filter { !it.seen && x.released(it) }.sortedByDescending { it.date },
                all.filter { it.fav }.sortedByDescending { it.date },
                all.filter { it.seen && it.r == 0 }.sortedByDescending { it.wd.ifEmpty { it.date } },
            ),
        )
    }
    // Paging: the grid is lazy anyway; the limit keeps the item list itself small on a weak TV.
    var limit by rememberSaveable(tab) { mutableIntStateOf(PAGE) }
    val mem = rememberFocusMemory()
    val tabFocus = remember { FocusRequester() }
    val grid = rememberLazyGridState()
    val scope = rememberCoroutineScope()
    val d = data
    val prefs = androidx.compose.ui.platform.LocalContext.current.getSharedPreferences("display_options", 0)
    var sort by rememberSaveable { mutableIntStateOf(prefs.getInt("works_order", 0).coerceIn(0, 3)) }
    val order = listOf("ترتيب القسم", "الأعلى تقييم", "الأقصر أول", "الأطول أول")
    val sorted by rememberDerived(snap, d, tab, sort) {
        val base = d?.tabs?.getOrNull(tab).orEmpty()
        when (sort) {
            1 -> base.sortedByDescending { it.r }
            2 -> base.sortedBy { if (it.du > 0) it.du else Int.MAX_VALUE }
            3 -> base.sortedByDescending { it.du }
            else -> base
        }
    }
    val list = sorted.orEmpty()
    InitialFocus(mem, tabFocus, ready = d != null && sorted != null)

    LaunchedEffect(tab, list.size) {
        snapshotFlow { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
            .collect { last -> if (last >= limit - 12 && limit < list.size) limit += PAGE }
    }

    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            FavChip(order[sort], sort != 0, onClick = {
                sort = (sort + 1) % order.size
                prefs.edit().putInt("works_order", sort).apply()
                scope.launch { grid.scrollToItem(0) }
            }, modifier = Modifier.padding(start = Dims.padH))
            ScreenTitle("الأعمال", subtitle = d?.let { Fmt.works(list.size) })
        }
        for (group in tabNames.chunked(4)) Row(
            Modifier.padding(start = Dims.padH, end = Dims.padH, top = 8.dp)
                .then(if (group.any { it.first == tab }) Modifier.enterAt(tabFocus) else Modifier),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            for ((id, label) in group) {
                // Switches on OK, like the Library chips (selected = wine, focused = gold).
                FavChip(
                    if (d == null) label else "$label (${d.tabs[id].size})", tab == id,
                    onClick = {
                        if (tab != id) {
                            tab = id
                            scope.launch { grid.scrollToItem(0) }
                        }
                    },
                    modifier = if (tab == id) Modifier.focusRequester(tabFocus) else Modifier,
                )
            }
        }
        Box(Modifier.fillMaxSize().padding(top = 14.dp)) {
            when {
                d == null -> Unit
                list.isEmpty() -> WorksEmpty(tab, Modifier.align(Alignment.Center)) { tab = WorksTab.NEW }
                else -> LazyVerticalGrid(
                    columns = GridCells.FixedSize(Dims.workW),
                    state = grid,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, top = 6.dp, bottom = 40.dp),
                    horizontalArrangement = Arrangement.spacedBy(Dims.gap),
                    verticalArrangement = Arrangement.spacedBy(18.dp),
                ) {
                    items(list.take(limit), key = { it.key }) { w ->
                        WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "$tab:${w.key}"), today = d.today)
                    }
                }
            }
        }
    }
}

@Composable
private fun WorksEmpty(tab: Int, modifier: Modifier, toNewest: () -> Unit) {
    val action = if (tab == WorksTab.NEW) null else "اعرض الأحدث"
    when (tab) {
        5, 6, 7 -> EmptyState(Icons.Filled.StarBorder, "ما فيه أعمال بهالقسم الحين", "جرّب قسم ثاني أو حدّث مكتبتك من الجوال.", modifier, action, toNewest)
        WorksTab.QUEUE -> EmptyState(Icons.Filled.BookmarkBorder, "قائمة المشاهدة فاضية", "من صفحة أي عمل اضغط «للمشاهدة».", modifier, action, toNewest)
        WorksTab.UPCOMING -> EmptyState(Icons.Filled.Event, "ما فيه إصدارات قادمة", "تطلع هنا أول ما تنضاف في جوالك.", modifier, action, toNewest)
        WorksTab.SEEN -> EmptyState(Icons.Outlined.CheckCircle, "ما علّمت شي إنك شفته", "من صفحة العمل اضغط «علّم إنك شفته».", modifier, action, toNewest)
        WorksTab.TOP -> EmptyState(Icons.Filled.StarBorder, "ما قيّمت أعمال للحين", "قيّم من صفحة العمل وتطلع هنا بالترتيب.", modifier, action, toNewest)
        else -> EmptyState(Icons.Filled.MovieFilter, "ما فيه أعمال", "أضف أعمال لممثلاتك من جوالك وتوصل مع المزامنة.", modifier)
    }
}
