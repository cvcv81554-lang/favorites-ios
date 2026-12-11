package com.favlib.tv.ui.watch

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.httpsRef
import java.util.Locale

// Small building blocks of the watch screens: 10-foot sizes, gold focus border + slight scale, RTL-friendly.

/** Something Coil can load: synced library photos via PhotoRepo, add-on posters as direct URLs. */
fun photoModel(ref: String): Any? {
    if (ref.isEmpty()) return null
    val m = try { Graph.photos.model(ref) } catch (e: Exception) { null }
    if (m != null) return m
    return if (ref.startsWith("http")) httpsRef(ref) else null
}

/** Size-limited remote image (keeps memory low on a weak TV). */
@Composable
fun RemoteImage(ref: String, pxWidth: Int, pxHeight: Int, modifier: Modifier = Modifier, contentScale: ContentScale = ContentScale.Crop) {
    val ctx = LocalContext.current
    // re-resolve when synced photos arrive (library "file:" refs)
    val rev by Graph.photos.revision.collectAsState()
    val model = remember(ref, rev) { photoModel(ref) }
    Box(modifier.background(Fav.surface2)) {
        if (model != null) {
            val req = remember(model, pxWidth, pxHeight) {
                ImageRequest.Builder(ctx).data(model).size(pxWidth, pxHeight).crossfade(false).build()
            }
            AsyncImage(model = req, contentDescription = null, contentScale = contentScale, modifier = Modifier.fillMaxSize())
        }
    }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun FavButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    primary: Boolean = false,
    enabled: Boolean = true,
    sub: String? = null,
) {
    val shape = RoundedCornerShape(14.dp)
    Surface(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier,
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (primary) Fav.gold else Fav.surface2,
            contentColor = if (primary) Color.Black else Fav.text,
            focusedContainerColor = if (primary) Color(0xFFF3DDAE) else Fav.text,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
            disabledContainerColor = Fav.surface,
            disabledContentColor = Fav.muted,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.06f),
        border = ClickableSurfaceDefaults.border(
            focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape),
        ),
    ) {
        Row(Modifier.padding(horizontal = 22.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) {
                Icon(imageVector = icon, contentDescription = null, modifier = Modifier.size(24.dp))
                Spacer(Modifier.width(10.dp))
            }
            Column {
                Text(text, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (sub != null) Text(sub, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Small focusable pill (performer chips etc.). */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun FavChip(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, selected: Boolean = false) {
    val shape = RoundedCornerShape(50)
    Surface(
        onClick = onClick,
        modifier = modifier,
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (selected) Fav.gold else Fav.surface2,
            contentColor = if (selected) Color.Black else Fav.text,
            focusedContainerColor = Fav.text,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.06f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = shape)),
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge, maxLines = 1, modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
    }
}

@Composable
fun Pill(text: String, bg: Color = Fav.surface2, fg: Color = Fav.text, modifier: Modifier = Modifier) {
    Text(
        text,
        style = MaterialTheme.typography.labelMedium,
        color = fg,
        maxLines = 1,
        modifier = modifier.clip(RoundedCornerShape(8.dp)).background(bg).padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

/** Thin left-to-right progress bar (time always reads LTR). */
@Composable
fun ProgressLine(fraction: Float, modifier: Modifier = Modifier, height: Dp = 4.dp, color: Color = Fav.gold) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Box(modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(height)).background(Color(0x40FFFFFF))) {
            Box(Modifier.fillMaxWidth(fraction.coerceIn(0f, 1f)).fillMaxHeight().background(color))
        }
    }
}

/** Rotating arc (only shown while the player is really buffering). */
@Composable
fun Spinner(size: Dp = 56.dp, color: Color = Fav.gold) {
    val t = rememberInfiniteTransition(label = "spin")
    val angle by t.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(durationMillis = 900, easing = LinearEasing)),
        label = "angle",
    )
    Canvas(Modifier.size(size).graphicsLayer { rotationZ = angle }) {
        drawArc(color = color, startAngle = 0f, sweepAngle = 270f, useCenter = false, style = Stroke(width = 5.dp.toPx(), cap = StrokeCap.Round))
    }
}

