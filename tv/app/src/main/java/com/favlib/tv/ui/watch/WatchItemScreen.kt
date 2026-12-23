package com.favlib.tv.ui.watch

import kotlinx.coroutines.flow.collectLatest
import androidx.compose.runtime.snapshotFlow
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.VideocamOff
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
import androidx.compose.ui.graphics.Brush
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
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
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

    fun play(startAt: Double, streamId: String? = null) {
        WatchCache.put(item)
        nav.play(PlayRequest(itemKey = item.key, startAt = startAt, streamId = streamId))
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Fav.bg)
            .onPreviewKeyEvent { lastKey = SystemClock.uptimeMillis(); false },
    ) {
        FavImage(httpsRef(backdrop), 640.dp, 360.dp, Modifier.fillMaxWidth().height(470.dp))
        if (heroOn && trailer.isNotEmpty()) TrailerHero(trailer, Modifier.fillMaxWidth().height(470.dp))
        Box(Modifier.fillMaxWidth().height(470.dp).background(Brush.verticalGradient(listOf(Fav.bg.copy(alpha = 0.33f), Fav.bg))))
        // darker on the text side (right in Arabic)
        Box(Modifier.fillMaxWidth().height(470.dp).background(Brush.horizontalGradient(listOf(Color.Transparent, Fav.bg.copy(alpha = 0.8f)))))

        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 110.dp, bottom = 56.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item(key = "title") {
                Column(Modifier.padding(horizontal = Dims.padH).widthIn(max = 780.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(item.title, style = com.favlib.tv.ui.theme.FavType.pageTitle, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    val meta = listOf(
                        item.date,
                        isolate(item.studio),
                        if (item.metas.size > 1) "${item.metas.size} مصادر" else "",
                        if (work != null) "في مكتبتك" else "",
                    ).filter { it.isNotEmpty() }.joinToString(" · ")
                    if (meta.isNotEmpty()) Text(meta, style = MaterialTheme.typography.titleMedium, color = Fav.muted)
                    if (desc.isNotEmpty()) Text(desc, style = MaterialTheme.typography.bodyLarge, color = Fav.muted, maxLines = 3, overflow = TextOverflow.Ellipsis)
                }
            }
            if (names.isNotEmpty()) {
                item(key = "performers") {
                    LazyRow(contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        items(names, key = { it.id }) { p -> FavChip(p.name, selected = false, onClick = { nav.performer(p.id) }) }
                    }
                }
            }
            item(key = "actions") {
                Column(Modifier.padding(horizontal = Dims.padH), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    // 1: one big primary button (with its sub-line); 2: the smaller list actions
                    val linked = item.workKey in com.favlib.tv.cloud.Cloud.state.collectAsState().value.works
                    val canStartAll = linked || best != null || !streamsDone || (resumable && pr?.streamURL?.isNotEmpty() == true)
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        val canStart = linked || best != null || !streamsDone || (resumable && pr?.streamURL?.isNotEmpty() == true)
                        // no add-on link: one tap tries the best site match instead (unless «اسألني كل مرة»)
                        val viaSites = !canStart && smart.siteQuery(entry) != null
                        val label = when {
                            linked -> "شغّل من ملفاتي · MEGA"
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
                        ).joinToString(" · ").ifEmpty { null }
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
                            modifier = Modifier.focusRequester(playFocus).widthIn(min = 300.dp),
                            icon = if (instant) Icons.Filled.Bolt else Icons.Filled.PlayArrow,
                            primary = true, enabled = canStart || instant || viaSites, sub = if(linked) null else sub,
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        FavButton(
                            if (inQueue) "في قائمتي" else "للمشاهدة",
                            { Graph.watch.toggleQueue(item) },
                            icon = if (inQueue) Icons.Filled.Check else Icons.Filled.Add, dense = true,
                        )
                        FavButton(
                            if (seen) "شفته" else "شاهدته",
                            { toggleSeen(item, seen) },
                            icon = if (seen) Icons.Filled.CheckCircle else Icons.Filled.Visibility, dense = true,
                        )
                        if (resumable) FavButton("من البداية", { play(0.0) }, icon = Icons.Filled.Replay, enabled = canStartAll, dense = true)
                        if (trailer.isNotEmpty()) {
                            // the preview switch: a small icon button (its state shows in the icon)
                            FavButton(
                                "", { WatchLocalPrefs.setTrailerHero(!trailerOn) },
                                icon = if (trailerOn) Icons.Filled.VideocamOff else Icons.Filled.Movie, dense = true,
                            )
                        }
                    }
                    if (resumable && pr != null && pr.len > 0) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(Modifier.width(320.dp)) { ProgressLine(pr.fraction.toFloat()) }
                            Spacer(Modifier.width(12.dp))
                            Text(fmtLeft(pr.remaining), style = MaterialTheme.typography.labelLarge, color = Fav.muted)
                        }
                    }
                }
            }
            item(key = "streams-head") {
                Column(Modifier.padding(horizontal = Dims.padH).padding(top = 12.dp)) {
                    Text(
                        if (playable.isEmpty()) "الروابط" else "الروابط (${playable.size})",
                        style = com.favlib.tv.ui.theme.FavType.section, color = Fav.text,
                    )
                    val line = when {
                        best != null -> streamWhy(best)
                        !streamsDone -> "أدوّر في إضافاتك…"
                        else -> "ما لقيت رابط يشتغل داخل التطبيق لهذا العمل."
                    }
                    Text(line, style = MaterialTheme.typography.bodyMedium, color = if (best != null) Fav.text else Fav.muted)
                }
            }
            items(playable, key = { "s:" + it.id }) { s ->
                StreamRow(s, onClick = { play(if (resumable && pr != null) pr.pos else -1.0, s.id) })
            }
            // always there: removing the focused button while it reloads left the remote with nothing focused
            item(key = "refresh") {
                Row(Modifier.padding(horizontal = Dims.padH)) {
                    FavButton(
                        if (streamsDone) "حدّث الروابط" else "أحدّث الروابط…",
                        { if (streamsDone) reload += 1 },
                        icon = Icons.Filled.Refresh,
                    )
                }
            }
        }
    }
}

