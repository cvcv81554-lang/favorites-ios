package com.favlib.tv.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.Text
import com.favlib.tv.data.Fx
import com.favlib.tv.data.FxRules
import com.favlib.tv.data.Strong
import com.favlib.tv.data.TakeRules
import com.favlib.tv.data.Takes
import com.favlib.tv.sites.SiteWorks
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Figure
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.lock.PinPad
import com.favlib.tv.ui.lock.PinStore
import com.favlib.tv.ui.menus.RateOn
import com.favlib.tv.ui.menus.rememberCardMenu
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberWorks
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType

private class FxPage(val rows: List<com.favlib.tv.data.FxRow>, val stats: FxRules.Stats, val names: Map<String, String>, val strong: List<Strong>, val minutes: TakeRules.Minutes?)

/**
 * «خلّصت عليها»: only while it is on (الخصوصية والقفل), and behind the PIN each time the page is opened or the app comes back to it.
 * Works of confirmed adults only: the library here holds nobody else.
 */
@Composable
fun FxScreen(nav: AppNav) {
    val on by Fx.on.collectAsState()
    val app = LocalContext.current.applicationContext
    val pins = remember { PinStore(app) }
    // a work opened from here and back: still open. The app left: asked again
    var open by rememberSaveable { mutableStateOf(!pins.isSet()) }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner) {
        val o = LifecycleEventObserver { _, e -> if (e == Lifecycle.Event.ON_STOP && pins.isSet()) open = false }
        owner.lifecycle.addObserver(o)
        onDispose { owner.lifecycle.removeObserver(o) }
    }
    LaunchedEffect(on) { if (!on) nav.back() }
    if (!on) return
    if (open) { Page(nav); return }
    var wrong by remember { mutableStateOf(0) }
    var wait by remember { mutableStateOf(false) }
    LaunchedEffect(wait) { if (wait) { kotlinx.coroutines.delay(30_000); wait = false } }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(if (wait) "حاول بعد نص دقيقة" else if (wrong > 0) "الرمز غلط" else "دخّل الرمز", style = FavType.section, color = if (wrong > 0) Fav.rose else Fav.text)
            PinPad(enabled = !wait) { if (pins.verify(it)) open = true else { wrong++; if (wrong % 5 == 0) wait = true } }
        }
    }
}

