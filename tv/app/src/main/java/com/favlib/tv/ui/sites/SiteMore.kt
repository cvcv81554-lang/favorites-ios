package com.favlib.tv.ui.sites

import com.favlib.tv.watch.httpsRef
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.MenuDialog
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.PlainCard
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridScope
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.SearchOff
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.Capture
import com.favlib.tv.sites.Follow
import com.favlib.tv.sites.Follows
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Rescue
import com.favlib.tv.sites.SiteGate
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteNews
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SiteTags
import com.favlib.tv.sites.Similar
import com.favlib.tv.sites.SimilarSeed
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavCard
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.SectionHeader
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.returning
import com.favlib.tv.ui.watch.StayFirst
import com.favlib.tv.ui.watch.among
import com.favlib.tv.ui.watch.rememberAmong
import com.favlib.tv.ui.watch.rememberHeld
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Space
import com.favlib.tv.ui.watch.BrowseCard
import com.favlib.tv.ui.watch.GridSkeleton
import com.favlib.tv.ui.watch.SmartPlay
import com.favlib.tv.ui.watch.SmartPlayDialogs
import com.favlib.tv.ui.watch.rememberSmartPlay
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.BrowseSrc
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** A card for a site video outside the browser («مثل هذا», a channel's page). */
internal fun siteEntry(h: SiteHit, who: List<String>, m: SiteMarks.State, why: String = ""): BrowseEntry = BrowseEntry(
    id = "site:" + h.page, title = HitRules.display(h.title), durSec = h.durSec, quality = SourceChoice.quality(h), performerIds = who,
    seen = h.page in m.seen, queued = m.saved.any { it.page == h.page }, sources = setOf(BrowseSrc.SITE), poster = h.thumb, page = h.page,
    siteName = h.site.name, siteHit = h, sure = h.sure, full = HitRules.full(h.durSec, 0), siteTags = SiteTags.of(h), note = Rescue.note(h.page), why = why,
)

/** The grid of such cards; OK plays, held OK opens the menu, «التالي» follows this list. */
private fun LazyGridScope.siteCards(list: List<BrowseEntry>, sp: SmartPlay, mem: FocusMemory, first: FocusRequester?, stage: StageFocus) {
    fun line() = SitePlay.line(list.mapNotNull { it.siteHit })
    items(list, key = { it.id }) { e ->
        BrowseCard(e, onClick = { line(); sp.play(e) }, onMenu = { line(); sp.menu = e }, busy = sp.busy == e.id, showWhy = true,
            modifier = (if (first != null && e == list.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "e:" + e.id).follow(stage, httpsRef(e.poster)))
    }
}

private val PAD: PaddingValues @Composable get() = Dims.cards(12.dp, Space.xxxl)

// ── «مثل هذا» ───────────────────────────────────────────────────────────────

/** What [key] is about: a site video's page, or `w:` + a library work's key. */
private fun seedOf(key: String): SimilarSeed? {
    if (key.startsWith("w:")) return runCatching { Graph.library.work(key.removePrefix("w:")) }.getOrNull()?.let { Similar.seed(it) }
    val kept = SiteMarks.state.value.saved.firstOrNull { it.page == key }
    val h = SitePlay.hit(key) ?: kept?.hit() ?: run {
        val old = runCatching { Graph.watch.history.value[SitePlay.historyKey(key)] }.getOrNull() ?: return null
        SiteHit(Sites.byHost(Capture.host(key)) ?: return null, old.item.title, key, old.item.poster, old.len.toInt())
    }
    val who = SitePlay.who(key).ifEmpty { kept?.who.orEmpty() }.ifEmpty { SiteGate(Graph.library.snapshot.value.performers).who(h).orEmpty() }
    return Similar.seed(h, who)
}

@Composable
fun SimilarScreen(nav: AppNav, key: String) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    remember { Sites.init(ctx); true }
    var round by remember { mutableIntStateOf(0) }
    val marks by SiteMarks.state.collectAsState()
    val seed by produceState<SimilarSeed?>(null, key) { value = withContext(Dispatchers.Default) { seedOf(key) } }
    var answer by remember(key) { mutableStateOf<Similar.Answer?>(null) }
    LaunchedEffect(seed, round) {
        val s = seed ?: return@LaunchedEffect
        answer = null
        answer = Similar.find(s) { a -> answer = a }
    }
    val best = remember(answer, marks) { answer?.hits.orEmpty().filter { it.hit.page !in marks.hidden }.map { siteEntry(it.hit, it.who, marks, it.why) } }
    val sp = rememberSmartPlay(nav)
    SmartPlayDialogs(sp, suggested = true) { it.queued }
    val mem = rememberFocusMemory()
    val among = rememberAmong(round, start = mem.returning, auto = true)
    val list = rememberHeld(best, round, among, mem, marks.hidden)
    val first = remember { FocusRequester() }
    InitialFocus(mem, first, ready = list.isNotEmpty())
    StayFirst(among, list, mem, first, "e:")
    val stage = remember { StageFocus() }
    StageFollower(stage, list.firstOrNull()?.poster?.let(::httpsRef).orEmpty())
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("مثل هذا", subtitle = seed?.title?.let { HitRules.display(it) })
        val a = answer
        when {
            list.isNotEmpty() -> LazyVerticalGrid(GridCells.Fixed(4), Modifier.fillMaxWidth().weight(1f).among(among), rememberLazyGridState(), PAD,
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(Space.m)) {
                item(key = "count", span = { GridItemSpan(maxLineSpan) }) {
                    Text("${list.size} فيديو" + if (a?.done == true) "" else "، أدوّر على المزيد…", style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Dims.ring))
                }
                siteCards(list, sp, mem, first, stage)
            }
            a == null || !a.done -> GridSkeleton(Modifier.fillMaxWidth().weight(1f).padding(PAD))
            else -> Nothing("ما لقيت شي يشبهه", a.why.ifEmpty { "كل اللي لقيته مخفي عندك" }) { round++ }
        }
    }
}

