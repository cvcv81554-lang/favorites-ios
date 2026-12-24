package com.favlib.tv.ui.sites

import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.Box
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.MenuDialog
import com.favlib.tv.ui.components.panel
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PowerSettingsNew
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.Refresh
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.sites.HealthRules
import com.favlib.tv.sites.SiteGrade
import com.favlib.tv.sites.SiteHealth
import com.favlib.tv.sites.SiteLog
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.UserSites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.watch.Browse
import kotlinx.coroutines.delay

/** One site on the page: a built-in one, or an added one even when it can't be searched. */
private class HealthRow(val id: String, val name: String, val log: SiteLog, val on: Boolean, /** Stopped by the app. */ val stopped: Boolean, val added: String?) {
    val grade: SiteGrade = if (stopped) SiteGrade.PAUSED else HealthRules.grade(log)
}

/** What the site gave lately, in one line. */
internal fun healthLine(l: SiteLog): String = listOfNotNull(
    if (l.asks == 0) null else if (l.hits == 0) "ما جاب شي في ${l.asks} بحث" else "جاب ${Fmt.count(l.results.toLong(), "نتيجة وحدة", "نتيجتين", "نتايج", "نتيجة")} في ${l.asks} بحث",
    HealthRules.wholeShare(l).takeIf { l.results >= 5 }?.let { "$it٪ منها كاملة" },
    HealthRules.height(l).takeIf { it > 0 }?.let { "غالبًا ${Browse.qualityLabel(it)}" },
    HealthRules.startMs(l).takeIf { it > 0 }?.let { "يبدأ خلال ${Fmt.one(it / 1000.0)} ث" },
).joinToString("، ").ifEmpty { "ما انسأل للحين" }

internal fun troubleLine(l: SiteLog, now: Long): String = listOfNotNull(
    (l.fails + l.broken).takeIf { it > 0 }?.let { "تعثّر $it ${if (it in 3..10) "مرات" else "مرة"}" },
    l.why.ifBlank { null }?.let { "آخر سبب: $it" + if (l.whyAt > 0) " (${Fmt.ago(l.whyAt, now)})" else "" },
    l.lastAt.takeIf { it > 0 }?.let { "آخر سؤال ${Fmt.ago(it, now)}" },
).joinToString("، ")

