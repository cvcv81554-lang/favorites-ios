package com.favlib.tv.ui.components

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.data.Graph
import com.favlib.tv.diag.Perf
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavLook
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** How the picture behind a page is shown. */
enum class StageKind {
    /** Wide, on the free side and down to the first row: the hero of a page. */
    HERO,
    /** A portrait over the whole height of the free side: her page. */
    PORTRAIT,
    /** A portrait over most of the page, softly into the reading side: the home page. */
    STAR,
    /** Only its colours, very soft: behind a grid. */
    MOOD,
}
data class StageShot(val ref: String, val kind: StageKind)

/**
 * The picture behind the page («الستارة»), one for the whole app and drawn by the shell under the rail as well. A page says what it
 * shows with [StagePicture]; its own background must then stay transparent.
 */
object Stage {
    internal var shot by mutableStateOf<StageShot?>(null)
    internal var owner: Any? = null
}

/** This page's picture while it is on screen. A changing [ref] (the focused card) waits a moment, so running along a row costs nothing. */
@Composable
fun StagePicture(ref: String, kind: StageKind) {
    val me = remember { Any() }
    LaunchedEffect(ref, kind) {
        if (Stage.owner === me && Stage.shot != null) delay(350)
        Stage.owner = me
        Stage.shot = if (ref.isEmpty()) null else StageShot(ref, kind)
    }
    DisposableEffect(Unit) { onDispose { if (Stage.owner === me) { Stage.owner = null; Stage.shot = null } } }
}

/** Which card's picture the page takes: cards write it with [follow], only [StageFollower] reads it (moving focus recomposes nothing else). */
@androidx.compose.runtime.Stable
class StageFocus { var ref by mutableStateOf(""); internal set }

fun Modifier.follow(s: StageFocus?, ref: String): Modifier =
    if (s == null || ref.isEmpty()) this else this.onFocusChanged { if (it.isFocused) s.ref = ref }

/** The page's picture is the focused card's; [first] until a card had the focus. */
@Composable
fun StageFollower(s: StageFocus, first: String = "", kind: StageKind = StageKind.MOOD) = StagePicture(s.ref.ifEmpty { first }, kind)

/** Drawn once by the shell, behind everything. */
@Composable
fun StageHost(modifier: Modifier = Modifier) {
    val shot = Stage.shot?.takeIf { Perf.backdrops }
    val context = LocalContext.current
    LaunchedEffect(shot?.ref, FavLook.chosen) {
        if (FavLook.chosen.id != "picture") { FavLook.picture(null); return@LaunchedEffect }
        val ref = shot?.ref ?: return@LaunchedEffect   // the last colour stays between two pages
        val small = context.imageLoader.execute(
            ImageRequest.Builder(context).data(Graph.photos.model(ref) ?: return@LaunchedEffect).size(24, 24).allowHardware(false).build())
        val bmp = ((small as? SuccessResult)?.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap ?: return@LaunchedEffect
        FavLook.picture(withContext(Dispatchers.Default) { mainColor(bmp) })
    }
    Box(modifier.fillMaxSize().background(Fav.bg)) {
        Crossfade(shot, animationSpec = tween(if (Perf.fades) 450 else 0), label = "stage") { s -> if (s != null) Shot(s) }
    }
}

@Composable
private fun Shot(s: StageShot) {
    val bg = Fav.bg
    Box(Modifier.fillMaxSize()) {
        when (s.kind) {
            StageKind.HERO -> HeroFrame { FavImage(s.ref, 720.dp, 450.dp, Modifier.fillMaxSize(), alignment = BiasAlignment(0f, -0.35f), bg = Color.Transparent) }
            StageKind.PORTRAIT -> Box(Modifier.align(Alignment.TopEnd).fillMaxHeight().fillMaxWidth(0.43f)) {
                FavImage(s.ref, 412.dp, 540.dp, Modifier.fillMaxSize(), alignment = BiasAlignment(0f, -0.6f), bg = Color.Transparent)
                Box(Modifier.fillMaxSize().background(side(bg, 0.3f, 1f)))
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.48f to bg.copy(alpha = 0f), 0.66f to bg.copy(alpha = 0.4f), 0.84f to bg.copy(alpha = 0.88f), 0.94f to bg)))
            }
            StageKind.STAR -> Box(Modifier.align(Alignment.TopEnd).fillMaxHeight().fillMaxWidth(0.62f)) {
                val y = remember(s.ref) { FaceRules.cut(FaceRules.face(s.ref), frame = 595.0 / 540, want = 0.2, most = 1.0)?.biasY } ?: -0.6f
                FavImage(s.ref, 595.dp, 540.dp, Modifier.fillMaxSize(), alignment = BiasAlignment(0f, y), bg = Color.Transparent)
                Box(Modifier.fillMaxSize().background(side(bg, 0.3f, 1f)))
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.42f to bg.copy(alpha = 0f), 0.62f to bg.copy(alpha = 0.45f), 0.82f to bg.copy(alpha = 0.9f), 0.94f to bg)))
            }
            // decoded at a few dozen pixels and stretched: soft like a blur, for nothing
            StageKind.MOOD -> {
                FavImage(s.ref, 24.dp, 14.dp, Modifier.fillMaxSize().graphicsLayer { alpha = 0.34f }, bg = Color.Transparent)
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to bg.copy(alpha = 0.55f), 0.85f to bg)))
            }
        }
    }
}

