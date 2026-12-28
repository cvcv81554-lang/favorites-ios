package com.favlib.tv.ui.watch

import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.CardRow
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.Badge
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.SectionHeader
import com.favlib.tv.ui.components.StatusBadge
import com.favlib.tv.ui.components.TimeBadge
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.httpsRef
import java.util.Locale

// Small building blocks of the watch screens: 10-foot sizes, light focus, RTL-friendly.

/** Keeps a Latin run (names, studio) in one piece inside Arabic text: Unicode first-strong isolate … pop. */
fun isolate(s: String): String = com.favlib.tv.ui.components.Fmt.iso(s)

@Composable
fun Pill(text: String, bg: Color = Fav.surface2, fg: Color = Fav.text, modifier: Modifier = Modifier, icon: ImageVector? = null) =
    Badge(text, modifier, icon = icon, fg = fg, bg = bg)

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
fun RowTitle(title: String, sub: String? = null, modifier: Modifier = Modifier) = SectionHeader(title, modifier, sub)

/** Seen = finished in history or marked seen in the library. */
fun isSeen(item: WatchItem, history: Map<String, WatchProgress>): Boolean {
    if (history[item.key]?.done == true) return true
    val wk = item.workKey ?: return false
    return try { Graph.library.work(wk)?.seen == true } catch (e: Exception) { false }
}

fun performerNames(item: WatchItem, max: Int = 2): String =
    item.performerIds.take(max).mapNotNull { id -> try { Graph.library.performer(id)?.name } catch (e: Exception) { null } }.joinToString("، ")

fun fmtTime(sec: Double): String {
    val t = if (sec.isFinite()) sec.toLong().coerceAtLeast(0) else 0L
    return if (t >= 3600) String.format(Locale.US, "%d:%02d:%02d", t / 3600, t % 3600 / 60, t % 60)
    else String.format(Locale.US, "%d:%02d", t / 60, t % 60)
}

fun fmtLeft(sec: Double): String {
    val m = if (sec.isFinite()) (sec / 60).toLong() else 0L
    return if (m >= 60) "باقي ${m / 60} س ${m % 60} د" else "باقي ${maxOf(1L, m)} د"
}

/** An add-on item: sources or «شفته», how much is left, performers · date. */
@Composable
fun WatchCard(
    item: WatchItem,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    /** null = as wide as its grid cell. */
    width: Dp? = Dims.card16x9,
    progress: WatchProgress? = null,
    seen: Boolean = false,
    focusRequester: FocusRequester? = null,
) {
    val names = remember(item.key) { performerNames(item) }
    val hero = LocalHero.current
    val withFocus = if (focusRequester != null) modifier.focusRequester(focusRequester) else modifier
    val base = if (hero != null) withFocus.onFocusChanged { if (it.isFocused) hero.show(Hero.of(item)) } else withFocus
    val going = progress?.takeIf { !it.done && it.len > 0 }
    // no prefetch from cards (scrolling a row would add torrents to the Real-Debrid account): item page only
    MediaCard(
        httpsRef(item.poster), item.title, listOf(names, Fmt.shortDate(item.date)), onClick, base, width = width,
        alignment = Alignment.TopCenter, onLongClick = onLongClick, seen = seen, progress = going?.fraction?.toFloat() ?: 0f,
    ) {
        StatusBadge(seen, (if (item.metas.size > 1) "${item.metas.size} مصادر" else "").let { b -> if (com.favlib.tv.data.Captions.isReady(item.key)) listOf(b, "مترجم").filter { it.isNotEmpty() }.joinToString("  ") else b })
        if (going != null) TimeBadge(fmtLeft(going.remaining), progress = true)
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
    /** Focus memory of the screen; cards are tagged «[rowKey]|item key» (unique per screen). */
    mem: FocusMemory? = null,
    rowKey: String = title,
    /** Given to the first card (first focus of the screen). */
    first: FocusRequester? = null,
    menu: com.favlib.tv.ui.menus.CardMenu? = null,
) {
    val list = remember(items) { items.distinctBy { it.key } }
    if (list.isEmpty()) return
    Column(Modifier.padding(top = 22.dp).bringIntoViewOnFocus()) {
        RowTitle(title, sub)
        CardRow {
            itemsIndexed(list, key = { _, it -> it.key }) { i, item ->
                WatchCard(
                    item = item,
                    modifier = Modifier.focusKey(mem, rowKey + "|" + item.key),
                    onClick = { WatchCache.put(item); nav.watchItem(item.key) },
                    onLongClick = menu?.let { m -> { m.item(item) } },
                    seen = isSeen(item, history),
                    progress = history[item.key],
                    focusRequester = if (i == 0) first else null,
                )
            }
        }
    }
}
