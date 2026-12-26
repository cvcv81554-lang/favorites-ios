@file:OptIn(ExperimentalFoundationApi::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.menus.CardMenu
import com.favlib.tv.ui.menus.Say
import com.favlib.tv.ui.menus.entryOf
import com.favlib.tv.ui.menus.rememberCardMenu
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.ScrollRow
import com.favlib.tv.ui.components.PinButton
import com.favlib.tv.ui.components.PictureCard
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.PageScroll
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.HeroTitle
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Figure
import com.favlib.tv.ui.components.CardRow
import com.favlib.tv.watch.RowKind
import com.favlib.tv.watch.MyRow
import com.favlib.tv.data.Performer
import androidx.tv.material3.Icon
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.ExperimentalFoundationApi
import com.favlib.tv.ui.channel
import androidx.compose.material.icons.filled.LiveTv
import com.favlib.tv.ui.components.returning
import androidx.compose.runtime.collectAsState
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FormatListNumbered
import com.favlib.tv.ui.herLine
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.PersonOff
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.Star
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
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
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.album
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.StarPickerDialog
import com.favlib.tv.ui.components.Stars
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.watch.PerformerWatchRow

private class PerfWorks(
    val today: String,
    val total: Int,
    val seenCount: Int,
    /** Of [seenCount]: site videos, not in [total] (that is her official number). */
    val sites: Int,
    val newest: List<Work>,
    val unseen: List<Work>,
    val seen: List<Work>,
    val upcoming: List<Work>,
    /** Year of her first known release, "" when unknown. */
    val since: String,
    /** Who is in her works too, and in how many of them. */
    val partners: List<Pair<Performer, Int>>,
)

private enum class PerfTab(val title: String) { WORKS("أعمالها"), SITES("من المواقع"), PHOTOS("صورها"), PARTNERS("اللي اشتغلت معهم"), ABOUT("عنها") }

@Composable
fun PerformerScreen(id: String, nav: AppNav) {
    val snap by com.favlib.tv.ui.rememberWorks()
    val original = remember(snap, id) { Graph.library.performer(id) }
    val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState().value
    val p = if (id == cloud.person) original?.copy(photos=original.photos+cloud.photos) else original
    var connect by remember { mutableStateOf(false) }
    if (connect) com.favlib.tv.cloud.CloudDialog(id) { connect=false }
    val works by rememberDerived(snap, id) { x ->
        val (web, all) = x.worksOf(id).partition { it.fromSite }
        val watched = web.filter { it.seen }
        val released = all.filter { x.released(it) }
        PerfWorks(
            today = x.today,
            total = all.size,
            seenCount = all.count { it.seen } + watched.size,
            sites = watched.size,
            newest = released.sortedByDescending { it.date }.take(30),
            unseen = released.filter { !it.seen }.sortedByDescending { it.date },
            seen = (all.filter { it.seen } + watched).sortedByDescending { it.wd.ifEmpty { it.date } },
            upcoming = all.filter { x.upcoming(it) }.sortedBy { it.date.ifEmpty { "9999" } },
            since = released.map { it.date.take(4) }.filter { it.length == 4 }.minOrNull() ?: "",
            partners = java.time.LocalDate.now().let { day ->
                all.flatMap { it.who.distinct() }.filter { it != id }.groupingBy { it }.eachCount().entries.sortedByDescending { it.value }
                    .mapNotNull { e -> x.byId[e.key]?.takeIf { !com.favlib.tv.watch.isMinorBirth(it.birth, day) }?.let { it to e.value } }.take(40)
            },
        )
    }
    val mem = rememberFocusMemory()
    // First focus on playing her newest (without works: on «قيّمها»), never on the favourite toggle.
    val playFocus = remember { FocusRequester() }
    val rateFocus = remember { FocusRequester() }
    val backFocus = remember { FocusRequester() }
    var rating by remember { mutableStateOf(false) }

    if (p == null) {
        InitialFocus(null, backFocus)
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(
                Icons.Filled.PersonOff, "ما لقيتها في المكتبة", "يمكن انحذفت من جوالك في آخر مزامنة.",
                actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = backFocus,
            )
        }
        return
    }
    val listReady = works != null || !mem.returning
    InitialFocus(mem, if (works?.let { it.unseen.isNotEmpty() || it.newest.isNotEmpty() } == true) playFocus else rateFocus, ready = listReady && works != null)
    var photoIndex by rememberSaveable(id) { mutableIntStateOf(0) }
    var tab by rememberSaveable(id) { mutableStateOf(PerfTab.WORKS) }
    val tabFocus = remember { FocusRequester() }
    val list = rememberLazyListState()
    // her photo on the free side while the head of the page shows; only its colours behind the rows further down
    val atTop by remember { derivedStateOf { list.firstVisibleItemIndex == 0 && list.firstVisibleItemScrollOffset < 200 } }
    val photo = p.photos.getOrNull(photoIndex) ?: p.cover
    val w = works
    val smart = com.favlib.tv.ui.watch.rememberSmartPlay(nav)
    val menu = rememberCardMenu(nav)
    val latest = w?.unseen?.firstOrNull() ?: w?.newest?.firstOrNull()
    StagePicture(photo, if (atTop) StageKind.PORTRAIT else StageKind.MOOD)

    if (!listReady) { Box(Modifier.fillMaxSize()); return }
    CompositionLocalProvider(LocalBringIntoViewSpec provides PageScroll) {
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 40.dp)) {
            item(key = "header") {
                Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH, top = 26.dp)) {
                    HeroTitle(p.name, Modifier.widthIn(max = 560.dp))
                    Row(Modifier.height(34.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        if (p.rating > 0) Stars(p.rating, 22.dp) else Text("ما قيّمتها للحين", style = FavType.meta, color = Fav.muted)
                        if (p.fav) Icon(Icons.Filled.Favorite, contentDescription = "مفضلة", tint = Fav.rose, modifier = Modifier.size(21.dp))
                    }
                    Row(Modifier.padding(top = 8.dp).height(56.dp), horizontalArrangement = Arrangement.spacedBy(30.dp)) {
                        Fmt.age(p.birth)?.let { Figure("$it", "سنة") }
                        if (w != null && w.total + w.sites > 0) {
                            if (w.total > 0) Figure("${w.total}", "أعمالها")
                            Figure("${w.seenCount}", "شفتها")
                            if (w.since.isNotEmpty()) Figure(w.since, "أول عمل")
                        }
                        if (p.country.isNotBlank()) Figure(Fmt.country(p.country), "البلد")
                    }
                    Row(Modifier.padding(top = 14.dp).height(46.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (latest != null) FavButton(
                            if (smart.busy != null) "أدوّر على رابط…" else if (latest.seen) "شغّل آخر أعمالها" else "شغّل آخر جديد لها",
                            { if (smart.busy == null) smart.auto(entryOf(latest)) },
                            Modifier.focusRequester(playFocus).focusKey(mem, "play"), icon = Icons.Filled.PlayArrow, primary = true,
                        )
                        // play, keep, rate, then about her; the lesser ones are icons that name themselves with the focus
                        FavButton(
                            Say.fav(p.fav), { Graph.library.setFav(p.id, !p.fav) }, Modifier.focusKey(mem, "fav"),
                            icon = if (p.fav) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder, iconTint = if (p.fav) Fav.rose else null, brief = true,
                        )
                        FavButton(
                            Say.rateHer(p.rating > 0), { rating = true },
                            Modifier.focusRequester(rateFocus).focusKey(mem, "rate"), icon = Icons.Filled.Star, primary = latest == null,
                        )
                        if (p.photos.isNotEmpty()) FavButton("ألبومها", { nav.album(p.id, photoIndex) }, Modifier.focusKey(mem, "album"), icon = Icons.Filled.PhotoLibrary)
                        FavButton("شغّل قناتها", { nav.channel(com.favlib.tv.player.Channel.PERSON, p.id) }, Modifier.focusKey(mem, "channel"), icon = Icons.Filled.LiveTv, brief = true)
                        if ((w?.total ?: 0) >= 3) FavButton("أعمالها بالترتيب", { nav.herLine(p.id) }, Modifier.focusKey(mem, "line"), icon = Icons.Filled.FormatListNumbered, brief = true)
                        PinButton(MyRow(RowKind.PERFORMER.id, p.id, p.name), Modifier.focusKey(mem, "pin"), brief = true)
                    }
                }
            }
            item(key = "tabs") {
                ScrollRow(Modifier.padding(top = 18.dp).enterAt(tabFocus), spacing = 0.dp, start = Dims.start - 13.dp) {
                    for (t in PerfTab.entries) {
                        if (t == PerfTab.PHOTOS && p.photos.isEmpty() || t == PerfTab.PARTNERS && w?.partners.isNullOrEmpty()) continue
                        FavChip(t.title, t == tab, { tab = t }, (if (t == tab) Modifier.focusRequester(tabFocus) else Modifier).focusKey(mem, "tab:${t.name}"), tab = true)
                    }
                }
            }
            when (tab) {
                PerfTab.WORKS -> workRows(w, nav, mem, p, menu)
                PerfTab.SITES -> item(key = "sites") { com.favlib.tv.ui.sites.SitePerformerRow(p.name, nav, mem, aliases = p.aliases, alone = true, menu = menu, id = p.id) }
                PerfTab.PHOTOS -> item(key = "photos") {
                    CardRow(Modifier.bringIntoViewOnFocus()) {
                        itemsIndexed(p.photos, key = { i, ref -> "$i:$ref" }) { i, ref ->
                            PictureCard({ photoIndex = i }, Modifier.focusKey(mem, "photo:$i"), onLongClick = { nav.album(p.id, i) }, selected = i == photoIndex,
                                frame = Modifier.size(96.dp, 144.dp), picture = { FavImage(ref, 96.dp, 144.dp, Modifier.fillMaxSize()) })
                        }
                    }
                    Text("OK يخليها صورة الصفحة، ومطوّل يفتحها كبيرة.", style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Dims.start))
                }
                PerfTab.PARTNERS -> item(key = "partners") {
                    CardRow(Modifier.bringIntoViewOnFocus()) {
                        items(w?.partners.orEmpty(), key = { it.first.id }) { (o, n) ->
                            PerformerCard(o, { nav.performer(o.id) }, Modifier.focusKey(mem, "with:${o.id}"), width = 84.dp, subtitle = Fmt.works(n), onLongClick = { menu.performer(o) })
                        }
                    }
                }
                PerfTab.ABOUT -> item(key = "about") {
                    val canLink = (cloud.person.isBlank() || cloud.person == id) && com.favlib.tv.sites.CreatorCatalog.eligible(p)
                    About(p, w, if (canLink) ({ connect = true }) else null, mem)
                }
            }
        }
    }

    if (rating) {
        StarPickerDialog(
            title = "تقييمك لـ ${p.name}",
            initial = p.rating,
            onDismiss = { rating = false },
            onSave = { v -> Graph.library.ratePerformer(p.id, v); rating = false },
        )
    }
}

