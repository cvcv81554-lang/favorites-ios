package com.favlib.tv.ui.clips

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.diag.Perf
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius

/** What is on the screen: one clip alone, or a row of upright ones. The key names the page, so moving inside a row slides nothing. */
internal data class ClipPageOf(val clips: List<Clip>, val solo: Boolean) {
    val key = (if (solo) "1:" else "3:") + clips.firstOrNull()?.id
}

/** The places of upright clips beside each other: all three fit a 960 × 540 dp screen. */
internal object WallSize {
    val h = 480.dp
    val w = 270.dp
    val gap = 22.dp
    /** How far from the middle column [col] of [n] stands, in the reading direction. */
    fun x(col: Int, n: Int): Dp = (w + gap) * (col - (n - 1) / 2f)
}

internal fun namesOf(c: Clip, byId: Map<String, Performer>, max: Int = 3): String =
    c.who.mapNotNull { byId[it]?.name?.takeIf { n -> n.isNotEmpty() } }.take(max).joinToString("، ")
        .let { l -> if (l.any { it in '\u0621'..'\u064A' }) l else l.replace("، ", ", ") }

/**
 * Up to three upright clips as stills; the video is drawn over the [current] one by the screen. Only pictures here: one decoder
 * for the whole screen, whatever the level of the effects.
 */
@Composable
internal fun ClipWallPage(clips: List<Clip>, current: String?, byId: Map<String, Performer>, shift: Dp) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        BlurredBackdrop(clips.firstOrNull { it.id == current }?.thumb ?: clips.firstOrNull()?.thumb.orEmpty(), dim = 0.74f)
        Row(Modifier.align(Alignment.Center).offset(x = shift), horizontalArrangement = Arrangement.spacedBy(WallSize.gap)) {
            for (c in clips) WallCard(c, c.id == current, byId)
        }
    }
}

@Composable
private fun WallCard(c: Clip, here: Boolean, byId: Map<String, Performer>) {
    val scale by animateFloatAsState(if (here) 1f else 0.9f, if (Perf.lift) tween(160) else snap(), label = "wall")
    val ring = Fav.focus
    val names = namesOf(c, byId, 2)
    Box(
        Modifier.size(WallSize.w, WallSize.h).graphicsLayer { scaleX = scale; scaleY = scale }.then(
            if (!here) Modifier else Modifier.drawBehind {
                val o = 5.dp.toPx()
                drawRoundRect(ring, Offset(-o, -o), Size(size.width + 2 * o, size.height + 2 * o), CornerRadius(16.dp.toPx()))
                val i = 2.5.dp.toPx()
                drawRoundRect(Color.Black, Offset(-i, -i), Size(size.width + 2 * i, size.height + 2 * i), CornerRadius(14.dp.toPx()))
            },
        ),
    ) {
        FavImage(c.thumb, WallSize.w, WallSize.h, Modifier.fillMaxSize().clip(Radius.card), placeholder = initials(names.ifEmpty { c.handle }), alignment = Alignment.Center)
        if (!here) {
            Box(Modifier.fillMaxSize().clip(Radius.card).background(Color.Black.copy(alpha = 0.45f)))
            if (names.isNotEmpty()) Text(
                names, style = FavType.cardTitle, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis,
                modifier = Modifier.align(Alignment.BottomStart).padding(16.dp),
            )
        }
    }
}

/** What the current upright clip is, inside its own width. */
@Composable
internal fun WallInfo(names: String, title: String, facts: String, progress: Float, modifier: Modifier = Modifier) {
    Box(
        modifier.size(WallSize.w, WallSize.h).clip(Radius.card),
    ) {
        Column(
            Modifier.align(Alignment.BottomStart).fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                .padding(start = 16.dp, end = 16.dp, top = 56.dp, bottom = 14.dp),
        ) {
            Text(names.ifEmpty { title }, style = FavType.section, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (names.isNotEmpty() && title.isNotEmpty()) Text(title, style = FavType.meta, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(facts, style = FavType.meta, color = Color.White.copy(alpha = 0.72f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            ClipProgress(progress, Modifier.padding(top = 8.dp).fillMaxWidth())
        }
    }
}

@Composable
internal fun ClipProgress(fraction: Float, modifier: Modifier = Modifier) {
    Box(modifier.height(4.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(2.dp))) {
        Box(Modifier.fillMaxHeight().fillMaxWidth(fraction.coerceIn(0f, 1f)).background(Fav.gold, RoundedCornerShape(2.dp)))
    }
}

/** Largest size of aspect [a] that fits in [maxW] x [maxH]. */
internal fun fit(maxW: Dp, maxH: Dp, a: Float): Pair<Dp, Dp> {
    if (!a.isFinite() || a <= 0f || maxH.value <= 0f) return maxW to maxH
    return if (maxW.value / maxH.value > a) (maxH * a) to maxH else maxW to (maxW / a)
}

/** One page: a blurred, darkened copy of the thumbnail fills the screen; the sharp thumbnail sits where the video plays. */
@Composable
internal fun ClipPage(c: Clip, aspect: Float) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        BlurredBackdrop(c.thumb)
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val (w, h) = fit(maxWidth, maxHeight, aspect)
            if (c.thumb.isNotEmpty()) FavImage(c.thumb, w, h, Modifier.size(w, h), contentScale = ContentScale.Fit, alignment = Alignment.Center)
        }
    }
}
