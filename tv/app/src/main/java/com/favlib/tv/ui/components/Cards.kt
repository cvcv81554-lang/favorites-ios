@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.components

import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.material.icons.filled.Check
import androidx.compose.foundation.border
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.StarHalf
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Event
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
import androidx.tv.material3.Button
import androidx.tv.material3.ButtonDefaults
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.countdownLabel
import com.favlib.tv.ui.daysUntilDate
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.theme.Fav
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material.icons.filled.Cloud
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.ui.watch.ProgressLine
import com.favlib.tv.ui.watch.Spinner

/** Where a page starts on the reading side: 48 dp from the edge, or 24 beside the rail (set by the shell). */
val LocalEdge = androidx.compose.runtime.compositionLocalOf { 48.dp }

/** Layout constants for a 960x540 dp TV canvas (5% overscan safe area = 48 x 27 dp). */
object Dims {
    /** The page's own reading edge; the free side is always [padH]. */
    val start: Dp @Composable get() = LocalEdge.current
    /** The same for a row that begins with a dense chip: its word stands on the edge. */
    val words: Dp @Composable get() = LocalEdge.current - 11.dp
    /** Padding of a row or grid of picture cards, so the pictures (not their rings) stand on the page's edges. */
    @Composable
    fun cards(top: Dp = 8.dp, bottom: Dp = 8.dp) = PaddingValues(start = start - ring, end = padH - ring, top = top, bottom = bottom)

    val padH = 48.dp
    val padTop = 27.dp
    /** Between two picture cards: their focus ring needs [ring] on each side, so what is seen is 16. */
    val gap = 6.dp
    val ring = 5.dp
    /** Collapsed side rail: 34 start inset + 14 button padding puts its icons 48 dp from the edge. */
    val railW = 94.dp
    val perfW = 124.dp
    val workW = 204.dp
    /** Narrowest work card of a grid: four beside the rail. */
    val gridW = 186.dp
    /** Width of the 16:9 cards in the rows of the watch section and the clips. */
    val card16x9 = 220.dp
}

val CardShape = Radius.card

/** A panel that can be pressed (statistics, a site, a list): a filled surface, a light outline with the focus. Pictures use [PictureCard]. */
@Composable
fun FavCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    /** The current choice among cards (a pair, a photo): wine with a light outline. */
    selected: Boolean = false,
    /** Wide panels pass 1f: a lift would push them over the screen edge. */
    scale: Float = 1.05f,
    content: @Composable ColumnScope.() -> Unit,
) {
    Card(
        onClick = onClick,
        onLongClick = onLongClick,
        modifier = modifier,
        shape = CardDefaults.shape(CardShape),
        colors = CardDefaults.colors(
            containerColor = if (selected) Fav.wine else Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2,
            pressedContentColor = Fav.text,
        ),
        scale = CardDefaults.scale(focusedScale = if (com.favlib.tv.diag.Perf.lift) scale else 1f),
        border = CardDefaults.border(
            border = if (selected) Border(BorderStroke(2.dp, Fav.text.copy(alpha = 0.7f)), shape = CardShape) else Border.None,
            focusedBorder = Border(BorderStroke(2.5.dp, Fav.focus), shape = CardShape),
            pressedBorder = Border(BorderStroke(2.5.dp, Fav.focus), shape = CardShape),
        ),
        content = content,
    )
}

