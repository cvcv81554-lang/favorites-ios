@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.returning
import androidx.compose.foundation.BorderStroke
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
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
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
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.worksTab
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
    val released = s.works.count { x.released(it) }
    return StatsData(
        performers = s.performers.size,
        favs = s.performers.count { it.fav },
        rated = rated.size,
        works = s.works.size,
        released = released,
        seen = s.works.count { it.seen },
        queued = s.works.count { it.q },
        upcoming = s.works.size - released,
        ratingBuckets = buckets,
        studios = studios,
        watchers = watchers,
        review = ReviewCounts.of(s.performers),
    )
}

private fun n(v: Int) = String.format(Locale.US, "%,d", v)

@Composable
fun StatsScreen(nav: AppNav) {
    val snap by rememberSnapshot()
    val data by rememberDerived(snap) { computeStats(it) }
    val history by Graph.watch.history.collectAsState()
    // Watch time from the player history (seconds; iOS-style timestamps in seconds).
    val watch = remember(history) {
        val all = history.values
        val monthAgo = System.currentTimeMillis() / 1000.0 - 30 * 86400
        val watched = { p: WatchProgress -> if (p.done) maxOf(p.len, p.pos) else p.pos }
        Triple(all.sumOf { watched(it) }, all.filter { it.updated >= monthAgo }.sumOf { watched(it) }, all.count { it.done })
    }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val d = data
    InitialFocus(mem, first, ready = d != null)

    if (d == null && mem.returning) { Box(Modifier.fillMaxSize()); return }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 48.dp)) {
        item(key = "title") { ScreenTitle("الإحصائيات", subtitle = "من مكتبتك وسجل المشاهدة على التلفزيون") }
        if (d == null) return@LazyColumn
        item(key = "tiles") {
            Row(
                Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 18.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                StatTile(n(d.performers), if (d.performers in 3..10) "ممثلات" else "ممثلة", "${d.rated} مقيّمة", Modifier.weight(1f).focusRequester(first).focusKey(mem, "t1")) { nav.library() }
                StatTile(n(d.favs), if (d.favs in 3..10) "مفضلات" else "مفضلة", Fmt.percent(d.favs, d.performers) + " من المكتبة", Modifier.weight(1f).focusKey(mem, "t2")) { nav.libraryFilter(LibFilter.FAV) }
                StatTile(n(d.works), if (d.works in 3..10) "أعمال" else "عمل", "${d.upcoming} قادم · ${d.queued} للمشاهدة", Modifier.weight(1f).focusKey(mem, "t3")) { nav.works() }
                StatTile(Fmt.percent(d.seen, d.released), "شفت", "${n(d.seen)} من ${n(d.released)} نازل", Modifier.weight(1f).focusKey(mem, "t4")) { nav.worksTab(WorksTab.SEEN) }
                StatTile(Fmt.hours(watch.first), "مشاهدة هنا", "آخر 30 يوم: ${Fmt.hours(watch.second)}", Modifier.weight(1f).focusKey(mem, "t5")) { nav.watchHome() }
            }
        }
        item(key = "panels") {
            Row(
                Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Panel("تقييماتك للممثلات", Modifier.weight(1f).focusKey(mem, "ratings"), onClick = { nav.libraryFilter(LibFilter.TOP) }) {
                    val max = d.ratingBuckets.maxOf { it.second }.coerceAtLeast(1)
                    for ((label, count) in d.ratingBuckets) BarRow(label, count.toFloat() / max, n(count))
                    if (d.rated == 0) Text("ما قيّمت أحد للحين", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                }
                Panel("أكثر الاستديوهات", Modifier.weight(1.3f).focusKey(mem, "studios"), onClick = { nav.works() }) {
                    val max = d.studios.maxOfOrNull { it.total }?.coerceAtLeast(1) ?: 1
                    for (st in d.studios) BarRow(st.name, st.total.toFloat() / max, "${st.total} · شفت ${st.seen}", labelWidth = 130)
                    if (d.studios.isEmpty()) Text("ما فيه استديوهات مسجلة", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                }
            }
        }
        if (d.watchers.isNotEmpty()) item(key = "watchers") {
            Shelf("الأكثر مشاهدة", d.watchers, { it.p.id }, subtitle = "حسب الأعمال اللي شفتها") { w ->
                PerformerCard(w.p, { nav.performer(w.p.id) }, Modifier.focusKey(mem, "w:${w.p.id}"), subtitle = "شفت ${Fmt.works(w.seen)}")
            }
        }
        // «مراجعة البيانات»: counts only — the fixes are made on the phone.
        if (d.review.total > 0) item(key = "review") {
            Panel("مراجعة البيانات (من الجوال)", Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 16.dp).fillMaxWidth().focusKey(mem, "review"), onClick = { }) {
                val max = maxOf(d.review.photos, d.review.identity, d.review.career, 1)
                BarRow("الصور", d.review.photos.toFloat() / max, "${n(d.review.photos)} ممثلة", labelWidth = 80)
                BarRow("الهوية", d.review.identity.toFloat() / max, "${n(d.review.identity)} ممثلة", labelWidth = 80)
                BarRow("المسيرة", d.review.career.toFloat() / max, "${n(d.review.career)} ممثلة", labelWidth = 80)
                Text("صلّحها من الجوال: الأدوات ← مراجعة البيانات", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
        }
        item(key = "watchDone") {
            Text(
                "خلّصت ${watch.third} مشاهدة على التلفزيون",
                style = MaterialTheme.typography.bodySmall, color = Fav.muted,
                modifier = Modifier.padding(start = Dims.padH, top = 16.dp),
            )
        }
    }
}

@Composable
private fun StatTile(value: String, label: String, sub: String, modifier: Modifier, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        // Tall enough for a two-line subtitle (e.g. «32 قادم · 35 للمشاهدة» at 16 sp).
        modifier = modifier.height(150.dp),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(12.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface, contentColor = Fav.text,
            focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2, pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(BorderStroke(3.dp, Fav.gold), shape = RoundedCornerShape(12.dp))),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.03f),
    ) {
        Column(Modifier.padding(14.dp)) {
            Text(value, style = MaterialTheme.typography.headlineLarge, color = Fav.text, maxLines = 1)
            Text(label, style = MaterialTheme.typography.titleSmall, color = Fav.text, maxLines = 1)
            Text(sub, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
    }
}

@Composable
private fun Panel(title: String, modifier: Modifier, onClick: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    Surface(
        onClick = onClick,
        modifier = modifier,
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(12.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface, contentColor = Fav.text,
            focusedContainerColor = Fav.surface, focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2, pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(BorderStroke(3.dp, Fav.gold), shape = RoundedCornerShape(12.dp))),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium, color = Fav.text)
            content()
        }
    }
}

/** One horizontal bar; fills from the start side (right in RTL). */
@Composable
private fun BarRow(label: String, fraction: Float, value: String, labelWidth: Int = 44) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.width(labelWidth.dp))
        Spacer(Modifier.width(8.dp))
        Box(Modifier.weight(1f).height(10.dp).background(Fav.surface2, RoundedCornerShape(5.dp))) {
            if (fraction > 0f) {
                Box(Modifier.fillMaxWidth(fraction.coerceIn(0.02f, 1f)).height(10.dp).background(Fav.text.copy(alpha = 0.72f), RoundedCornerShape(5.dp)))
            }
        }
        Spacer(Modifier.width(8.dp))
        Text(value, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, modifier = Modifier.width(104.dp))
    }
}
