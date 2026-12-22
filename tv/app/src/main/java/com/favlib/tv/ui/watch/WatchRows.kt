package com.favlib.tv.ui.watch

import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.Duo
import com.favlib.tv.watch.HomeCat
import com.favlib.tv.watch.WatchApi
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.Addons
import com.favlib.tv.watch.WatchFeed
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

// Library-work rows of the watch home (wide cards), the duo section and the category bar.

private val WIDE = Dims.card16x9

/** How long OK on a library work searches the add-ons for a link before opening the work page instead. */
private const val FIND_TIMEOUT_MS = 6_000L

/**
 * Opens a library work in the watch section: the matching add-on item when known (feed, history, queue),
 * else a search through WatchApi.findForWork (≤ 6 s), else (and always without add-ons) the library work page.
 */
class WorkOpener(
    private val nav: AppNav,
    private val scope: kotlinx.coroutines.CoroutineScope,
    private val index: Map<String, WatchItem>,
    private val context: Context,
) {
    var opening by mutableStateOf<String?>(null)
        private set

    fun known(w: Work): WatchItem? = index[w.key]

    fun open(w: Work) {
        known(w)?.let { WatchCache.put(it); nav.watchItem(it.key); return }
        // no add-on to search: straight to the library work page
        if (Addons.enabled().isEmpty()) { nav.work(w.key); return }
        if (opening != null) return
        opening = w.key
        scope.launch {
            val found = quietly { withTimeoutOrNull(FIND_TIMEOUT_MS) { WatchApi.findForWork(w) } }   // cancelled = the screen was left
            opening = null
            if (found != null) { WatchCache.put(found); nav.watchItem(found.key) } else {
                // a system toast survives the navigation, so it is still readable on the work page
                Toast.makeText(context, "ما لقيت رابط — فتحت صفحة العمل", Toast.LENGTH_SHORT).show()
                nav.work(w.key)
            }
        }
    }
}

@Composable
fun rememberWorkOpener(nav: AppNav): WorkOpener {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current.applicationContext
    val feed by WatchFeed.items.collectAsState()
    val history by Graph.watch.history.collectAsState()
    val queue by Graph.watch.queue.collectAsState()
    val index = remember(feed, history, queue) {
        val m = HashMap<String, WatchItem>()
        for (x in feed) x.workKey?.let { m.putIfAbsent(it, x) }
        for (h in history.values) h.item.workKey?.let { m.putIfAbsent(it, h.item) }
        for (x in queue.items) x.workKey?.let { m.putIfAbsent(it, x) }
        m
    }
    return remember(index) { WorkOpener(nav, scope, index, context) }
}

/** Wide 16:9 library work card: image, title, studio · date (16 sp). Only a small check when seen. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun WideWorkCard(
    w: Work,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    busy: Boolean = false,
    width: Dp = WIDE,
    focusRequester: FocusRequester? = null,
) {
    val shape = RoundedCornerShape(12.dp)
    val hero = LocalHero.current
    val withFocus = if (focusRequester != null) modifier.focusRequester(focusRequester) else modifier
    Card(
        onClick = onClick,
        modifier = (if (hero != null) withFocus.onFocusChanged { if (it.isFocused) hero.show(Hero.of(w)) } else withFocus).width(width),
        shape = CardDefaults.shape(shape = shape),
        colors = CardDefaults.colors(containerColor = Fav.surface, contentColor = Fav.text, focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape)),
    ) {
        Box(Modifier.fillMaxWidth().height(width * 9 / 16)) {
            FavImage(w.p, width, width * 9 / 16, Modifier.fillMaxSize(), alignment = Alignment.Center)
            if (w.seen && !busy) {
                Box(Modifier.fillMaxSize().background(Color(0x59000000)))
                SeenBadge(Modifier.align(Alignment.TopEnd).padding(8.dp))
            }
            if (busy) {
                Box(Modifier.fillMaxSize().background(Color(0x99000000)), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Spinner(36.dp)
                        Text("أدوّر على رابط…", style = MaterialTheme.typography.bodySmall, color = Color.White)
                    }
                }
            }
        }
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            Text(w.t.ifEmpty { "بدون عنوان" }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val meta = Fmt.meta(w.s, Fmt.workDate(w))
            if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** A titled row of library works. Hidden below [minItems] works (3; a duo's works show from 2). */
@Composable
fun WorksRow(
    title: String,
    sub: String?,
    works: List<Work>,
    opener: WorkOpener,
    mem: FocusMemory?,
    rowKey: String,
    first: FocusRequester? = null,
    minItems: Int = 3,
) {
    if (works.size < minItems) return
    Column {
        RowTitle(title, sub)
        LazyRow(
            contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            itemsIndexed(works, key = { _, it -> it.key }) { i, w ->
                WideWorkCard(
                    w = w,
                    onClick = { opener.open(w) },
                    modifier = Modifier.focusKey(mem, "$rowKey|${w.key}"),
                    busy = opener.opening == w.key,
                    focusRequester = if (i == 0) first else null,
                )
            }
        }
    }
}