@Composable
private fun Nothing(title: String, body: String, again: () -> Unit) {
    val f = remember { FocusRequester() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        EmptyState(Icons.Filled.SearchOff, title, body, actionLabel = "جرّب مرة ثانية", onAction = again, actionFocus = f)
    }
    LaunchedEffect(Unit) { delay(80); f.tryFocus() }
}

// ── القنوات اللي تتابعها ────────────────────────────────────────────────────

@Composable
fun FollowsScreen(nav: AppNav) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    remember { Sites.init(ctx); if (DemoSites.on) DemoSites.follows(); true }
    val marks by SiteMarks.state.collectAsState()
    val news by SiteNews.state.collectAsState()
    val said by Follows.said.collectAsState()
    var channel by rememberSaveable { mutableStateOf<String?>(null) }
    val opened = marks.follows.firstOrNull { it.key == channel }
    if (opened != null) { ChannelPage(nav, opened) { channel = null }; return }
    var menu by remember { mutableStateOf<Follow?>(null) }
    var adding by remember { mutableStateOf(false) }
    if (adding) AddSiteDialog(null, channels = true) { adding = false; Follows.clear() }
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    val sp = rememberSmartPlay(nav)
    SmartPlayDialogs(sp) { it.queued }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val people = remember { Graph.library.snapshot }.collectAsState().value.performers
    val found by produceState<List<BrowseEntry>?>(null, news.items, marks, people) {
        value = withContext(Dispatchers.Default) {
            // the age rule again: her date may have changed, or she may have joined the library, since the video was found
            val gate = SiteGate(people)
            news.items.filter { it.from.isNotEmpty() && marks.follows.any { f -> f.key == it.from } && it.hit.page !in marks.hidden && it.hit.who.all(gate::adult) }
                .mapNotNull { i -> i.hit.hit()?.takeIf { DemoSites.on || gate.who(it) != null }?.let { siteEntry(it, i.hit.who, marks, marks.follows.first { f -> f.key == i.from }.title) } }.take(24)
        }
    }
    val fresh = found.orEmpty()
    // the card he comes back to must be there first
    InitialFocus(mem, first, ready = found != null)
    val stage = remember { StageFocus() }
    StageFollower(stage)
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("القنوات اللي تتابعها", subtitle = if (marks.follows.isEmpty()) null else Fmt.count(marks.follows.size.toLong(), "قناة وحدة", "قناتين", "قنوات", "قناة"))
        Row(Modifier.padding(horizontal = Dims.padH, vertical = Space.m), horizontalArrangement = Arrangement.spacedBy(Space.s), verticalAlignment = Alignment.CenterVertically) {
            FavButton("أضف برابطها", { adding = true }, Modifier.focusRequester(first).focusKey(mem, "add"), icon = Icons.Filled.Add, dense = true)
            if (marks.follows.isNotEmpty()) FavButton(if (busy) "أشوف الجديد…" else "شف الجديد الحين", {
                if (!busy) scope.launch { busy = true; try { SiteNews.checkAll() } finally { busy = false } }
            }, Modifier.focusKey(mem, "check"), icon = Icons.Filled.Refresh, dense = true)
            Text(said.ifEmpty { "أو اضغط مطوّل على أي فيديو من المواقع واختر «تابع القناة»" }, style = FavType.meta, color = if (said.isEmpty()) Fav.muted else Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        LazyVerticalGrid(GridCells.Fixed(4), Modifier.fillMaxWidth().weight(1f), rememberLazyGridState(), PAD,
            horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(Space.m)) {
            if (marks.follows.isEmpty()) item(key = "none", span = { GridItemSpan(maxLineSpan) }) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    EmptyState(Icons.Filled.Subscriptions, "ما تتابع قنوات للحين", "تابع قناة أو استديو من أي موقع، وكل فيديو جديد ينزل فيها يطلع لك هنا وفي «المشاهدة».")
                }
            }
            items(marks.follows, key = { "f:" + it.key }) { f ->
                val n = news.items.count { it.from == f.key && it.fresh && it.hit.page !in marks.seen }
                PlainCard({ menu = f }, Modifier.fillMaxWidth().focusKey(mem, "f:" + f.key)) {
                    Column(Modifier.fillMaxWidth().padding(horizontal = Dims.ring, vertical = 12.dp)) {
                        Text(f.title, style = FavType.cardTitle, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(Sites.byId(f.site)?.name ?: f.site, style = FavType.meta, color = Fav.muted, maxLines = 1)
                        val at = news.at["c:" + f.key]
                        Text(if (n > 0) "$n جديد" else if (at == null) "ما شفتها للحين" else "ما فيه جديد، ${Fmt.ago(at, System.currentTimeMillis())}",
                            style = FavType.meta, color = if (n > 0) Fav.gold else Fav.muted, maxLines = 1)
                    }
                }
            }
            if (fresh.isNotEmpty()) {
                item(key = "title", span = { GridItemSpan(maxLineSpan) }) { SectionHeader("جديدها", Modifier.padding(top = Space.m), pad = Dims.ring) }
                siteCards(fresh, sp, mem, null, stage)
            }
        }
    }
    menu?.let { f ->
        val go = remember { FocusRequester() }
        MenuDialog({ menu = null }) {
            Column(Modifier.freshPress().panel(420.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(f.title, style = FavType.section, color = Fav.text, maxLines = 2, modifier = Modifier.padding(start = 16.dp, bottom = 6.dp))
                val w = Modifier.fillMaxWidth()
                FavButton("افتحها", { channel = f.key; menu = null }, w.focusRequester(go), icon = Icons.Filled.PlayArrow, primary = true)
                FavButton("صفحتها في الموقع", { menu = null; nav.web(f.page, f.title) }, w, icon = Icons.Filled.Language)
                FavButton("وقّف المتابعة", { first.tryFocus(); Follows.remove(f); menu = null }, w, icon = Icons.Filled.Delete)
            }
            LaunchedEffect(Unit) { delay(60); go.tryFocus() }
        }
    }
}

