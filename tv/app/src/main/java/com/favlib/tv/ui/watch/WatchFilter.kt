@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.Bookmarks
import androidx.compose.material.icons.filled.CollectionsBookmark
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.LiveTv
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.filled.QueuePlayNext
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.material.icons.filled.Subscriptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.sites.AliasGuard
import com.favlib.tv.ui.components.CardShape
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.RowStart
import com.favlib.tv.ui.components.ScrollCues
import com.favlib.tv.ui.components.upTo
import com.favlib.tv.ui.components.cutFade
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.menus.MenuLine
import com.favlib.tv.ui.menus.MenuPanel
import com.favlib.tv.ui.menus.MenuRow
import com.favlib.tv.ui.menus.Place
import com.favlib.tv.ui.menus.SheetSection
import com.favlib.tv.ui.menus.SideSheet
import com.favlib.tv.ui.screens.Choice
import com.favlib.tv.ui.screens.ChoiceDialog
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Space
import com.favlib.tv.watch.AgeThen
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.BrowseFilter
import com.favlib.tv.watch.BrowseTab
import com.favlib.tv.watch.DateRange
import com.favlib.tv.watch.DurRange
import com.favlib.tv.watch.Facet
import com.favlib.tv.watch.SavedView
import com.favlib.tv.watch.SourceFilter
import com.favlib.tv.watch.WatchLocalPrefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// The controls of the watch section around its grid: who (faces, studios, pairs), where to (places), «فلترة».

// ── places ──────────────────────────────────────────────────────────────────────────────────────────

private fun icon(p: Place): ImageVector = when (p) {
    Place.NEXT -> Icons.Filled.QueuePlayNext
    Place.CHANNEL -> Icons.Filled.LiveTv
    Place.TIME -> Icons.Filled.Schedule
    Place.SAVED -> Icons.Filled.CollectionsBookmark
    Place.GLIMPSES -> Icons.Filled.Slideshow
    Place.MOMENTS -> Icons.Filled.Bookmarks
    Place.FOLLOWS -> Icons.Filled.Subscriptions
    Place.ROWS -> Icons.Filled.PushPin
}

/** Without sites there are no glimpses to show. */
internal fun places(sites: Boolean) = Place.entries.filter { sites || it != Place.GLIMPSES }

