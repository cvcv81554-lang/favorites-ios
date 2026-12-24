package com.favlib.tv.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Collections
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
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
import androidx.compose.ui.platform.LocalContext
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
import com.favlib.tv.ui.components.LocalPortraitPaused
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.ScrollRow
import com.favlib.tv.ui.components.SearchPad
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.lists
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import kotlinx.coroutines.launch

// Local filters beyond the shared LibFilter ids (ALL / FAV / TOP / AZ stay valid for nav.libraryFilter).
private const val F_UNSEEN = 10
private const val F_ACTIVE = 11

/** Sort orders; the id is saved in display_options.library_sort. */
private object LibSort { const val ADDED = 0; const val RATING = 1; const val NAME = 2; const val WORKS = 3; const val LATEST = 4; const val UNSEEN = 5 }
private val sortNames = listOf("الأحدث إضافة", "التقييم", "الاسم", "عدد الأعمال", "آخر إصدار", "ما شفته")

private val filters = listOf(
    LibFilter.ALL to "الكل", LibFilter.FAV to "المفضلة", LibFilter.TOP to "4 نجوم وفوق",
    F_UNSEEN to "لها جديد ما شفته", F_ACTIVE to "نشطة",
)

/** One grid cell: the performer and the line under her name (null = her stars). */
private class LibRow(val p: Performer, val sub: String?)

private class LibAnswer(val rows: List<LibRow>, val ask: com.favlib.tv.watch.Ask?)

/** A name, a country or a tag as before; a sentence («شقراء طويلة تقييمها 4») when that finds nobody. */
private fun answer(x: LibIndex, filter: Int, sort: Int, query: String, dropped: String): LibAnswer {
    val ask = com.favlib.tv.ui.askOf(query, dropped, x.snap)
    val plain = if (ask == null || ask.text.isNotEmpty()) filterPerformers(x, filter, sort, query) else emptyList()
    if (ask == null || plain.isNotEmpty()) return LibAnswer(plain, null)
    return LibAnswer(filterPerformers(x, filter, sort, "", com.favlib.tv.ui.askSearch(x.snap).performers(ask).mapTo(HashSet()) { it.id }), ask)
}

private fun filterPerformers(x: LibIndex, filter: Int, sort: Int, query: String, only: Set<String>? = null): List<LibRow> {
    val q = query.trim().lowercase()
    val unseen = HashMap<String, Int>()
    val latest = HashMap<String, String>()
    for (p in x.snap.performers) {
        var n = 0
        var last = ""
        for (w in x.worksOf(p.id)) {
            if (!x.released(w)) continue
            if (!w.seen) n++
            if (w.date > last) last = w.date
        }
        unseen[p.id] = n
        latest[p.id] = last
    }
    var s = x.snap.performers.asSequence()
    if (q.isNotEmpty()) s = s.filter { p ->
        p.name.lowercase().contains(q) || p.aliases.lowercase().contains(q) ||
            p.country.lowercase() == q || Fmt.country(p.country).contains(q) ||
            p.tags.any { it.lowercase().contains(q) }
    }
    if (only != null) s = s.filter { it.id in only }
    s = when (filter) {
        LibFilter.FAV -> s.filter { it.fav }
        LibFilter.TOP -> s.filter { it.rating >= 4.0 }
        F_UNSEEN -> s.filter { (unseen[it.id] ?: 0) > 0 }
        F_ACTIVE -> s.filter { it.status == "active" || it.status == "returned" }
        else -> s
    }
    val byName = compareBy<Performer> { it.name.lowercase() }
    val sorted = when (sort) {
        LibSort.RATING -> s.sortedWith(compareByDescending<Performer> { it.rating }.then(byName))
        LibSort.NAME -> s.sortedWith(byName)
        LibSort.WORKS -> s.sortedWith(compareByDescending<Performer> { x.worksOf(it.id).size }.then(byName))
        LibSort.LATEST -> s.sortedWith(compareByDescending<Performer> { latest[it.id] ?: "" }.then(byName))
        LibSort.UNSEEN -> s.sortedWith(compareByDescending<Performer> { unseen[it.id] ?: 0 }.then(byName))
        else -> s.sortedByDescending { it.added }
    }
    return sorted.map { p ->
        val n = unseen[p.id] ?: 0
        val sub = when {
            sort == LibSort.WORKS -> Fmt.works(x.worksOf(p.id).size)
            sort == LibSort.LATEST -> latest[p.id]?.takeIf { it.isNotEmpty() }?.let { Fmt.date(it) }
            (sort == LibSort.UNSEEN || filter == F_UNSEEN) && n > 0 -> "$n ما شفتها"
            else -> null
        }
        LibRow(p, sub)
    }.toList()
}

