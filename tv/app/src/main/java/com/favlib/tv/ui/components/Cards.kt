@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.components

import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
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

/** Layout constants for a 960x540 dp TV canvas (5% overscan safe area = 48 x 27 dp). */
object Dims {
    val padH = 48.dp
    val padTop = 27.dp
    val gap = 16.dp
    /** Collapsed side rail: 34 start inset + 14 button padding puts its icons 48 dp from the edge. */
    val railW = 94.dp
    val perfW = 124.dp
    val workW = 236.dp
    /** One width for every 16:9 card row of the watch section and the clips rows. */
    val card16x9 = 280.dp
}

val CardShape = RoundedCornerShape(12.dp)

@Composable
private fun cardColors() = CardDefaults.colors(
    containerColor = Fav.surface,
    contentColor = Fav.text,
    focusedContainerColor = Fav.surface2,
    focusedContentColor = Fav.text,
)

@Composable
private fun cardBorder() = CardDefaults.border(
    focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = CardShape),
)

/** Portrait performer card: photo 2:3, name, stars (or a custom subtitle). */
@Composable
fun PerformerCard(
    p: Performer,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp = Dims.perfW,
    subtitle: String? = null,
    rotate: Boolean = false,
) {
    val h = width * 1.5f
    Card(
        onClick = onClick,
        modifier = modifier.width(width),
        shape = CardDefaults.shape(CardShape),
        colors = cardColors(),
        scale = CardDefaults.scale(focusedScale = 1.06f),
        border = cardBorder(),
    ) {
        Box {
            val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState()
            // derived: a cloud scan publishes often, a card recomposes only when its own photos change
            val extra by remember(p.id) { derivedStateOf { cloud.value.let { if (p.id == it.person) it.photos.take(5) else emptyList() } } }
            if (rotate) RotatingPortrait(listOf(p.cover) + extra + p.photos, width, h, initials(p.name))   // cover first, always
            else FavImage(p.cover, width, h, Modifier.size(width, h), placeholder = initials(p.name))
            if (p.fav) {
                Box(
                    Modifier.align(Alignment.TopEnd).padding(6.dp)
                        .background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(4.dp),
                ) { Icon(Icons.Filled.Favorite, contentDescription = "مفضلة", tint = Fav.rose, modifier = Modifier.size(14.dp)) }
            }
        }
        Column(Modifier.padding(horizontal = 8.dp, vertical = 6.dp)) {
            Text(p.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Box(Modifier.height(26.dp), contentAlignment = Alignment.CenterStart) {
                when {
                    subtitle != null -> Text(subtitle, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    p.rating > 0 -> Stars(p.rating, 16.dp)
                }
            }
        }
    }
}

/** Landscape work card: poster 16:9 with a status badge (countdown when upcoming), my rating, length, title, studio · date, optional cast line. */
@Composable
fun WorkCard(
    w: Work,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    width: Dp = Dims.workW,
    today: String = "",
    /** Performer names (third line); "" = no line. */
    cast: String = "",
) {
    val h = width * 0.5625f
    Card(
        onClick = onClick,
        modifier = modifier.width(width),
        shape = CardDefaults.shape(CardShape),
        colors = cardColors(),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = cardBorder(),
    ) {
        Box {
            FavImage(w.p, width, h, Modifier.size(width, h), alignment = Alignment.Center)
            val upcoming = w.upc || (today.isNotEmpty() && w.date > today)
            when {
                w.seen -> Badge(Icons.Filled.CheckCircle, "شفته", Fav.gold, Modifier.align(Alignment.TopStart).padding(6.dp))
                upcoming -> {
                    val days = if (today.isNotEmpty()) daysUntilDate(w.d, today) else null
                    val label = when {
                        days != null && days >= 0 -> countdownLabel(days)
                        w.d.isNotEmpty() -> Fmt.date(w.d)
                        else -> "قادم"
                    }
                    Badge(Icons.Filled.Event, label, Fav.text, Modifier.align(Alignment.TopStart).padding(6.dp))
                }
                w.q -> Badge(Icons.Filled.Bookmark, "للمشاهدة", Fav.text, Modifier.align(Alignment.TopStart).padding(6.dp))
            }
            // side by side: a rated work with a file in MEGA showed one badge on top of the other
            Row(
                Modifier.align(Alignment.BottomStart).padding(6.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically,
            ) {
                if (w.r > 0) {
                    // «★ 4.5» pill, same size as the duration pill: tiny stars are unreadable at 10 ft.
                    Text(
                        "★ " + Fmt.one(w.r.toDouble()),
                        style = MaterialTheme.typography.labelMedium,
                        color = Fav.gold,
                        modifier = Modifier
                            .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp))
                            .padding(horizontal = 5.dp, vertical = 1.dp),
                    )
                }
                if (inCloud(w.key)) Badge(Icons.Filled.CheckCircle, "MEGA", Fav.gold, Modifier)
            }
            if (w.minutes > 0) {
                Text(
                    Fmt.duration(w.minutes * 60),
                    style = MaterialTheme.typography.labelMedium,
                    color = Fav.text,
                    modifier = Modifier.align(Alignment.BottomEnd).padding(6.dp)
                        .background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(4.dp))
                        .padding(horizontal = 5.dp, vertical = 1.dp),
                )
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 7.dp)) {
            Text(w.t.ifEmpty { "بدون عنوان" }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                Fmt.meta(w.s, Fmt.workDate(w)),
                style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (cast.isNotEmpty()) {
                Text(cast, style = MaterialTheme.typography.bodySmall, color = Fav.gold.copy(alpha = 0.9f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** The library work has a file in his MEGA. The caller recomposes only when the answer changes, not on every scan step. */
@Composable
fun inCloud(workKey: String?): Boolean {
    val cloud = com.favlib.tv.cloud.Cloud.state.collectAsState()
    return remember(workKey) { derivedStateOf { workKey in cloud.value.works } }.value
}

@Composable
private fun Badge(icon: ImageVector, text: String, tint: Color, modifier: Modifier) {
    Row(
        modifier.background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(6.dp)).padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(4.dp))
        Text(text, style = MaterialTheme.typography.labelMedium, color = Fav.text)
    }
}

/** Last tile of a shelf: opens the full list. */
@Composable
fun MoreTile(onClick: () -> Unit, width: Dp, height: Dp, modifier: Modifier = Modifier, label: String = "الكل") {
    Card(
        onClick = onClick,
        modifier = modifier.size(width, height),
        shape = CardDefaults.shape(CardShape),
        colors = cardColors(),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = cardBorder(),
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(Icons.AutoMirrored.Filled.ArrowForward, contentDescription = null, modifier = Modifier.size(24.dp))
                Spacer(Modifier.height(6.dp))
                Text(label, style = MaterialTheme.typography.titleSmall)
            }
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

/** Focusable filter / tab chip. Selected = wine with gold text, focused = solid gold. */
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
) {
    Surface(
        onClick = onClick,
        modifier = if (onFocused != null) modifier.onFocusChanged { if (it.isFocused) onFocused() } else modifier,
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (selected) Fav.wine else Fav.surface,
            contentColor = if (selected) Fav.gold else Fav.muted,
            focusedContainerColor = Fav.gold,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.04f),
    ) {
        Row(Modifier.padding(horizontal = if (dense) 14.dp else 18.dp, vertical = if (dense) 5.dp else 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) {
                Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
            }
            Text(text, style = MaterialTheme.typography.labelLarge, maxLines = 1)
            if (!secondary.isNullOrEmpty()) {
                Spacer(Modifier.width(6.dp))
                Text(secondary, style = MaterialTheme.typography.labelMedium, maxLines = 1,
                    color = LocalContentColor.current.copy(alpha = 0.6f))
            }
        }
    }
}

/** Action button. Primary = gold tint; every focused button turns solid gold. */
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
) {
    val interaction = remember { MutableInteractionSource() }
    val focused by interaction.collectIsFocusedAsState()
    Button(
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        shape = ButtonDefaults.shape(RoundedCornerShape(12.dp)),
        colors = ButtonDefaults.colors(
            containerColor = if (primary) Fav.gold.copy(alpha = 0.22f) else Fav.surface2,
            contentColor = if (primary) Fav.gold else Fav.text,
            focusedContainerColor = Fav.gold,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
            disabledContainerColor = Fav.surface,
            disabledContentColor = Fav.muted,
        ),
        scale = ButtonDefaults.scale(focusedScale = 1.04f),
        contentPadding = when {
            dense && text.isEmpty() -> PaddingValues(horizontal = 10.dp, vertical = 6.dp)
            dense -> PaddingValues(horizontal = 16.dp, vertical = 6.dp)
            text.isEmpty() -> PaddingValues(horizontal = 14.dp, vertical = 10.dp)
            else -> PaddingValues(horizontal = 20.dp, vertical = 10.dp)
        },
        interactionSource = interaction,
    ) {
        if (icon != null) {
            Icon(
                icon, contentDescription = null, modifier = Modifier.size(20.dp),
                tint = if (focused || iconTint == null) LocalContentColor.current else iconTint,
            )
            if (text.isNotEmpty()) Spacer(Modifier.width(8.dp))
        }
        if (text.isNotEmpty()) {
            if (sub.isNullOrEmpty()) Text(text, style = MaterialTheme.typography.labelLarge)
            else Column {
                Text(text, style = MaterialTheme.typography.labelLarge)
                Text(sub, style = MaterialTheme.typography.labelSmall, color = LocalContentColor.current.copy(alpha = 0.75f))
            }
        }
    }
}

/** Read-only fact chip (age, country, tag). */
@Composable
fun InfoChip(text: String, modifier: Modifier = Modifier, icon: ImageVector? = null) {
    Row(
        modifier.background(Fav.surface2, RoundedCornerShape(8.dp)).padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(5.dp))
        }
        Text(text, style = MaterialTheme.typography.labelMedium, color = Fav.text, maxLines = 1)
    }
}

@Composable
fun SectionHeader(title: String, modifier: Modifier = Modifier, subtitle: String? = null) {
    Row(modifier.padding(horizontal = Dims.padH), verticalAlignment = Alignment.Bottom) {
        Text(title, style = MaterialTheme.typography.titleLarge, color = Fav.text)
        if (!subtitle.isNullOrEmpty()) {
            Spacer(Modifier.width(10.dp))
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = Fav.muted, modifier = Modifier.padding(bottom = 3.dp))
        }
    }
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
        SectionHeader(title, subtitle = subtitle)
        Spacer(Modifier.height(6.dp))
        LazyRow(
            contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(Dims.gap),
        ) {
            items(items, key = { key(it) }) { content(it) }
            if (onAll != null) {
                item(key = "__all") { MoreTile(onAll, allSize.first, allSize.second) }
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
        Text(title, style = MaterialTheme.typography.titleLarge, color = Fav.text, textAlign = TextAlign.Center)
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
        Box(Modifier.padding(horizontal = Dims.padH).size(160.dp, 20.dp).background(Fav.surface, RoundedCornerShape(6.dp)))
        Spacer(Modifier.height(14.dp))
        Row(Modifier.padding(horizontal = Dims.padH), horizontalArrangement = Arrangement.spacedBy(Dims.gap)) {
            repeat(count) { Box(Modifier.size(cardW, cardH).background(Fav.surface, CardShape)) }
        }
    }
}

/** Screen title line used by top-level screens. */
@Composable
fun ScreenTitle(title: String, modifier: Modifier = Modifier, subtitle: String? = null) {
    Row(modifier.padding(start = Dims.padH, end = Dims.padH, top = Dims.padTop), verticalAlignment = Alignment.Bottom) {
        Text(title, style = MaterialTheme.typography.headlineMedium, color = Fav.text)
        if (!subtitle.isNullOrEmpty()) {
            Spacer(Modifier.width(12.dp))
            Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(bottom = 4.dp))
        }
    }
}
