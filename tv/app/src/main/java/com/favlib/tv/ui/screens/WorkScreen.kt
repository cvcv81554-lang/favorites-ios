@file:OptIn(ExperimentalLayoutApi::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.components.returning
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.MovieFilter
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.WorkBrowser
import com.favlib.tv.ui.countdownLabel
import com.favlib.tv.ui.daysUntilDate
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.similarWorks
import com.favlib.tv.ui.studioWorks
import com.favlib.tv.ui.watch.TrailerHero
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InfoChip
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.StarPickerDialog
import com.favlib.tv.ui.components.Stars
import com.favlib.tv.ui.components.WorkCard
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.watch.WatchApi
import com.favlib.tv.watch.WatchLocalPrefs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** Rows under the work, computed off the main thread once per snapshot. */
private class WorkExtras(
    val similar: List<Work>,
    val studio: List<Work>,
    /** Unseen released works per performer of this work. */
    val unseen: Map<String, Int>,
    val browser: WorkBrowser,
)

private sealed interface PlayState {
    data object Idle : PlayState
    data object Searching : PlayState
    data class Found(val item: WatchItem) : PlayState
    data object NotFound : PlayState
}

@Composable
fun WorkScreen(key: String, nav: AppNav) {
    val snap by rememberSnapshot()
    val w = remember(snap, key) { Graph.library.work(key) }
    val backFocus = remember { FocusRequester() }
    if (w == null) {
        InitialFocus(null, backFocus)
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(
                Icons.Filled.MovieFilter, "ما لقيت هالعمل", "يمكن انحذف أو اندمج مع عمل ثاني في جوالك.",
                actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = backFocus,
            )
        }
        return
    }
    val cast = remember(snap, key) { w.who.mapNotNull { Graph.library.performer(it) } }
    val today = remember { Fmt.today() }
    val upcoming = w.upc || (w.date.isNotEmpty() && w.date > today)
    val off = com.favlib.tv.sites.SiteMarks.state.collectAsState().value.ignored
    val menu = com.favlib.tv.ui.components.rememberSuggestMenu()
    val extras by rememberDerived(snap, key, off) { x ->
        val all = x.snap.works.filter { !com.favlib.tv.watch.Ignored.work(it, off) }
        val sim = similarWorks(w, all, x.today)
        WorkExtras(
            similar = sim,
            studio = studioWorks(w, all, excluding = sim.map { it.key }.toSet(), limit = 10),
            unseen = w.who.associateWith { id -> x.worksOf(id).count { !it.seen && x.released(it) } },
            browser = WorkBrowser.of(x),
        )
    }
    // the trailer, muted and looping behind the header: after ~1.5 s while the top of the page is on screen
    val trailerWanted by WatchLocalPrefs.trailerHero.collectAsState()
    val trailerOn = trailerWanted && com.favlib.tv.diag.Perf.backdrops
    val trailer = w.tr.takeIf { it.startsWith("https://") } ?: ""
    val listState = rememberLazyListState()
    val atTop by remember { derivedStateOf { listState.firstVisibleItemIndex == 0 } }
    var heroOn by remember(key) { mutableStateOf(false) }
    var resumed by remember { mutableStateOf(0) }
    LaunchedEffect(trailer, trailerOn, atTop, resumed) {
        if (trailer.isEmpty() || !trailerOn || !atTop) { heroOn = false; return@LaunchedEffect }
        if (!heroOn) { delay(1_500); heroOn = true }
    }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_STOP) heroOn = false
            if (e == Lifecycle.Event.ON_START) resumed++
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }
    val mem = rememberFocusMemory()
    val firstFocus = remember { FocusRequester() }
    var play by remember { mutableStateOf<PlayState>(PlayState.Idle) }
    var rating by remember { mutableStateOf(false) }
    var choose by remember { mutableStateOf(false) }
    val smart = com.favlib.tv.ui.watch.rememberSmartPlay(nav)
    val scope = rememberCoroutineScope()
    val listReady = extras != null || !mem.returning
    InitialFocus(mem, firstFocus, ready = listReady)

    fun startPlay(work: Work) {
        when (val s = play) {
            is PlayState.Found -> nav.play(PlayRequest(s.item.key))
            PlayState.Searching -> Unit
            else -> {
                play = PlayState.Searching
                scope.launch {
                    val item = runCatching { WatchApi.findForWork(work) }.getOrNull()
                    play = if (item != null) PlayState.Found(item) else PlayState.NotFound
                    if (item != null) nav.play(PlayRequest(item.key))
                }
            }
        }
    }

    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    Box(Modifier.fillMaxSize()) {
        // Backdrop at the end side, blended into the background.
        if (w.p.isNotEmpty() || heroOn) {
            Box(Modifier.align(Alignment.TopEnd).width(520.dp).height(300.dp)) {
                if (w.p.isNotEmpty()) FavImage(w.p, 520.dp, 300.dp, Modifier.fillMaxSize(), alignment = Alignment.Center)
                if (heroOn) TrailerHero(trailer, Modifier.fillMaxSize())
                val edge = if (rtl) listOf(Color.Transparent, Fav.bg.copy(alpha = 0.6f), Fav.bg) else listOf(Fav.bg, Fav.bg.copy(alpha = 0.6f), Color.Transparent)
                Box(Modifier.fillMaxSize().background(Brush.horizontalGradient(edge)))
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Transparent, Fav.bg))))
            }
        }
        if (listReady) LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(bottom = 48.dp)) {
            item(key = "header") {
                Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.padH, end = Dims.padH, top = 36.dp).width(560.dp)) {
                    if (w.s.isNotEmpty()) Text(w.s, style = MaterialTheme.typography.titleSmall, color = Fav.muted)
                    Text(
                        w.t.ifEmpty { "بدون عنوان" }, style = FavType.pageTitle, color = Fav.text,
                        maxLines = 2, overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(10.dp))
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        if (upcoming) {
                            val days = daysUntilDate(w.d, today)
                            InfoChip(
                                when {
                                    days != null && days in 0..1 -> countdownLabel(days)
                                    days != null && days > 1 -> "ينزل ${Fmt.date(w.d)} · ${countdownLabel(days)}"
                                    w.d.isNotEmpty() -> "ينزل ${Fmt.date(w.d)}"
                                    else -> "قادم"
                                },
                                icon = Icons.Filled.Event,
                            )
                        } else if (Fmt.workDate(w).isNotEmpty()) InfoChip(Fmt.workDate(w))
                        if (w.minutes > 0) InfoChip(Fmt.duration(w.minutes * 60))
                        if (w.seen) InfoChip(if (w.wd.isNotEmpty()) "شفته ${Fmt.date(w.wd)}" else "شفته", icon = Icons.Filled.CheckCircle)
                        for (t in w.tg.take(8)) InfoChip("#$t")
                    }
                    if (w.r > 0) {
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("تقييمك", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                            Spacer(Modifier.width(8.dp))
                            Stars(w.r.toDouble(), 18.dp)
                        }
                    }
                    if (w.ds.isNotBlank()) {
                        Spacer(Modifier.height(12.dp))
                        Text(w.ds, style = MaterialTheme.typography.bodyMedium, color = Fav.text.copy(alpha = 0.85f), maxLines = 4, overflow = TextOverflow.Ellipsis)
                    }
                    Spacer(Modifier.height(20.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (!upcoming) {
                            FavButton(
                                if (play == PlayState.Searching || smart.busy != null) "يدوّر…" else if (w.key in com.favlib.tv.cloud.Cloud.state.collectAsState().value.works) "شغّل · MEGA" else "شغّل",
                                {
                                    // one tap: the best source (add-on / Real-Debrid link, else the best site match);
                                    // «اسألني كل مرة» brings back the question
                                    if (play is PlayState.Searching || smart.busy != null) Unit
                                    else if (com.favlib.tv.watch.WatchLocalPrefs.askSource.value) choose = true
                                    else smart.auto(
                                        com.favlib.tv.watch.BrowseEntry(
                                            id = "w:" + w.key, title = w.t, date = w.date, durSec = w.minutes * 60,
                                            performerIds = w.who, studio = w.s, workKey = w.key,
                                        ),
                                    )
                                },
                                Modifier.focusRequester(firstFocus).focusKey(mem, "play"),
                                icon = Icons.Filled.PlayArrow, primary = true,
                            )
                        }
                        // Not out yet: nothing to mark as seen (kept only to undo an old mark).
                        if (!upcoming || w.seen) {
                            FavButton(
                                if (w.seen) "شفته" else "علّم إنك شفته",
                                { Graph.library.setWorkSeen(w.key, !w.seen) },
                                Modifier.focusKey(mem, "seen"),
                                icon = if (w.seen) Icons.Filled.CheckCircle else Icons.Outlined.CheckCircle,
                                iconTint = if (w.seen) Fav.ok else null,
                            )
                        }
                        FavButton(
                            if (w.q) "بقائمة المشاهدة" else "للمشاهدة",
                            { Graph.library.setWorkQueued(w.key, !w.q) },
                            (if (upcoming) Modifier.focusRequester(firstFocus) else Modifier).focusKey(mem, "queue"),
                            icon = if (w.q) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder, primary = upcoming,
                        )
                        FavButton(
                            if (w.r > 0) "تقييمك ${w.r}" else "قيّمه",
                            { rating = true },
                            Modifier.focusKey(mem, "rate"),
                            icon = Icons.Filled.Star,
                        )
                    }
                    when (val s = play) {
                        is PlayState.Found -> {
                            Spacer(Modifier.height(12.dp))
                            FavButton("المصادر والجودة", { nav.watchItem(s.item.key) }, Modifier.focusKey(mem, "sources"), icon = Icons.Filled.VideoLibrary)
                        }
                        PlayState.NotFound -> {
                            Spacer(Modifier.height(12.dp))
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("ما لقيت مصدر لهالعمل في إضافاتك.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                                Spacer(Modifier.width(12.dp))
                                FavButton("ابحث بالعنوان", { nav.watchSearch(w.t.ifEmpty { w.s }) }, Modifier.focusKey(mem, "search"), icon = Icons.Filled.Search)
                            }
                        }
                        else -> Unit
                    }
                }
            }
            if (cast.isNotEmpty()) item(key = "cast") {
                Shelf("الممثلات", cast, { it.id }) { p ->
                    PerformerCard(
                        p, { nav.performer(p.id) }, Modifier.focusKey(mem, "p:${p.id}"),
                        width = 148.dp,
                        subtitle = listOfNotNull(
                            // Short enough for a 148dp card (124 cut it): age in this work · her unseen count.
                            ageAt(p.birth, w.d)?.let { "$it سنة" },
                            extras?.unseen?.get(p.id)?.takeIf { it > 0 }?.let { "$it جديدة" },
                        ).joinToString(" · ").ifEmpty { null },
                    )
                }
            }
            val ex = extras
            if (ex != null && ex.similar.isNotEmpty()) item(key = "similar") {
                Shelf("أعمال قريبة منه", ex.similar, { it.key }) { o ->
                    WorkCard(o, { nav.work(o.key) }, Modifier.focusKey(mem, "sim:${o.key}"), today = today, cast = ex.browser.cast(o), onLongClick = { menu.work(o) { nav.work(o.key) } })
                }
            }
            if (ex != null && ex.studio.isNotEmpty()) item(key = "studio") {
                Shelf("المزيد من ${w.s}", ex.studio, { it.key }) { o ->
                    WorkCard(o, { nav.work(o.key) }, Modifier.focusKey(mem, "st:${o.key}"), today = today, cast = ex.browser.cast(o), onLongClick = { menu.work(o) { nav.work(o.key) } })
                }
            }
            item(key = "space") { Spacer(Modifier.fillMaxWidth().size(1.dp)) }
        }
    }

    if (choose) {
        com.favlib.tv.ui.sites.SourceChoiceDialog(
            title = w.t,
            onCloud = if (w.key in com.favlib.tv.cloud.Cloud.state.value.works) ({ choose=false; com.favlib.tv.cloud.Cloud.play(w.key,nav); Unit }) else null,
            onRd = { choose = false; startPlay(w) },
            onSites = {
                choose = false
                nav.sites(com.favlib.tv.ui.sites.siteQueryFor(w.t, cast.map { it.name }, w.s, w.du, w.u))
            },
            onDismiss = { choose = false },
        )
    }
    if (rating) {
        StarPickerDialog(
            title = "تقييمك للعمل",
            initial = w.r.toDouble(),
            step = 1.0,
            onDismiss = { rating = false },
            onSave = { v -> Graph.library.rateWork(w.key, v.roundToInt()); rating = false },
        )
    }
}

/** Her age on the work's release date. */
private fun ageAt(birth: String, workDate: String): Int? {
    val b = Fmt.parse(birth) ?: return null
    val d = Fmt.parse(workDate) ?: return null
    val y = java.time.Period.between(b, d).years
    return if (y in 18..80) y else null
}
