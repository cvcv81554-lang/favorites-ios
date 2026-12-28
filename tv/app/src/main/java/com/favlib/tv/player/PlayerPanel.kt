package com.favlib.tv.player

import com.favlib.tv.ui.theme.FavType
import androidx.tv.material3.LocalContentColor
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import com.favlib.tv.ui.screens.queueRows
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.menus.PanelPart
import kotlinx.coroutines.delay

// ▲ in the main player. The frame and what both players have are in PanelParts.kt.

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
internal fun PanelRow(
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
            containerColor = Color.Transparent,
            contentColor = Fav.text,
            focusedContainerColor = Fav.focus,
            focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus,
            pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        Row(Modifier.padding(horizontal = 14.dp, vertical = 9.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(30.dp)) {
                val ic = icon ?: if (selected) Icons.Filled.Check else null
                if (ic != null) Icon(ic, contentDescription = null, modifier = Modifier.size(20.dp), tint = if (selected && icon == null && LocalContentColor.current != Fav.onFocus) Fav.gold else LocalContentColor.current)
            }
            Column {
                Text(text, style = FavType.cardTitle, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (!sub.isNullOrEmpty()) Text(sub, style = FavType.badge, color = LocalContentColor.current.copy(alpha = 0.72f), maxLines = 1)
            }
        }
    }
}

@Composable
internal fun PanelHeader(t: String) {
    Text(t, style = FavType.section, color = Fav.text, modifier = Modifier.padding(top = 18.dp, bottom = 4.dp, start = 14.dp))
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
            containerColor = Color.Transparent,
            contentColor = Fav.text,
            focusedContainerColor = Fav.lit,
            focusedContentColor = Fav.text,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.5.dp, Fav.focus), shape = shape)),
    ) {
        Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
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

/** ▲ in the main player. */
@Composable
internal fun BoxScope.PlayerPanel(s: PlayerSession, w: PlayWatch, tools: PlayTools, onChannel: Boolean, queue: List<com.favlib.tv.data.WatchItem>, onPick: (com.favlib.tv.data.WatchItem) -> Unit, onNext: () -> Unit, onDark: () -> Unit, onClose: () -> Unit) {
    // read when the panel opens (formats are known by then), and once more a little later
    var info by remember { mutableStateOf(s.info()) }
    LaunchedEffect(Unit) { delay(1_500); info = s.info() }
    var pick by remember { mutableStateOf<com.favlib.tv.data.WatchItem?>(null) }
    pick?.let { x -> com.favlib.tv.ui.screens.QueueItemMenu(x, queue, com.favlib.tv.data.PlayQueue, onPick) { pick = null } }
    PanelShell { part, first ->
        when (part) {
            PanelPart.PLAY -> {
                if (onChannel) channelSection(first, onNext, { Channel.turnDown(); onNext() }) { Channel.stop(); onClose() }
                playRows(if (onChannel) Modifier else first, s.speed, { s.changeSpeed(it) }, { s.setSleep(it) })
                queueRows(queue) { pick = it }
                item(key = "h-more") { PanelHeader("أدوات") }
                item(key = "next-link") { PanelRow("الرابط التالي", false, onClick = { s.nextLink(); onClose() }, icon = Icons.Filled.SkipNext, sub = "لو الصورة أو الصوت فيهم مشكلة") }
                darkRow(onDark)
            }
            PanelPart.SOUND -> {
                soundRows(w, first)
                if (s.audio.isNotEmpty()) {
                    item(key = "h-audio") { PanelHeader("المسار الصوتي") }
                    itemsIndexed(s.audio, key = { i, _ -> "a$i" }) { _, a -> PanelRow(a.label, a.selected, onClick = { s.selectTrack(a, C.TRACK_TYPE_AUDIO) }) }
                }
                captionRows(onClose)
                item(key = "h-subs") { PanelHeader("الترجمة اللي مع الفيديو") }
                item(key = "s-off") { PanelRow("بدون ترجمة", s.subsOff, onClick = { s.subtitlesOff() }) }
                itemsIndexed(s.subs, key = { i, _ -> "s$i" }) { _, t -> PanelRow(t.label, t.selected && !s.subsOff, onClick = { s.selectTrack(t, C.TRACK_TYPE_TEXT) }) }
            }
            PanelPart.PICTURE -> pictureRows(w, first)
            PanelPart.MOMENTS -> toolSection(tools, first, onClose)
            PanelPart.THIS -> {
                item(key = "h-links") { PanelHeader("المصادر   ${s.cands.size}") }
                itemsIndexed(s.cands, key = { i, c -> "c$i:" + c.key }) { i, c ->
                    PanelRow(c.label.ifEmpty { "رابط ${i + 1}" }, i == s.index, onClick = { s.switchTo(i); onClose() }, modifier = if (i == 0) first else Modifier)
                }
                item(key = "h-info") { PanelHeader("معلومات") }
                item(key = "info") { InfoBlock(info) }
            }
        }
    }
}