private fun toggleSeen(item: WatchItem, seen: Boolean) {
    try {
        Graph.watch.markDone(item, !seen)
        item.workKey?.let { Graph.library.setWorkSeen(it, !seen) }
    } catch (e: Exception) { }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun StreamRow(s: AddonStream, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    val worked = remember(s.id) { LinkMemory.workedBefore(s) }
    Surface(
        onClick = onClick,
        modifier = Modifier.padding(horizontal = Dims.padH).fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2,
            pressedContentColor = Fav.text,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.02f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape)),
    ) {
        Row(Modifier.padding(horizontal = 18.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.width(104.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val hi = s.resolution >= 1080
                Pill(resLabel(s.resolution).ifEmpty { "—" }, bg = if (hi) Fav.wine else Fav.surface2, fg = Fav.text)
                if (s.cached) IconLabel(Icons.Filled.Bolt, "جاهز", Fav.ok)
                else if (s.notCached) IconLabel(Icons.Filled.HourglassTop, "ينزّل", Fav.rose)
            }
            Spacer(Modifier.width(16.dp))
            Column(Modifier.weight(1f)) {
                Text(s.name.replace('\n', ' '), style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (s.title.isNotEmpty()) {
                    Text(s.title.replace('\n', ' '), style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
                val info = listOf(
                    Addons.name(s.addon),
                    fmtBytes(s.bytes),
                    if (s.notCached) "يحتاج تنزيل على الديبريد" else "",
                ).filter { it.isNotEmpty() }.joinToString(" · ")
                Row(verticalAlignment = Alignment.CenterVertically) {
                    if (worked) {
                        Pill("اشتغل معك قبل", bg = Fav.ok.copy(alpha = 0.22f), fg = Fav.ok, icon = Icons.Filled.History)
                        Spacer(Modifier.width(10.dp))
                    }
                    Text(info, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1)
                }
            }
            Spacer(Modifier.width(12.dp))
            Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(32.dp))
        }
    }
}

@Composable
private fun IconLabel(icon: ImageVector, text: String, color: Color) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(16.dp))
        Spacer(Modifier.width(4.dp))
        Text(text, style = MaterialTheme.typography.labelLarge, color = color)
    }
}

@Composable
private fun NotFound(nav: AppNav) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(80); fr.tryFocus() }
    Column(
        Modifier.fillMaxSize().background(Fav.bg).padding(48.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Text("ما لقيت هذا العمل", style = MaterialTheme.typography.headlineMedium, color = Fav.text)
        Text("يمكن انمسح من الذاكرة — ارجع وافتحه من المشاهدة مرة ثانية.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
        FavButton("رجوع", { nav.back() }, modifier = Modifier.focusRequester(fr), primary = true)
    }
}