/** Pair card: the two performers side by side, «A و B», how many works together. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun PairCard(
    a: String,
    b: String,
    coverA: String,
    coverB: String,
    works: List<Work>,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier,
) {
    val shape = RoundedCornerShape(12.dp)
    val hero = LocalHero.current
    val count = works.size
    Card(
        onClick = onClick,
        modifier = (if (hero != null) modifier.onFocusChanged { if (it.isFocused) hero.show(Hero.pair(a, b, works)) } else modifier).width(WIDE),
        shape = CardDefaults.shape(shape = shape),
        colors = CardDefaults.colors(
            containerColor = if (selected) Fav.wine else Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
        ),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(
            border = if (selected) Border(border = BorderStroke(2.dp, Fav.gold.copy(alpha = 0.5f)), shape = shape) else Border.None,
            focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape),
        ),
    ) {
        Row(Modifier.fillMaxWidth().height(WIDE * 9 / 16)) {
            FavImage(coverA, WIDE / 2, WIDE * 9 / 16, Modifier.weight(1f).fillMaxHeight(), placeholder = initials(a))
            Box(Modifier.width(2.dp).fillMaxHeight().background(Brush.verticalGradient(listOf(Fav.gold, Fav.wine))))
            FavImage(coverB, WIDE / 2, WIDE * 9 / 16, Modifier.weight(1f).fillMaxHeight(), placeholder = initials(b))
        }
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            Text(Fmt.iso(a) + " و " + Fmt.iso(b), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(Fmt.works(count) + " مع بعض", style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1)
        }
    }
}

/** «ثنائيات مفضلة»: OK on a pair shows that pair's works (2 or more) in the row under it. */
@Composable
fun DuoSection(duos: List<Duo>, opener: WorkOpener, mem: FocusMemory?, first: FocusRequester? = null) {
    if (duos.size < 3) return
    var sel by remember(duos) { mutableIntStateOf(0) }
    val cur = duos.getOrNull(sel) ?: duos.first()
    val names = remember(duos) {
        duos.associate { d ->
            Pair(d.a + "|" + d.b, Pair(Graph.library.performer(d.a), Graph.library.performer(d.b)))
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RowTitle("ثنائيات مفضلة")
        LazyRow(
            contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            itemsIndexed(duos, key = { _, d -> d.a + "|" + d.b }) { i, d ->
                val pp = names[d.a + "|" + d.b]
                PairCard(
                    a = pp?.first?.name ?: "", b = pp?.second?.name ?: "",
                    coverA = pp?.first?.cover ?: "", coverB = pp?.second?.cover ?: "",
                    works = d.works, selected = i == sel, onClick = { sel = i },
                    modifier = Modifier.focusKey(mem, "duo|" + d.a + "|" + d.b)
                        .then(if (i == 0 && first != null) Modifier.focusRequester(first) else Modifier),
                )
            }
        }
        val pp = names[cur.a + "|" + cur.b]
        WorksRow(
            Fmt.iso(pp?.first?.name ?: "") + " و " + Fmt.iso(pp?.second?.name ?: ""),
            null,
            cur.works, opener, mem, "duoWorks",
            minItems = 2,
        )
    }
}

private val CATS = listOf(
    Pair<HomeCat?, String>(null, "الكل"),
    Pair<HomeCat?, String>(HomeCat.ForYou, "لك"),
    Pair<HomeCat?, String>(HomeCat.Performers, "ممثلات"),
    Pair<HomeCat?, String>(HomeCat.Studios, "استديوهات"),
    Pair<HomeCat?, String>(HomeCat.Duos, "ثنائيات"),
    Pair<HomeCat?, String>(HomeCat.Watchlist, "للمشاهدة"),
)

/** Compact category bar: OK filters the rows (OK on the selected one shows everything again). Scrolls if narrow. */
@Composable
fun CategoryBar(selected: HomeCat?, onSelect: (HomeCat?) -> Unit, mem: FocusMemory?, modifier: Modifier = Modifier) {
    Row(
        modifier.horizontalScroll(rememberScrollState()).padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        for ((cat, label) in CATS) {
            FavChip(
                label,
                selected = cat == selected,
                onClick = { onSelect(if (cat == selected) null else cat) },
                modifier = Modifier.focusKey(mem, "cat|" + (cat?.name ?: "all")),
            )
        }
    }
}
