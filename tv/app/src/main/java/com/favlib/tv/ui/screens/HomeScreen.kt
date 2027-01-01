package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.ButtonLook
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.Facts
import com.favlib.tv.ui.components.HeroTitle
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.offset
import com.favlib.tv.ui.channel
import com.favlib.tv.ui.upNext
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.runtime.LaunchedEffect
import com.favlib.tv.ui.games
import com.favlib.tv.ui.minutes
import com.favlib.tv.watch.DayRhythm
import com.favlib.tv.ui.components.returning
import androidx.compose.runtime.collectAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.SportsEsports
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.RecentActors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.delay
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.LibFilter
import com.favlib.tv.ui.LibIndex
import com.favlib.tv.ui.WorksTab
import com.favlib.tv.ui.clips.ClipsHomeRow
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.SkeletonShelf
import com.favlib.tv.ui.components.Stars
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.libraryFilter
import com.favlib.tv.ui.list
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.watch.ContinueWatchingRow
import com.favlib.tv.ui.worksTab
import java.time.LocalDate
import java.time.temporal.ChronoUnit

private class HomeData(
    val today: String,
    val hero: Performer?,
    val heroWorks: Int,
    val heroUnseen: Int,
    val heroNewest: Work?,
    /** Her newest release when it is recent (60 days) and not seen yet. */
    val heroFresh: Work?,
    /** «اختيار اليوم»: one work for today, and why it was picked. */
    val pick: Work?,
    val pickWhy: String,
    /** Pool for «مفاجأة» (a random unseen release from favourites / top-rated performers). */
    val surprise: List<Work>,
    val fresh: List<Work>,
    val upcoming: List<Work>,
    val topUnseen: List<Work>,
    val queued: List<Work>,
    /** Full counts for the quick-action subtitles (the shelves above are capped). */
    val queuedCount: Int,
    val favCount: Int,
    val birthdays: List<Pair<Performer, String>>,
    val added: List<Performer>,
    val favs: List<Performer>,
    /** «صفوفي», the empty ones left out. */
    val mine: List<com.favlib.tv.watch.RowContent>,
    /** The rows' order for this hour, and the works that fit it. */
    val order: List<String>,
    val onTime: List<Work>,
    val onTimeTitle: Pair<String, String>,
)

/** Days until the next birthday (0 = today), or null without a full adult birth date. */
private fun birthdayIn(p: Performer, now: LocalDate): Long? {
    val b = Fmt.parse(p.birth) ?: return null
    if (b.dayOfYear == 1) return null   // 1 January = the source knows the year only
    val age = Fmt.age(p.birth) ?: return null
    if (age < 18) return null   // 18+ gate: the phone filters minors already; never show one here either
    var next = b.withYear(now.year)
    if (next.isBefore(now)) next = b.withYear(now.year + 1)
    return ChronoUnit.DAYS.between(now, next)
}

