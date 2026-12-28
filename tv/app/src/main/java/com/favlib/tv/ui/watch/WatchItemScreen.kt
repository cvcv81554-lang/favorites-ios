package com.favlib.tv.ui.watch

import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.StageKind
import com.favlib.tv.ui.components.StagePicture
import com.favlib.tv.ui.components.PlainCard
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.Facts
import com.favlib.tv.ui.components.HeroTitle
import com.favlib.tv.ui.components.HeroFrame
import androidx.compose.material.icons.filled.Person
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.flow.collectLatest
import androidx.compose.runtime.snapshotFlow
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import android.os.SystemClock
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.AddonMeta
import com.favlib.tv.watch.AddonStream
import com.favlib.tv.watch.Addons
import com.favlib.tv.watch.LinkMemory
import com.favlib.tv.watch.Prefetch
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchLocalPrefs
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.canPlay
import com.favlib.tv.watch.fmtBytes
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.qualityLabel
import com.favlib.tv.watch.resLabel
import com.favlib.tv.watch.streamWhy
import kotlinx.coroutines.delay

/** One add-on work: backdrop, title, performers, actions and the ordered stream list. */
@Composable
fun WatchItemScreen(itemKey: String, nav: AppNav) {
    val ctx = LocalContext.current
    val item = remember(itemKey) { WatchCache.get(itemKey) }
    if (item == null) {
        NotFound(nav)
        return
    }
    val history by Graph.watch.history.collectAsState()
    val queue by Graph.watch.queue.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    var streams by remember(itemKey) { mutableStateOf(WatchFeed.cachedStreams(itemKey)) }
    var streamsDone by remember(itemKey) { mutableStateOf(false) }
    var reload by remember(itemKey) { mutableIntStateOf(0) }
    var details by remember(itemKey) { mutableStateOf<AddonMeta?>(null) }

    LaunchedEffect(itemKey, reload) {
        WatchFeed.attach(ctx)
        streamsDone = false
        try {
            WatchFeed.streams(item, force = reload > 0).collect { streams = it }
        } catch (e: Exception) {
            if (e is kotlin.coroutines.cancellation.CancellationException) throw e
        }
        streamsDone = true
    }
    LaunchedEffect(itemKey) { details = WatchFeed.details(item) }
    // instant start: the page itself counts as focus on this item
    DisposableEffect(itemKey) {
        Prefetch.focus(item)
        onDispose { Prefetch.blur(item) }
    }
    val readyKeys by Prefetch.readyKeys.collectAsState()
    val instant = item.key in readyKeys

    val pr = history[item.key]
    val resumable = pr != null && !pr.done && pr.pos >= 20
    val inQueue = queue.items.any { it.key == item.key }
    val work = remember(item.workKey, lib) { item.workKey?.let { k -> try { Graph.library.work(k) } catch (e: Exception) { null } } }
    val seen = pr?.done == true || work?.seen == true
    var asking by remember { mutableStateOf(false) }
    if (asking) com.favlib.tv.ui.menus.WhenMenu({ asking = false }) { wo -> asking = false; mark(item, wo) }
    val playable = remember(streams) { streams.orEmpty().filter { canPlay(it) }.distinctBy { it.id }.take(60) }
    val best = playable.firstOrNull()
    val names = remember(item.key, lib) { item.performerIds.mapNotNull { id -> try { Graph.library.performer(id) } catch (e: Exception) { null } } }
    val desc = details?.description?.takeIf { it.isNotBlank() } ?: item.metas.firstOrNull { it.description.isNotBlank() }?.description ?: ""
    val backdrop = item.metas.firstOrNull { it.background.isNotEmpty() }?.background ?: item.poster

    val playFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        delay(80)
        playFocus.tryFocus()
    }

    // trailer behind the hero: after ~1.5 s without keys, while the top of the page is on screen
    val trailerWanted by WatchLocalPrefs.trailerHero.collectAsState()
    val trailerOn = trailerWanted && com.favlib.tv.diag.Perf.backdrops
    val trailer = work?.tr?.takeIf { it.startsWith("https://") } ?: ""
    val listState = rememberLazyListState()
    val head by remember { derivedStateOf { listState.firstVisibleItemIndex == 0 && listState.firstVisibleItemScrollOffset < 160 } }
    // without a picture of its own: the library work's, hers, or only the colours of his best rated
    val own = httpsRef(backdrop).ifEmpty { work?.p.orEmpty() }
    val hers = names.firstOrNull { it.cover.isNotEmpty() }?.cover.orEmpty()
    val any = remember(lib) { lib.performers.filter { it.cover.isNotEmpty() }.maxByOrNull { it.rating }?.cover.orEmpty() }
    StagePicture(own.ifEmpty { hers }.ifEmpty { any }, if (!head || (own + hers).isEmpty()) StageKind.MOOD else if (own.isEmpty()) StageKind.PORTRAIT else StageKind.HERO)
    val atTop by remember { derivedStateOf { listState.firstVisibleItemIndex <= 2 } }
    var lastKey by remember { mutableLongStateOf(0L) }
    var heroOn by remember(itemKey) { mutableStateOf(false) }
    // snapshotFlow: a key press must not recompose the whole page
    LaunchedEffect(trailer, trailerOn) {
        if (trailer.isEmpty() || !trailerOn) { heroOn = false; return@LaunchedEffect }
        snapshotFlow { atTop to lastKey }.collectLatest { (top, _) ->
            if (!top) heroOn = false else if (!heroOn) { delay(1_500); heroOn = true }
        }
    }
    // the app went to the background: no trailer until it is back (and idle again)
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val obs = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_STOP) heroOn = false
            if (e == Lifecycle.Event.ON_START) lastKey = SystemClock.uptimeMillis()
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    var choose by remember { mutableStateOf<Double?>(null) }
    val smart = rememberSmartPlay(nav)
    val entry = remember(item) {
        com.favlib.tv.watch.BrowseEntry(
            id = item.key, title = item.title, date = item.date, performerIds = item.performerIds, studio = item.studio,
            workKey = item.workKey, itemKey = item.key,
        )
    }
    choose?.let { at ->
        com.favlib.tv.ui.sites.SourceChoiceDialog(
            title = item.title,
            onCloud = if (item.workKey in com.favlib.tv.cloud.Cloud.state.value.works) ({ choose=null; smart.cloud(entry); Unit }) else null,
            onRd = { choose = null; WatchCache.put(item); nav.play(PlayRequest(itemKey = item.key, startAt = at)) },
            onSites = {
                choose = null
                nav.sites(com.favlib.tv.ui.sites.siteQueryFor(item.title.ifEmpty { work?.t.orEmpty() }, names.map { it.name }, item.studio.ifEmpty { work?.s.orEmpty() }, work?.du ?: 0, work?.u.orEmpty()))
            },
            onDismiss = { choose = null },
        )
    }

    fun play(startAt: Double, streamId: String? = null, fromTop: Boolean = false) {
        WatchCache.put(item)
        nav.play(PlayRequest(itemKey = item.key, startAt = startAt, streamId = streamId, fromTop = fromTop))
    }

    Box(
        Modifier
            .fillMaxSize()
            .onPreviewKeyEvent { lastKey = SystemClock.uptimeMillis(); false },
    ) {
        if (heroOn && trailer.isNotEmpty() && head) HeroFrame { TrailerHero(trailer, Modifier.fillMaxSize()) }

        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 52.dp, bottom = 56.dp),
        ) {
            item(key = "title") {
                Column(Modifier.padding(start = Dims.start, end = Dims.padH).widthIn(max = 600.dp)) {
                    HeroTitle(item.title)
                    Facts(listOf(
                        item.studio, item.date.takeIf { it.isNotEmpty() }?.let { Fmt.date(it) },
                        if (item.metas.size > 1) "${item.metas.size} مصادر" else "",
                        if (work != null) "في مكتبتك" else "",
                    ), Modifier.padding(top = 10.dp))
                    com.favlib.tv.data.Captions.ready[item.key]?.let { r ->
                        Text(if (r.about.isEmpty()) "ترجمته جاهزة" else "نبذة: " + r.about, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 4, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 10.dp))
                    }
                    if (desc.isNotEmpty()) Text(desc, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 3, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 10.dp))
                }
            }
            if (names.isNotEmpty()) {
                item(key = "performers") {
                    LazyRow(Modifier.padding(top = 10.dp), contentPadding = PaddingValues(start = Dims.words, end = Dims.padH)) {
                        items(names, key = { it.id }) { p -> FavChip(p.name, selected = false, onClick = { nav.performer(p.id) }, icon = Icons.Filled.Person, dense = true) }
                    }
                }
            }
            item(key = "actions") {
                Column(Modifier.padding(start = Dims.start, end = Dims.padH, top = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    // 1: one big primary button (with its sub-line); 2: the smaller list actions
                    val linked = item.workKey in com.favlib.tv.cloud.Cloud.state.collectAsState().value.works
                    val canStartAll = linked || best != null || !streamsDone || (resumable && pr?.streamURL?.isNotEmpty() == true)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        val canStart = linked || best != null || !streamsDone || (resumable && pr?.streamURL?.isNotEmpty() == true)
                        // no add-on link: one tap tries the best site match instead (unless «اسألني كل مرة»)
                        val viaSites = !canStart && smart.siteQuery(entry) != null
                        val label = when {
                            linked -> "شغّل من MEGA"
                            resumable && pr != null -> "كمّل من ${fmtTime(pr.pos)}"
                            best != null -> "شغّل أفضل رابط"
                            !streamsDone -> "أجهّز الروابط…"
                            viaSites && smart.busy != null -> "أدوّر في المواقع…"
                            viaSites -> "شغّل من المواقع"
                            else -> "ما فيه رابط يشتغل"
                        }
                        val sub = listOfNotNull(
                            if (instant) "يبدأ فورًا" else null,
                            best?.let { qualityLabel(it).ifEmpty { null } },
                        ).joinToString("، ").ifEmpty { null }
                        FavButton(
                            label, {
                                val at = if (resumable && pr != null) pr.pos else -1.0
                                when {
                                    WatchLocalPrefs.askSource.value -> { choose = at }
                                    linked -> smart.cloud(entry)
                                    canStart || instant -> play(at)
                                    viaSites -> smart.auto(entry)
                                }
                            },
                            modifier = Modifier.focusRequester(playFocus),
                            icon = if (instant) Icons.Filled.Bolt else Icons.Filled.PlayArrow,
                            primary = true, enabled = canStart || instant || viaSites, sub = if(linked) null else sub,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (resumable) FavButton("من البداية", { play(0.0, fromTop = true) }, icon = Icons.Filled.Replay, enabled = canStartAll, dense = true)
                        FavButton(
                            com.favlib.tv.ui.menus.Say.queue(inQueue),
                            { Graph.watch.toggleQueue(item) },
                            icon = if (inQueue) Icons.Filled.Check else Icons.Filled.Add, dense = true,
                        )
                        FavButton(
                            com.favlib.tv.ui.menus.Say.seen(seen),
                            { if (!seen && item.workKey != null) asking = true else mark(item, if (seen) null else "") },
                            icon = if (seen) Icons.Filled.CheckCircle else Icons.Filled.Visibility, dense = true,
                        )
                    }
                    if (resumable && pr != null && pr.len > 0) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.width(320.dp)) { ProgressLine(pr.fraction.toFloat()) }
                            Spacer(Modifier.width(12.dp))
                            Text(fmtLeft(pr.remaining), style = FavType.meta, color = Fav.muted)
                        }
                    }
                }
            }
            item(key = "streams-head") {
                Column(Modifier.padding(start = Dims.start, end = Dims.padH, top = 26.dp, bottom = 6.dp)) {
                    Text(
                        if (playable.isEmpty()) "الروابط" else "الروابط  ${playable.size}",
                        style = FavType.section, color = Fav.text,
                    )
                    val line = when {
                        best != null -> streamWhy(best)
                        !streamsDone -> "أدوّر في إضافاتك…"
                        else -> "ما لقيت رابط يشتغل داخل التطبيق لهذا العمل."
                    }
                    Text(line, style = FavType.meta, color = Fav.muted)
                }
            }
            items(playable, key = { "s:" + it.id }) { s ->
                StreamRow(s, onClick = { play(if (resumable && pr != null) pr.pos else -1.0, s.id) })
            }
            // always there: removing the focused button while it reloads left the remote with nothing focused
            item(key = "refresh") {
                Row(Modifier.padding(start = Dims.start, top = 12.dp)) {
                    FavButton(
                        if (streamsDone) "حدّث الروابط" else "أحدّث الروابط…",
                        { if (streamsDone) reload += 1 },
                        icon = Icons.Filled.Refresh, dense = true,
                    )
                }
            }
        }
    }
}