@Composable
fun LibraryScreen(nav: AppNav, initialFilter: Int = -1) {
    val snap by rememberSnapshot()
    val settings = LocalContext.current.getSharedPreferences("display_options", 0)
    // «أ-ي» from older shortcuts is a sort now: all performers, by name.
    var filter by rememberSaveable {
        mutableIntStateOf(if (initialFilter >= 0 && initialFilter != LibFilter.AZ) initialFilter else LibFilter.ALL)
    }
    var sort by rememberSaveable {
        mutableIntStateOf(if (initialFilter == LibFilter.AZ) LibSort.NAME else settings.getInt("library_sort", LibSort.ADDED).coerceIn(0, sortNames.size - 1))
    }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var dropped by rememberSaveable(query) { mutableStateOf("") }
    val answer by rememberDerived(snap, filter, sort, query, dropped) { answer(it, filter, sort, query, dropped) }
    val list = answer?.rows
    val lists = remember(snap) { com.favlib.tv.data.SmartLists.of(snap).size }
    val mem = rememberFocusMemory()
    val chipFocus = remember { FocusRequester() }
    val searchChipFocus = remember { FocusRequester() }
    val padFocus = remember { FocusRequester() }
    val emptyFocus = remember { FocusRequester() }
    val grid = rememberLazyGridState()
    var rotating by remember { mutableStateOf(settings.getBoolean("library_photos", true)) }
    val scope = rememberCoroutineScope()
    InitialFocus(mem, chipFocus, ready = list != null)

    fun toTop() { scope.launch { grid.scrollToItem(0) } }

    BackHandler(enabled = searching) {
        searching = false
        scope.launch { withFrameNanos { }; searchChipFocus.tryFocus() }
    }

    Column(Modifier.fillMaxSize()) {
        // Title row: title + count at the start, view tools (order, photos, search) as a compact group at the end.
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            ScreenTitle("المكتبة", Modifier.weight(1f), subtitle = list?.let { Fmt.count(it.size.toLong(), "ممثلة وحدة", "ممثلتين", "ممثلات", "ممثلة") })
            Row(
                Modifier.padding(end = Dims.padH, top = Dims.padTop),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // OK cycles the order: easy with a remote, and the chip always says what is applied.
                FavChip(
                    sortNames[sort], selected = false,
                    onClick = {
                        sort = (sort + 1) % sortNames.size
                        settings.edit().putInt("library_sort", sort).apply()
                        toTop()
                    },
                    icon = Icons.AutoMirrored.Filled.Sort,
                )
                // A view setting, not a filter: never takes the wine «selected» colour.
                FavChip(
                    if (rotating) "صور متحركة" else "صور ثابتة", selected = false,
                    onClick = {
                        rotating = !rotating
                        settings.edit().putBoolean("library_photos", rotating).apply()
                    },
                    icon = Icons.Filled.Collections,
                )
                FavChip(
                    if (query.isEmpty()) "بحث" else "بحث: ${query.take(12)}",
                    selected = searching || query.isNotEmpty(),
                    onClick = {
                        searching = !searching
                        if (searching) scope.launch { withFrameNanos { }; padFocus.tryFocus() }
                    },
                    modifier = Modifier.focusRequester(searchChipFocus),
                    icon = Icons.Filled.Search,
                )
            }
        }
        // Filters only.
        ScrollRow(Modifier.padding(top = 12.dp).enterAt(chipFocus)) {
            for ((id, label) in filters) {
                FavChip(
                    label, filter == id,
                    onClick = { if (filter != id) { filter = id; toTop() } },
                    modifier = if (filter == id) Modifier.focusRequester(chipFocus) else Modifier,
                )
            }
            FavChip("قوائمي", false, { nav.lists() }, Modifier.focusKey(mem, "lists"), icon = Icons.AutoMirrored.Filled.PlaylistPlay,
                secondary = lists.takeIf { it > 0 }?.toString())
        }
        answer?.ask?.let { a -> com.favlib.tv.ui.AskChips(a) { k -> dropped += k + "\n"; toTop() } }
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
                        chipFocus.tryFocus()   // this button goes away with the empty state
                        if (query.isNotEmpty()) query = "" else filter = LibFilter.ALL
                    }
                    // Portraits hold still while the grid scrolls, and cycle again once it settles.
                    else -> CompositionLocalProvider(LocalPortraitPaused provides grid.isScrollInProgress) {
                        LazyVerticalGrid(
                            columns = GridCells.Adaptive(Dims.perfW),   // the cards share the leftover width, no empty strip at the end
                            state = grid,
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(start = if (searching) 20.dp else Dims.padH, end = Dims.padH, top = 6.dp, bottom = 40.dp),
                            horizontalArrangement = Arrangement.spacedBy(Dims.gap),
                            verticalArrangement = Arrangement.spacedBy(18.dp),
                        ) {
                            items(l, key = { it.p.id }) { row ->
                                val p = row.p
                                PerformerCard(
                                    p, { nav.performer(p.id) }, Modifier.focusKey(mem, p.id),
                                    subtitle = row.sub,
                                    rotate = rotating && p.photos.size > 1,
                                    fill = true,
                                )
                            }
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
        filter == F_UNSEEN -> EmptyState(
            Icons.Filled.CheckCircle, "شفت كل شي صادر", "أول ما ينزل عمل جديد لممثلاتك يطلع هنا.",
            modifier, actionLabel = "اعرض الكل", onAction = onReset, actionFocus = focus,
        )
        filter == F_ACTIVE -> EmptyState(
            Icons.Filled.StarBorder, "ما فيه ممثلات نشطة", "حالة المسيرة تتحدّث من جوالك مع المزامنة.",
            modifier, actionLabel = "اعرض الكل", onAction = onReset, actionFocus = focus,
        )
        else -> EmptyState(
            Icons.Filled.StarBorder, "ما فيه تقييمات 4 وفوق", "قيّم من ملف الممثلة، أو من جوالك.",
            modifier, actionLabel = "اعرض الكل", onAction = onReset, actionFocus = focus,
        )
    }
}