private fun computeHome(x: LibIndex, available: Set<String>, off: Set<String>, rows: List<com.favlib.tv.watch.MyRow>, views: List<com.favlib.tv.watch.SavedView>, mood: DayRhythm.Mood?): HomeData {
    val s = x.snap
    // «لا تقترح لي هذا»: out of everything suggested here, never out of the lists that are his
    fun fine(w: Work) = !com.favlib.tv.watch.Ignored.work(w, off)
    val now = LocalDate.now()
    val withCover = s.performers.filter { it.cover.isNotEmpty() && "p:" + it.id !in off }
    var pool = withCover.filter { it.fav }.sortedByDescending { it.rating }.take(15)
    if (pool.isEmpty()) pool = withCover.sortedByDescending { it.rating }.take(15)
    // Same star all day, a different one tomorrow.
    val hero = if (pool.isEmpty()) null else pool[Math.floorMod(now.toEpochDay(), pool.size.toLong()).toInt()]
    val heroWorks = hero?.let { x.worksOf(it.id) } ?: emptyList()
    val recent = Fmt.daysAgo(60)
    val heroNewest = heroWorks.filter { x.released(it) && it.date.isNotEmpty() }.maxByOrNull { it.date }

    val favIds = s.performers.filter { it.fav }.mapTo(HashSet()) { it.id }
    val topIds = s.performers.filter { it.rating >= 4.0 }.mapTo(HashSet()) { it.id }
    val unseenReleased = s.works.filter { !it.seen && x.released(it) && fine(it) }
    // New from my performers: favourites first, then the newest.
    val freshAll = unseenReleased.filter { it.date.isNotEmpty() && it.date >= recent }
        .sortedWith(compareByDescending<Work> { w -> w.who.any { it in favIds } }.thenByDescending { it.date })
    val topAll = unseenReleased.filter { w -> w.who.any { it in topIds } }
        .sortedWith(compareByDescending<Work> { x.bestRating(it) }.thenByDescending { it.date })
    val queuedAll = s.works.filter { it.q && !it.seen }.sortedByDescending { it.date }

    // Today's pick: the watch list first, then new from favourites, then top-rated unseen. Stable for the day.
    val picks = ArrayList<Pair<Work, String>>()
    queuedAll.filter { x.released(it) }.take(5).forEach { picks.add(it to "من قائمتك") }
    freshAll.filter { w -> w.who.any { it in favIds } }.take(5).forEach { picks.add(it to "جديد لمفضلاتك") }
    topAll.take(5).forEach { picks.add(it to "تقييمها عالي") }
    unseenReleased.filter { it.key in available }.take(3).forEach { picks.add(it to "جاهز من ملفاتك") }
    val pickPool = picks.distinctBy { it.first.key }
    val chosen = if (pickPool.isEmpty()) null else pickPool[Math.floorMod(now.toEpochDay(), pickPool.size.toLong()).toInt()]

    // Every work appears in one row only (the pick is not repeated below it).
    val used = HashSet<String>()
    chosen?.let { used.add(it.first.key) }
    fun claim(src: List<Work>): List<Work> {
        val out = src.asSequence().filter { it.key !in used }.take(30).toList()
        out.forEach { used.add(it.key) }
        return out
    }
    // what fits this hour: his queue and favourites first, then the best rated and the newest
    val onTime = if (mood == null || mood.length == DayRhythm.Length.ANY) emptyList() else claim(
        unseenReleased.filter { DayRhythm.fits(it.minutes, mood.length) && it.p.isNotEmpty() && (it.q || it.fav || x.bestRating(it) >= 3.5 || it.who.any { id -> id in favIds }) }
            .sortedWith(compareByDescending<Work> { it.q }.thenByDescending { x.bestRating(it) }.thenByDescending { it.date }).take(24)).let { if (it.size < 4) { it.forEach { w -> used.remove(w.key) }; emptyList() } else it }
    val fresh = claim(freshAll)
    val topUnseen = claim(DayRhythm.lead(topAll.take(60), mood) { it.minutes })
    val queued = claim(DayRhythm.lead(queuedAll, mood) { it.minutes })

    val birthdays = s.performers.mapNotNull { p -> birthdayIn(p, now)?.takeIf { it <= 14 }?.let { p to it } }
        .sortedBy { it.second }.take(20)
        .map { (p, days) ->
            val turns = (Fmt.age(p.birth) ?: 0) + (if (days == 0L) 0 else 1)
            p to when (days) {
                0L -> "اليوم، تكمل $turns"
                1L -> "بكرة، تكمل $turns"
                else -> "بعد $days أيام، تكمل $turns"
            }
        }

    return HomeData(
        today = x.today,
        hero = hero,
        heroWorks = heroWorks.size,
        heroUnseen = heroWorks.count { !it.seen && x.released(it) },
        heroNewest = heroNewest,
        heroFresh = heroNewest?.takeIf { !it.seen && it.date >= recent },
        pick = chosen?.first,
        pickWhy = chosen?.second ?: "",
        surprise = unseenReleased.filter { w -> w.who.any { it in favIds || it in topIds } }.ifEmpty { unseenReleased }.take(300),
        fresh = fresh,
        upcoming = s.works.filter { x.upcoming(it) && fine(it) }.sortedBy { it.date.ifEmpty { "9999" } }.take(30),
        topUnseen = topUnseen,
        queued = queued,
        queuedCount = queuedAll.size,
        favCount = favIds.size,
        birthdays = birthdays,
        added = s.performers.filter { it.added > 0 }.sortedByDescending { it.added }.take(20),
        favs = s.performers.filter { it.fav }.sortedByDescending { it.rating }.take(30),
        mine = com.favlib.tv.watch.MyRows.fill(rows.filter { it.home }, s, views, off, now).filter { !it.isEmpty },
        order = DayRhythm.order(mood),
        onTime = onTime,
        onTimeTitle = mood?.let { DayRhythm.title(it) } ?: ("" to ""),
    )
}

/**
 * Home, most relevant first: today's star, quick actions (today's pick, surprise, watch list, favourites),
 * continue watching, new from my performers, upcoming, top-rated unseen, clips, watch list,
 * birthdays, recently added, favourites. Empty rows are skipped; a work shows in one row only.
 */
