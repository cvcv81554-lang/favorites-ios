package com.favlib.tv.ui.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bolt
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius

// Shared parts of the watch cards: one badge look, one duration format, one two-line text block, one skeleton.
// Fixed badge slots on a poster: top-start one status (ready / quality), top-end the seen check,
// bottom-end the duration, the bottom edge the progress line.

/** Small poster badge (dark background, 14 sp); long text is cut with an ellipsis at [maxWidth]. */
@Composable
fun CardBadge(
    text: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    fg: Color = Fav.text,
    bg: Color = Fav.badgeBg,
    maxWidth: Dp = 150.dp,
) {
    Row(
        modifier.widthIn(max = maxWidth).background(bg, Radius.badge).padding(horizontal = 8.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = fg, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(4.dp))
        }
        Text(text, style = FavType.badge, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** «جاهز» with a bolt, in green: a link that starts at once. */
@Composable
fun ReadyBadge(modifier: Modifier = Modifier) = CardBadge("جاهز", modifier, icon = Icons.Filled.Bolt, fg = Fav.ok)

/** «29 د» / «1 س 20 د» — the one duration format of the cards. */
fun durLabel(sec: Int): String {
    if (sec <= 0) return ""
    val m = maxOf(1, (sec + 30) / 60)
    return if (m >= 60) "${m / 60} س" + (if (m % 60 > 0) " ${m % 60} د" else "") else "$m د"
}

@Composable
fun DurationBadge(sec: Int, modifier: Modifier = Modifier) {
    if (sec > 0) CardBadge(durLabel(sec), modifier)
}

private fun hasArabic(s: String) = s.any { it in '\u0600'..'\u06FF' || it in '\u0750'..'\u077F' || it in '\uFB50'..'\uFEFF' }

/**
 * The card's text: title, then one meta line («site · names» or «names · date»). Always two lines high so a grid
 * row lines up. A Latin-only line is laid out left-to-right but aligned right with the Arabic UI (the ellipsis then
 * falls at its end); a mixed line is right-to-left with each Latin part isolated so a date never splits a name.
 */
@Composable
fun CardText(title: String, meta: List<String>, modifier: Modifier = Modifier) {
    val right = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left
    val t = title.ifBlank { "بدون عنوان" }
    val line = remember(meta) { metaLine(meta) }
    Column(modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp)) {
        Text(
            t, style = FavType.cardTitle.copy(textDirection = if (hasArabic(t)) TextDirection.Rtl else TextDirection.Ltr),
            textAlign = right, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
        Text(
            line.first.ifEmpty { " " }, style = FavType.meta.copy(textDirection = if (line.second) TextDirection.Rtl else TextDirection.Ltr),
            color = Fav.muted, textAlign = right, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.fillMaxWidth(),
        )
    }
}

/** The meta text and whether it is right-to-left. */
private fun metaLine(parts: List<String>): Pair<String, Boolean> {
    val p = parts.map { it.trim() }.filter { it.isNotEmpty() }
    val rtl = p.any { hasArabic(it) }
    return (if (rtl) p.joinToString(" · ") { if (hasArabic(it)) it else isolate(it) } else p.joinToString(" · ")) to rtl
}

/** Eight flat boxes in the 4-column grid while a tab is computed (no shimmer: cheap on a weak TV). */
@Composable
fun GridSkeleton(modifier: Modifier = Modifier, columns: Int = 4, gap: Dp = 16.dp) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(gap)) {
        repeat(2) {
            Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                repeat(columns) {
                    Column(Modifier.weight(1f).background(Fav.surface, Radius.card)) {
                        Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Fav.surface2, Radius.card))
                        Box(Modifier.padding(12.dp).fillMaxWidth(0.7f).height(14.dp).background(Fav.surface2, Radius.badge))
                        Box(Modifier.padding(start = 12.dp, bottom = 14.dp).fillMaxWidth(0.45f).height(12.dp).background(Fav.surface2, Radius.badge))
                    }
                }
            }
        }
    }
}
