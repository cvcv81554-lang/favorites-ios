package com.favlib.tv.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.RecentActors
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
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
import com.favlib.tv.ui.components.FavImage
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
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.libraryFilter
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.ContinueWatchingRow
import com.favlib.tv.ui.worksTab
import java.time.LocalDate

private class HomeData(
    val today: String,
    val hero: Performer?,
    val heroWorks: Int,
    val heroUnseen: Int,
    val heroNewest: Work?,
    val fresh: List<Work>,
    val upcoming: List<Work>,
    val queued: List<Work>,
    val favs: List<Performer>,
    val topUnseen: List<Work>,
)

private fun computeHome(x: LibIndex): HomeData {
    val s = x.snap
    val withCover = s.performers.filter { it.cover.isNotEmpty() }
    var pool = withCover.filter { it.fav }.sortedByDescending { it.rating }.take(15)
    if (pool.isEmpty()) pool = withCover.sortedByDescending { it.rating }.take(15)
    // Same star all day, a different one tomorrow.
    val hero = if (pool.isEmpty()) null else pool[Math.floorMod(LocalDate.now().toEpochDay(), pool.size.toLong()).toInt()]
    val heroWorks = hero?.let { x.worksOf(it.id) } ?: emptyList()
    val recent = Fmt.daysAgo(60)
    val topIds = s.performers.filter { it.rating >= 4.0 }.mapTo(HashSet()) { it.id }
    return HomeData(
        today = x.today,
        hero = hero,
        heroWorks = heroWorks.size,
        heroUnseen = heroWorks.count { !it.seen && x.released(it) },
        heroNewest = heroWorks.filter { x.released(it) && it.date.isNotEmpty() }.maxByOrNull { it.date },
        fresh = s.works.filter { !it.seen && x.released(it) && it.date.isNotEmpty() && it.date >= recent }
            .sortedByDescending { it.date }.take(30),
        upcoming = s.works.filter { x.upcoming(it) }.sortedBy { it.date.ifEmpty { "9999" } }.take(30),
        queued = s.works.filter { it.q && !it.seen }.sortedByDescending { it.date }.take(30),
        favs = s.performers.filter { it.fav }.sortedByDescending { it.rating }.take(30),
        topUnseen = s.works.filter { !it.seen && x.released(it) && it.who.any { id -> id in topIds } }
            .sortedWith(compareByDescending<Work> { x.bestRating(it) }.thenByDescending { it.date }).take(30),
    )
}

@Composable
fun HomeScreen(nav: AppNav) {
    val snap by rememberSnapshot()
    val data by rememberDerived(snap) { computeHome(it) }
    val mem = rememberFocusMemory()
    val heroFocus = remember { FocusRequester() }
    val d = data
    InitialFocus(mem, heroFocus, ready = d != null)
    val workSize = Dims.workW to Dims.workW * 0.5625f
    val perfSize = Dims.perfW to Dims.perfW * 1.5f

    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item(key = "hero") {
            if (d == null) Box(Modifier.fillMaxWidth().height(300.dp))
            else Hero(d, nav, heroFocus, mem)
        }
        if (d != null && snap.works.isNotEmpty()) item(key = "quick") {
            Row(Modifier.fillMaxWidth().padding(horizontal = Dims.padH, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                val choices = d.queued.filter { !it.upc && it.date <= d.today }.ifEmpty { d.topUnseen }
                val pick = if (choices.isEmpty()) null else choices[Math.floorMod(d.today.hashCode(), choices.size)]
                if (pick != null) FavButton("اختيار اليوم", { nav.work(pick.key) }, Modifier.focusKey(mem, "todayPick"))
                FavButton("ما شفتها", { nav.worksTab(5) }, Modifier.focusKey(mem, "unseen"))
                FavButton("مفضلاتي", { nav.worksTab(6) }, Modifier.focusKey(mem, "favorites"))
                FavButton("اكتشف", { nav.discover() }, Modifier.focusKey(mem, "discover"))
            }
        }
        item(key = "continue") { ContinueWatchingRow(nav) }
        item(key = "clips") { ClipsHomeRow(nav, mem) }
        if (d == null) {
            item(key = "skeleton") { SkeletonShelf(Dims.workW, Dims.workW * 0.5625f) }
        } else {
            if (d.fresh.isNotEmpty()) item(key = "fresh") {
                Shelf("جديد في مكتبتك", d.fresh, { it.key }, subtitle = "آخر شهرين وما شفتها",
                    onAll = { nav.worksTab(WorksTab.NEW) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "fresh:${w.key}"), today = d.today)
                }
            }
            if (d.upcoming.isNotEmpty()) item(key = "upcoming") {
                Shelf("القادمة", d.upcoming, { it.key }, onAll = { nav.worksTab(WorksTab.UPCOMING) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "upc:${w.key}"), today = d.today)
                }
            }
            if (d.queued.isNotEmpty()) item(key = "queued") {
                Shelf("للمشاهدة", d.queued, { it.key }, onAll = { nav.worksTab(WorksTab.QUEUE) }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "q:${w.key}"), today = d.today)
                }
            }
            if (d.favs.isNotEmpty()) item(key = "favs") {
                Shelf("مفضلاتك", d.favs, { it.id }, onAll = { nav.libraryFilter(LibFilter.FAV) }, allSize = perfSize) { p ->
                    PerformerCard(p, { nav.performer(p.id) }, Modifier.focusKey(mem, "fav:${p.id}"))
                }
            }
            if (d.topUnseen.isNotEmpty()) item(key = "top") {
                Shelf("الأعلى تقييمًا وما شفتها", d.topUnseen, { it.key }, subtitle = "لممثلات قيّمتهن 4 وفوق",
                    onAll = { nav.discover() }, allSize = workSize) { w ->
                    WorkCard(w, { nav.work(w.key) }, Modifier.focusKey(mem, "top:${w.key}"), today = d.today)
                }
            }
        }
    }
}