@Composable
fun HomeScreen(nav: AppNav) {
    val snap by rememberSnapshot()
    val available = com.favlib.tv.cloud.Cloud.state.collectAsState().value.works.keys
    val off = com.favlib.tv.sites.SiteMarks.state.collectAsState().value.ignored
    val rows by com.favlib.tv.watch.MyRows.rows.collectAsState()
    val views by com.favlib.tv.watch.WatchLocalPrefs.views.collectAsState()
    // once for this visit: the page never changes its order under him
    val mood = remember { DayRhythm.now() }
    val data by rememberDerived(snap, available, off, rows, views) { computeHome(it, available, off, rows, views, mood) }
    val mem = rememberFocusMemory()
    val heroFocus = remember { FocusRequester() }
    val d = data
    val tonight = rememberLine(com.favlib.tv.data.Tonight)
    val nightFocus = remember { FocusRequester() }
    InitialFocus(mem, if (tonight.isEmpty()) heroFocus else nightFocus, ready = d != null)
    // the link of the first one is looked for while he is still here
    LaunchedEffect(tonight.firstOrNull()?.key) { tonight.firstOrNull()?.let { warmTonight(it) } }
    val menu = com.favlib.tv.ui.menus.rememberCardMenu(nav)
    val stage = remember { StageFocus() }
    val workSize = Dims.workW to Dims.workW * 0.5625f
    val perfSize = Dims.perfW to Dims.perfW * 1.5f

    com.favlib.tv.ui.settings.UpdateReady()
    if (d == null && mem.returning) { Box(Modifier.fillMaxSize()); return }
    val list = androidx.compose.foundation.lazy.rememberLazyListState()
    HomeStage(d?.hero?.cover.orEmpty(), stage, list)
    // the first opening: one row after the other, so that no single frame has to build the whole page
    var rowsOn by remember { mutableIntStateOf(if (Opening.done || mem.returning) 99 else 1) }
    LaunchedEffect(d != null) {
        if (d == null || rowsOn > 50) return@LaunchedEffect
        Opening.done = true
        for (i in 2..4) { delay(180); rowsOn = i }
        delay(180); rowsOn = 99
    }
    LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 48.dp)) {
        // first of all, whatever the hour
        if (tonight.isNotEmpty()) item(key = "tonight") { TonightRow(tonight, nav, mem, menu, nightFocus) }
        item(key = "hero") {
            if (d == null) Box(Modifier.fillMaxWidth().height(300.dp))
            else Hero(d, nav, heroFocus, mem, quick = snap.works.isNotEmpty())
        }
        if (d == null) {
            item(key = "continue") { ContinueWatchingRow(nav, mem, menu = menu) }
            item(key = "skeleton") { SkeletonShelf(Dims.workW, Dims.workW * 0.5625f) }
        } else for (id in d.order.take(rowsOn)) when (id) {
            "continue" -> item(key = id) { ContinueWatchingRow(nav, mem, menu = menu) }
            "mine" -> for (r in d.mine) item(key = "my:" + r.row.id) {
                if (r.people.isNotEmpty()) Shelf(r.title, r.people, { it.id }, subtitle = "من صفوفك", onAll = { nav.list(r.row.ref) }, allSize = perfSize) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, Modifier.focusKey(mem, "my:${r.row.id}:${p.id}").follow(stage, p.cover), onLongClick = { menu.performer(p) })
                } else Shelf(
                    r.title, r.works, { it.key }, subtitle = "من صفوفك", allSize = workSize,
                    onAll = when (r.row.kind) { "performer" -> ({ nav.performer(r.row.ref) }); "smart" -> ({ nav.list(r.row.ref) }); else -> null },
                ) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "my:${r.row.id}:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w, suggested = true) })
                }
            }
            "time" -> if (d.onTime.isNotEmpty()) item(key = id) {
                Shelf(d.onTimeTitle.first, d.onTime, { it.key }, subtitle = d.onTimeTitle.second) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "time:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w, suggested = true) })
                }
            }
            "fresh" -> if (d.fresh.isNotEmpty()) item(key = id) {
                Shelf("جديد من ممثلاتك", d.fresh, { it.key }, subtitle = "آخر شهرين وما شفتها، والمفضلات أول",
                    onAll = { nav.worksTab(WorksTab.NEW) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "fresh:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w, suggested = true) })
                }
            }
            "upcoming" -> if (d.upcoming.isNotEmpty()) item(key = id) {
                Shelf("القادمة", d.upcoming, { it.key }, onAll = { nav.worksTab(WorksTab.UPCOMING) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "upc:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w, suggested = true) })
                }
            }
            "top" -> if (d.topUnseen.isNotEmpty()) item(key = id) {
                Shelf("الأعلى تقييمًا وما شفتها", d.topUnseen, { it.key }, subtitle = "لممثلات قيّمتهن 4 وفوق",
                    onAll = { nav.discover() }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "top:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w, suggested = true) })
                }
            }
            "clips" -> item(key = id) { ClipsHomeRow(nav, mem) }
            "moments" -> item(key = id) { MomentsRow(nav, mem) }
            "queued" -> if (d.queued.isNotEmpty()) item(key = id) {
                Shelf("للمشاهدة", d.queued, { it.key }, onAll = { nav.worksTab(WorksTab.QUEUE) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "q:${w.key}").follow(stage, w.p), today = d.today, onLongClick = { menu.work(w) })
                }
            }
            "birthdays" -> if (d.birthdays.isNotEmpty()) item(key = id) {
                Shelf("أعياد ميلاد قريبة", d.birthdays, { it.first.id }, subtitle = "خلال أسبوعين") { (p, line) ->
                    PerformerCard(p, { nav.performer(p.id) }, Modifier.focusKey(mem, "bd:${p.id}").follow(stage, p.cover), subtitle = line, onLongClick = { menu.performer(p) })
                }
            }
            "added" -> if (d.added.isNotEmpty()) item(key = id) {
                Shelf("أُضيفت حديثًا", d.added, { it.id }, onAll = { nav.library() }, allSize = perfSize) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, Modifier.focusKey(mem, "add:${p.id}").follow(stage, p.cover), onLongClick = { menu.performer(p) })
                }
            }
            "favs" -> if (d.favs.isNotEmpty()) item(key = id) {
                Shelf("مفضلاتك", d.favs, { it.id }, onAll = { nav.libraryFilter(LibFilter.FAV) }, allSize = perfSize) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, Modifier.focusKey(mem, "fav:${p.id}").follow(stage, p.cover), onLongClick = { menu.performer(p) })
                }
            }
        }
    }
}