@Composable
fun RowTitle(title: String, sub: String? = null, modifier: Modifier = Modifier) {
    Column(modifier.padding(horizontal = 48.dp)) {
        Text(title, style = MaterialTheme.typography.headlineSmall, color = Fav.text, maxLines = 1)
        if (!sub.isNullOrEmpty()) Text(sub, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, maxLines = 1)
    }
}

/** requestFocus that never throws (the node may not be attached yet). */
fun FocusRequester.tryFocus(): Boolean = try { requestFocus(); true } catch (e: Exception) { false }

/** Seen = finished in history or marked seen in the library. */
fun isSeen(item: WatchItem, history: Map<String, WatchProgress>): Boolean {
    if (history[item.key]?.done == true) return true
    val wk = item.workKey ?: return false
    return try { Graph.library.work(wk)?.seen == true } catch (e: Exception) { false }
}

fun performerNames(item: WatchItem, max: Int = 2): String =
    item.performerIds.take(max).mapNotNull { id -> try { Graph.library.performer(id)?.name } catch (e: Exception) { null } }.joinToString(" · ")

fun fmtTime(sec: Double): String {
    val t = if (sec.isFinite()) sec.toLong().coerceAtLeast(0) else 0L
    return if (t >= 3600) String.format(Locale.US, "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
    else String.format(Locale.US, "%d:%02d", t / 60, t % 60)
}

fun fmtLeft(sec: Double): String {
    val m = if (sec.isFinite()) (sec / 60).toLong() else 0L
    return if (m >= 60) "باقي ${m / 60} س ${m % 60} د" else "باقي ${maxOf(1L, m)} د"
}

/** Poster card: 16:9 image, title, performers; progress / seen badges. */
@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun WatchCard(
    item: WatchItem,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    width: Dp = 260.dp,
    progress: WatchProgress? = null,
    seen: Boolean = false,
    focusRequester: FocusRequester? = null,
) {
    val shape = RoundedCornerShape(12.dp)
    val imgH = width * 9 / 16
    val names = remember(item.key) { performerNames(item) }
    val sub = listOf(names, item.date).filter { it.isNotEmpty() }.joinToString(" · ")
    val m = if (focusRequester != null) modifier.focusRequester(focusRequester) else modifier
    Card(
        onClick = onClick,
        onLongClick = onLongClick,
        modifier = m.width(width),
        shape = CardDefaults.shape(shape = shape),
        colors = CardDefaults.colors(containerColor = Fav.surface, contentColor = Fav.text, focusedContainerColor = Fav.surface2, focusedContentColor = Fav.text),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = shape)),
    ) {
        Box(Modifier.fillMaxWidth().height(imgH)) {
            RemoteImage(item.poster, 480, 270, Modifier.fillMaxSize())
            Row(Modifier.align(Alignment.TopStart).padding(8.dp), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (seen) Pill("شفته ✓", bg = Fav.ok, fg = Color.Black)
                if (item.metas.size > 1) Pill("${item.metas.size} مصادر", bg = Color(0xB3000000))
            }
            if (progress != null && !progress.done && progress.len > 0) {
                Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().background(Color(0x99000000)).padding(horizontal = 10.dp, vertical = 6.dp)) {
                    Text(fmtLeft(progress.remaining), style = MaterialTheme.typography.labelMedium, color = Color.White)
                    ProgressLine(progress.fraction.toFloat(), Modifier.padding(top = 4.dp))
                }
            }
        }
        Column(Modifier.padding(horizontal = 12.dp, vertical = 10.dp)) {
            Text(item.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (sub.isNotEmpty()) Text(sub, style = MaterialTheme.typography.labelMedium, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** A titled horizontal row of watch cards. Opens the item screen on OK. */
@Composable
fun ItemRow(
    title: String,
    items: List<WatchItem>,
    nav: AppNav,
    sub: String? = null,
    history: Map<String, WatchProgress> = emptyMap(),
) {
    val list = remember(items) { items.distinctBy { it.key } }
    if (list.isEmpty()) return
    Column {
        RowTitle(title, sub)
        LazyRow(
            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            items(list, key = { it.key }) { item ->
                WatchCard(
                    item = item,
                    onClick = { WatchCache.put(item); nav.watchItem(item.key) },
                    seen = isSeen(item, history),
                    progress = history[item.key],
                )
            }
        }
    }
}
