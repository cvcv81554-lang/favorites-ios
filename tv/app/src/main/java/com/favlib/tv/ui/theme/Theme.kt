package com.favlib.tv.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Typography
import androidx.tv.material3.darkColorScheme
import com.favlib.tv.R

/** Same identity as the iPhone app: deep wine background, gold for actions/focus, rose for favorites. */
object Fav {
    val bg = Color(0xFF0E0A0C)
    val surface = Color(0xFF1B1317)
    val surface2 = Color(0xFF261A20)
    val line = Color(0x1FFFFFFF)
    val gold = Color(0xFFD4AF6A)
    val wine = Color(0xFF5A1A2A)
    val rose = Color(0xFFE0607E)
    val ok = Color(0xFF5BBF8A)
    val text = Color(0xFFF4EEF0)
    val muted = Color(0xFFA89BA1)

    val plex = FontFamily(
        Font(R.font.plex_regular, FontWeight.Normal),
        Font(R.font.plex_medium, FontWeight.Medium),
        Font(R.font.plex_semibold, FontWeight.SemiBold),
        Font(R.font.plex_bold, FontWeight.Bold),
    )
}

private fun style(size: Int, w: FontWeight = FontWeight.Normal) =
    TextStyle(fontFamily = Fav.plex, fontWeight = w, fontSize = size.sp, lineHeight = (size * 1.45).sp)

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
    bodyLarge = style(18),
    bodyMedium = style(16),
    bodySmall = style(14),
    labelLarge = style(16, FontWeight.Medium),
    labelMedium = style(14, FontWeight.Medium),
    labelSmall = style(12, FontWeight.Medium),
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
