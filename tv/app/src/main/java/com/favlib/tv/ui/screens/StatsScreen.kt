package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.SectionHeader
import com.favlib.tv.ui.components.Figure
import com.favlib.tv.ui.components.PlainCard
import androidx.tv.material3.Icon
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.CheckCircle
import com.favlib.tv.ui.components.FavButton
import androidx.compose.material.icons.Icons
import androidx.compose.foundation.layout.size
import com.favlib.tv.ui.components.returning
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.data.ReviewCounts
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.LibFilter
import com.favlib.tv.ui.LibIndex
import com.favlib.tv.ui.WorksTab
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.libraryFilter
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.worksTab
import com.favlib.tv.ui.fx
import java.util.Locale

private class StudioRow(val name: String, val total: Int, val seen: Int)
private class Watcher(val p: Performer, val seen: Int)

private class StatsData(
    val performers: Int,
    val favs: Int,
    val rated: Int,
    val works: Int,
    val released: Int,
    val seen: Int,
    /** Of [seen]: watched on sites, not part of [works]. */
    val sites: Int,
    val queued: Int,
    val upcoming: Int,
    val ratingBuckets: List<Pair<String, Int>>,
    val studios: List<StudioRow>,
    val watchers: List<Watcher>,
    val review: ReviewCounts.Counts,
)

private fun computeStats(x: LibIndex): StatsData {
    val s = x.snap
    val rated = s.performers.filter { it.rating > 0 }
    val buckets = listOf(
        "5" to rated.count { it.rating >= 5.0 },
        "4.5" to rated.count { it.rating >= 4.5 && it.rating < 5.0 },
        "4" to rated.count { it.rating >= 4.0 && it.rating < 4.5 },
        "3.5" to rated.count { it.rating >= 3.5 && it.rating < 4.0 },
        "3" to rated.count { it.rating >= 3.0 && it.rating < 3.5 },
        "أقل" to rated.count { it.rating < 3.0 },
    )
    val studios = s.works.filter { it.s.isNotBlank() }.groupBy { it.s.trim() }
        .map { (name, ws) -> StudioRow(name, ws.size, ws.count { it.seen }) }
        .sortedByDescending { it.total }.take(7)
    val watchers = s.performers
        .map { p -> Watcher(p, x.worksOf(p.id).count { it.seen }) }
        .filter { it.seen > 0 }.sortedByDescending { it.seen }.take(20)
    val official = s.works.filter { !it.fromSite }
    val released = official.count { x.released(it) }
    return StatsData(
        performers = s.performers.size,
        favs = s.performers.count { it.fav },
        rated = rated.size,
        works = official.size,
        released = released,
        seen = s.works.count { it.seen },
        sites = s.works.count { it.seen && it.fromSite },
        queued = s.works.count { it.q },
        upcoming = official.size - released,
        ratingBuckets = buckets,
        studios = studios,
        watchers = watchers,
        review = ReviewCounts.of(s.performers),
    )
}

private fun n(v: Int) = String.format(Locale.US, "%,d", v)

