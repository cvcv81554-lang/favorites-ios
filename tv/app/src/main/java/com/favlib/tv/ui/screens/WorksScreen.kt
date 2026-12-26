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
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.ui.focus.onFocusChanged
import com.favlib.tv.ui.components.BackToTabs
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.menus.SheetSection
import com.favlib.tv.ui.menus.SideSheet
import com.favlib.tv.ui.menus.rememberCardMenu
import com.favlib.tv.ui.theme.Space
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
import androidx.compose.runtime.collectAsState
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
import com.favlib.tv.ui.WorkSource
import com.favlib.tv.ui.WorkSort
import com.favlib.tv.ui.clipSections
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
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
import com.favlib.tv.ui.rateOld
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val PAGE = 60

/** «رأيك» in the filter: what he said of a work. */
internal enum class Mine(val title: String, /** Only while the private mark is on here, and with the PIN. */ val private: Boolean) {
    ALL("الكل", false), REDO("يستاهل أعيدها", false), DONE("خلّصت عليها", true), HEAT("يثيرني 4 وفوق", true);

    fun keys(works: List<com.favlib.tv.data.Work>, fx: com.favlib.tv.data.FxMap, takes: com.favlib.tv.data.TakeMap): Set<String> {
        fun of(w: com.favlib.tv.data.Work) = com.favlib.tv.ui.menus.RateOn.keysOf(w)
        return when (this) {
            ALL -> emptySet()
            DONE -> com.favlib.tv.data.FxRules.rows(works, fx, com.favlib.tv.sites.SiteWorks::linked).mapTo(HashSet()) { it.w.key }
            REDO -> works.filter { com.favlib.tv.data.TakeRules.redo(takes, of(it)) == true }.mapTo(HashSet()) { it.key }
            HEAT -> works.filter { com.favlib.tv.data.TakeRules.heat(takes, of(it)) >= 4 }.mapTo(HashSet()) { it.key }
        }
    }
}

/** One option of a pick dialog. */
internal class Choice(val id: String, val label: String)

/**
 * «الأعمال»: shelves (new, unseen, new from my favourites, upcoming with countdown, queue, top, seen…), filters by
 * performer / studio / tag / length, sort, grouping by week or month, and an on-screen search. Everything is computed
 * off the main thread from one index per library snapshot ([WorkBrowser]); the grid is paged for a 2 GB TV.
 */