/** «أعمالها»: the newest right under the tabs, then what he hasn't seen, what is coming, what he has. */
private fun LazyListScope.workRows(w: PerfWorks?, nav: AppNav, mem: FocusMemory, p: Performer, menu: CardMenu) {
    if (w == null) return
    if (w.total + w.sites == 0) item(key = "none") {
        Text("ما فيه أعمال لها في مكتبتك. أضفها من جوالك وتوصل مع المزامنة.", style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Dims.start, top = 16.dp))
    }
    fun shelf(key: String, title: String, l: List<Work>, note: String? = null) {
        if (l.isNotEmpty()) item(key = key) {
            Shelf(title, l, { it.key }, subtitle = note) { x -> WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "$key:${x.key}"), today = w.today, onLongClick = { menu.work(x) }) }
        }
    }
    if (w.newest.isNotEmpty()) item(key = "new") {
        CardRow(Modifier.bringIntoViewOnFocus()) {
            items(w.newest, key = { it.key }) { x -> WorkCard(x, { nav.work(x.key) }, Modifier.focusKey(mem, "new:${x.key}"), today = w.today, onLongClick = { menu.work(x) }) }
        }
    }
    shelf("un", "ما شفتها", w.unseen, Fmt.works(w.unseen.size))
    shelf("up", "القادمة", w.upcoming)
    shelf("seen", "شفتها", w.seen, Fmt.works(w.seen.size) + if (w.sites > 0) "، منها ${w.sites} من المواقع" else "")
    item(key = "watch") { PerformerWatchRow(p.id, nav, mem, menu) }
}