/** [wo]: null = «ما شفته», "" = today, else «من زمان» or a year (not one of the things he watched lately). */
private fun mark(item: WatchItem, wo: String?) {
    try {
        if (wo.isNullOrEmpty()) Graph.watch.markDone(item, wo != null)
        else { if (Graph.watch.history.value[item.key]?.done == true) Graph.watch.markDone(item, false); Graph.watch.removeProgress(item.key) }
        item.workKey?.let { com.favlib.tv.ui.menus.RateOn.mark(it, wo) }
    } catch (e: Exception) { }
}

@Composable
private fun StreamRow(s: AddonStream, onClick: () -> Unit) {
    val worked = remember(s.id) { LinkMemory.workedBefore(s) }
    PlainCard(onClick, Modifier.padding(start = Dims.start - 14.dp, end = Dims.padH - 14.dp).fillMaxWidth()) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.width(92.dp)) {
                Text(resLabel(s.resolution).ifEmpty { "ما تنعرف" }, style = if (s.resolution > 0) FavType.section else FavType.meta, color = if (s.resolution >= 1080) Fav.text else Fav.muted, maxLines = 1)
                if (s.cached) IconLabel(Icons.Filled.Bolt, "جاهز", Fav.ok)
                else if (s.notCached) IconLabel(Icons.Filled.HourglassTop, "ينزّل", Fav.rose)
            }
            Spacer(Modifier.width(16.dp))
            Column(Modifier.weight(1f)) {
                Text(s.name.replace('\n', ' '), style = FavType.cardTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (s.title.isNotEmpty()) Text(s.title.replace('\n', ' '), style = FavType.meta, color = Fav.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                    if (worked) IconLabel(Icons.Filled.History, "اشتغل معك قبل", Fav.ok)
                    Facts(listOf(Addons.name(s.addon), fmtBytes(s.bytes), if (s.notCached) "يحتاج تنزيل على الديبريد" else ""))
                }
            }
        }
    }
}

@Composable
private fun IconLabel(icon: ImageVector, text: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(4.dp))
        Text(text, style = FavType.badge, color = color)
    }
}

@Composable
private fun NotFound(nav: AppNav) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(80); fr.tryFocus() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        EmptyState(Icons.Filled.Movie, "ما لقيت هالعمل", "يمكن انمسح من الذاكرة. ارجع وافتحه من المشاهدة مرة ثانية.", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = fr)
    }
}
