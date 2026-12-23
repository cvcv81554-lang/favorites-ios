package com.favlib.tv.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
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

/** One look of the app («الشكل» in Settings). [gold] is the accent, [wine] the filled choice. */
data class Palette(
    val id: String, val name: String,
    val bg: Color, val surface: Color, val surface2: Color, val wine: Color, val gold: Color, val muted: Color,
) {
    companion object {
        val WINE = Palette("wine", "خمري", Color(0xFF13070D), Color(0xFF210E17), Color(0xFF331722), Color(0xFF5E1B2E), Color(0xFFDDB673), Color(0xFFB5A3A9))
        val all = listOf(
            WINE,
            Palette("black", "أسود كامل", Color(0xFF000000), Color(0xFF141012), Color(0xFF241C20), Color(0xFF43202C), Color(0xFFDDB673), Color(0xFFB0A5A9)),
            Palette("night", "ليلي", Color(0xFF080D18), Color(0xFF121A2B), Color(0xFF1E2A42), Color(0xFF24406F), Color(0xFF9BBDF0), Color(0xFFA5AFC2)),
            Palette("emerald", "زمردي", Color(0xFF06120E), Color(0xFF0E211A), Color(0xFF193529), Color(0xFF1D5240), Color(0xFF86CFA9), Color(0xFFA4B7AE)),
            Palette("picture", "يتغير مع الصورة", WINE.bg, WINE.surface, WINE.surface2, WINE.wine, WINE.gold, WINE.muted),
        )
    }
}

/** The chosen [Palette], and the colour of the picture in front when he chose «يتغير مع الصورة». */
object FavLook {
    private var sp: android.content.SharedPreferences? = null
    var chosen by mutableStateOf(Palette.WINE); private set
    private var tint by mutableStateOf<Color?>(null)

    fun attach(ctx: android.content.Context) {
        sp = ctx.applicationContext.getSharedPreferences("look", android.content.Context.MODE_PRIVATE)
        reload()
    }
    fun reload() { chosen = Palette.all.firstOrNull { it.id == sp?.getString("palette", null) } ?: Palette.WINE }
    /** For screenshots: shown, not kept. */
    fun preview(id: String) { Palette.all.firstOrNull { it.id == id }?.let { chosen = it } }
    /** For the TV's backup on the phone; an unknown name is left alone. */
    fun export(): String = chosen.id
    fun import(id: String) { Palette.all.firstOrNull { it.id == id }?.let { choose(it) } }
    fun choose(p: Palette) { chosen = p; sp?.edit()?.putString("palette", p.id)?.apply() }

    /** The main colour of the page's picture; null = none. Ignored by the fixed palettes. */
    fun picture(c: Color?) { if (tint != c) tint = c }

    val now: Palette by derivedStateOf {
        val t = tint
        if (chosen.id != "picture" || t == null) chosen else tinted(t)
    }

    /** [c]'s hue at the darkness of the other palettes: text keeps its contrast whatever the picture is. */
    internal fun tinted(c: Color): Palette {
        val h = FloatArray(3)
        android.graphics.Color.RGBToHSV((c.red * 255).toInt(), (c.green * 255).toInt(), (c.blue * 255).toInt(), h)
        val sat = h[1].coerceIn(0.15f, 0.75f)
        fun at(s: Float, v: Float) = Color(android.graphics.Color.HSVToColor(floatArrayOf(h[0], (sat * s).coerceAtMost(1f), v)))
        return Palette("picture", chosen.name, at(1f, 0.075f), at(0.9f, 0.13f), at(0.85f, 0.2f), at(1f, 0.38f), at(0.62f, 0.9f), at(0.18f, 0.71f))
    }
}

/** Colours of the app; the ones that depend on the look are read from [FavLook] each time, so a change repaints everything. */
object Fav {
    val bg get() = FavLook.now.bg
    val surface get() = FavLook.now.surface
    val surface2 get() = FavLook.now.surface2
    val gold get() = FavLook.now.gold
    val wine get() = FavLook.now.wine
    val muted get() = FavLook.now.muted
    val line = Color(0x1FFFFFFF)
    val rose = Color(0xFFE8627F)
    val ok = Color(0xFF62C48F)
    val text = Color(0xFFF7F0F1)
    /** What has the focus: a button, a tab, the ring of a card. One colour in every look. */
    val focus = Color(0xFFF7F0F1)
    val onFocus = Color(0xFF1A0A11)
    /** Under words that have the focus and are no button (a line of a list, a chart). */
    val lit = Color(0x1AFFFFFF)
    /** A quiet button or field over a picture. */
    val glass = Color(0x24FFFFFF)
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
    /** Names, titles and big numbers. */
    val display = FontFamily(Font(R.font.alexandria_semibold, FontWeight.SemiBold))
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

/** The named text roles of every screen (docs/DESIGN-V3.md). Nothing below 14 sp. */
object FavType {
    /** A performer's name or a work's title over its picture. */
    val hero = title(50, 1.12)
    val pageTitle = title(30, 1.25)
    val section = title(21, 1.35)
    /** A tab of the page. */
    val tab = style(18, FontWeight.Medium)
    /** A quiet word above a big one, or the first sentence under it. */
    val lead = style(18, line = 1.5)
    /** A long title over its picture, and the name of a section that fills a page. */
    val heroSmall = title(34, 1.22)
    /** A number that is the point of its place. */
    val number = title(28, 1.15)
    val cardTitle = style(16, FontWeight.SemiBold, 1.35)
    val meta = style(15, line = 1.4)
    val badge = style(14, FontWeight.Medium)
}

private fun title(size: Int, line: Double) =
    TextStyle(fontFamily = Fav.display, fontWeight = FontWeight.SemiBold, fontSize = size.sp, lineHeight = (size * line).sp)

private fun style(size: Int, w: FontWeight = FontWeight.Normal, line: Double = 1.45) =
    TextStyle(fontFamily = Fav.plex, fontWeight = w, fontSize = size.sp, lineHeight = (size * line).sp)

/** Running Arabic text reads better with more air between lines. */
private fun body(size: Int) = style(size, line = 1.6)

/** Sizes for a TV viewed from ~2-3 m (10-foot UI). */
private val typography = Typography(
    displayLarge = title(48, 1.15),
    displayMedium = title(40, 1.15),
    displaySmall = title(34, 1.2),
    headlineLarge = title(30, 1.25),
    headlineMedium = title(26, 1.3),
    headlineSmall = title(22, 1.35),
    titleLarge = title(20, 1.35),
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