/** «عنها»: every fact of hers in two plain columns, his notes, and the storage link. */
@Composable
private fun About(p: Performer, w: PerfWorks?, onLink: (() -> Unit)?, mem: FocusMemory) {
    val facts = listOfNotNull(
        p.aliases.ifBlank { null }?.let { "أسماء ثانية" to it },
        p.birth.ifBlank { null }?.let { "ميلادها" to Fmt.date(it) },
        p.height?.takeIf { it > 0 }?.let { "طولها" to "${it.toInt()} سم" },
        listOf(p.statusLabel, p.careerSrc).filter { it.isNotBlank() }.distinct().joinToString("، ").ifEmpty { null }?.let { "مسيرتها" to it },
        w?.takeIf { it.total > 0 }?.let { "ما شفتها" to Fmt.works(it.unseen.size) },
        p.tags.take(8).joinToString("، ").ifEmpty { null }?.let { "وسومها" to it },
    )
    Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH, top = 14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (pair in facts.chunked(2)) Row(Modifier.width(500.dp), horizontalArrangement = Arrangement.spacedBy(20.dp)) {
            for ((label, value) in pair) Row(Modifier.weight(1f)) {
                Text(label, style = FavType.meta, color = Fav.muted, modifier = Modifier.width(74.dp))
                Text(value, style = FavType.meta, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            if (pair.size == 1) Spacer(Modifier.weight(1f))
        }
        if (p.notes.isNotBlank()) Text(p.notes, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (onLink != null) FavButton("ربط التخزين السحابي", onLink, Modifier.focusKey(mem, "cloud"), icon = Icons.Filled.Cloud, dense = true)
    }
}
