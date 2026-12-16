package com.favlib.tv.ui.screens

import androidx.activity.compose.BackHandler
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
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.LibFilter
import com.favlib.tv.ui.LibIndex
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.SearchPad
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import kotlinx.coroutines.launch

private fun filterPerformers(x: LibIndex, filter: Int, query: String): List<Performer> {
    val q = query.trim().lowercase()
    var s = x.snap.performers.asSequence()
    if (q.isNotEmpty()) s = s.filter { it.name.lowercase().contains(q) || it.aliases.lowercase().contains(q) }
    return when (filter) {
        LibFilter.FAV -> s.filter { it.fav }.sortedByDescending { it.rating }
        LibFilter.TOP -> s.filter { it.rating >= 4.0 }.sortedByDescending { it.rating }
        LibFilter.AZ -> s.sortedBy { it.name.lowercase() }
        else -> s.sortedByDescending { it.added }
    }.toList()
}

private val filters = listOf(LibFilter.ALL to "الكل", LibFilter.FAV to "المفضلة", LibFilter.TOP to "الأعلى تقييمًا", LibFilter.AZ to "أ-ي")

@Composable
fun LibraryScreen(nav: AppNav, initialFilter: Int = -1) {
    val snap by rememberSnapshot()
    var filter by rememberSaveable { mutableIntStateOf(if (initialFilter >= 0) initialFilter else LibFilter.ALL) }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    val list by rememberDerived(snap, filter, query) { filterPerformers(it, filter, query) }
    val mem = rememberFocusMemory()
    val chipFocus = remember { FocusRequester() }
    val searchChipFocus = remember { FocusRequester() }
    val padFocus = remember { FocusRequester() }
    val emptyFocus = remember { FocusRequester() }
    val grid = rememberLazyGridState()
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val settings = androidx.compose.ui.platform.LocalContext.current.getSharedPreferences("display_options", 0)
    var rotating by remember { mutableStateOf(settings.getBoolean("library_photos", true)) }
    val tick = remember { mutableIntStateOf(0) }
    val visible = remember(grid) { derivedStateOf { grid.layoutInfo.visibleItemsInfo.map { it.key }.toSet() } }
    LaunchedEffect(lifecycle, rotating) {
        if (rotating) lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            while (true) { delay(1000); tick.intValue++ }
        }
    }
    val scope = rememberCoroutineScope()
    InitialFocus(mem, chipFocus, ready = list != null)

    fun toTop() { scope.launch { grid.scrollToItem(0) } }

    BackHandler(enabled = searching) {
        searching = false
        scope.launch { withFrameNanos { }; searchChipFocus.tryFocus() }
    }

    Column(Modifier.fillMaxSize()) {
        ScreenTitle("المكتبة", subtitle = list?.let { Fmt.count(it.size.toLong(), "ممثلة وحدة", "ممثلتين", "ممثلات", "ممثلة") })
        Row(
            Modifier.padding(start = Dims.padH, end = Dims.padH, top = 12.dp).enterAt(chipFocus),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            for ((id, label) in filters) {
                FavChip(
                    label, filter == id,
                    onClick = { if (filter != id) { filter = id; toTop() } },
                    modifier = if (filter == id) Modifier.focusRequester(chipFocus) else Modifier,
                )
            }
            FavChip(if (rotating) "ثبّت الصور" else "بدّل الصور", rotating, onClick = {
                rotating = !rotating
                settings.edit().putBoolean("library_photos", rotating).apply()
            })
            FavChip(
                if (query.isEmpty()) "بحث" else "بحث: $query",
                selected = searching || query.isNotEmpty(),
                onClick = {
                    searching = !searching
                    if (searching) scope.launch { withFrameNanos { }; padFocus.tryFocus() }
                },
                modifier = Modifier.focusRequester(searchChipFocus),
                icon = Icons.Filled.Search,
            )
        }
        Row(Modifier.fillMaxSize().padding(top = 14.dp)) {
            if (searching) {
                SearchPad(
                    query, { query = it; toTop() },
                    Modifier.padding(start = Dims.padH, bottom = 24.dp),
                    firstKey = padFocus,
                )
            }
            Box(Modifier.weight(1f).fillMaxSize()) {
                val l = list
                when {
                    l == null -> {}
                    l.isEmpty() -> LibraryEmpty(filter, query, emptyFocus, Modifier.align(Alignment.Center)) {
                        if (query.isNotEmpty()) query = "" else filter = LibFilter.ALL
                    }
                    else -> LazyVerticalGrid(
                        columns = GridCells.FixedSize(Dims.perfW),
                        state = grid,
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(start = if (searching) 20.dp else Dims.padH, end = Dims.padH, top = 6.dp, bottom = 40.dp),
                        horizontalArrangement = Arrangement.spacedBy(Dims.gap),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        items(l, key = { it.id }) { p ->
                            val frame = if (rotating && p.photos.size > 1 && p.id in visible.value)
                                Math.floorMod(tick.intValue, p.photos.size) else 0
                            val shown = if (frame == 0) p else p.copy(photos = listOf(p.photos[frame]))
                            PerformerCard(shown, { nav.performer(p.id) }, Modifier.focusKey(mem, p.id))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LibraryEmpty(filter: Int, query: String, focus: FocusRequester, modifier: Modifier, onReset: () -> Unit) {
    when {
        query.isNotEmpty() -> EmptyState(
            Icons.Filled.Search, "ما لقيت أحد باسم «$query»", "جرّب جزء من الاسم، أو اسم ثاني تُعرف فيه.",
            modifier, actionLabel = "امسح البحث", onAction = onReset, actionFocus = focus,
        )
        filter == LibFilter.FAV -> EmptyState(
            Icons.Filled.FavoriteBorder, "ما عندك مفضلات للحين", "افتح ملف أي ممثلة واضغط «أضف للمفضلة».",
            modifier, actionLabel = "اعرض الكل", onAction = onReset, actionFocus = focus,
        )
        else -> EmptyState(
            Icons.Filled.StarBorder, "ما فيه تقييمات 4 وفوق", "قيّم من ملف الممثلة، أو من جوالك.",
            modifier, actionLabel = "اعرض الكل", onAction = onReset, actionFocus = focus,
        )
    }
}