/** «موعد الليلة»: what he chose on the phone for tonight. OK plays it. */
@Composable
private fun TonightRow(items: List<com.favlib.tv.data.WatchItem>, nav: AppNav, mem: FocusMemory, menu: com.favlib.tv.ui.menus.CardMenu, first: FocusRequester) {
    val history by com.favlib.tv.data.Graph.watch.history.collectAsState()
    Column(Modifier.padding(top = 14.dp).bringIntoViewOnFocus()) {
        com.favlib.tv.ui.watch.RowTitle("موعد الليلة", "اخترته من جوالك، اضغط ويشتغل")
        com.favlib.tv.ui.components.CardRow {
            itemsIndexed(items, key = { _, x -> x.key }) { i, x ->
                com.favlib.tv.ui.watch.WatchCard(x, { nav.upNext(x, "") }, Modifier.focusKey(mem, "tonight:" + x.key), onLongClick = { x.workKey?.takeIf { x.metas.isEmpty() }?.let { com.favlib.tv.data.Graph.library.work(it) }?.let { menu.work(it) } ?: menu.item(x) }, progress = history[x.key], focusRequester = if (i == 0) first else null)
            }
        }
    }
}

/** Finds the link early, one item only: the site's page is read, or the add-on's best link resolved. */
private suspend fun warmTonight(x: com.favlib.tv.data.WatchItem) {
    if (com.favlib.tv.data.DemoLaunch.active) return
    val page = com.favlib.tv.data.LineStore.sitePage(x)
    if (page != null) { com.favlib.tv.sites.Ahead.warm(page); return }
    val item = if (x.metas.isNotEmpty()) x else com.favlib.tv.ui.watch.quietly { x.workKey?.let { com.favlib.tv.data.Graph.library.work(it) }?.let { com.favlib.tv.watch.WatchApi.findForWork(it) } } ?: return
    com.favlib.tv.watch.WatchCache.put(item)
    com.favlib.tv.watch.Prefetch.focus(item)
}

/** The home page was built once since the app opened. */
private object Opening { var done = false }

/** Her photo while the head of the page shows; further down only the colours of the card he is on. */
@Composable
private fun HomeStage(star: String, stage: StageFocus, list: androidx.compose.foundation.lazy.LazyListState) {
    val atTop by remember { androidx.compose.runtime.derivedStateOf { list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset < 200 } }
    StagePicture(if (atTop) star else stage.ref.ifEmpty { star }, if (atTop) StageKind.STAR else StageKind.MOOD)
}