@Composable
fun StatsScreen(nav: AppNav) {
    val snap by com.favlib.tv.ui.rememberWorks()
    val data by rememberDerived(snap) { computeStats(it) }
    val history by Graph.watch.history.collectAsState()
    val fxOn by com.favlib.tv.data.Fx.on.collectAsState()
    // Watch time from the player history (seconds; iOS-style timestamps in seconds).
    val watch = remember(history) {
        val all = history.values
        val monthAgo = System.currentTimeMillis() / 1000.0 - 30 * 86400
        val watched = { p: WatchProgress -> if (p.done) maxOf(p.len, p.pos) else p.pos }
        Triple(all.sumOf { watched(it) }, all.filter { it.updated >= monthAgo }.sumOf { watched(it) }, all.count { it.done })
    }
    val mem = rememberFocusMemory()
    val menu = com.favlib.tv.ui.menus.rememberCardMenu(nav)
    val first = remember { FocusRequester() }
    val stage = remember { StageFocus() }
    val d = data
    InitialFocus(mem, first, ready = d != null)

    if (d == null && mem.returning) { Box(Modifier.fillMaxSize()); return }
    StageFollower(stage, d?.watchers?.firstOrNull()?.p?.cover.orEmpty())
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item(key = "title") { ScreenTitle("الإحصائيات", subtitle = if ((d?.sites ?: 0) > 0) "من مكتبتك وسجل المشاهدة، وغيرها شفت ${Fmt.works(d!!.sites)} من المواقع" else "من مكتبتك وسجل المشاهدة على التلفزيون") }
        if (d == null) return@LazyColumn
        item(key = "tiles") {
            // numbers on the page itself; each opens what it counts
            Row(Modifier.bringIntoViewOnFocus().padding(start = Dims.start - INSET, end = Dims.padH - INSET, top = 12.dp)) {
                Number(n(d.performers), if (d.performers in 3..10) "ممثلات" else "ممثلة", "${d.rated} مقيّمة", Modifier.weight(1f).focusRequester(first).focusKey(mem, "t1")) { nav.library() }
                Number(n(d.favs), if (d.favs in 3..10) "مفضلات" else "مفضلة", Fmt.percent(d.favs, d.performers) + " من المكتبة", Modifier.weight(1f).focusKey(mem, "t2")) { nav.libraryFilter(LibFilter.FAV) }
                Number(n(d.works), if (d.works in 3..10) "أعمال" else "عمل", "${d.upcoming} قادم، ${d.queued} للمشاهدة", Modifier.weight(1.2f).focusKey(mem, "t3")) { nav.works() }
                Number(Fmt.percent(d.seen - d.sites, d.released), "شفتها", "${n(d.seen - d.sites)} من ${n(d.released)}", Modifier.weight(1f).focusKey(mem, "t4"), color = Fav.gold) { nav.worksTab(WorksTab.SEEN) }
                Number(Fmt.hours(watch.first).substringBefore(' '), Fmt.hours(watch.first).substringAfter(' ') + " هنا", "${Fmt.hours(watch.second)} هالشهر", Modifier.weight(1f).focusKey(mem, "t5")) { nav.watchHome() }
            }
        }
        item(key = "panels") {
            Row(
                Modifier.bringIntoViewOnFocus().padding(start = Dims.start - INSET, end = Dims.padH - INSET, top = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(20.dp),
            ) {
                Chart("تقييماتك للممثلات", null, Modifier.weight(1f).focusKey(mem, "ratings"), onClick = { nav.libraryFilter(LibFilter.TOP) }) {
                    val max = d.ratingBuckets.maxOf { it.second }.coerceAtLeast(1)
                    for ((label, count) in d.ratingBuckets) BarRow(label, count.toFloat() / max, n(count), labelWidth = 36, valueWidth = 44, star = label != "أقل")
                    if (d.rated == 0) Text("ما قيّمت أحد للحين", style = FavType.meta, color = Fav.muted)
                }
                Chart("أكثر الاستديوهات", "المليان اللي شفته منها", Modifier.weight(1.35f).focusKey(mem, "studios"), onClick = { nav.works() }) {
                    val max = d.studios.maxOfOrNull { it.total }?.coerceAtLeast(1) ?: 1
                    for (st in d.studios) BarRow(st.name, st.total.toFloat() / max, "${st.seen} من ${st.total}", labelWidth = 124, valueWidth = 84, part = st.seen.toFloat() / st.total)
                    if (d.studios.isEmpty()) Text("ما فيه استديوهات مسجلة", style = FavType.meta, color = Fav.muted)
                }
            }
        }
        if (d.watchers.isNotEmpty()) item(key = "watchers") {
            Shelf("الأكثر مشاهدة", d.watchers, { it.p.id }, subtitle = "حسب الأعمال اللي شفتها") { w ->
                PerformerCard(w.p, { nav.performer(w.p.id) }, Modifier.focusKey(mem, "w:${w.p.id}").follow(stage, w.p.cover), subtitle = "شفت ${Fmt.works(w.seen)}", onLongClick = { menu.performer(w.p) })
            }
        }
        // «مراجعة البيانات»: counts only — the fixes are made on the phone.
        if (d.review.total > 0) item(key = "review") {
            Chart("مراجعة البيانات", "تصلّحها من الجوال: المزيد، ثم الصيانة",
                Modifier.bringIntoViewOnFocus().padding(start = Dims.start - INSET, end = Dims.padH - INSET, top = 14.dp).fillMaxWidth().focusKey(mem, "review"), onClick = { }) {
                val max = maxOf(d.review.photos, d.review.identity, d.review.career, 1)
                BarRow("الصور", d.review.photos.toFloat() / max, n(d.review.photos), labelWidth = 80, valueWidth = 44)
                BarRow("الهوية", d.review.identity.toFloat() / max, n(d.review.identity), labelWidth = 80, valueWidth = 44)
                BarRow("المسيرة", d.review.career.toFloat() / max, n(d.review.career), labelWidth = 80, valueWidth = 44)
            }
        }
        // only while he has it on here; the numbers are behind it
        if (fxOn) item(key = "fx") {
            FavButton("خلّصت عليها", { nav.fx() }, Modifier.padding(start = Dims.start, top = 22.dp).focusKey(mem, "fx"), icon = Icons.Filled.CheckCircle)
        }
        item(key = "watchDone") {
            Text(
                "خلّصت ${watch.third} مشاهدة على التلفزيون",
                style = FavType.meta, color = Fav.muted,
                modifier = Modifier.padding(start = Dims.start, top = 22.dp),
            )
        }
    }
}