@Composable
fun WorksScreen(nav: AppNav, initialTab: Int = -1, /** Opened for one studio. */ ofStudio: String = "") {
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
    var studio by rememberSaveable { mutableStateOf(ofStudio) }
    var studioLabel by rememberSaveable { mutableStateOf(ofStudio) }
    var performerId by rememberSaveable { mutableStateOf("") }
    var performerLabel by rememberSaveable { mutableStateOf("") }
    var tag by rememberSaveable { mutableStateOf("") }
    var tagLabel by rememberSaveable { mutableStateOf("") }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var picking by remember { mutableStateOf<String?>(null) }
    var sheet by rememberSaveable { mutableStateOf(false) }

    // «رأيك»: those he finished on and those that move him only while that is on here, and with the PIN
    var mineName by rememberSaveable { mutableStateOf(Mine.ALL.name) }
    val pinStore = LocalContext.current.applicationContext.let { c -> remember { com.favlib.tv.ui.lock.PinStore(c) } }
    // what the PIN opened is closed once the app was left
    var mineAt by rememberSaveable { mutableStateOf(0L) }
    val mine = Mine.valueOf(mineName).let { if (it.private && pinStore.isSet() && mineAt != com.favlib.tv.ui.lock.Private.visit) Mine.ALL else it }
    var askPin by remember { mutableStateOf<Mine?>(null) }
    val fxOn by com.favlib.tv.data.Fx.on.collectAsState()
    val fxMarks by com.favlib.tv.data.Fx.all.collectAsState()
    val takes by com.favlib.tv.data.Takes.all.collectAsState()
    val mineKeys = remember(mine, fxOn, fxMarks, takes, snap) { if (mine == Mine.ALL || (mine.private && !fxOn)) null else mine.keys(snap.works, fxMarks, takes) }
    val f = WorkFilter(
        shelf = shelf, query = query, studio = studio, performerId = performerId, tag = tag,
        length = WorkLength.entries[lengthIx], sort = WorkSort.entries[sortIx], grouping = WorkGrouping.entries[groupIx],
        age = com.favlib.tv.watch.AgeThen.entries[ageIx], source = com.favlib.tv.ui.WorkSource.entries[sourceIx], mine = mineKeys,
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
    fun clearFacets() { studio = ""; studioLabel = ""; performerId = ""; performerLabel = ""; tag = ""; tagLabel = ""; lengthIx = 0; ageIx = 0; sourceIx = 0; mineName = Mine.ALL.name; query = "" }

    val menu = rememberCardMenu(nav)
    var tabsHave by remember { mutableStateOf(true) }
    BackToTabs(!tabsHave, tabFocus) { grid.scrollToItem(0) }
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
        // The shelves are the page's tabs; how many the chosen one holds stands in the line under them.
        TopLine(Modifier.onFocusChanged { tabsHave = it.hasFocus }, tools = {
            FavChip(
                query.take(12), searching || query.isNotEmpty(),
                onClick = {
                    searching = !searching
                    if (searching) scope.launch { withFrameNanos { }; padFocus.tryFocus() }
                },
                modifier = Modifier.focusRequester(searchChip), icon = Icons.Filled.Search, dense = true,
            )
        }) {
            Row(Modifier.enterAt(tabFocus)) {
                for (s in WorkShelf.entries) if (!s.more) FavChip(
                    s.title, shelf == s,
                    onClick = { if (shelf != s) { shelfName = s.name; toTop() } },
                    modifier = (if (shelf == s) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "shelf:${s.name}"), tab = true,
                )
                FavChip(if (shelf.more) shelf.title else "المزيد", shelf.more, { picking = "shelf" }, (if (shelf.more) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "shelf:more"), tab = true)
            }
        }
        // what of it, in which order, and how many that leaves
        val start = rememberRowStart()
        Row(
            Modifier.fillMaxWidth().padding(top = Space.s, start = Dims.start, end = Dims.padH).enterAtStart(start),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            FavButton(if (f.facets > 0) "فلترة (${f.facets})" else "فلترة", { sheet = true }, Modifier.rowStart(start).focusKey(mem, "filter"), icon = Icons.Filled.FilterList, dense = true)
            FavButton(WorkSort.entries[sortIx].title, { picking = "sort" }, Modifier.focusKey(mem, "sort"), icon = Icons.AutoMirrored.Filled.Sort, dense = true)
            if (f.canGroup) FavButton(
                WorkGrouping.entries[groupIx].let { if (it == WorkGrouping.NONE) "بدون تجميع" else it.title },
                {
                    groupIx = (groupIx + 1) % WorkGrouping.entries.size
                    prefs.edit().putInt("works_group", groupIx).apply()
                    toTop()
                },
                Modifier.focusKey(mem, "group"), icon = Icons.Filled.CalendarMonth, dense = true,
            )
            if (shelf == WorkShelf.TO_RATE) FavButton("قيّمها وحدة وحدة", { nav.rateOld() }, Modifier.focusKey(mem, "rateold"), icon = Icons.Filled.StarBorder, dense = true)
            Spacer(Modifier.weight(1f))
            r?.let { Text(Fmt.works(it.items.size) + if (it.minutes >= 60) "، ${it.minutes / 60} ساعة" else "", style = FavType.meta, color = Fav.muted, maxLines = 1) }
        }
        DoubtLine(tabFocus, drawn = r != null)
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
                                    width = null, today = b.today, cast = b.cast(w), onLongClick = { menu.work(w) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    if (sheet) WorksSheet(
        f, performerLabel, studioLabel, tagLabel, r?.items?.size ?: 0, pick = { picking = it },
        withSites = f.source != WorkSource.ALL || b?.works?.lastOrNull()?.fromSite == true, onSource = { sourceIx = it.ordinal; toTop() }, onLength = { lengthIx = it.ordinal; toTop() }, onAge = { ageIx = it.ordinal; toTop() }, onClear = { clearFacets(); toTop() }, onClose = { sheet = false },
        mine = if (mine == Mine.ALL || (mine.private && !fxOn)) null else mine, offer = Mine.entries.filter { it != Mine.ALL && (fxOn || !it.private) },
        onMine = { m -> if (m == mine) { mineName = Mine.ALL.name; toTop() } else if (m.private && pinStore.isSet()) askPin = m else { mineName = m.name; toTop() } },
    )
    askPin?.let { m -> com.favlib.tv.ui.lock.PinVerifyDialog(pinStore, "دخّل الرمز", onDismiss = { askPin = null }) { askPin = null; mineAt = com.favlib.tv.ui.lock.Private.visit; mineName = m.name; toTop() } }
    when (val k = picking) {
        null -> Unit
        "shelf" -> ChoiceDialog(
            "المزيد", WorkShelf.entries.filter { it.more }.map { s -> Choice(s.name, s.title + "   " + (b?.counts?.get(s) ?: 0)) }, shelf.name, allLabel = null,
            onPick = { c -> c?.let { shelfName = it.id }; picking = null; toTop() },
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
                when (k) { "studio" -> "الاستديو"; "tag" -> "الوسم"; else -> "الممثلة" },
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

/** «فلترة» of the works: who, which studio, what about, how long, how old she was. */
@Composable
private fun WorksSheet(
    f: WorkFilter, performer: String, studio: String, tag: String, count: Int, pick: (String) -> Unit,
    /** He has watched site videos: there is a choice. */ withSites: Boolean, onSource: (WorkSource) -> Unit, onLength: (WorkLength) -> Unit, onAge: (com.favlib.tv.watch.AgeThen) -> Unit, onClear: () -> Unit, onClose: () -> Unit,
    mine: Mine?, offer: List<Mine>, onMine: (Mine) -> Unit,
) {
    val first = remember { FocusRequester() }
    SideSheet("فلترة الأعمال", first, onClose, footer = {
        FavButton("اعرض " + Fmt.works(count), onClose, primary = true, dense = true)
        FavButton("امسح", onClear, icon = Icons.Filled.Close, dense = true)
    }) {
        item(key = "who") { SheetSection("الممثلة", f.performerId.isNotEmpty()) { FavChip(performer.ifEmpty { "كل الممثلات" }, f.performerId.isNotEmpty(), { pick("performer") }, Modifier.focusRequester(first), dense = true) } }
        item(key = "studio") { SheetSection("الاستديو", f.studio.isNotEmpty()) { FavChip(studio.ifEmpty { "كل الاستديوهات" }, f.studio.isNotEmpty(), { pick("studio") }, dense = true) } }
        item(key = "tag") { SheetSection("الوسم", f.tag.isNotEmpty()) { FavChip(if (tag.isEmpty()) "كل الوسوم" else "#$tag", f.tag.isNotEmpty(), { pick("tag") }, dense = true) } }
        item(key = "mine") { SheetSection("رأيك", mine != null) { for (m in offer) FavChip(m.title, m == mine, { onMine(m) }, dense = true) } }
        if (withSites) item(key = "source") { SheetSection("المصدر", f.source != WorkSource.ALL) { for (o in WorkSource.entries) FavChip(o.title, f.source == o, { onSource(o) }, dense = true) } }
        item(key = "length") { SheetSection("المدة", f.length != WorkLength.ANY) { for (l in WorkLength.entries) FavChip(l.title, f.length == l, { onLength(l) }, dense = true) } }
        item(key = "age") {
            SheetSection("عمرها وقت التصوير", f.age != com.favlib.tv.watch.AgeThen.ANY) { for (a in com.favlib.tv.watch.AgeThen.entries) FavChip(a.title, f.age == a, { onAge(a) }, dense = true) }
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
                    // nothing chosen yet and no «الكل» to stand on
                    val start = on || (selIx < 0 && allLabel == null && c === options.first())
                    FavButton(
                        c.label, { onPick(c) },
                        Modifier.fillMaxWidth().then(if (start) Modifier.focusRequester(first) else Modifier),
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
        WorkShelf.QUEUE -> EmptyState(Icons.Filled.BookmarkBorder, "قائمة المشاهدة فاضية", "اضغط مطوّل على أي عمل واختر «أضفه للمشاهدة».", modifier, action, reset)
        WorkShelf.UPCOMING -> EmptyState(Icons.Filled.Event, "ما فيه إصدارات قادمة", "تطلع هنا أول ما تنضاف في جوالك.", modifier, action, reset)
        WorkShelf.SEEN -> EmptyState(Icons.Outlined.CheckCircle, "ما علّمت شي إنك شفته", "اضغط مطوّل على أي عمل واختر «علّمه شفته».", modifier, action, reset)
        WorkShelf.TOP -> EmptyState(Icons.Filled.StarBorder, "ما قيّمت أعمال للحين", "اضغط مطوّل على أي عمل واختر «قيّمه».", modifier, action, reset)
        WorkShelf.FROM_FAVS -> EmptyState(Icons.Outlined.CheckCircle, "شفت كل أعمال مفضلاتك", "كفو! أول ما ينزل لهن جديد يطلع هنا.", modifier, action, reset)
        WorkShelf.LATEST -> EmptyState(Icons.Filled.MovieFilter, "ما فيه أعمال", "أضف أعمال لممثلاتك من جوالك وتوصل مع المزامنة.", modifier)
        else -> EmptyState(Icons.Filled.StarBorder, "ما فيه أعمال بهالقسم الحين", "جرّب قسم ثاني أو حدّث مكتبتك من الجوال.", modifier, action, reset)
    }
}
