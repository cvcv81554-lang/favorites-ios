package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.ButtonLook
import androidx.compose.runtime.CompositionLocalProvider
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.TopLine
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Sort
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.MovieFilter
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.Text
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.WorkBrowseResult
import com.favlib.tv.ui.WorkBrowser
import com.favlib.tv.ui.WorkFilter
import com.favlib.tv.ui.WorkGrouping
import com.favlib.tv.ui.WorkLength
import com.favlib.tv.ui.WorkShelf
import com.favlib.tv.ui.WorkSort
import com.favlib.tv.ui.clipSections
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScrollRow
import com.favlib.tv.ui.components.SearchPad
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.KeepFocus
import com.favlib.tv.ui.components.returning
import com.favlib.tv.ui.watch.among
import com.favlib.tv.ui.watch.rememberAmong
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val PAGE = 60

/** One option of a pick dialog. */
internal class Choice(val id: String, val label: String)

/**
 * «الأعمال»: shelves (new, unseen, new from my favourites, upcoming with countdown, queue, top, seen…), filters by
 * performer / studio / tag / length, sort, grouping by week or month, and an on-screen search. Everything is computed
 * off the main thread from one index per library snapshot ([WorkBrowser]); the grid is paged for a 2 GB TV.
 */
@Composable
fun WorksScreen(nav: AppNav, initialTab: Int = -1) {
    val snap by com.favlib.tv.ui.rememberWorks()
    val prefs = LocalContext.current.getSharedPreferences("display_options", 0)
    var shelfName by rememberSaveable {
        mutableStateOf((WorkShelf.fromTab(initialTab) ?: WorkShelf.LATEST).name)
    }
    val shelf = WorkShelf.entries.firstOrNull { it.name == shelfName } ?: WorkShelf.LATEST
    var sortIx by rememberSaveable { mutableIntStateOf(prefs.getInt("works_order", 0).coerceIn(0, WorkSort.entries.size - 1)) }
    var groupIx by rememberSaveable { mutableIntStateOf(prefs.getInt("works_group", 0).coerceIn(0, WorkGrouping.entries.size - 1)) }
    var lengthIx by rememberSaveable { mutableIntStateOf(0) }
    var ageIx by rememberSaveable { mutableIntStateOf(0) }
    var sourceIx by rememberSaveable { mutableIntStateOf(0) }
    var studio by rememberSaveable { mutableStateOf("") }
    var studioLabel by rememberSaveable { mutableStateOf("") }
    var performerId by rememberSaveable { mutableStateOf("") }
    var performerLabel by rememberSaveable { mutableStateOf("") }
    var tag by rememberSaveable { mutableStateOf("") }
    var tagLabel by rememberSaveable { mutableStateOf("") }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var picking by remember { mutableStateOf<String?>(null) }

    val f = WorkFilter(
        shelf = shelf, query = query, studio = studio, performerId = performerId, tag = tag,
        length = WorkLength.entries[lengthIx], sort = WorkSort.entries[sortIx], grouping = WorkGrouping.entries[groupIx],
        age = com.favlib.tv.watch.AgeThen.entries[ageIx], source = com.favlib.tv.ui.WorkSource.entries[sourceIx],
    )
    val browser by rememberDerived(snap) { x -> WorkBrowser.of(x) }
    val b = browser
    var dropped by rememberSaveable(query) { mutableStateOf("") }
    val answer by rememberDerived(snap, b, f, dropped) { x ->
        b?.let {
            val ask = com.favlib.tv.ui.askOf(query, dropped, x.snap)
            // plain words that are in a title stay plain words
            val plain = if (ask == null || ask.text.isNotEmpty()) it.run(f) else null
            if (ask == null || !plain?.items.isNullOrEmpty()) null to plain!!
            else ask to it.run(f.copy(only = com.favlib.tv.ui.askSearch(x.snap).works(ask, Int.MAX_VALUE).mapTo(HashSet()) { w -> w.key }))
        }
    }
    val mem = rememberFocusMemory()
    // a sync while he is among the works moves none of them
    val listKey = f to dropped
    val among = rememberAmong(listKey, start = mem.returning)
    val last = remember(listKey) { arrayOf<WorkBrowseResult?>(null) }
    val r = remember(answer, listKey) {
        val new = answer?.second
        val old = last[0]
        (if (new != null && old != null && among.moving) new.steady(old) else new).also { if (it != null) last[0] = it }
    }
    KeepFocus(mem, remember(r) { r?.items.orEmpty().map { "${shelf.name}:${it.key}" } })
    val ask = answer?.first

    var limit by rememberSaveable(f) { mutableIntStateOf(PAGE) }
    val tabFocus = remember { FocusRequester() }
    val searchChip = remember { FocusRequester() }
    val padFocus = remember { FocusRequester() }
    val grid = rememberLazyGridState()
    val stage = remember { StageFocus() }
    val scope = rememberCoroutineScope()
    InitialFocus(mem, tabFocus, ready = r != null)

    fun toTop() { scope.launch { grid.scrollToItem(0) } }
    fun clearFacets() { studio = ""; studioLabel = ""; performerId = ""; performerLabel = ""; tag = ""; tagLabel = ""; lengthIx = 0; ageIx = 0; sourceIx = 0; query = "" }

    BackHandler(enabled = searching) {
        searching = false
        scope.launch { withFrameNanos { }; searchChip.tryFocus() }
    }

    // Grows the page near the end of the grid (headers included in the count — close enough).
    LaunchedEffect(f, r?.items?.size) {
        snapshotFlow { grid.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
            .collect { last -> if (last >= grid.layoutInfo.totalItemsCount - 12 && limit < (r?.items?.size ?: 0)) limit += PAGE }
    }

    StageFollower(stage, r?.items?.firstOrNull()?.p.orEmpty())
    Column(Modifier.fillMaxSize()) {
        // The shelves are the page's tabs, each with how many it holds.
        TopLine(tools = {
            FavChip(
                if (query.isEmpty()) "بحث" else "بحث: ${query.take(12)}", searching || query.isNotEmpty(),
                onClick = {
                    searching = !searching
                    if (searching) scope.launch { withFrameNanos { }; padFocus.tryFocus() }
                },
                modifier = Modifier.focusRequester(searchChip), icon = Icons.Filled.Search, dense = true,
            )
        }) {
            Row(Modifier.enterAt(tabFocus)) {
                for (s in WorkShelf.entries) FavChip(
                    s.title, shelf == s,
                    onClick = { if (shelf != s) { shelfName = s.name; toTop() } },
                    modifier = (if (shelf == s) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "shelf:${s.name}"),
                    secondary = b?.counts?.get(s)?.takeIf { it > 0 }?.toString(), tab = true,
                )
            }
        }
        // filters, and what they leave at the free side
        Row(Modifier.padding(top = 10.dp, end = Dims.padH), verticalAlignment = Alignment.CenterVertically) { ScrollRow(Modifier.weight(1f), spacing = 2.dp, start = Dims.words, end = 16.dp) {
            FavChip(performerLabel.ifEmpty { "الممثلة" }, performerId.isNotEmpty(), onClick = { picking = "performer" }, dense = true)
            FavChip(studioLabel.ifEmpty { "الاستوديو" }, studio.isNotEmpty(), onClick = { picking = "studio" }, dense = true)
            FavChip(if (tag.isEmpty()) "الوسم" else "#$tagLabel", tag.isNotEmpty(), onClick = { picking = "tag" }, dense = true)
            FavChip(
                WorkLength.entries[lengthIx].let { if (it == WorkLength.ANY) "المدة" else it.title }, lengthIx != 0,
                onClick = { lengthIx = (lengthIx + 1) % WorkLength.entries.size; toTop() }, dense = true,
            )
            FavChip(
                com.favlib.tv.watch.AgeThen.entries[ageIx].let { if (ageIx == 0) "عمرها وقتها" else "عمرها ${it.title}" }, ageIx != 0,
                onClick = { picking = "age" }, dense = true,
            )
            if (sourceIx != 0 || b?.works?.lastOrNull()?.fromSite == true) FavChip(
                com.favlib.tv.ui.WorkSource.entries[sourceIx].let { if (sourceIx == 0) "المصدر" else it.title }, sourceIx != 0,
                onClick = { sourceIx = (sourceIx + 1) % com.favlib.tv.ui.WorkSource.entries.size; toTop() }, dense = true,
            )
            FavChip(WorkSort.entries[sortIx].title, sortIx != 0, onClick = { picking = "sort" }, icon = Icons.AutoMirrored.Filled.Sort, dense = true)
            if (f.canGroup) {
                FavChip(
                    WorkGrouping.entries[groupIx].let { if (it == WorkGrouping.NONE) "تجميع" else it.title }, groupIx != 0,
                    onClick = {
                        groupIx = (groupIx + 1) % WorkGrouping.entries.size
                        prefs.edit().putInt("works_group", groupIx).apply()
                        toTop()
                    },
                    dense = true,
                )
            }
            if (f.hasFacets || query.isNotEmpty()) {
                FavChip("مسح", false, onClick = { searchChip.tryFocus(); clearFacets(); toTop() }, icon = Icons.Filled.Close, dense = true)
            }
        }
            r?.let { Text(Fmt.works(it.items.size) + if (it.minutes >= 60) "، ${it.minutes / 60} ساعة" else "", style = FavType.meta, color = Fav.muted, maxLines = 1) }
        }
        ask?.let { a -> com.favlib.tv.ui.AskChips(a) { k -> dropped += k + "\n"; toTop() } }
        Row(Modifier.fillMaxSize().padding(top = 10.dp)) {
            if (searching) {
                SearchPad(query, { query = it; toTop() }, Modifier.padding(start = Dims.start, bottom = 24.dp), firstKey = padFocus)
            }
            Box(Modifier.weight(1f).fillMaxSize()) {
                if (r == null || b == null) {
                    // first index still building
                } else if (r.items.isEmpty()) {
                    WorksEmpty(shelf, f.hasFacets || query.isNotEmpty(), Modifier.align(Alignment.Center)) {
                        tabFocus.tryFocus()   // this button goes away with the empty state
                        if (f.hasFacets || query.isNotEmpty()) clearFacets() else shelfName = WorkShelf.LATEST.name
                    }
                } else {
                    LazyVerticalGrid(
                        columns = GridCells.Adaptive(Dims.gridW),   // the cards share the leftover width, no empty strip at the end
                        state = grid,
                        modifier = Modifier.fillMaxSize().among(among),
                        contentPadding = if (searching) PaddingValues(start = 20.dp, end = Dims.padH - Dims.ring, top = 6.dp, bottom = 40.dp) else Dims.cards(6.dp, 40.dp),
                        horizontalArrangement = Arrangement.spacedBy(Dims.gap),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        for (sec in clipSections(r.sections, limit)) {
                            if (sec.title.isNotEmpty()) item(key = "h:${sec.id}", span = { GridItemSpan(maxLineSpan) }) {
                                Row(Modifier.padding(top = 10.dp, start = Dims.ring), verticalAlignment = Alignment.Bottom) {
                                    Text(sec.title, style = FavType.section, color = Fav.text)
                                    Spacer(Modifier.width(10.dp))
                                    Text(Fmt.works(sec.total), style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(bottom = 4.dp))
                                }
                            }
                            items(sec.items, key = { it.key }) { w ->
                                WorkCard(
                                    w, { nav.work(w.key) }, Modifier.focusKey(mem, "${shelf.name}:${w.key}").follow(stage, w.p),
                                    width = null, today = b.today, cast = b.cast(w),
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    when (val k = picking) {
        null -> Unit
        "age" -> ChoiceDialog(
            "عمرها وقت التصوير", com.favlib.tv.watch.AgeThen.entries.drop(1).map { Choice(it.ordinal.toString(), it.title) }, ageIx.toString(), allLabel = "أي عمر",
            onPick = { c -> ageIx = c?.id?.toIntOrNull() ?: 0; picking = null; toTop() },
            onDismiss = { picking = null },
        )
        "sort" -> ChoiceDialog(
            "الترتيب", WorkSort.entries.map { Choice(it.ordinal.toString(), it.title) }, sortIx.toString(), allLabel = null,
            onPick = { c ->
                sortIx = c?.id?.toIntOrNull() ?: 0
                prefs.edit().putInt("works_order", sortIx).apply()
                picking = null; toTop()
            },
            onDismiss = { picking = null },
        )
        else -> {
            val facets = when (k) { "studio" -> b?.studios; "tag" -> b?.tags; else -> b?.performers }.orEmpty()
            val sel = when (k) { "studio" -> studio.trim().lowercase(); "tag" -> tag.trim().lowercase(); else -> performerId }
            ChoiceDialog(
                when (k) { "studio" -> "الاستوديو"; "tag" -> "الوسم"; else -> "الممثلة" },
                facets.take(400).map { Choice(it.id, "${it.label}   ${it.count}") }, sel, allLabel = "الكل",
                onPick = { c ->
                    val fc = c?.let { x -> facets.firstOrNull { it.id == x.id } }
                    when (k) {
                        "studio" -> { studio = fc?.label.orEmpty(); studioLabel = fc?.label.orEmpty() }
                        "tag" -> { tag = fc?.label.orEmpty(); tagLabel = fc?.label.orEmpty() }
                        else -> { performerId = fc?.id.orEmpty(); performerLabel = fc?.label.orEmpty() }
                    }
                    picking = null; toTop()
                },
                onDismiss = { picking = null },
            )
        }
    }
}

/** A remote-friendly list dialog: OK picks, Back closes; the current choice has the focus. */
@Composable
internal fun ChoiceDialog(
    title: String,
    options: List<Choice>,
    selected: String,
    allLabel: String?,
    onPick: (Choice?) -> Unit,
    onDismiss: () -> Unit,
) {
    val first = remember { FocusRequester() }
    val selIx = options.indexOfFirst { it.id == selected }
    Dialog(onDismissRequest = onDismiss) {
        Column(
            Modifier.heightIn(max = 470.dp).panel(460.dp),
        ) {
            Text(title, style = FavType.section, color = Fav.text, modifier = Modifier.padding(start = 16.dp))
            Spacer(Modifier.height(10.dp))
            // opens at the current choice: far down a long list it was not composed, and nothing got the focus
            val at = (selIx + (if (allLabel != null) 1 else 0) - 2).coerceAtLeast(0)
            CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) { LazyColumn(state = rememberLazyListState(at), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                if (allLabel != null) item(key = "__all") {
                    FavButton(
                        allLabel, { onPick(null) },
                        Modifier.fillMaxWidth().then(if (selIx < 0) Modifier.focusRequester(first) else Modifier),
                        primary = selIx < 0, icon = if (selIx < 0) Icons.Filled.Check else null,
                    )
                }
                items(options, key = { it.id }) { c ->
                    val on = c.id == selected
                    FavButton(
                        c.label, { onPick(c) },
                        Modifier.fillMaxWidth().then(if (on) Modifier.focusRequester(first) else Modifier),
                        primary = on, icon = if (on) Icons.Filled.Check else null,
                    )
                }
            } }
        }
    }
    LaunchedEffect(Unit) {
        delay(80)
        first.tryFocus()
    }
}

@Composable
private fun WorksEmpty(shelf: WorkShelf, filtered: Boolean, modifier: Modifier, reset: () -> Unit) {
    if (filtered) {
        EmptyState(Icons.Filled.FilterList, "ما فيه أعمال بهالفلاتر", "امسح البحث أو الفلاتر وجرّب مرة ثانية.", modifier, "امسح الفلاتر", reset)
        return
    }
    val action = if (shelf == WorkShelf.LATEST) null else "اعرض الأحدث"
    when (shelf) {
        WorkShelf.QUEUE -> EmptyState(Icons.Filled.BookmarkBorder, "قائمة المشاهدة فاضية", "من صفحة أي عمل اضغط «للمشاهدة».", modifier, action, reset)
        WorkShelf.UPCOMING -> EmptyState(Icons.Filled.Event, "ما فيه إصدارات قادمة", "تطلع هنا أول ما تنضاف في جوالك.", modifier, action, reset)
        WorkShelf.SEEN -> EmptyState(Icons.Outlined.CheckCircle, "ما علّمت شي إنك شفته", "من صفحة العمل اضغط «علّم إنك شفته».", modifier, action, reset)
        WorkShelf.TOP -> EmptyState(Icons.Filled.StarBorder, "ما قيّمت أعمال للحين", "قيّم من صفحة العمل وتطلع هنا بالترتيب.", modifier, action, reset)
        WorkShelf.FROM_FAVS -> EmptyState(Icons.Outlined.CheckCircle, "شفت كل أعمال مفضلاتك", "كفو! أول ما ينزل لهن جديد يطلع هنا.", modifier, action, reset)
        WorkShelf.LATEST -> EmptyState(Icons.Filled.MovieFilter, "ما فيه أعمال", "أضف أعمال لممثلاتك من جوالك وتوصل مع المزامنة.", modifier)
        else -> EmptyState(Icons.Filled.StarBorder, "ما فيه أعمال بهالقسم الحين", "جرّب قسم ثاني أو حدّث مكتبتك من الجوال.", modifier, action, reset)
    }
}