/** The places as one quiet shelf at the top of «لك»: two lines of four, so none is more than three presses away. */
@Composable
internal fun PlacesShelf(sites: Boolean, mem: FocusMemory, go: (Place) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = Dims.ring).padding(bottom = Space.s), verticalArrangement = Arrangement.spacedBy(Space.s)) {
        for (l in places(sites).chunked(4)) {
            val start = rememberRowStart()
            Row(Modifier.fillMaxWidth().enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(Space.m)) {
                l.forEachIndexed { i, p ->
                    PlainCard(
                        { go(p) },
                        Modifier.weight(1f).height(44.dp).background(Fav.glass, CardShape).then(if (i == 0) Modifier.rowStart(start) else Modifier).focusKey(mem, "place:" + p.id),
                    ) {
                        Row(Modifier.align(Alignment.Center), verticalAlignment = Alignment.CenterVertically) {
                            Icon(icon(p), contentDescription = null, tint = Fav.muted, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(p.title, style = FavType.cardTitle, color = Fav.text, maxLines = 1)
                        }
                    }
                }
                repeat(4 - l.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** The same places behind «المزيد» on the other tabs, and the two things about sites under them. */
@Composable
internal fun PlacesMenu(sites: Boolean, go: (Place) -> Unit, creators: () -> Unit, settings: () -> Unit, close: () -> Unit) {
    MenuPanel("المزيد", close) { first ->
        places(sites).forEachIndexed { i, p -> MenuRow(p.title, icon(p), if (i == 0) Modifier.focusRequester(first) else Modifier) { close(); go(p) } }
        MenuLine()
        MenuRow("منصات ممثلاتي", Icons.Filled.Language) { close(); creators() }
        MenuRow("إعدادات المواقع", Icons.Filled.Settings) { close(); settings() }
    }
}

// ── who ─────────────────────────────────────────────────────────────────────────────────────────────

internal val BrowseTab.hasPicker get() = this == BrowseTab.Performers || this == BrowseTab.Sites || this == BrowseTab.Studios || this == BrowseTab.Duos

/** Whose cards show: a row of faces, studios or pairs under the filters. «الكل» first; it is entered at the chosen one. */
@Composable
internal fun WhoRow(tab: BrowseTab, f: BrowseFilter, adults: List<Performer>, base: List<BrowseEntry>, mem: FocusMemory, above: RowStart, setFilter: (BrowseFilter) -> Unit) {
    if (!tab.hasPicker) return
    val byId = remember(adults) { adults.associateBy { it.id } }
    val studios by produceState(emptyList<Facet>(), tab, base) {
        value = if (tab != BrowseTab.Studios) emptyList() else withContext(Dispatchers.Default) { Browse.studios(base, 40) }
    }
    val duos by produceState(emptyList<Pair<Pair<String, String>, Int>>(), tab, base, byId) {
        value = if (tab != BrowseTab.Duos) emptyList() else withContext(Dispatchers.Default) { Browse.duos(base, byId.keys) }
    }
    val people = remember(tab, adults) { when (tab) { BrowseTab.Sites -> adults; BrowseTab.Performers -> adults.take(60); else -> emptyList() } }
    val state = rememberSaveable(tab, saver = LazyListState.Saver) { LazyListState() }
    val start = rememberRowStart()
    val pair = f.performers.toSet().takeIf { f.allPerformers }
    val none = if (tab == BrowseTab.Studios) f.studio.isBlank() else f.performers.isEmpty()
    Box(Modifier.fillMaxWidth().upTo(above).padding(top = Space.s, start = Dims.words, end = Space.free)) {
        LazyRow(
            Modifier.fillMaxWidth().cutFade(state).enterAtStart(start), state = state,
            horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically,
        ) {
            item(key = "all") {
                FavChip("الكل", none, { setFilter(if (tab == BrowseTab.Studios) f.copy(studio = "") else f.copy(performers = emptyList(), allPerformers = false)) },
                    (if (none) Modifier.rowStart(start) else Modifier).focusKey(mem, "pick:all"), dense = true)
            }
            items(people, key = { "p:" + it.id }) { p ->
                val on = p.id in f.performers
                FaceChip(p, on, (if (p.id == f.performers.firstOrNull()) Modifier.rowStart(start) else Modifier).focusKey(mem, "pick:" + p.id)) {
                    setFilter(f.copy(performers = if (on) f.performers - p.id else f.performers + p.id, allPerformers = false))
                }
            }
            items(studios, key = { "s:" + it.value }) { st ->
                val on = f.studio.equals(st.value, ignoreCase = true)
                FavChip(st.value, on, { setFilter(f.copy(studio = if (on) "" else st.value)) }, (if (on) Modifier.rowStart(start) else Modifier).focusKey(mem, "studio:" + st.value), secondary = "${st.count}", dense = true)
            }
            items(duos, key = { "d:" + it.first.first + "|" + it.first.second }) { (two, n) ->
                val on = pair == setOf(two.first, two.second)
                FavChip("${byId[two.first]?.name.orEmpty()} و ${byId[two.second]?.name.orEmpty()}", on,
                    { setFilter(if (on) f.copy(performers = emptyList(), allPerformers = false) else f.copy(performers = listOf(two.first, two.second), allPerformers = true)) },
                    (if (on) Modifier.rowStart(start) else Modifier).focusKey(mem, "duo:" + two.first + "|" + two.second), secondary = "$n", dense = true)
            }
        }
        ScrollCues(state)
    }
}

/** A performer as a choice: her face and name, a gold ring around the chosen one. */
@Composable
private fun FaceChip(p: Performer, on: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Surface(
        onClick = onClick, modifier = modifier, shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent, contentColor = if (on) Fav.text else Fav.muted, focusedContainerColor = Fav.focus, focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus, pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        Row(Modifier.padding(start = 4.dp, end = 12.dp, top = 3.dp, bottom = 3.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(38.dp).background(if (on) Fav.gold else Color.Transparent, CircleShape).padding(2.dp)) {
                FavImage(p.cover, 40.dp, 40.dp, Modifier.size(34.dp).clip(CircleShape), placeholder = initials(p.name))
            }
            Spacer(Modifier.width(8.dp))
            Text(p.name, style = MaterialTheme.typography.labelLarge, maxLines = 1)
        }
    }
}

// ── «فلترة» ─────────────────────────────────────────────────────────────────────────────────────────

/** What the sheet offers on «من المواقع» only. */
internal class SiteFilter(
    val all: List<BrowseEntry>, val one: String, val pickOne: (String) -> Unit, val hd: Boolean, val tags: () -> Unit,
)

private class PanelFacets(
    val studios: List<Facet> = emptyList(),
    val tags: List<Facet> = emptyList(),
    val perf: List<Pair<Performer, Int>> = emptyList(),
)

@Composable
internal fun FilterPanel(
    f: BrowseFilter, tab: BrowseTab, base: List<BrowseEntry>, adults: List<Performer>, views: List<SavedView>, site: SiteFilter?,
    count: Int, capped: Boolean, activeView: String?,
    onChange: (BrowseFilter) -> Unit, onView: (SavedView) -> Unit, onClear: () -> Unit, onSave: () -> Unit, onDeleteView: (String) -> Unit, onClose: () -> Unit,
) {
    val first = remember { FocusRequester() }
    var sitePick by remember { mutableStateOf(false) }
    if (site != null && sitePick) SitePick(site.all, site.one, { site.pickOne(it); sitePick = false }) { sitePick = false }
    // facets of a few thousand entries: counted off the main thread (the sheet opens at once, they fill in)
    val facets by produceState(PanelFacets(), base, adults) {
        value = withContext(Dispatchers.Default) {
            val n = HashMap<String, Int>()
            for (e in base) for (id in e.performerIds) n[id] = (n[id] ?: 0) + 1
            PanelFacets(Browse.studios(base, 24), Browse.tags(base, 30), adults.filter { it.id in n }.sortedByDescending { n[it.id] ?: 0 }.take(30).map { it to (n[it.id] ?: 0) })
        }
    }
    SideSheet("فلترة ${tab.title}", first, onClose, footer = {
        FavButton("اعرض $count${if (capped) "+" else ""} عمل", onClose, primary = true, dense = true)
        FavButton("امسح", onClear, icon = Icons.Filled.FilterList, dense = true)
        // one button: a deleted view's own button would vanish with the focus on it
        FavButton(if (activeView != null) "احذف العرض" else "احفظ العرض", { if (activeView != null) onDeleteView(activeView) else onSave() },
            icon = if (activeView != null) Icons.Filled.Delete else Icons.Filled.BookmarkAdd, dense = true)
    }) {
        val saved = views.distinctBy { it.name }
        if (saved.isNotEmpty()) item(key = "views") {
            SheetSection("عروضي المحفوظة", activeView != null) {
                saved.forEachIndexed { i, v -> FavChip(v.name, v.name == activeView, { onView(v) }, if (i == 0) Modifier.focusRequester(first) else Modifier, dense = true) }
            }
        }
        val start = if (saved.isEmpty()) Modifier.focusRequester(first) else Modifier
        if (site != null) item(key = "site") {
            val n = f.siteTags.size + f.noTags.size
            SheetSection("الموقع والوسوم", site.one.isNotEmpty() || n > 0) {
                FavChip(site.one.ifEmpty { "كل المواقع" }, site.one.isNotEmpty(), { sitePick = true }, start, icon = Icons.Filled.Language, dense = true)
                FavChip(if (n == 0) "الوسوم" else Browse.tagLine(f), n > 0, site.tags, dense = true)
            }
        } else item(key = "source") {
            SheetSection("المصدر", f.source != SourceFilter.ALL.id) {
                SourceFilter.entries.forEachIndexed { i, s -> FavChip(s.title, f.source == s.id, { onChange(f.copy(source = s.id)) }, if (i == 0) start else Modifier, dense = true) }
            }
        }
        item(key = "quality") {
            SheetSection("الجودة", f.quality > 0) {
                for (q in listOf(0, 720, 1080, 2160)) FavChip(Browse.qualityLabel(q), f.quality == q, { onChange(f.copy(quality = q)) }, dense = true)
                if (site != null) FavChip("جودة عالية بس", site.hd, { WatchLocalPrefs.setSiteHd(!site.hd) }, dense = true)
            }
        }
        item(key = "dur") { SheetSection("المدة", f.dur != DurRange.ANY.id) { for (d in DurRange.entries) FavChip(d.title, f.dur == d.id, { onChange(f.copy(dur = d.id)) }, dense = true) } }
        item(key = "date") { SheetSection("التاريخ", f.date != DateRange.ANY.id) { for (d in DateRange.entries) FavChip(d.title, f.date == d.id, { onChange(f.copy(date = d.id)) }, dense = true) } }
        item(key = "age") {
            SheetSection("عمرها وقت التصوير", f.age != AgeThen.ANY.id) { for (a in AgeThen.entries) FavChip(a.title, f.age == a.id, { onChange(f.copy(age = a.id)) }, dense = true) }
        }
        facetSections(facets, f, tab, onChange)
    }
}

private fun LazyListScope.facetSections(facets: PanelFacets, f: BrowseFilter, tab: BrowseTab, onChange: (BrowseFilter) -> Unit) {
    // who is chosen in the row above the grid on the tabs that have one; several of them together only here
    if (facets.perf.isNotEmpty() && (!tab.hasPicker || tab == BrowseTab.Studios || f.performers.size >= 2)) item(key = "who") {
        SheetSection("الممثلات", f.performers.isNotEmpty()) {
            if (!tab.hasPicker || tab == BrowseTab.Studios) for ((p, n) in facets.perf) {
                val on = p.id in f.performers
                FavChip(p.name, on, { onChange(f.copy(performers = if (on) f.performers - p.id else f.performers + p.id)) }, secondary = "$n", dense = true)
            }
            if (f.performers.size >= 2) FavChip(if (f.allPerformers) "كلهن مع بعض" else "أي وحدة منهن", f.allPerformers, { onChange(f.copy(allPerformers = !f.allPerformers)) }, dense = true)
        }
    }
    if (tab == BrowseTab.Sites && f.performers.isNotEmpty()) item(key = "names") { SearchedNames(f.performers) }
    if (facets.studios.isNotEmpty() && tab != BrowseTab.Studios) item(key = "studio") {
        SheetSection("الاستديو", f.studio.isNotBlank()) {
            FavChip("الكل", f.studio.isBlank(), { onChange(f.copy(studio = "")) }, dense = true)
            for (s in facets.studios) {
                val on = f.studio.equals(s.value, ignoreCase = true)
                FavChip(s.value, on, { onChange(f.copy(studio = if (on) "" else s.value)) }, secondary = "${s.count}", dense = true)
            }
        }
    }
    if (facets.tags.isNotEmpty()) item(key = "tags") {
        SheetSection(if (tab == BrowseTab.Sites) "وسوم العمل" else "الوسوم", f.tags.isNotEmpty()) {
            for (t in facets.tags) {
                val on = f.tags.any { it.equals(t.value, ignoreCase = true) }
                FavChip("#" + t.value, on, { onChange(f.copy(tags = if (on) f.tags.filterNot { it.equals(t.value, ignoreCase = true) } else f.tags + t.value)) }, dense = true)
            }
        }
    }
}

/** Every name the chosen ones are looked for under. */
@Composable
private fun SearchedNames(ids: List<String>) {
    val lines by produceState(emptyList<String>(), ids) {
        value = withContext(Dispatchers.Default) {
            ids.take(6).mapNotNull { id -> Graph.library.performer(id)?.let { AliasGuard.names(it) }?.takeIf { it.size > 1 }?.joinToString(", ") }
        }
    }
    if (lines.isNotEmpty()) SheetSection("أدوّر لهن بهالأسماء", false) {
        for (l in lines) Text(l, style = FavType.meta, color = Fav.text, modifier = Modifier.padding(horizontal = 11.dp))
    }
}

/** One site only: each with how many results it gave. */
@Composable
private fun SitePick(all: List<BrowseEntry>, now: String, pick: (String) -> Unit, close: () -> Unit) {
    val options = remember(all) {
        all.flatMap { e -> (listOf(e.siteName) + e.siteHit?.others?.map { it.site.name }.orEmpty()).distinct() }.filter { it.isNotEmpty() }
            .groupingBy { it }.eachCount().toList().sortedByDescending { it.second }.map { (n, c) -> Choice(n, "$n   $c") }
    }
    ChoiceDialog("نتايج من موقع واحد", options, now, "كل المواقع", { pick(it?.id.orEmpty()) }, close)
}
