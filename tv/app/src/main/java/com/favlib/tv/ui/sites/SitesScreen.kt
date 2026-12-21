package com.favlib.tv.ui.sites

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SearchOff
import androidx.compose.material.icons.filled.Verified
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.sites.Match
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.SiteResult
import com.favlib.tv.sites.SiteState
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.CardShape
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay

/** «من المواقع»: results for one work from every enabled site, best match first. */
@Composable
fun SitesScreen(nav: AppNav, q: SiteQuery) {
    val ctx = LocalContext.current
    remember { Sites.init(ctx); true }
    val enabled by Sites.enabled.collectAsState()
    var round by remember { mutableIntStateOf(0) }
    var hits by remember(q, enabled) { mutableStateOf<List<SiteHit>?>(null) }
    val perSite = remember(q) { mutableStateMapOf<String, SiteResult>() }
    var native by remember { mutableStateOf(Sites.preferNative) }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val chipsFocus = remember { FocusRequester() }

    // her results stream in name by name and site by site: the chips follow the sites' answers since the start
    var searching by remember { mutableStateOf(false) }
    var startedAt by remember { mutableStateOf(0L) }
    val health by Sites.health.collectAsState()
    LaunchedEffect(q, enabled, round) {
        hits = null
        perSite.clear()
        searching = true
        startedAt = System.currentTimeMillis()
        try {
            if (q.performerOnly && q.performers.size == 1) {
                SiteFeed.stream(q.performers.single(), wide = true, limit = Int.MAX_VALUE, aliases = q.aliases, deep = true)
                    .collect { hits = it }
                for (id in enabled) Sites.lastResult(id)?.takeIf { it.at >= startedAt }?.let { perSite[id] = it }
            } else hits = Sites.searchAll(q, deep = q.performerOnly) { id, r -> perSite[id] = r }
        } finally { searching = false }
    }
    LaunchedEffect(hits?.isEmpty()) {
        val h = hits ?: return@LaunchedEffect
        com.favlib.tv.sites.SitePlay.offer(q, h)   // a result that fails moves to the next one of the same work
        delay(120)
        if (!mem.restore()) { if (h.isNotEmpty()) first.tryFocus() else chipsFocus.tryFocus() }
    }

    val active = Sites.all.filter { it.id in enabled }
    LazyVerticalGrid(
        columns = GridCells.Adaptive(Dims.card16x9),
        modifier = Modifier.fillMaxSize().background(Fav.bg),
        contentPadding = PaddingValues(start = Dims.padH, end = Dims.padH, bottom = 48.dp),
        horizontalArrangement = Arrangement.spacedBy(Dims.gap),
        verticalArrangement = Arrangement.spacedBy(Dims.gap),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column {
                ScreenTitle("من المواقع", Modifier.padding(start = 0.dp), subtitle = q.text())
                Spacer(Modifier.height(14.dp))
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(vertical = 6.dp)) {
                    items(Sites.all, key = { it.id }) { s ->
                        val on = s.id in enabled
                        val r = perSite[s.id] ?: health[s.id]?.takeIf { searching && it.at >= startedAt }
                        val label = when {
                            !on -> s.name
                            r == null -> if (hits == null) "${s.name} …" else s.name
                            else -> "${s.name} · " + stateLabel(r)
                        }
                        FavChip(
                            if (s.id in Sites.optional) "$label · تجريبي" else label, selected = on, onClick = { Sites.setEnabled(s.id, !on) },
                            modifier = (if (s == Sites.all.first()) Modifier.focusRequester(chipsFocus) else Modifier).focusKey(mem, "site:${s.id}"),
                            icon = if (s.official) Icons.Filled.Verified else null,
                        )
                    }
                }
                Spacer(Modifier.height(6.dp))
                val status = when {
                    active.isEmpty() -> "فعّل موقع واحد على الأقل"
                    hits == null -> "أدوّر في ${Fmt.count(active.size.toLong(), "موقع واحد", "موقعين", "مواقع", "موقع")}…"
                    searching -> "${hits!!.size} نتيجة للحين · أدوّر على المزيد…"
                    else -> "${hits!!.size} نتيجة · الأقرب للعمل أول"
                }
                Text(status, style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                val failed = perSite.values.count { it.failed }
                val unreachable = perSite.values.count { it.state == SiteState.OFFLINE || it.state == SiteState.BLOCKED }
                if (hits != null && unreachable >= 3) {
                    Text("$unreachable مواقع ما فتحت — غالبًا محجوبة عن الشبكة. شغّل الـVPN وجرّب مرة ثانية.",
                        style = MaterialTheme.typography.bodyMedium, color = Fav.gold)
                }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(vertical = 6.dp)) {
                    if (hits != null && failed > 0) item(key = "retry") { FavChip("جرّب البحث مرة ثانية", false, onClick = { round++ }, icon = Icons.Filled.Refresh) }
                    if (hits != null && unreachable >= 3) item(key = "vpn") { FavChip("إعدادات الـVPN", false, onClick = { nav.vpn() }) }
                    item(key = "native") {
                        FavChip(if (native) "المشغّل: التطبيق أول" else "المشغّل: صفحة الموقع", native,
                            onClick = { native = !native; Sites.preferNative = native }, icon = Icons.Filled.PlayCircle)
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        }
        val list = hits
        if (list != null && list.isEmpty() && active.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    EmptyState(
                        Icons.Filled.SearchOff, "ما لقيت شي",
                        if (perSite.values.count { it.failed } >= 3) "أغلب المواقع ما فتحت. تأكد من الـVPN، أو افتح بحث أي موقع وتصفّحه بنفسك."
                        else "ما لقيت هالعمل في المواقع المفعّلة. يمكن الاسم مكتوب بطريقة ثانية — افتح بحث أي موقع وتصفّحه بنفسك.",
                        actionLabel = "جرّب مرة ثانية", onAction = { round++ },
                    )
                }
            }
        }
        if (list != null) {
            items(list, key = { it.page }) { h ->
                HitCard(h, { nav.web(h.page, h.title) }, (if (h == list.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "hit:${h.page}")) { nav.web(it.page, it.title) }
            }
            // Manual fallback: open each site's own search page in the browser mode.
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(Modifier.padding(top = 18.dp)) {
                    Text("تصفّح بنفسك", style = MaterialTheme.typography.titleMedium, color = Fav.text)
                    Spacer(Modifier.height(10.dp))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(vertical = 6.dp)) {
                        items(active, key = { "open:" + it.id }) { s ->
                            val url = remember(s, q) { s.browseUrl(q.text()) }
                            FavButton(s.name, { nav.web(url, "بحث ${s.name}") }, Modifier.focusKey(mem, "open:${s.id}"), icon = Icons.Filled.Language)
                        }
                        item(key = "refresh") { FavButton("حدّث", { round++ }, icon = Icons.Filled.Refresh) }
                    }
                }
            }
        }
    }
}