/** A followed channel's newest videos, read now. */
@Composable
private fun ChannelPage(nav: AppNav, f: Follow, back: () -> Unit) {
    androidx.activity.compose.BackHandler(onBack = back)
    val marks by SiteMarks.state.collectAsState()
    var round by remember { mutableIntStateOf(0) }
    val got by produceState<List<Pair<SiteHit, List<String>>>?>(null, f.key, round) {
        value = null
        value = withContext(Dispatchers.Default) {
            if (DemoSites.on) return@withContext DemoSites.hits(f.title).map { it to emptyList() }
            val gate = SiteGate(Graph.library.snapshot.value.performers)
            Sites.byId(f.site)?.let { Sites.channelLimited(it, f.page) }?.first.orEmpty().mapNotNull { h -> gate.who(h)?.let { h to it } }
        }
    }
    val list = remember(got, marks) { got.orEmpty().filter { it.first.page !in marks.hidden }.map { siteEntry(it.first, it.second, marks) } }
    LaunchedEffect(got) { got?.let { l -> SitePlay.note(l.map { it.first }); for ((h, w) in l) SitePlay.setWho(h.page, w) } }
    val sp = rememberSmartPlay(nav)
    SmartPlayDialogs(sp) { it.queued }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    InitialFocus(mem, first, ready = list.isNotEmpty())
    val stage = remember { StageFocus() }
    StageFollower(stage, list.firstOrNull()?.poster?.let(::httpsRef).orEmpty())
    Column(Modifier.fillMaxSize()) {
        ScreenTitle(f.title, subtitle = Sites.byId(f.site)?.name ?: f.site)
        when {
            got == null -> GridSkeleton(Modifier.fillMaxWidth().weight(1f).padding(PAD))
            list.isEmpty() -> Nothing("ما طلع لي شي منها", "الموقع ما رد أو ما فيها فيديوهات تنعرض. جرّب بعد شوي أو شغّل الـVPN.") { round++ }
            else -> LazyVerticalGrid(GridCells.Fixed(4), Modifier.fillMaxWidth().weight(1f), rememberLazyGridState(), PAD,
                horizontalArrangement = Arrangement.spacedBy(Dims.gap), verticalArrangement = Arrangement.spacedBy(Space.m)) { siteCards(list, sp, mem, first, stage) }
        }
    }
}