/** «صحة المواقع»: every site, how it does on this TV, and what to do about it. */
@Composable
fun SiteHealthScreen(nav: AppNav) {
    val logs by SiteHealth.logs.collectAsState()
    val chosen by Sites.chosen.collectAsState()
    val mine by UserSites.sites.collectAsState()
    val testing by SiteHealth.testing.collectAsState()
    val alsoTesting by UserSites.testing.collectAsState()
    val said by SiteHealth.said.collectAsState()
    var filter by rememberSaveable { mutableStateOf("all") }
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    InitialFocus(mem, first)
    val now = remember(logs) { System.currentTimeMillis() }
    val rows = remember(logs, chosen, mine) {
        val added = mine.associateBy { it.id }
        (Sites.all.map { it.id to it.name } + mine.filter { it.def() == null }.map { it.id to it.name.ifEmpty { it.host } }).map { (id, name) ->
            val u = added[id]
            val l = logs[id] ?: SiteLog()
            HealthRow(id, name, l, id in chosen, l.paused > 0 || u?.paused == true, u?.test?.label)
        }.sortedWith(compareBy<HealthRow> { !it.on }.thenBy { listOf(SiteGrade.BAD, SiteGrade.PAUSED, SiteGrade.WEAK, SiteGrade.GOOD, SiteGrade.NEW).indexOf(it.grade) }.thenBy { it.name.lowercase() })
    }
    val filters = listOf(
        Triple("all", "الكل", rows), Triple("good", "تشتغل", rows.filter { it.on && it.grade == SiteGrade.GOOD }),
        Triple("weak", "ضعيفة وما تنفع", rows.filter { it.on && (it.grade == SiteGrade.WEAK || it.grade == SiteGrade.BAD) }),
        Triple("paused", "موقوفة", rows.filter { it.stopped }), Triple("off", "مطفية", rows.filter { !it.on }),
    )
    val shown = filters.first { it.first == filter }.third
    val stopped = rows.count { it.stopped && it.on }

    Column(Modifier.fillMaxSize()) {
        ScreenTitle("صحة المواقع", subtitle = "${rows.count { it.on && !it.stopped }} شغّال" + if (stopped > 0) "، $stopped موقوف" else "")
        Text("اللي ما ينفع أبد والباقي شغّال، التطبيق يوقفه من نفسه عشان البحث يصير أسرع، ويجرّبه مرة كل أسبوع.",
            style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Dims.start, end = Dims.padH, top = 4.dp).widthIn(max = 640.dp))
        Row(Modifier.padding(start = Dims.words, top = 12.dp, bottom = 8.dp)) {
            for ((id, label, l) in filters) FavChip(label, filter == id, { filter = id },
                (if (id == "all") Modifier.focusRequester(first) else Modifier).focusKey(mem, "f:$id"), secondary = "${l.size}", dense = true)
        }
        LazyVerticalGrid(GridCells.Fixed(2), Modifier.fillMaxSize(), contentPadding = PaddingValues(start = Dims.start - 14.dp, end = Dims.padH - 14.dp, top = 4.dp, bottom = 48.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            if (shown.isEmpty()) item(key = "none") { Text("ما فيه مواقع هنا", style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(14.dp)) }
            items(shown, key = { it.id }) { r ->
                val busy = r.id in testing || r.id.removePrefix("u.") in alsoTesting
                PlainCard({ open = r.id }, Modifier.fillMaxWidth().focusKey(mem, "s:" + r.id)) {
                    Column(Modifier.fillMaxWidth().heightIn(min = 84.dp).padding(horizontal = 14.dp, vertical = 9.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Box(Modifier.size(9.dp).background(color(r), CircleShape))
                            Text(r.name, style = FavType.cardTitle, color = Fav.text, maxLines = 1)
                            Text(if (busy) "أجرّبه الحين…" else if (!r.on) "مطفي" else r.grade.title, style = FavType.meta, color = color(r))
                            if (r.log.keep) Text("دايم شغّال", style = FavType.meta, color = Fav.muted)
                        }
                        Text(healthLine(r.log), style = FavType.meta, color = Fav.text.copy(alpha = 0.86f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val second = said[r.id]?.let { "التجربة: $it" } ?: if (r.log.paused > 0) "وقّفته ${Fmt.ago(r.log.paused, now)}: ${r.log.pausedFor}" else troubleLine(r.log, now).ifEmpty { r.added.orEmpty() }
                        if (second.isNotEmpty()) Text(second, style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
    rows.firstOrNull { it.id == open }?.let { r -> SiteActions(r, now) { open = null } }
}

private fun color(r: HealthRow) = when {
    !r.on -> Fav.muted
    r.grade == SiteGrade.GOOD -> Fav.ok
    r.grade == SiteGrade.WEAK -> Fav.gold
    r.grade == SiteGrade.BAD || r.grade == SiteGrade.PAUSED -> Fav.rose
    else -> Fav.muted
}

@Composable
private fun SiteActions(r: HealthRow, now: Long, close: () -> Unit) {
    val first = remember { FocusRequester() }
    MenuDialog(close) {
        Column(Modifier.panel(480.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            val text = Modifier.padding(horizontal = 16.dp)
            Row(text, horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(r.name, style = FavType.section, color = Fav.text)
                Text(if (r.on) r.grade.title else "مطفي", style = FavType.meta, color = color(r))
            }
            Text(healthLine(r.log), style = FavType.meta, color = Fav.muted, modifier = text)
            troubleLine(r.log, now).takeIf { it.isNotEmpty() }?.let { Text(it, style = FavType.meta, color = Fav.muted, modifier = text) }
            if (r.log.paused > 0) Text("موقوف: ${r.log.pausedFor}", style = FavType.meta, color = Fav.rose, modifier = text)
            Spacer(Modifier.height(8.dp))
            val w = Modifier.fillMaxWidth()
            FavButton("جرّبه الحين", { SiteHealth.test(r.id); close() }, w.focusRequester(first), icon = Icons.Filled.Refresh, primary = true, sub = "بحث واحد وفيديو واحد، والنتيجة تطلع في سطره")
            if (r.stopped && r.log.paused > 0) FavButton("رجّعه للبحث", { Sites.setEnabled(r.id, true); close() }, w, icon = Icons.Filled.PlayArrow)
            FavButton(if (r.log.keep) "عادي يوقف لو ما نفع" else "خلّه شغّال دايم", {
                if (!r.log.keep) Sites.setEnabled(r.id, true)
                SiteHealth.setKeep(r.id, !r.log.keep); close()
            }, w, icon = Icons.Filled.PushPin, sub = if (r.log.keep) null else "ما يوقفه التطبيق مهما صار")
            if (r.id in Sites.dead) Text("هذا الموقع سكّر أو صار موقع ثاني، فما ينفع تشغيله", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            else FavButton(if (r.on) "طفّه" else "شغّله", { Sites.setEnabled(r.id, !r.on); close() }, w, icon = Icons.Filled.PowerSettingsNew)
            FavButton("رجوع", close, w)
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}
