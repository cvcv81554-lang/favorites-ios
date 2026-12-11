package com.favlib.tv.player

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.media3.common.C
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay

// Up on the remote: audio, subtitles (incl. off), speed, sleep timer, links («الرابط التالي») and info.

private val SPEEDS = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)

/**
 * Minutes of the last timed sleep choice. The session only keeps the end time, so the panel remembers which
 * chip set it; it is marked while that timer runs (sleepMode 1).
 */
private object SleepChoice { var minutes by mutableIntStateOf(0) }

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun PanelRow(
    text: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    sub: String? = null,
    icon: ImageVector? = null,
) {
    val shape = RoundedCornerShape(12.dp)
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (selected) Fav.surface2 else Color.Transparent,
            contentColor = Fav.text,
            focusedContainerColor = Fav.gold,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.02f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = shape)),
    ) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(30.dp)) {
                val ic = icon ?: if (selected) Icons.Filled.Check else null
                if (ic != null) Icon(ic, contentDescription = null, modifier = Modifier.size(22.dp))
            }
            Column {
                Text(text, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (!sub.isNullOrEmpty()) Text(sub, style = MaterialTheme.typography.bodySmall, maxLines = 1)
            }
        }
    }
}

@Composable
private fun PanelHeader(t: String) {
    Text(t, style = MaterialTheme.typography.titleLarge, color = Fav.gold, modifier = Modifier.padding(top = 14.dp, bottom = 4.dp, start = 8.dp))
}

/** Info lines as one focusable block (so the remote can reach it at the end of the list). */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun InfoBlock(lines: List<Pair<String, String>>) {
    val shape = RoundedCornerShape(12.dp)
    Surface(
        onClick = { },
        modifier = Modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = shape)),
    ) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (lines.isEmpty()) Text("ما وصلت معلومات الفيديو للحين", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            for ((k, v) in lines) {
                Row {
                    Text(k, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.width(130.dp))
                    Text(v, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
internal fun BoxScope.PlayerPanel(s: PlayerSession, onClose: () -> Unit) {
    val first = remember { FocusRequester() }
    val state = rememberLazyListState()
    // read once when the panel opens (formats are known by then)
    var info by remember { mutableStateOf(s.info()) }
    LaunchedEffect(Unit) {
        delay(40)
        first.tryFocus()
        delay(1_500)
        info = s.info()
    }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)))
    LazyColumn(
        state = state,
        modifier = Modifier
            .align(Alignment.CenterStart)
            .fillMaxHeight()
            .width(520.dp)
            .background(Color(0xF21B1317)),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // the first focusable row gets [first]
        var firstTaken = false
        fun firstMod(): Modifier = if (!firstTaken) { firstTaken = true; Modifier.focusRequester(first) } else Modifier

        if (s.audio.isNotEmpty()) {
            val m = firstMod()
            item(key = "h-audio") { PanelHeader("الصوت") }
            itemsIndexed(s.audio, key = { i, _ -> "a$i" }) { i, a ->
                PanelRow(a.label, a.selected, onClick = { s.selectTrack(a, C.TRACK_TYPE_AUDIO) }, modifier = if (i == 0) m else Modifier)
            }
        }
        run {
            val m = firstMod()
            item(key = "h-subs") { PanelHeader("الترجمة") }
            item(key = "s-off") { PanelRow("بدون ترجمة", s.subsOff, onClick = { s.subtitlesOff() }, modifier = m) }
            itemsIndexed(s.subs, key = { i, _ -> "s$i" }) { _, t ->
                PanelRow(t.label, t.selected && !s.subsOff, onClick = { s.selectTrack(t, C.TRACK_TYPE_TEXT) })
            }
        }
        item(key = "h-speed") { PanelHeader("السرعة") }
        item(key = "speed") {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp)) {
                items(SPEEDS, key = { it.toString() }) { v ->
                    FavChip(speedLabel(v), selected = s.speed == v, onClick = { s.changeSpeed(v) })
                }
            }
        }
        item(key = "h-sleep") { PanelHeader("مؤقت النوم") }
        item(key = "sleep") {
            val opts = listOf(
                Pair(0, "إيقاف"),
                Pair(15, "15 د"),
                Pair(30, "30 د"),
                Pair(60, "60 د"),
                Pair(-1, "نهاية الفيديو"),
            )
            Column {
                LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp)) {
                    items(opts, key = { it.first }) { (min, label) ->
                        val sel = when {
                            min == 0 -> s.sleepMode == 0
                            min < 0 -> s.sleepMode == 2
                            else -> s.sleepMode == 1 && SleepChoice.minutes == min
                        }
                        FavChip(label, selected = sel, onClick = { if (min > 0) SleepChoice.minutes = min; s.setSleep(min) })
                    }
                }
                if (s.sleepMode == 1) {
                    Text("يوقف بعد ${s.sleepLeftMin} دقيقة", style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(start = 8.dp))
                }
            }
        }
        item(key = "h-links") { PanelHeader("الروابط (${s.cands.size})") }
        item(key = "next-link") {
            PanelRow("الرابط التالي", false, onClick = { s.nextLink(); onClose() }, icon = Icons.Filled.SkipNext, sub = "لو الصورة أو الصوت فيهم مشكلة")
        }
        itemsIndexed(s.cands, key = { i, c -> "c$i:" + c.key }) { i, c ->
            PanelRow(
                text = c.label.ifEmpty { "رابط ${i + 1}" },
                selected = i == s.index,
                onClick = { s.switchTo(i); onClose() },
            )
        }
        item(key = "h-info") {
            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 14.dp, bottom = 4.dp, start = 8.dp)) {
                Icon(Icons.Filled.Info, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(22.dp))
                Spacer(Modifier.width(8.dp))
                Text("معلومات", style = MaterialTheme.typography.titleLarge, color = Fav.gold)
            }
        }
        item(key = "info") { InfoBlock(info) }
    }
}