/** «نجمة اليوم»: photo at the end side, facts and actions at the start side. */
@Composable
private fun Hero(d: HomeData, nav: AppNav, heroFocus: FocusRequester, mem: FocusMemory) {
    val p = d.hero
    if (p == null) {
        // No photos synced yet: keep a real first focus target.
        Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 32.dp, bottom = 8.dp)) {
            Text("الرئيسية", style = MaterialTheme.typography.headlineMedium, color = Fav.text)
            Spacer(Modifier.height(4.dp))
            Text("الصور توصل مع المزامنة الجاية من جوالك.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            Spacer(Modifier.height(14.dp))
            FavButton("افتح المكتبة", { nav.library() }, Modifier.focusRequester(heroFocus), icon = Icons.Filled.RecentActors, primary = true)
        }
        return
    }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val photoW = 400.dp
    Box(Modifier.fillMaxWidth().height(300.dp).bringIntoViewOnFocus()) {
        FavImage(
            p.cover, photoW, 300.dp,
            Modifier.align(Alignment.CenterEnd).width(photoW).fillMaxHeight(),
            placeholder = initials(p.name),
        )
        // Blend the photo's inner edge and bottom into the background so the text stays readable.
        val edge = if (rtl) listOf(Color.Transparent, Color.Transparent, Fav.bg) else listOf(Fav.bg, Color.Transparent, Color.Transparent)
        Box(Modifier.align(Alignment.CenterEnd).width(photoW).fillMaxHeight().background(Brush.horizontalGradient(edge)))
        Box(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(70.dp)
                .background(Brush.verticalGradient(listOf(Color.Transparent, Fav.bg))),
        )
        Column(Modifier.align(Alignment.CenterStart).padding(start = Dims.padH).width(440.dp)) {
            Text("نجمة اليوم", style = MaterialTheme.typography.labelLarge, color = Fav.rose)
            Spacer(Modifier.height(4.dp))
            Text(p.name, style = MaterialTheme.typography.displaySmall, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(6.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (p.rating > 0) {
                    Stars(p.rating, 18.dp)
                    Spacer(Modifier.width(10.dp))
                }
                val facts = listOfNotNull(Fmt.age(p.birth)?.let { "$it سنة" }, Fmt.country(p.country).ifEmpty { null })
                Text(facts.joinToString(" · "), style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
            }
            Spacer(Modifier.height(4.dp))
            Text(
                if (d.heroUnseen > 0) "${Fmt.works(d.heroWorks)} · ${d.heroUnseen} ما شفتها" else "${Fmt.works(d.heroWorks)} · شفت الكل",
                style = MaterialTheme.typography.bodyMedium, color = Fav.muted,
            )
            Spacer(Modifier.height(18.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FavButton(
                    "افتح ملفها", { nav.performer(p.id) },
                    Modifier.focusRequester(heroFocus).focusKey(mem, "hero"),
                    icon = Icons.Filled.Person, primary = true,
                )
                val newest = d.heroNewest
                if (newest != null) {
                    FavButton("أحدث عمل لها", { nav.work(newest.key) }, Modifier.focusKey(mem, "heroWork"), icon = Icons.Filled.Movie)
                }
            }
        }
    }
}
