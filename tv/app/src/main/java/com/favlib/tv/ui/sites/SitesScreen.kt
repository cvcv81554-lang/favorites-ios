package com.favlib.tv.ui.sites

import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.VpnKey
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.SiteDef
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.menus.rememberCardMenu
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.panel
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SearchOff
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.sites.Match
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.SiteResult
import com.favlib.tv.sites.SiteState
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.StatusBadge
import com.favlib.tv.ui.components.TimeBadge
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.returning
import com.favlib.tv.ui.watch.StayFirst
import com.favlib.tv.ui.watch.among
import com.favlib.tv.ui.watch.rememberAmong
import com.favlib.tv.ui.watch.rememberSteady
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.delay

/** «من المواقع»: results for one work from every enabled site, best match first. */
@Composable
fun SitesScreen(nav: AppNav, q: SiteQuery) {
    val ctx = LocalContext.current
    remember { Sites.init(ctx); true }
    val enabled by Sites.asked.collectAsState()
    var round by remember { mutableIntStateOf(0) }
    var hits by remember(q, enabled) { mutableStateOf<List<SiteHit>?>(null) }
    val perSite = remember(q) { mutableStateMapOf<String, SiteResult>() }
    var picking by remember { mutableStateOf(false) }
    val menu = rememberCardMenu(nav)
    // whose work it is: for the cards' menu
    val who = remember(q) { val names = q.performers.map { it.lowercase() }; Graph.library.snapshot.value.performers.filter { it.name.lowercase() in names }.map { it.id } }
    val mem = rememberFocusMemory()
    val stage = remember { StageFocus() }
    StageFollower(stage, hits?.firstOrNull()?.thumb.orEmpty())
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
                SiteFeed.stream(q.performers.single(), wide = true, limit = Int.MAX_VALUE, aliases = q.aliases, deep = true).map { l -> l.filter { it.sure } }
                    .collect { hits = it }
                for (id in enabled) Sites.lastResult(id)?.takeIf { it.at >= startedAt }?.let { perSite[id] = it }
            } else hits = Sites.searchAll(q, deep = q.performerOnly, onPartial = { l -> if (l.isNotEmpty()) hits = l }) { id, r -> perSite[id] = r }
        } finally { searching = false }
    }
    LaunchedEffect(hits?.isEmpty()) {
        val h = hits ?: return@LaunchedEffect
        com.favlib.tv.sites.SitePlay.offer(q, h)   // a result that fails moves to the next one of the same work
        delay(120)
        if (!mem.restore()) { if (h.isNotEmpty()) first.tryFocus() else chipsFocus.tryFocus() }
    }

    val listKey = Triple(q, round, enabled)
    val among = rememberAmong(listKey, start = mem.returning, auto = true)
    val list = rememberSteady(hits, listKey, among, mem, { it.page }, { "hit:" + it.page })
    StayFirst(among, list, mem, first, "hit:")
    val active = Sites.all.filter { it.id in enabled }
    if (picking) SitesPick(enabled, state = { s ->
        val r = perSite[s.id] ?: health[s.id]?.takeIf { searching && it.at >= startedAt }
        when { s.id !in enabled -> ""; r == null -> if (hits == null) "…" else ""; else -> stateLabel(r).replace(" · ", "، ") }
    }) { picking = false }
    LazyVerticalGrid(
        columns = GridCells.Adaptive(Dims.workW),
        modifier = Modifier.fillMaxSize().among(among),
        contentPadding = Dims.cards(0.dp, 48.dp),
        horizontalArrangement = Arrangement.spacedBy(Dims.gap),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(Modifier.padding(horizontal = Dims.ring)) {
                Text("من المواقع", style = FavType.pageTitle, color = Fav.text, modifier = Modifier.padding(top = Dims.padTop))
                Text(q.text(), style = FavType.lead, color = Fav.muted, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                Spacer(Modifier.height(8.dp))
                val status = when {
                    active.isEmpty() -> "فعّل موقع واحد على الأقل"
                    hits == null -> "أدوّر في ${Fmt.count(active.size.toLong(), "موقع واحد", "موقعين", "مواقع", "موقع")}…"
                    searching -> "${hits!!.size} نتيجة للحين، أدوّر على المزيد…"
                    else -> "${hits!!.size} نتيجة، الأقرب للعمل أول"
                }
                val failed = perSite.values.count { it.failed }
                val unreachable = perSite.values.count { it.state == SiteState.OFFLINE || it.state == SiteState.BLOCKED }
                if (hits != null && unreachable >= 3) {
                    Text("$unreachable مواقع ما فتحت، غالبًا محجوبة عن الشبكة. شغّل الـVPN وجرّب مرة ثانية.",
                        style = FavType.meta, color = Fav.text)
                }
                val start = rememberRowStart()
                Row(Modifier.fillMaxWidth().enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    FavButton("المواقع (${active.size})", { picking = true }, Modifier.focusRequester(chipsFocus).rowStart(start).focusKey(mem, "sites"), icon = Icons.Filled.Language, dense = true)
                    if (hits != null && failed > 0) FavButton("جرّب مرة ثانية", { round++ }, Modifier.focusKey(mem, "retry"), icon = Icons.Filled.Refresh, dense = true)
                    if (hits != null && unreachable >= 3) FavButton("VPN للتطبيق", { nav.vpn() }, Modifier.focusKey(mem, "vpn"), icon = Icons.Filled.VpnKey, dense = true)
                    Spacer(Modifier.weight(1f))
                    Text(status, style = FavType.meta, color = Fav.muted, maxLines = 1)
                }
                Spacer(Modifier.height(10.dp))
            }
        }
        if (list != null && list.isEmpty() && active.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    EmptyState(
                        Icons.Filled.SearchOff, "ما لقيت شي",
                        if (perSite.values.count { it.failed } >= 3) "أغلب المواقع ما فتحت. تأكد من الـVPN، أو افتح بحث أي موقع وتصفّحه بنفسك."
                        else "ما لقيت هالعمل في المواقع الشغّالة. يمكن الاسم مكتوب بطريقة ثانية. افتح بحث أي موقع وتصفّحه بنفسك.",
                        actionLabel = "جرّب مرة ثانية", onAction = { round++ },
                    )
                }
            }
        }
        if (list != null) {
            items(list, key = { it.page }) { h ->
                HitCard(h, { if (q.performerOnly) com.favlib.tv.sites.SitePlay.line(list); nav.web(h.page, h.title) }, (if (h == list.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "hit:${h.page}").follow(stage, h.thumb), onMenu = { menu.site(h, who) })
            }
            // Manual fallback: open each site's own search page in the browser mode.
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(Modifier.padding(top = 18.dp, start = Dims.ring)) {
                    Text("تصفّح بنفسك", style = FavType.section, color = Fav.text)
                    Spacer(Modifier.height(10.dp))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(vertical = 6.dp)) {
                        items(active, key = { "open:" + it.id }) { s ->
                            val url = remember(s, q) { s.browseUrl(q.text()) }
                            FavButton(s.name, { nav.web(url, "بحث ${s.name}") }, Modifier.focusKey(mem, "open:${s.id}"), dense = true)
                        }
                        item(key = "refresh") { FavButton("حدّث", { round++ }, icon = Icons.Filled.Refresh, dense = true) }
                    }
                }
            }
        }
    }
}

