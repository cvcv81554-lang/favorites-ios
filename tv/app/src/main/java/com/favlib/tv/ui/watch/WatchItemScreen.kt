package com.favlib.tv.ui.watch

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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import com.favlib.tv.watch.WatchCache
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
        WatchFeed.streams(item, force = reload > 0).collect { streams = it }
        streamsDone = true
    }
    LaunchedEffect(itemKey) { details = WatchFeed.details(item) }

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

    fun play(startAt: Double, streamId: String? = null) {
        WatchCache.put(item)
        nav.play(PlayRequest(itemKey = item.key, startAt = startAt, streamId = streamId))
    }

    Box(Modifier.fillMaxSize().background(Fav.bg)) {
        FavImage(httpsRef(backdrop), 640.dp, 360.dp, Modifier.fillMaxWidth().height(470.dp))
        Box(Modifier.fillMaxWidth().height(470.dp).background(Brush.verticalGradient(listOf(Color(0x550E0A0C), Fav.bg))))
        // darker on the text side (right in Arabic)
        Box(Modifier.fillMaxWidth().height(470.dp).background(Brush.horizontalGradient(listOf(Color.Transparent, Color(0xCC0E0A0C)))))

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 110.dp, bottom = 56.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            item(key = "title") {
                Column(Modifier.padding(horizontal = Dims.padH).widthIn(max = 780.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(item.title, style = MaterialTheme.typography.displaySmall, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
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
                Column(Modifier.padding(horizontal = Dims.padH), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        val canStart = best != null || !streamsDone || (resumable && pr?.streamURL?.isNotEmpty() == true)
                        val label = when {
                            best != null || resumable -> "شغّل أفضل رابط"
                            !streamsDone -> "أجهّز الروابط…"
                            else -> "ما فيه رابط يشتغل"
                        }
                        val sub = when {
                            resumable && pr != null -> "يكمل من ${fmtTime(pr.pos)}"
                            best != null -> qualityLabel(best).ifEmpty { null }
                            else -> null
                        }
                        FavButton(
                            label, { play(-1.0) },
                            modifier = Modifier.focusRequester(playFocus),
                            icon = Icons.Filled.PlayArrow, primary = true, enabled = canStart, sub = sub,
                        )
                        if (resumable) FavButton("من البداية", { play(0.0) }, icon = Icons.Filled.Replay, enabled = canStart)
                        FavButton(
                            if (inQueue) "في قائمتي" else "للمشاهدة",
                            { Graph.watch.toggleQueue(item) },
                            icon = if (inQueue) Icons.Filled.Check else Icons.Filled.Add,
                        )
                        FavButton(
                            if (seen) "شفته" else "شاهدته",
                            { toggleSeen(item, seen) },
                            icon = if (seen) Icons.Filled.CheckCircle else Icons.Filled.Visibility,
                        )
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
                        style = MaterialTheme.typography.headlineSmall, color = Fav.text,
                    )
                    val line = when {
                        best != null -> streamWhy(best)
                        !streamsDone -> "أدوّر في إضافاتك…"
                        else -> "ما لقيت رابط يشتغل داخل التطبيق لهذا العمل."
                    }
                    Text(line, style = MaterialTheme.typography.bodyMedium, color = if (best != null) Fav.gold else Fav.muted)
                }
            }
            items(playable, key = { "s:" + it.id }) { s ->
                StreamRow(s, onClick = { play(-1.0, s.id) })
            }
            if (streamsDone) {
                item(key = "refresh") {
                    Row(Modifier.padding(horizontal = Dims.padH)) {
                        FavButton("حدّث الروابط", { reload += 1 }, icon = Icons.Filled.Refresh)
                    }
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
    val shape = RoundedCornerShape(14.dp)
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
            Column(Modifier.width(96.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                val hi = s.resolution >= 1080
                Pill(resLabel(s.resolution).ifEmpty { "—" }, bg = if (hi) Fav.gold else Fav.surface2, fg = if (hi) Color.Black else Fav.text)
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
                Text(info, style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1)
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
        Text(text, style = MaterialTheme.typography.labelMedium, color = color)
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