/** The shortcuts under the hero; «افتح ملفها» stays the one primary. */
@Composable
private fun QuickActions(d: HomeData, nav: AppNav, mem: FocusMemory) {
    com.favlib.tv.ui.components.ScrollRow(spacing = 0.dp, start = 4.dp, end = 4.dp) {
        val pick = d.pick
        // Every button has a one-line sub, so all are the same height.
        if (pick != null) {
            FavButton(
                "اختيار اليوم", { nav.work(pick.key) }, Modifier.focusKey(mem, "todayPick"),
                icon = Icons.Filled.PlayArrow, sub = d.pickWhy.ifBlank { "عمل لك اليوم" },
            )
        }
        if (d.surprise.isNotEmpty()) {
            FavButton("مفاجأة", { nav.work(d.surprise.random().key) }, Modifier.focusKey(mem, "surprise"),
                icon = Icons.Filled.Shuffle, sub = "عمل ما شفته")
        }
        FavButton("قناتك", { nav.channel() }, Modifier.focusKey(mem, "channel"), icon = Icons.Filled.LiveTv, sub = "تشتغل لحالها")
        FavButton("للمشاهدة", { nav.worksTab(WorksTab.QUEUE) }, Modifier.focusKey(mem, "queue"), icon = Icons.Filled.Bookmark,
            sub = if (d.queuedCount > 0) Fmt.works(d.queuedCount) else "القائمة فاضية")
        FavButton("مفضلاتي", { nav.libraryFilter(LibFilter.FAV) }, Modifier.focusKey(mem, "favorites"), icon = Icons.Filled.Favorite,
            sub = if (d.favCount > 0) Fmt.count(d.favCount.toLong(), "مفضلة وحدة", "مفضلتين", "مفضلات", "مفضلة") else "ما فيه للحين")
        FavButton("الألعاب", { nav.games() }, Modifier.focusKey(mem, "games"), icon = Icons.Filled.SportsEsports, sub = "خمّن، ومواجهة")
    }
}

/** «نجمة اليوم»: her photo fills the free side ([StagePicture]); her name, why she is here, and what to do. */
@Composable
private fun Hero(d: HomeData, nav: AppNav, heroFocus: FocusRequester, mem: FocusMemory, quick: Boolean) {
    val p = d.hero
    if (p == null) {
        // No photos synced yet: keep a real first focus target.
        Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH, top = Dims.padTop, bottom = 8.dp)) {
            Text("الرئيسية", style = FavType.pageTitle, color = Fav.text)
            Spacer(Modifier.height(4.dp))
            Text("الصور توصل مع المزامنة الجاية من جوالك.", style = FavType.lead, color = Fav.muted)
            Spacer(Modifier.height(12.dp))
            FavButton("افتح المكتبة", { nav.library() }, Modifier.focusRequester(heroFocus), icon = Icons.Filled.RecentActors, primary = true)
            if (quick) { Spacer(Modifier.height(16.dp)); QuickActions(d, nav, mem) }
        }
        return
    }
    Column(Modifier.fillMaxWidth().bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH, top = 32.dp)) {
        HeroTitle(p.name, Modifier.widthIn(max = 540.dp))
        Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            if (p.rating > 0) Stars(p.rating, 20.dp)
            Facts(listOf(
                Fmt.age(p.birth)?.let { "$it سنة" }, Fmt.country(p.country),
                Fmt.works(d.heroWorks) + if (d.heroUnseen > 0) "، ${d.heroUnseen} ما شفتها" else if (d.heroWorks > 0) "، شفتها كلها" else "",
            ))
        }
        val fresh = d.heroFresh
        Text(
            "نجمة اليوم." + if (fresh != null) " آخر عمل لها نزل ${Fmt.shortDate(fresh)} وما شفته." else "", style = FavType.lead, color = Fav.text,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 8.dp),
        )
        Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            FavButton(
                "افتح ملفها", { nav.performer(p.id) },
                Modifier.focusRequester(heroFocus).focusKey(mem, "hero"),
                icon = Icons.Filled.Person, primary = true,
            )
            val newest = d.heroNewest
            if (newest != null) {
                FavButton(if (d.heroFresh != null) "شوف الجديد" else "آخر عمل لها", { nav.work(newest.key) }, Modifier.focusKey(mem, "heroWork"), icon = Icons.Filled.Movie)
            }
        }
        // the shortcuts of the app, quiet under her: words, not a second row of pills
        if (quick) CompositionLocalProvider(LocalButtons provides ButtonLook.WORDS) { Box(Modifier.padding(top = 6.dp).offset(x = (-11).dp)) { QuickActions(d, nav, mem) } }
    }
}