/** The place and the fades of [StageKind.HERO], for its picture and for a trailer that plays over it. */
@Composable
fun BoxScope.HeroFrame(content: @Composable BoxScope.() -> Unit) {
    val bg = Fav.bg
    Box(Modifier.align(Alignment.TopEnd).fillMaxHeight(0.84f).aspectRatio(16f / 10f)) {
        content()
        Box(Modifier.fillMaxSize().background(side(bg, 0.12f, 0.8f)))
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0.35f to bg.copy(alpha = 0f), 0.72f to bg.copy(alpha = 0.62f), 1f to bg)))
    }
}

private val EASE = listOf(0f to 0f, 0.2f to 0.1f, 0.4f to 0.36f, 0.6f to 0.7f, 0.78f to 0.92f, 0.9f to 0.985f, 1f to 1f)

/** From clear on the free side to [bg] on the reading side, whichever way the page runs. */
@Composable
private fun side(bg: Color, from: Float, to: Float): Brush {
    val rtl = androidx.compose.ui.platform.LocalLayoutDirection.current == androidx.compose.ui.unit.LayoutDirection.Rtl
    // eased: a straight ramp ends in a visible edge where the picture is bright
    val ramp = EASE.map { (t, a) -> (from + (to - from) * t) to bg.copy(alpha = a) }
    return Brush.horizontalGradient(*(if (rtl) ramp else ramp.map { (x, c) -> 1f - x to c }.reversed()).toTypedArray())
}

/** The hue most of the picture leans to; grey and near-black points count little. */
internal fun mainColor(b: android.graphics.Bitmap): Color {
    val sum = FloatArray(12); val r = FloatArray(12); val g = FloatArray(12); val u = FloatArray(12)
    val h = FloatArray(3)
    for (y in 0 until b.height) for (x in 0 until b.width) {
        val c = b.getPixel(x, y)
        android.graphics.Color.colorToHSV(c, h)
        val w = h[1] * h[2] + 0.01f
        val k = (h[0] / 30f).toInt().coerceIn(0, 11)
        sum[k] += w; r[k] += w * (c shr 16 and 255); g[k] += w * (c shr 8 and 255); u[k] += w * (c and 255)
    }
    val k = sum.indices.maxBy { sum[it] }
    return Color((r[k] / sum[k]).toInt(), (g[k] / sum[k]).toInt(), (u[k] / sum[k]).toInt())
}