/** Something to press that has no picture of its own (a line of a list, a number, a chart): only words on the page until it has the focus. */
@Composable
fun PlainCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    interactionSource: MutableInteractionSource? = null,
    content: @Composable BoxScope.() -> Unit,
) {
    Surface(
        onClick = onClick, onLongClick = onLongClick, modifier = modifier, interactionSource = interactionSource,
        shape = ClickableSurfaceDefaults.shape(CardShape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent, contentColor = Fav.text, focusedContainerColor = Fav.lit, focusedContentColor = Fav.text,
            pressedContainerColor = Fav.lit, pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(
            focusedBorder = Border(BorderStroke(2.5.dp, Fav.focus), shape = CardShape), pressedBorder = Border(BorderStroke(2.5.dp, Fav.focus), shape = CardShape),
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
        content = content,
    )
}

/** A number that is the point of its place, its name small under it. No box; three to five of them in a row. */
@Composable
fun Figure(value: String, label: String, modifier: Modifier = Modifier, note: String? = null, color: Color = Fav.text, big: Boolean = false) {
    Column(modifier) {
        Text(value, style = if (big) FavType.heroSmall else FavType.number, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(label, style = FavType.meta, color = if (big) Fav.text else Fav.muted, maxLines = 1)
        if (note != null) Text(note, style = FavType.badge, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** A name or a title over its picture: as large as its length allows. Latin is laid out left to right on the reading edge. */
@Composable
fun HeroTitle(text: String, modifier: Modifier = Modifier) {
    val style = when { text.length <= 17 -> FavType.hero; text.length <= 48 -> FavType.heroSmall; else -> FavType.pageTitle }
    Text(
        text, style = style.copy(textDirection = if (hasArabic(text)) TextDirection.Rtl else TextDirection.Ltr, shadow = softShadow), color = Fav.text,
        textAlign = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left,
        maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = modifier.fillMaxWidth(),
    )
}
private val softShadow = androidx.compose.ui.graphics.Shadow(Color(0x66000000), blurRadius = 24f)

/** Facts in one line, apart by space only. Latin ones keep their own direction. */
@Composable
fun Facts(parts: List<String?>, modifier: Modifier = Modifier, color: Color = Fav.muted) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(20.dp), verticalAlignment = Alignment.CenterVertically) {
        for (p in parts) if (!p.isNullOrBlank()) Text(p, style = FavType.meta, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** First line of a page: its tabs on the reading side, a few quiet tools at the free side. */
@Composable
fun TopLine(modifier: Modifier = Modifier, tools: @Composable RowScope.() -> Unit = {}, tabs: @Composable RowScope.() -> Unit) {
    Row(modifier.fillMaxWidth().padding(top = Dims.padTop, end = Dims.padH), verticalAlignment = Alignment.CenterVertically) {
        ScrollRow(Modifier.weight(1f), spacing = 0.dp, end = 12.dp, start = Dims.start - TAB_PAD, content = tabs)
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically, content = tools)
    }
}
/** A chip keeps this room beside its word for the focus: rows of them start that much earlier, so the words stand on the page's edge. */
private val TAB_PAD = 13.dp

/**
 * A picture with its text under it on the page itself, no box around them. With the focus: a light ring around the picture and a
 * slight lift. [text] is not clipped to the picture's width by a frame, so titles start where the picture starts.
 */
@Composable
fun PictureCard(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onLongClick: (() -> Unit)? = null,
    selected: Boolean = false,
    /** Size of the picture inside the card. */
    frame: Modifier = Modifier.fillMaxWidth(),
    picture: @Composable BoxScope.() -> Unit,
    text: @Composable ColumnScope.(focused: Boolean) -> Unit = {},
) {
    val touch = remember { MutableInteractionSource() }
    val focused by touch.collectIsFocusedAsState()
    Card(
        onClick = onClick, onLongClick = onLongClick, modifier = if (onLongClick == null) modifier else modifier.menuKey(onLongClick), interactionSource = touch,
        shape = CardDefaults.shape(androidx.compose.ui.graphics.RectangleShape),
        colors = CardDefaults.colors(
            containerColor = Color.Transparent, contentColor = Fav.text, focusedContainerColor = Color.Transparent, focusedContentColor = Fav.text,
            pressedContainerColor = Color.Transparent, pressedContentColor = Fav.text,
        ),
        scale = CardDefaults.scale(focusedScale = if (com.favlib.tv.diag.Perf.lift) 1.05f else 1f),
        border = CardDefaults.border(border = Border.None, focusedBorder = Border.None, pressedBorder = Border.None),
    ) {
        Column(Modifier.padding(Dims.ring)) {
            Box(frame.ring(focused, selected)) { Box(Modifier.matchParentSize().clip(CardShape)) { picture() } }
            text(focused)
        }
    }
}

/** The remote's menu key does what holding OK does. */
private fun Modifier.menuKey(open: () -> Unit) = onPreviewKeyEvent { e ->
    if (e.nativeKeyEvent.keyCode != android.view.KeyEvent.KEYCODE_MENU) return@onPreviewKeyEvent false
    if (e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) open()
    true
}

/** The ring sits outside the picture, in the room [PictureCard] keeps for it. */
private fun Modifier.ring(focused: Boolean, selected: Boolean) = if (!focused && !selected) this else drawBehind {
    val out = 3.dp.toPx(); val w = (if (focused) 3.dp else 1.6.dp).toPx()
    drawRoundRect(
        if (focused) Fav.focus else Fav.gold, topLeft = androidx.compose.ui.geometry.Offset(-out, -out),
        size = androidx.compose.ui.geometry.Size(size.width + 2 * out, size.height + 2 * out),
        cornerRadius = androidx.compose.ui.geometry.CornerRadius(12.dp.toPx() + out), style = androidx.compose.ui.graphics.drawscope.Stroke(w),
    )
}

/** Text straight on a picture: a soft shadow instead of a box. */
private val onPicture = androidx.compose.ui.graphics.Shadow(Color(0xE6000000), blurRadius = 8f)
@Composable
fun PictureText(text: String, modifier: Modifier = Modifier, color: Color = Fav.text) =
    Text(text, style = FavType.badge.copy(shadow = onPicture, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold), color = color, maxLines = 1, modifier = modifier)

/**
 * The one label chip: over an image (dark, default) or on the page ([bg] = surface2). At most two per image, in fixed
 * places: status top-right, heart top-left, duration bottom-left, rating bottom-right (docs/DESIGN.md).
 */
@Composable
fun Badge(
    text: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    fg: Color = Fav.text,
    bg: Color = Fav.badgeBg,
    iconTint: Color = fg,
    maxWidth: Dp = Dp.Unspecified,
) {
    Row(
        modifier.widthIn(max = maxWidth).background(bg, Radius.badge).padding(horizontal = 8.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
        }
        Text(text, style = FavType.badge, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Letters only: «،» between two Latin names does not make the line Arabic. */
private fun hasArabic(s: String) = s.any { (it in '\u0600'..'\u06FF' || it in '\u0750'..'\u077F' || it in '\uFB50'..'\uFEFF') && it.isLetter() }

/** Names in Latin letters only are apart by a Latin comma. */
private fun latinCommas(s: String) = if (hasArabic(s)) s else s.replace("، ", ", ")

/** The meta text and whether it is right-to-left. */
private fun metaLine(parts: List<String>): Pair<String, Boolean> {
    val p = parts.map { it.trim() }.filter { it.isNotEmpty() }
    val rtl = p.any { hasArabic(it) }
    return (if (rtl) p.joinToString("   ") { if (hasArabic(it)) it else Fmt.iso(it) } else latinCommas(p.joinToString("   "))) to rtl
}

/**
 * A card's text: a title of up to two lines, one meta line and an optional second one ([extra]; "" keeps its place
 * empty, null = none). A Latin-only line is
 * laid out left-to-right but aligned right with the Arabic UI (the ellipsis then falls at its end).
 */
@Composable
fun CardText(title: String, meta: List<String>, modifier: Modifier = Modifier, extra: String? = null, /** A card of a row: null = everything shows; else only the name, and the rest in its one line while it has the focus. */ on: Boolean? = null) {
    if (on != null) { CalmText(title, meta, modifier, extra, on); return }
    @Suppress("NAME_SHADOWING") val extra = extra?.let(::latinCommas)
    val right = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left
    val t = title.ifBlank { "بدون عنوان" }
    val line = remember(meta) { metaLine(meta) }
    Column(modifier.fillMaxWidth().padding(top = 9.dp)) {
        Text(
            t, style = FavType.cardTitle.copy(textDirection = if (hasArabic(t)) TextDirection.Rtl else TextDirection.Ltr),
            textAlign = right, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
        if (line.first.isNotEmpty()) Text(
            line.first, style = FavType.meta.copy(textDirection = if (line.second) TextDirection.Rtl else TextDirection.Ltr),
            color = Fav.muted, textAlign = right, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
        if (!extra.isNullOrEmpty()) Text(
            extra, style = FavType.meta.copy(textDirection = if (hasArabic(extra)) TextDirection.Rtl else TextDirection.Ltr),
            color = Fav.text.copy(alpha = 0.84f), textAlign = right, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** The name in one line (it runs when it is longer and has the focus), and under it, only then, the rest. The place of both is always kept: nothing moves. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun CalmText(title: String, meta: List<String>, modifier: Modifier, extra: String?, on: Boolean) {
    val right = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left
    val t = title.ifBlank { "بدون عنوان" }
    val line = remember(meta, extra) { metaLine(listOfNotNull(extra?.let(::latinCommas)) + meta) }
    val run = if (on && com.favlib.tv.diag.Perf.fades) Modifier.basicMarquee(iterations = 2, initialDelayMillis = 900, velocity = 40.dp) else Modifier
    Column(modifier.fillMaxWidth().padding(top = 9.dp)) {
        // a running line starts at the beginning of its own language: a Latin name from its left
        androidx.compose.runtime.CompositionLocalProvider(LocalLayoutDirection provides if (hasArabic(t)) LayoutDirection.Rtl else LayoutDirection.Ltr) {
            Text(
                t, style = FavType.cardTitle.copy(textDirection = if (hasArabic(t)) TextDirection.Rtl else TextDirection.Ltr),
                textAlign = right, maxLines = 1, overflow = if (on) TextOverflow.Clip else TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth().then(run),
            )
        }
        Text(
            if (on) line.first.ifEmpty { " " } else " ", style = FavType.meta.copy(textDirection = if (line.second) TextDirection.Rtl else TextDirection.Ltr),
            color = Fav.muted, textAlign = right, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
    }
}

/**
 * The one 16:9 card of the app (works, add-on items, site results, clips): image, [CardText] under it, dimmed when
 * seen, a progress line and a busy cover. [width] null = as wide as its grid cell; [decode] is the image's decode width.
 */
@Composable
fun MediaCard(
    image: String,
    title: String,
    meta: List<String>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp? = null,
    decode: Dp = width ?: Dims.workW,
    alignment: Alignment = Alignment.Center,
    onLongClick: (() -> Unit)? = null,
    extra: String? = null,
    seen: Boolean = false,
    progress: Float = 0f,
    /** Text of the busy cover; null = not busy. */
    busy: String? = null,
    badges: @Composable BoxScope.() -> Unit = {},
) {
    PictureCard(
        onClick, if (width != null) modifier.width(width + Dims.ring * 2) else modifier, onLongClick,
        frame = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
        picture = {
            FavImage(image, decode, decode * 9 / 16, Modifier.fillMaxSize(), alignment = alignment)
            if (busy == null) {
                if (seen) Box(Modifier.fillMaxSize().background(Color(0x66000000)))
                Box(Modifier.fillMaxWidth().fillMaxHeight(0.45f).align(Alignment.BottomCenter).background(Brush.verticalGradient(listOf(Color.Transparent, Color(0x99000000)))))
                badges()
                if (progress > 0f) ProgressLine(progress, Modifier.align(Alignment.BottomCenter))
            } else Column(
                Modifier.fillMaxSize().background(Fav.overlay),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                Spinner(32.dp)
                Text(busy, style = MaterialTheme.typography.bodySmall, color = Fav.text)
            }
        },
        text = { focused -> CardText(title, meta, extra = extra, on = focused) },
    )
}

/** Status badge of a [MediaCard] (top-right): «شفته» leads, then what else is true («شفته · MEGA»). */
@Composable
fun BoxScope.StatusBadge(seen: Boolean, text: String, icon: ImageVector? = null, tint: Color = Fav.text) {
    val label = if (!seen) text else if (text.isEmpty()) "شفته" else "شفته  $text"
    if (label.isNotEmpty()) Badge(
        label, Modifier.align(Alignment.TopStart).padding(8.dp),
        icon = if (seen) Icons.Filled.CheckCircle else icon, iconTint = if (seen) Fav.ok else tint,
        fg = if (seen) Fav.text else tint,
    )
}

/** Bottom-left of a [MediaCard]: how long it is, or how much is left. */
@Composable
fun BoxScope.TimeBadge(text: String, progress: Boolean = false) {
    if (text.isNotEmpty()) PictureText(text, Modifier.align(Alignment.BottomEnd).padding(start = 9.dp, end = 9.dp, bottom = if (progress) 9.dp else 6.dp))
}

/** The one performer card: photo 2:3, name, stars (or a custom subtitle). */
@Composable
fun PerformerCard(
    p: Performer,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp = Dims.perfW,
    subtitle: String? = null,
    rotate: Boolean = false,
    /** Fills its grid cell; [width] is then only the decode size. */
    fill: Boolean = false,
    onLongClick: (() -> Unit)? = null,
) {
    val h = width * 1.5f
    PictureCard(
        onClick, if (fill) modifier.fillMaxWidth() else modifier.width(width + Dims.ring * 2), onLongClick,
        frame = if (fill) Modifier.fillMaxWidth().aspectRatio(2f / 3f) else Modifier.size(width, h),
        picture = {
            val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState()
            // derived: a cloud scan publishes often, a card recomposes only when its own photos change
            val extra by remember(p.id) { derivedStateOf { cloud.value.let { if (p.id == it.person) it.photos.take(5) else emptyList() } } }
            val frame = Modifier.fillMaxSize()
            if (rotate) RotatingPortrait(listOf(p.cover) + extra + p.photos, width, h, initials(p.name), frame)   // cover first, always
            else FavImage(p.cover, width, h, frame, placeholder = initials(p.name))
            if (p.fav) {
                Box(
                    Modifier.align(Alignment.TopEnd).padding(7.dp).background(Color(0x66000000), CircleShape).padding(4.dp),
                ) { Icon(Icons.Filled.Favorite, contentDescription = "مفضلة", tint = Fav.rose, modifier = Modifier.size(15.dp)) }
            }
        },
        text = {
          Column(Modifier.padding(top = 9.dp)) {
            Text(p.name, style = FavType.cardTitle, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Box(Modifier.height(26.dp), contentAlignment = Alignment.CenterStart) {
                when {
                    subtitle != null -> Text(subtitle, style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    p.rating > 0 -> Stars(p.rating, 14.dp)
                }
            }
          }
        },
    )
}

/**
 * A library work: status (seen / countdown / queued, and «MEGA» when his file is there), my rating and the length on the
 * image; studio and date under the title.
 */
@Composable
fun WorkCard(
    w: Work,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp? = Dims.workW,
    today: String = "",
    /** Performer names (gold line); null = no line. */
    cast: String? = null,
    busy: String? = null,
    onLongClick: (() -> Unit)? = null,
) {
    val upcoming = w.upc || (today.isNotEmpty() && w.date > today)
    val cloud = inCloud(w.key)
    val state = when {
        w.seen -> ""   // StatusBadge says it
        upcoming -> {
            val days = if (today.isNotEmpty()) daysUntilDate(w.d, today) else null
            if (days != null && days >= 0) countdownLabel(days) else if (w.d.isNotEmpty()) Fmt.date(w.d) else "قادم"
        }
        w.q -> "للمشاهدة"
        else -> ""
    }
    val status = if (!cloud) state else if (state.isEmpty()) "MEGA" else "$state  MEGA"
    val length = Fmt.duration(w.minutes * 60)
    val rated = w.rated > 0
    MediaCard(
        w.p, w.t, if (w.fromSite) listOf("من ${w.site}") else listOf(w.s, Fmt.shortDate(w)), onClick, modifier, width = width,
        extra = cast, seen = w.seen, busy = busy, onLongClick = onLongClick,
    ) {
        StatusBadge(w.seen, status, if (upcoming) Icons.Filled.Event else if (w.q) Icons.Filled.Bookmark else Icons.Filled.Cloud)
        if (rated) PictureText("★ " + Fmt.one(w.rated), Modifier.align(Alignment.BottomStart).padding(horizontal = 9.dp, vertical = 6.dp), color = Fav.gold)
        TimeBadge(length)
    }
}

/** The library work has a file in his MEGA. The caller recomposes only when the answer changes, not on every scan step. */
@Composable
fun inCloud(workKey: String?): Boolean {
    val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState()
    return remember(workKey) { derivedStateOf { workKey in cloud.value.works } }.value
}

/** Last tile of a shelf: opens the full list. */
@Composable
fun MoreTile(onClick: () -> Unit, width: Dp, height: Dp, modifier: Modifier = Modifier, label: String = "الكل") {
    PlainCard(onClick, modifier.size(width, height)) {
        Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(44.dp).background(Fav.glass, CircleShape), contentAlignment = Alignment.Center) {
                Icon(Icons.AutoMirrored.Filled.ArrowForward, contentDescription = null, tint = Fav.text, modifier = Modifier.size(22.dp))
            }
            Spacer(Modifier.height(8.dp))
            Text(label, style = FavType.cardTitle)
        }
    }
}

/** 0–5 stars in 0.5 steps. Gold, same as the phone. */
@Composable
fun Stars(value: Double, size: Dp = 16.dp, modifier: Modifier = Modifier) {
    Row(modifier, horizontalArrangement = Arrangement.spacedBy(1.dp)) {
        for (i in 0 until 5) {
            val v = value - i
            val icon = when {
                v >= 1.0 -> Icons.Filled.Star
                v >= 0.5 -> Icons.AutoMirrored.Filled.StarHalf
                else -> Icons.Filled.StarBorder
            }
            Icon(icon, contentDescription = null, tint = if (v >= 0.5) Fav.gold else Fav.muted.copy(alpha = 0.6f), modifier = Modifier.size(size))
        }
    }
}

/** Inside settings a [FavChip] is a choice: a pill, filled when it is the one in use. */
val LocalChoices = androidx.compose.runtime.staticCompositionLocalOf { false }

/** A tab or a filter: words on the page. The chosen one is bright over a gold line; the one with the focus is a light pill. */
@Composable
fun FavChip(
    text: String,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    onFocused: (() -> Unit)? = null,
    /** Muted second part after the label, e.g. a count («208»). */
    secondary: String? = null,
    /** Less vertical padding, for screens with two chip rows. */
    dense: Boolean = false,
    /** A tab of the page: one size larger than a filter. */
    tab: Boolean = false,
    /** false where many of a row are on at once: bright is enough, a line under each would be a fence. */
    line: Boolean = true,
) {
    val choice = LocalChoices.current
    Surface(
        onClick = onClick,
        modifier = if (onFocused != null) modifier.onFocusChanged { if (it.isFocused) onFocused() } else modifier,
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (!choice) Color.Transparent else if (selected) Fav.wine else Fav.glass, contentColor = if (selected || choice) Fav.text else Fav.muted,
            focusedContainerColor = Fav.focus, focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus, pressedContentColor = Fav.onFocus,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1f),
    ) {
        val accent = Fav.gold
        val lit = LocalContentColor.current == Fav.onFocus
        Row(
            Modifier.padding(horizontal = if (dense) 11.dp else 13.dp, vertical = if (dense) 5.dp else 7.dp).then(
                if (!selected || !line || lit || choice) Modifier else Modifier.drawBehind {
                    val h = 2.5.dp.toPx()
                    drawRoundRect(accent, topLeft = androidx.compose.ui.geometry.Offset(0f, size.height + 1.dp.toPx()), size = androidx.compose.ui.geometry.Size(size.width, h),
                        cornerRadius = androidx.compose.ui.geometry.CornerRadius(h / 2))
                }),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val mark = icon ?: if (choice && selected) Icons.Filled.Check else null
            if (mark != null) {
                Icon(mark, contentDescription = null, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(6.dp))
            }
            Text(text, style = (if (tab) FavType.tab else MaterialTheme.typography.labelLarge).let { if (selected) it.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold) else it }, maxLines = 1)
            if (!secondary.isNullOrEmpty()) {
                Spacer(Modifier.width(6.dp))
                Text(secondary, style = MaterialTheme.typography.labelMedium, maxLines = 1, color = LocalContentColor.current.copy(alpha = 0.6f))
            }
        }
    }
}

/** Action button. Primary (one per screen) has the accent on it; the one with the focus is light. */
@Composable
fun FavButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    primary: Boolean = false,
    iconTint: Color? = null,
    enabled: Boolean = true,
    /** Optional second line (e.g. «من 12:30» on a resume button). */
    sub: String? = null,
    /** Shorter, for the control rows above a grid. */
    dense: Boolean = false,
    /** Only the icon until it has the focus: for the lesser actions of a row. */
    brief: Boolean = false,
    /** In a menu: what it is about, quiet at the row's far end. */
    value: String? = null,
) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    val look = LocalButtons.current
    val row = look == ButtonLook.MENU
    val words = look == ButtonLook.WORDS
    @Suppress("NAME_SHADOWING") val text = if (brief && !row && !focused) "" else text
    Button(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        shape = ButtonDefaults.shape(if (row) CardShape else RoundedCornerShape(50)),
        colors = ButtonDefaults.colors(
            containerColor = if (row || words) Color.Transparent else Fav.glass,
            contentColor = if (primary) Fav.gold else if (words) Fav.muted else Fav.text,
            focusedContainerColor = Fav.focus,
            focusedContentColor = Fav.onFocus,
            pressedContainerColor = Fav.focus,
            pressedContentColor = Fav.onFocus,
            disabledContainerColor = Color.Transparent,
            disabledContentColor = Fav.muted,
        ),
        scale = ButtonDefaults.scale(focusedScale = if (row) 1f else 1.04f),
        border = ButtonDefaults.border(
            border = Border.None,
            focusedBorder = Border.None, pressedBorder = Border.None, disabledBorder = Border.None, focusedDisabledBorder = Border.None,
        ),
        contentPadding = when {
            row -> PaddingValues(horizontal = 16.dp, vertical = if (dense) 5.dp else 9.dp)
            words -> PaddingValues(horizontal = 11.dp, vertical = 5.dp)
            dense && text.isEmpty() -> PaddingValues(horizontal = 10.dp, vertical = 6.dp)
            dense -> PaddingValues(horizontal = 16.dp, vertical = 6.dp)
            text.isEmpty() -> PaddingValues(horizontal = 14.dp, vertical = 10.dp)
            else -> PaddingValues(horizontal = 22.dp, vertical = 10.dp)
        },
        interactionSource = interaction,
    ) {
        if (icon != null) {
            Icon(
                icon, contentDescription = null, modifier = Modifier.size(if (words) 18.dp else 20.dp),
                tint = if (focused || iconTint == null) LocalContentColor.current else iconTint,
            )
            if (text.isNotEmpty()) Spacer(Modifier.width(if (row) 14.dp else 8.dp))
        }
        if (text.isNotEmpty()) {
            if (sub.isNullOrEmpty() || words) Text(text, style = MaterialTheme.typography.labelLarge)
            else Column {
                Text(text, style = MaterialTheme.typography.labelLarge)
                Text(sub, style = MaterialTheme.typography.labelSmall, color = LocalContentColor.current.copy(alpha = 0.75f), maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        if (row) {
            Spacer(Modifier.width(14.dp).weight(1f))
            if (!value.isNullOrEmpty()) Text(value, style = MaterialTheme.typography.labelSmall, color = LocalContentColor.current.copy(alpha = 0.7f), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 230.dp))
        }
    }
}

/** How the [FavButton]s inside look: pills, the lines of a menu that all start on one edge, or quiet words (their second line is left out). */
enum class ButtonLook { PILL, MENU, WORDS }
val LocalButtons = androidx.compose.runtime.staticCompositionLocalOf { ButtonLook.PILL }

/** The one dialog panel. Its title is [FavType.section]; a list of actions is a [MenuDialog]. */
@Composable
fun Modifier.panel(width: Dp): Modifier = width(width).background(Fav.surface, Radius.panel).padding(24.dp)

/** A field to write in. */
@Composable
fun Modifier.field(focused: Boolean): Modifier =
    background(Fav.surface2, CardShape).border(if (focused) 2.5.dp else 1.dp, if (focused) Fav.focus else Fav.line, CardShape).padding(horizontal = 18.dp, vertical = 12.dp)

/** A dialog whose buttons are the lines of a menu ([ButtonLook.MENU]). */
@Composable
fun MenuDialog(onDismiss: () -> Unit, content: @Composable () -> Unit) = androidx.compose.ui.window.Dialog(onDismissRequest = onDismiss) {
    androidx.compose.runtime.CompositionLocalProvider(LocalButtons provides ButtonLook.MENU, content = content)
}

/** Read-only fact chip (age, country, tag). */
@Composable
fun InfoChip(text: String, modifier: Modifier = Modifier, icon: ImageVector? = null) =
    Badge(text, modifier.heightIn(min = 28.dp), icon = icon, bg = Fav.surface2, iconTint = Fav.muted)

/** The one shelf / section title, its note small under it. [pad] is for a header inside something that has its own padding. */
@Composable
fun SectionHeader(title: String, modifier: Modifier = Modifier, subtitle: String? = null, pad: Dp = Dp.Unspecified) {
    Column(modifier.padding(start = if (pad == Dp.Unspecified) Dims.start else pad, end = if (pad == Dp.Unspecified) Dims.padH else pad)) {
        Text(title, style = FavType.section, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (!subtitle.isNullOrEmpty()) Text(subtitle, style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** One row of chips that scrolls; the side with more chips fades out under a gold arrow, so a cut row never looks complete. */
@Composable
fun ScrollRow(modifier: Modifier = Modifier, spacing: Dp = 8.dp, start: Dp = Dp.Unspecified, end: Dp = Dims.padH, content: @Composable RowScope.() -> Unit) {
    val from = if (start == Dp.Unspecified) Dims.start else start
    val state = rememberScrollState()
    // the row is cut at the overscan-safe edge, so the arrow is always visible; 4 dp keep the focused chip's lift whole
    Box(modifier.fillMaxWidth().padding(start = (from - 4.dp).coerceAtLeast(0.dp), end = (end - 4.dp).coerceAtLeast(0.dp))) {
        Row(
            Modifier.cutFade(state).horizontalScroll(state).padding(horizontal = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(spacing), verticalAlignment = Alignment.CenterVertically, content = content,
        )
        ScrollCues(state)
    }
}

/** The fade + arrow on each cut side of a horizontally scrolling [state]; put it over the row, in the same box. */
@Composable
fun BoxScope.ScrollCues(state: ScrollableState) {
    val (less, more) = cutSides(state)
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    if (more) ScrollCue(Alignment.CenterEnd, right = !rtl)
    if (less) ScrollCue(Alignment.CenterStart, right = rtl)
}

/** The chips of a cut side melt away before its arrow: put it on the scrolling row itself. */
@Composable
fun Modifier.cutFade(state: ScrollableState): Modifier {
    val (less, more) = cutSides(state)
    if (!less && !more) return this
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val left = if (rtl) more else less
    val right = if (rtl) less else more
    return graphicsLayer(compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen).drawWithContent {
        drawContent()
        val a = 26.dp.toPx() / size.width; val b = 62.dp.toPx() / size.width
        if (left) drawRect(Brush.horizontalGradient(a to Color.Transparent, b to Color.Black), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
        if (right) drawRect(Brush.horizontalGradient(1f - b to Color.Black, 1f - a to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
    }
}

/** Whether something is cut before and after what shows. */
@Composable
private fun cutSides(state: ScrollableState): Pair<Boolean, Boolean> {
    // before the first measure a ScrollState claims an endless range: wait for the real one
    val more by remember(state) { derivedStateOf { state.canScrollForward && (state as? ScrollState)?.maxValue != Int.MAX_VALUE } }
    val less by remember(state) { derivedStateOf { state.canScrollBackward } }
    return less to more
}

@Composable
private fun BoxScope.ScrollCue(side: Alignment, right: Boolean) {
    Box(Modifier.matchParentSize()) {
        // an absolute direction: never mirrored
        Icon(
            if (right) Icons.Filled.ChevronRight else Icons.Filled.ChevronLeft, contentDescription = null, tint = Fav.muted,
            modifier = Modifier.align(side).size(24.dp),
        )
    }
}

/** A sideways row of picture cards whose first picture stands on the page's edge. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun CardRow(modifier: Modifier = Modifier, state: androidx.compose.foundation.lazy.LazyListState = androidx.compose.foundation.lazy.rememberLazyListState(), content: androidx.compose.foundation.lazy.LazyListScope.() -> Unit) =
    // the page may scroll by another rule ([PageScroll]); sideways the next card always keeps showing
    androidx.compose.runtime.CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides CalmScroll) {
        LazyRow(modifier, state, contentPadding = Dims.cards(), horizontalArrangement = Arrangement.spacedBy(Dims.gap), content = content)
    }

/** A titled horizontal row of cards; scrolls fully into view when focus enters it. */
@Composable
fun <T> Shelf(
    title: String,
    items: List<T>,
    key: (T) -> String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    onAll: (() -> Unit)? = null,
    allSize: Pair<Dp, Dp> = Dims.perfW to Dims.perfW * 1.5f,
    content: @Composable (T) -> Unit,
) {
    Column(modifier.bringIntoViewOnFocus().padding(top = 18.dp)) {
        if (title.isNotEmpty()) SectionHeader(title, subtitle = subtitle)
        CardRow {
            items(items, key = { key(it) }) { content(it) }
            if (onAll != null) {
                item(key = "__all") { MoreTile(onAll, allSize.first, allSize.second, Modifier.padding(Dims.ring)) }
            }
        }
    }
}

/** Real empty state: what is missing and the next step. */
@Composable
fun EmptyState(
    icon: ImageVector,
    title: String,
    body: String,
    modifier: Modifier = Modifier,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
    actionFocus: FocusRequester? = null,
) {
    Column(modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(icon, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(44.dp))
        Spacer(Modifier.height(12.dp))
        Text(title, style = FavType.section, color = Fav.text, textAlign = TextAlign.Center)
        Spacer(Modifier.height(6.dp))
        Text(body, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, textAlign = TextAlign.Center, modifier = Modifier.width(420.dp))
        if (actionLabel != null && onAction != null) {
            Spacer(Modifier.height(18.dp))
            FavButton(actionLabel, onAction, modifier = if (actionFocus != null) Modifier.focusRequester(actionFocus) else Modifier, primary = true)
        }
    }
}

/** Flat placeholder shelf while lists are computed (no shimmer: cheap on a weak TV). */
@Composable
fun SkeletonShelf(cardW: Dp, cardH: Dp, modifier: Modifier = Modifier, count: Int = 6) {
    Column(modifier.padding(top = 18.dp)) {
        Box(Modifier.padding(start = Dims.start).size(160.dp, 20.dp).background(Fav.surface, RoundedCornerShape(6.dp)))
        Spacer(Modifier.height(14.dp))
        Row(Modifier.padding(start = Dims.start), horizontalArrangement = Arrangement.spacedBy(Dims.gap + Dims.ring * 2)) {
            repeat(count) { Box(Modifier.size(cardW, cardH).background(Fav.surface, CardShape)) }
        }
    }
}

/** Screen title line used by top-level screens. */
@Composable
fun ScreenTitle(title: String, modifier: Modifier = Modifier, subtitle: String? = null) {
    Row(modifier.padding(start = Dims.start, end = Dims.padH, top = Dims.padTop), verticalAlignment = Alignment.Bottom) {
        Text(title, style = FavType.pageTitle, color = Fav.text, maxLines = 1)
        if (!subtitle.isNullOrEmpty()) {
            Spacer(Modifier.width(12.dp))
            Text(subtitle, style = FavType.meta, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(bottom = 6.dp))
        }
    }
}
