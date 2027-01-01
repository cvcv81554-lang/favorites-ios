@file:OptIn(ExperimentalFoundationApi::class)

package com.favlib.tv.ui.screens

import com.favlib.tv.ui.menus.Say
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.PageScroll
import com.favlib.tv.ui.components.HeroTitle
import com.favlib.tv.ui.components.HeroFrame
import com.favlib.tv.ui.components.Facts
import androidx.tv.material3.Icon
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.gestures.LocalBringIntoViewSpec
import androidx.compose.foundation.ExperimentalFoundationApi
import com.favlib.tv.ui.components.returning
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.CheckCircle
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
import androidx.compose.ui.text.style.TextOverflow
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
import com.favlib.tv.ui.components.Fmt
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
    val snap by com.favlib.tv.ui.rememberWorks()
    // a site work leaves the lists with «ما شفته»; its open page keeps it, to take that back
    var kept by remember(key) { mutableStateOf<Work?>(null) }
    val marks = com.favlib.tv.sites.SiteMarks.state.collectAsState().value
    val w = remember(snap, key) { Graph.library.work(key) } ?: remember(kept, marks) {
        kept?.takeIf { it.fromSite }?.let { k ->
            val v = com.favlib.tv.sites.SiteWorks.stars(k.page)
            k.copy(seen = false, wd = "", stars = v, r = v.roundToInt(), q = marks.saved.any { it.page in k.pages })
        }
    }
    LaunchedEffect(w) { if (w != null) kept = w }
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
    val off = marks.ignored
    val menu = com.favlib.tv.ui.menus.rememberCardMenu(nav)
    val extras by rememberDerived(snap, key, off) { x ->
        val all = x.snap.works.filter { !it.fromSite && !com.favlib.tv.watch.Ignored.work(it, off) }
        val sim = similarWorks(w, all, x.today)
        WorkExtras(
            similar = sim,
            studio = studioWorks(w, all, excluding = sim.map { it.key }.toSet(), limit = 10),
            unseen = w.who.associateWith { id -> x.worksOf(id).count { !it.seen && !it.fromSite && x.released(it) } },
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
    var asking by remember { mutableStateOf(false) }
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

    val head by remember { derivedStateOf { listState.firstVisibleItemIndex == 0 && listState.firstVisibleItemScrollOffset < 200 } }
    // no picture of its own: hers
    val picture = w.p.ifEmpty { cast.firstOrNull { it.cover.isNotEmpty() }?.cover.orEmpty() }
    StagePicture(picture, if (!head) StageKind.MOOD else if (w.p.isEmpty()) StageKind.PORTRAIT else StageKind.HERO)
    Box(Modifier.fillMaxSize()) {
        if (heroOn && atTop) HeroFrame { TrailerHero(trailer, Modifier.fillMaxSize()) }
        CompositionLocalProvider(LocalBringIntoViewSpec provides PageScroll) { if (listReady) LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(bottom = 48.dp)) {
            item(key = "header") {
                Column(Modifier.bringIntoViewOnFocus().padding(start = Dims.start, end = Dims.padH, top = 52.dp).width(580.dp)) {
                    HeroTitle(w.t.ifEmpty { "بدون عنوان" })
                    val released = when {
                        !upcoming -> Fmt.workDate(w)
                        else -> daysUntilDate(w.d, today).let { days ->
                            when {
                                days != null && days in 0..1 -> countdownLabel(days)
                                days != null && days > 1 -> "ينزل ${Fmt.date(w.d)}، ${countdownLabel(days)}"
                                w.d.isNotEmpty() -> "ينزل ${Fmt.date(w.d)}"
                                else -> "قادم"
                            }
                        }
                    }
                    Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(20.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (w.rated > 0) Stars(w.rated, 20.dp)
                        Facts(listOf(if (w.fromSite) "من ${w.site}" else w.s, released, Fmt.duration(w.minutes * 60)))
                    }
                    if (w.seen) Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Fav.ok, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(com.favlib.tv.ui.menus.seenLabel(w), style = FavType.meta, color = Fav.text)
                    }
                    if (w.ds.isNotBlank()) Text(
                        w.ds, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 10.dp),
                    )
                    if (w.tg.isNotEmpty()) Text(
                        w.tg.take(6).joinToString("، "), style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 6.dp),
                    )
                    Row(Modifier.padding(top = 20.dp).height(46.dp), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (!upcoming) {
                            FavButton(
                                if (play == PlayState.Searching || smart.busy != null) "أدوّر على رابط…" else if (w.key in com.favlib.tv.cloud.Cloud.state.collectAsState().value.works) "شغّل من MEGA" else "شغّل",
                                {
                                    // one tap: the best source (add-on / Real-Debrid link, else the best site match);
                                    // «اسألني كل مرة» brings back the question
                                    if (w.fromSite) { com.favlib.tv.sites.SiteWorks.offer(w); nav.web(w.page, w.t) }
                                    else if (play is PlayState.Searching || smart.busy != null) Unit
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
                        FavButton(
                            Say.queue(w.q),
                            { if (w.fromSite) com.favlib.tv.sites.SiteWorks.queue(w) else Graph.library.setWorkQueued(w.key, !w.q) },
                            (if (upcoming) Modifier.focusRequester(firstFocus) else Modifier).focusKey(mem, "queue"),
                            icon = if (w.q) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder, primary = upcoming,
                        )
                        // Not out yet: nothing to mark as seen (kept only to undo an old mark).
                        if (!upcoming || w.seen) {
                            FavButton(
                                Say.seen(w.seen),
                                { if (w.seen) com.favlib.tv.ui.menus.RateOn.mark(w.key, null) else asking = true },
                                Modifier.focusKey(mem, "seen"),
                                icon = if (w.seen) Icons.Filled.CheckCircle else Icons.Outlined.CheckCircle,
                                iconTint = if (w.seen) Fav.ok else null, brief = true,
                            )
                        }
                        FavButton(
                            Say.rate(w.rated > 0),
                            { rating = true },
                            Modifier.focusKey(mem, "rate"),
                            icon = Icons.Filled.Star,
                        )
                        EndButton(w, nav, Modifier.focusKey(mem, "end"))
                        if (w.fromSite) FavButton("مثل هذا", { com.favlib.tv.sites.SiteWorks.offer(w); nav.similar(w.page) }, Modifier.focusKey(mem, "like"), icon = Icons.Filled.AutoAwesome, brief = true)
                    }
                    when (val s = play) {
                        is PlayState.Found -> {
                            Spacer(Modifier.height(12.dp))
                            FavButton("كل المصادر", { nav.watchItem(s.item.key) }, Modifier.focusKey(mem, "sources"), icon = Icons.Filled.VideoLibrary)
                        }
                        PlayState.NotFound -> {
                            Spacer(Modifier.height(12.dp))
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("ما لقيت له مصدر في إضافاتك.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                                Spacer(Modifier.width(12.dp))
                                FavButton("ابحث بالعنوان", { nav.watchSearch(w.t.ifEmpty { w.s }) }, Modifier.focusKey(mem, "search"), icon = Icons.Filled.Search)
                            }
                        }
                        else -> Unit
                    }
                }
            }
            if (w.fromSite) item(key = "stills") {
                val hit = remember(w.page) { com.favlib.tv.sites.SitePlay.hit(w.page) ?: com.favlib.tv.sites.SiteWorks.hit(w) }
                if (hit != null) com.favlib.tv.ui.sites.StillsRow(w.page, hit, mem) { t ->
                    com.favlib.tv.sites.SiteWorks.offer(w); com.favlib.tv.player.StartAt.ask(w.page, t); nav.web(w.page, w.t)
                }
            }
            if (cast.isNotEmpty()) item(key = "cast") {
                Shelf("الممثلات", cast, { it.id }) { p ->
                    PerformerCard(
                        p, { nav.performer(p.id) }, Modifier.focusKey(mem, "p:${p.id}"),
                        width = 108.dp, onLongClick = { menu.performer(p) },
                        subtitle = listOfNotNull(
                            // her age in this work, and how many of hers he hasn't seen
                            ageAt(p.birth, w.d)?.let { "$it سنة" },
                            extras?.unseen?.get(p.id)?.takeIf { it > 0 }?.let { "$it جديدة" },
                        ).joinToString("   ").ifEmpty { null },
                    )
                }
            }
            if (!w.fromSite) item(key = "clips") { com.favlib.tv.ui.clips.WorkClips(w, nav, mem) }
            val ex = extras
            if (ex != null && ex.similar.isNotEmpty()) item(key = "similar") {
                Shelf("أعمال قريبة منه", ex.similar, { it.key }) { o ->
                    WorkCard(o, { nav.work(o.key) }, Modifier.focusKey(mem, "sim:${o.key}"), today = today, cast = ex.browser.cast(o), onLongClick = { menu.work(o, suggested = true) })
                }
            }
            if (ex != null && ex.studio.isNotEmpty()) item(key = "studio") {
                Shelf("المزيد من ${w.s}", ex.studio, { it.key }) { o ->
                    WorkCard(o, { nav.work(o.key) }, Modifier.focusKey(mem, "st:${o.key}"), today = today, cast = ex.browser.cast(o), onLongClick = { menu.work(o, suggested = true) })
                }
            }
        } }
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
        com.favlib.tv.ui.menus.RateDialog(remember(w.key) { com.favlib.tv.ui.menus.RateOn.of(w) }) { rating = false }
    }
    if (asking) com.favlib.tv.ui.menus.WhenMenu({ asking = false }) { wo -> asking = false; com.favlib.tv.ui.menus.RateOn.mark(w.key, wo) }
}

/** Her age on the work's release date. */
private fun ageAt(birth: String, workDate: String): Int? {
    val b = Fmt.parse(birth) ?: return null
    val d = Fmt.parse(workDate) ?: return null
    val y = java.time.Period.between(b, d).years
    return if (y in 18..80) y else null
}