/** Room for the focus around a number or a chart; their words still stand on the page's edges. */
private val INSET = 14.dp

@Composable
private fun Number(value: String, label: String, note: String, modifier: Modifier, color: androidx.compose.ui.graphics.Color = Fav.text, onClick: () -> Unit) {
    PlainCard(onClick, modifier) { Figure(value, label, Modifier.padding(horizontal = INSET, vertical = 10.dp), note = note, color = color, big = true) }
}

@Composable
private fun Chart(title: String, note: String?, modifier: Modifier, onClick: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    PlainCard(onClick, modifier) {
        Column(Modifier.padding(horizontal = INSET, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            SectionHeader(title, subtitle = note, pad = 0.dp)
            content()
        }
    }
}

/** One horizontal bar; fills from the start side (right in RTL). [part]: how much of it is his already. */
@Composable
private fun BarRow(label: String, fraction: Float, value: String, labelWidth: Int, valueWidth: Int, part: Float = 1f, star: Boolean = false) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.width(labelWidth.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(label, style = FavType.meta, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (star) Icon(Icons.Filled.Star, contentDescription = null, tint = Fav.gold, modifier = Modifier.padding(start = 2.dp).size(13.dp))
        }
        Spacer(Modifier.width(12.dp))
        Box(Modifier.weight(1f).height(12.dp)) {
            if (fraction > 0f) Box(Modifier.fillMaxWidth(fraction.coerceIn(0.02f, 1f)).height(12.dp).background(Fav.text.copy(alpha = if (part < 1f) 0.24f else 0.8f), BAR)) {
                if (part > 0f && part < 1f) Box(Modifier.fillMaxWidth(part).height(12.dp).background(Fav.text.copy(alpha = 0.8f), BAR))
            }
        }
        Spacer(Modifier.width(12.dp))
        Text(value, style = FavType.meta, color = Fav.muted, maxLines = 1, modifier = Modifier.width(valueWidth.dp))
    }
}
private val BAR = RoundedCornerShape(3.dp)
