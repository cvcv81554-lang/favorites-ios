package com.favlib.tv.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Typography
import androidx.tv.material3.darkColorScheme
import com.favlib.tv.R

/** Same identity as the iPhone app: deep wine background, gold for actions/focus, rose for favorites. */
object Fav {
    // Shifted slightly toward the brand wine (still dark enough for contrast).
    val bg = Color(0xFF140A0F)
    val surface = Color(0xFF22131A)
    val surface2 = Color(0xFF2E1B24)
    val line = Color(0x1FFFFFFF)
    val gold = Color(0xFFD4AF6A)
    val wine = Color(0xFF5A1A2A)
    val rose = Color(0xFFE0607E)
    val ok = Color(0xFF5BBF8A)
    val text = Color(0xFFF4EEF0)
    val muted = Color(0xFFA89BA1)
    /** The one dark overlay (busy card, progress strip, player cards). */
    val overlay = Color(0x99000000)
    /** The one badge background on posters. */
    val badgeBg = Color(0xB3000000)

    val plex = FontFamily(
        Font(R.font.plex_regular, FontWeight.Normal),
        Font(R.font.plex_medium, FontWeight.Medium),
        Font(R.font.plex_semibold, FontWeight.SemiBold),
        Font(R.font.plex_bold, FontWeight.Bold),
    )
}

/** Spacing scale (dp): 4 · 8 · 12 · 16 · 24 · 32 · 48. */
object Space {
    val xs = 4.dp
    val s = 8.dp
    val m = 12.dp
    val l = 16.dp
    val xl = 24.dp
    val xxl = 32.dp
    val xxxl = 48.dp
    /** Screen padding on the free side (overscan safe area). */
    val free = 48.dp
    /** Screen padding beside the side rail (the rail already keeps its own inset). */
    val rail = 24.dp
    val top = 27.dp
}

/** Corner radii: badges 8, cards / buttons / fields / rows 12, dialogs / panels / overlay cards 20, chips full. */
object Radius {
    val badge = RoundedCornerShape(8.dp)
    val card = RoundedCornerShape(12.dp)
    val panel = RoundedCornerShape(20.dp)
    val chip = RoundedCornerShape(50)
}

/** The named text roles of every screen (docs/DESIGN.md: 34 · 24 · 17 · 16 · 14, nothing below 14 sp). */
object FavType {
    val pageTitle = style(34, FontWeight.Bold, 1.3)
    val section = style(24, FontWeight.SemiBold)
    val cardTitle = style(17, FontWeight.SemiBold, 1.4)
    val meta = style(16, line = 1.4)
    val badge = style(14, FontWeight.Medium)
}

private fun style(size: Int, w: FontWeight = FontWeight.Normal, line: Double = 1.45) =
    TextStyle(fontFamily = Fav.plex, fontWeight = w, fontSize = size.sp, lineHeight = (size * line).sp)

/** Running Arabic text reads better with more air between lines. */
private fun body(size: Int) = style(size, line = 1.6)

/** Sizes for a TV viewed from ~2-3 m (10-foot UI). */
private val typography = Typography(
    displayLarge = style(48, FontWeight.Bold),
    displayMedium = style(40, FontWeight.Bold),
    displaySmall = style(34, FontWeight.Bold),
    headlineLarge = style(30, FontWeight.Bold),
    headlineMedium = style(26, FontWeight.SemiBold),
    headlineSmall = style(24, FontWeight.SemiBold),
    titleLarge = style(22, FontWeight.SemiBold),
    titleMedium = style(19, FontWeight.Medium),
    titleSmall = style(17, FontWeight.Medium),
    bodyLarge = body(18),
    bodyMedium = body(16),
    // Smallest informational text: still >= 16 sp so it reads from 3 m.
    bodySmall = body(16),
    labelLarge = style(16, FontWeight.Medium),
    labelMedium = style(14, FontWeight.Medium),
    labelSmall = style(14, FontWeight.Medium),
)

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun FavTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Fav.gold,
            onPrimary = Color.Black,
            secondary = Fav.rose,
            background = Fav.bg,
            onBackground = Fav.text,
            surface = Fav.surface,
            onSurface = Fav.text,
            surfaceVariant = Fav.surface2,
            onSurfaceVariant = Fav.muted,
            border = Fav.gold,
        ),
        typography = typography,
        content = content,
    )
}