/** Short state shown on a site's chip. */
internal fun stateLabel(r: SiteResult): String = com.favlib.tv.sites.Sites.stateLabel(r)

@Composable
internal fun HitCard(h: SiteHit, onClick: () -> Unit, modifier: Modifier, onChoice: ((SiteHit) -> Unit)? = null) {
    var showChoices by remember(h.page) { mutableStateOf(false) }
    if (showChoices) SourcePicker(h, { showChoices = false }) { chosen ->
        showChoices = false
        com.favlib.tv.sites.SitePlay.select(h, chosen)
        if (chosen.page == h.page) onClick() else onChoice?.invoke(chosen)
    }
    val w = Dims.card16x9
    val ht = w * 0.5625f
    Card(
        onClick = { com.favlib.tv.sites.SitePlay.note(listOf(h)); onClick() },
        onLongClick = if (h.others.isNotEmpty() && onChoice != null) ({ showChoices = true }) else null,
        modifier = modifier.width(w),
        shape = CardDefaults.shape(CardShape),
        colors = CardDefaults.colors(containerColor = Fav.surface, contentColor = Fav.text, focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = CardShape)),
    ) {
        Box {
            FavImage(h.thumb, w, ht, Modifier.size(w, ht))
            Text(
                (h.site.name + if (h.others.isEmpty()) "" else " +${h.others.size}"), style = MaterialTheme.typography.labelMedium, color = Color.White,
                modifier = Modifier.align(Alignment.TopStart).padding(6.dp)
                    .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(4.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
            )
            if (h.durSec > 0) {
                Text(
                    Fmt.duration(h.durSec), style = MaterialTheme.typography.labelMedium, color = Fav.text,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp)
                        .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp)).padding(horizontal = 5.dp, vertical = 1.dp),
                )
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 7.dp)) {
            Text(h.title.ifEmpty { "بدون عنوان" }, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val label = Match.label(h.score)
            if (label.isNotEmpty()) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Filled.Verified, null, tint = Fav.gold, modifier = Modifier.size(15.dp))
                    Spacer(Modifier.width(4.dp))
                    Text(label, style = MaterialTheme.typography.labelMedium, color = Fav.gold)
                }
            }
        }
    }
}

@Composable
internal fun SourcePicker(h: SiteHit, dismiss: () -> Unit, choose: (SiteHit) -> Unit) {
    val first = remember { FocusRequester() }
    val options = (listOf(h) + h.others).filter { it.site.id in Sites.enabled.value }
    androidx.compose.ui.window.Dialog(onDismissRequest = dismiss) {
        Column(Modifier.width(440.dp).background(Fav.surface, RoundedCornerShape(18.dp)).padding(20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("اختر موقع التشغيل", color = Fav.text, style = MaterialTheme.typography.titleLarge)
            Text(h.title, maxLines = 2, color = Fav.muted)
            androidx.compose.foundation.lazy.LazyColumn(Modifier.weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(8.dp), contentPadding = PaddingValues(6.dp)) {
                items(options, key = { it.page }) { option ->
                    val px = com.favlib.tv.sites.SourceChoice.pixels(option.title)
                    val label = option.site.name + (if (px > 0) " · ${px}p" else "") + (if (option == h) " · المقترح" else "")
                    FavButton(label, { choose(option) }, if (option == h) Modifier.focusRequester(first) else Modifier, dense = true)
                }
            }
            FavButton("رجوع", dismiss, dense = true)
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}