@Composable
private fun Page(nav: AppNav) {
    val snap by rememberWorks()
    val marks by Fx.all.collectAsState()
    val takes by Takes.all.collectAsState()
    val page by rememberDerived(snap, marks, takes) { x ->
        val rows = FxRules.rows(x.snap.works, marks, SiteWorks::linked)
        val said = takeRows(x.snap.works)
        FxPage(TakeRules.heatRows(rows, said, takes), FxRules.stats(rows, x.snap.works.count { it.seen }, System.currentTimeMillis()), x.snap.performers.associate { it.id to it.name },
            Strong.of(x.snap.works, rows, said.associate { it.w.key to TakeRules.her(takes, it.keys) }), TakeRules.minutesStats(rows, takes, RateOn::keysOf))
    }
    var strong by rememberSaveable { mutableStateOf(false) }
    var held by remember { mutableStateOf<com.favlib.tv.data.FxRow?>(null) }
    var sort by rememberSaveable { mutableStateOf(FxRules.Sort.MOST) }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val menu = rememberCardMenu(nav)
    val p = page
    InitialFocus(mem, first, ready = p != null)
    if (p == null) return
    if (p.rows.isEmpty()) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(Icons.Filled.CheckCircle, "ما فيه شي للحين", "لمن تقيّم عمل، اضغط «نعم» جنب «خلّصت عليه؟» ويطلع هنا.", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
        }
        return
    }
    // a work he only said «كم يثيرك» about stands in that order alone
    val rows = remember(p, sort, strong) { FxRules.sorted(p.rows.filter { if (strong) it.heat >= 4 else if (sort == FxRules.Sort.HEAT) it.heat > 0 else it.times.isNotEmpty() }, sort) }
    held?.let { r ->
        val spot = remember(r) { TakeRules.lastSpot(takes, RateOn.keysOf(r.w), r.times) }
        com.favlib.tv.ui.menus.MenuPanel(r.w.t, { held = null }) { f ->
            if (spot != null) com.favlib.tv.ui.menus.MenuRow("شغّل من لحظة النهاية", Icons.Filled.PlayArrow, Modifier.focusRequester(f), primary = true) { held = null; playEnd(nav, r.w, spot) }
            com.favlib.tv.ui.menus.MenuRow("خيارات العمل", Icons.Filled.MoreHoriz, if (spot == null) Modifier.focusRequester(f) else Modifier) { held = null; menu.work(r.w) }
        }
    }
    LazyVerticalGrid(
        GridCells.Adaptive(Dims.workW), Modifier.fillMaxSize(), contentPadding = Dims.cards(0.dp, 48.dp),
        horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item(key = "head", span = { GridItemSpan(maxLineSpan) }) {
            Column {
                ScreenTitle("خلّصت عليها", Modifier.padding(PaddingValues(0.dp)))
                Numbers(p)
                Row(Modifier.fillMaxWidth().padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (s in FxRules.Sort.entries) FavButton(s.title, { sort = s }, (if (s == FxRules.Sort.MOST) Modifier.focusRequester(first) else Modifier).focusKey(mem, "s:" + s.name), primary = s == sort, dense = true)
                    FavButton("يثيرني 4 وفوق", { strong = !strong }, Modifier.focusKey(mem, "strong"), primary = strong, dense = true)
                }
            }
        }
        items(rows, key = { it.w.key }) { r ->
            WorkCard(r.w, { nav.work(r.w.key) }, Modifier.focusKey(mem, r.w.key), width = null, today = Fmt.today(), cast = (if (sort == FxRules.Sort.HEAT || r.times.isEmpty()) "يثيرك ${Fmt.one(r.heat)}" else FxRules.count(r.times.size)) + r.w.who.firstOrNull()?.let { p.names[it] }?.let { "، $it" }.orEmpty(),
                onLongClick = { held = r })
        }
    }
}

@Composable
private fun Numbers(p: FxPage) {
    val s = p.stats
    fun top(l: List<Pair<String, Int>>, name: (String) -> String = { it }) = l.take(3).joinToString("، ") { "${name(it.first)} ${it.second}" }
    Column(Modifier.padding(start = Dims.start - Dims.ring, top = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(48.dp)) {
            Figure(s.total.toString(), "مرة")
            Figure(s.works.toString(), "عمل")
            Figure(s.month.toString(), "هالشهر")
            Figure("${Math.round(s.share * 100)}%", "من اللي شفته")
        }
        for ((t, l) in listOf("الممثلات" to top(s.performers) { p.names[it].orEmpty() }, "الوسوم" to top(s.tags), "الاستديوهات" to top(s.studios)))
            if (l.isNotEmpty()) Text("$t: $l", style = FavType.meta, color = Fav.muted, maxLines = 1)
        p.minutes?.takeIf { it.count >= 2 }?.let { Text("كم أخذ منك: ${it.average} د بالمتوسط، من ${it.least} إلى ${it.most}", style = FavType.meta, color = Fav.text, maxLines = 1) }
        for ((t, k) in listOf("الأقوى عليك" to Strong.Kind.PERFORMER, "أقوى الوسوم" to Strong.Kind.TAG, "أقوى الاستديوهات" to Strong.Kind.STUDIO)) {
            val l = p.strong.filter { it.kind == k }.take(4)
            if (l.isNotEmpty()) Text("$t: " + l.joinToString("، ") { "${if (k == Strong.Kind.PERFORMER) p.names[it.id].orEmpty() else it.id} ${it.hits} من ${it.seen}" }, style = FavType.meta, color = Fav.text, maxLines = 1)
        }
    }
}