/** Short state shown on a site's chip. */
internal fun stateLabel(r: SiteResult): String = com.favlib.tv.sites.Sites.stateLabel(r)

/** Which sites are asked, each with what it answered to this search. OK turns one on or off, the results follow. */
@Composable
private fun SitesPick(enabled: Set<String>, state: (SiteDef) -> String, close: () -> Unit) {
    val first = remember { FocusRequester() }
    // the ones that are on first; they stay where they are while he chooses
    val order = remember { Sites.all.sortedBy { it.id !in enabled } }
    androidx.compose.ui.window.Dialog(onDismissRequest = close) {
        Column(Modifier.panel(560.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("المواقع", style = FavType.section, color = Fav.text)
            LazyVerticalGrid(GridCells.Fixed(2), Modifier.weight(1f, fill = false), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                items(order, key = { it.id }) { s ->
                    val on = s.id in enabled
                    FavChip(s.name, on, { Sites.setEnabled(s.id, !on) }, if (s === order.first()) Modifier.focusRequester(first) else Modifier,
                        icon = if (on) Icons.Filled.Check else null, secondary = state(s).ifEmpty { if (s.id in Sites.optional) "تجريبي" else null }, dense = true, line = false)
                }
            }
            FavButton("تم", close, primary = true, dense = true)
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}

@Composable
internal fun HitCard(h: SiteHit, onClick: () -> Unit, modifier: Modifier, onMenu: (() -> Unit)? = null) {
    MediaCard(
        h.thumb, h.title, emptyList(), { com.favlib.tv.sites.SitePlay.note(listOf(h)); onClick() }, modifier, width = Dims.workW,
        alignment = Alignment.TopCenter, onLongClick = onMenu,
        extra = listOf(com.favlib.tv.sites.SourceChoice.quality(h).let { if (it > 0) com.favlib.tv.watch.Browse.qualityLabel(it) else "" }, Match.label(h.score)).filter { it.isNotEmpty() }.joinToString("   "),
    ) {
        StatusBadge(false, (h.site.name + if (h.others.isEmpty()) "" else " +${h.others.size}").let { b -> if (com.favlib.tv.data.Captions.isReady("site:" + h.page)) listOf(b, "مترجم").filter { it.isNotEmpty() }.joinToString("  ") else b })
        TimeBadge(Fmt.duration(h.durSec))
    }
}