// ── فلتر الوسوم ─────────────────────────────────────────────────────────────

/** OK on a tag: the video must have it, OK again: must not have it, a third time: it doesn't matter. */
@Composable
internal fun TagPick(counts: List<Pair<String, Int>>, want: List<String>, without: List<String>, change: (List<String>, List<String>) -> Unit, close: () -> Unit) {
    val first = remember { FocusRequester() }
    // the places stay while he chooses
    val order = remember(counts.isEmpty()) { (want + without + counts.map { it.first }).distinct() }
    val n = remember(counts) { counts.toMap() }
    Dialog(onDismissRequest = close) {
        Column(Modifier.freshPress().panel(760.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("وش تبغى تشوف؟", style = FavType.section, color = Fav.text)
            Text("اضغط الوسم مرة عشان يكون فيه، ومرة ثانية عشان ما يكون فيه.", style = FavType.meta, color = Fav.muted)
            if (order.isEmpty()) Text("ما قريت وسوم للنتايج للحين", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
            LazyVerticalGrid(GridCells.Fixed(4), Modifier.weight(1f, fill = false), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(order, key = { it }) { t ->
                    val on = t in want; val off = t in without
                    FavChip(if (off) "بدون " + SiteTags.title(t) else SiteTags.title(t), on || off, {
                        when { on -> change(want - t, without + t); off -> change(want, without - t); else -> change(want + t, without) }
                    }, (if (t == order.first()) Modifier.focusRequester(first) else Modifier).fillMaxWidth(), secondary = "${n[t] ?: 0}", dense = true)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("تم", close, if (order.isEmpty()) Modifier.focusRequester(first) else Modifier, primary = true, dense = true)
                if (want.isNotEmpty() || without.isNotEmpty()) FavButton("امسح", { first.tryFocus(); change(emptyList(), emptyList()) }, dense = true)
            }
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}
