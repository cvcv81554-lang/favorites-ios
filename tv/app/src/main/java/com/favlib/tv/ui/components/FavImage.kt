package com.favlib.tv.ui.components

import android.graphics.drawable.BitmapDrawable
import android.os.SystemClock
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import coil.size.Scale
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import java.util.concurrent.atomic.AtomicInteger
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.theme.Fav

/** Graph.photos.revision, provided once by FavTvApp; images re-resolve their file when it changes. */
val LocalPhotoEpoch = compositionLocalOf { 0 }

/**
 * A library photo (https or synced "file:" ref) decoded at the size it is drawn, never larger.
 * Shows [placeholder] (usually initials) on a flat surface until the image is there.
 */
@Composable
fun FavImage(
    ref: String,
    width: Dp,
    height: Dp,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    contentScale: ContentScale = ContentScale.Crop,
    alignment: Alignment = Alignment.TopCenter,
    /** Behind the picture while it loads, and beside one that doesn't fill its frame. */
    bg: androidx.compose.ui.graphics.Color = Fav.surface2,
) {
    // Synced files can be added or replaced by a sync, so re-resolve on every photo revision. Web posters never
    // change with it: they don't read the revision (a photo sync then doesn't recompose a whole grid of posters).
    val revision = if (ref.startsWith("file:")) LocalPhotoEpoch.current else 0
    // the CI's screenshots are public: nothing but the neutral sample pictures is ever drawn in demo mode
    val barred = com.favlib.tv.data.DemoLaunch.active && ref.startsWith("http") && !ref.startsWith("https://picsum.photos/")
    val model: Any? = remember(ref, revision) { if (ref.isEmpty() || barred) null else Graph.photos.model(ref) }
    val density = LocalDensity.current
    val scale = com.favlib.tv.diag.Perf.imageScale
    val wPx = (with(density) { width.roundToPx() } * scale).toInt().coerceAtLeast(1)
    val hPx = (with(density) { height.roundToPx() } * scale).toInt().coerceAtLeast(1)
    val fade = if (com.favlib.tv.diag.Perf.fades) 150 else 0
    val context = LocalContext.current
    Box(modifier.background(bg), contentAlignment = Alignment.Center) {
        if (placeholder.isNotEmpty()) {
            Text(placeholder, style = MaterialTheme.typography.headlineSmall, color = Fav.muted)
        }
        if (model != null) {
            val request = remember(model, wPx, hPx) {
                ImageRequest.Builder(context).data(model).size(wPx, hPx).crossfade(fade).apply {
                    if (ref.startsWith("https://cloud.invalid/")) {
                        diskCachePolicy(coil.request.CachePolicy.DISABLED)
                        memoryCachePolicy(coil.request.CachePolicy.DISABLED)
                    }
                }.build()
            }
            AsyncImage(
                model = request,
                contentDescription = null,
                contentScale = contentScale,
                alignment = alignment,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** "Anna Rose" -> "AR" */
fun initials(name: String): String =
    name.trim().split(' ').filter { it.isNotEmpty() }.take(2).joinToString("") { it.take(1) }.uppercase()

// MARK: live portraits — a performer card cycles through her synced photos (~1 s) with a soft crossfade.

/** True while the surrounding grid scrolls: rotating portraits hold their current photo until it settles. */
val LocalPortraitPaused = compositionLocalOf { false }

/** The phone sends at most 8 photos per performer (tv/SYNC.md); never cycle more than that. */
private const val MAX_ROTATING_PHOTOS = 8

/**
 * Memory cap for a 2 GB TV: at most this many portraits cycle at the same time. Each one holds two
 * bitmaps decoded at the card size (on screen + the one fading in); cards over the cap show their cover.
 */
private object PortraitBudget {
    private const val MAX = 18
    private val active = AtomicInteger(0)
    fun acquire(): Boolean {
        while (true) {
            val n = active.get()
            if (n >= MAX) return false
            if (active.compareAndSet(n, n + 1)) return true
        }
    }
    fun release() { active.decrementAndGet() }
}

/** Decodes one ref at exactly the drawn size (fills the frame, like ContentScale.Crop); null if missing or failed. */
private suspend fun portraitBitmap(context: android.content.Context, ref: String, w: Int, h: Int): ImageBitmap? {
    val data = Graph.photos.model(ref) ?: return null
    val request = ImageRequest.Builder(context).data(data).size(w, h).scale(Scale.FILL).allowRgb565(true).apply {
        if (data.toString().startsWith("https://cloud.invalid/")) diskCachePolicy(coil.request.CachePolicy.DISABLED)
    }.build()
    val result = context.imageLoader.execute(request) as? SuccessResult ?: return null
    return (result.drawable as? BitmapDrawable)?.bitmap?.asImageBitmap()
}

/**
 * The cover (through [FavImage]) with the performer's other photos fading in on top, one every
 * [intervalMs]. Only runs while the screen is resumed, the grid is not scrolling ([LocalPortraitPaused])
 * and the [PortraitBudget] has room. The next photo is decoded before its turn, so the swap never waits.
 */
@Composable
internal fun RotatingPortrait(
    refs: List<String>,
    width: Dp,
    height: Dp,
    placeholder: String,
    modifier: Modifier = Modifier,
    intervalMs: Long = 1000L,
) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val revision = LocalPhotoEpoch.current
    val paused = LocalPortraitPaused.current || !com.favlib.tv.diag.Perf.portraits
    val density = LocalDensity.current
    val w = with(density) { width.roundToPx() }.coerceAtLeast(1)
    val h = with(density) { height.roundToPx() }.coerceAtLeast(1)
    val photos = remember(refs) { refs.filter { it.isNotEmpty() }.distinct().take(MAX_ROTATING_PHOTOS) }
    // back = the photo on screen, front = the one fading in over it; both null = just the cover below.
    var back by remember(photos) { mutableStateOf<ImageBitmap?>(null) }
    var front by remember(photos) { mutableStateOf<ImageBitmap?>(null) }
    var cursor by remember(photos) { mutableIntStateOf(0) }
    val fade = remember(photos) { Animatable(1f) }
    // Cards start at slightly different moments so a full screen does not flip in one beat.
    val stagger = remember(photos) { (photos.hashCode() and 0x7fffffff) % 600L }

    Box(modifier.size(width, height)) {
        FavImage(photos.firstOrNull() ?: "", width, height, Modifier.fillMaxSize(), placeholder = placeholder)
        back?.let {
            Image(it, null, Modifier.fillMaxSize(), alignment = Alignment.TopCenter, contentScale = ContentScale.Crop)
        }
        front?.let {
            Image(
                it, null, Modifier.fillMaxSize().graphicsLayer { alpha = fade.value },
                alignment = Alignment.TopCenter, contentScale = ContentScale.Crop,
            )
        }
    }

    LaunchedEffect(photos, revision, paused, w, h, intervalMs) {
        if (paused || photos.size < 2) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            if (!PortraitBudget.acquire()) return@repeatOnLifecycle
            try {
                var due = SystemClock.elapsedRealtime() + intervalMs + stagger
                while (isActive) {
                    val next = (cursor + 1) % photos.size
                    val bmp = portraitBitmap(context, photos[next], w, h)   // preload before its turn
                    delay((due - SystemClock.elapsedRealtime()).coerceAtLeast(0L))
                    due = SystemClock.elapsedRealtime() + intervalMs
                    cursor = next
                    if (bmp == null) continue                              // not synced yet: skip it
                    back = front
                    front = bmp
                    fade.snapTo(0f)
                    fade.animateTo(1f, tween(durationMillis = 450))
                }
            } finally {
                PortraitBudget.release()
            }
        }
    }
}
