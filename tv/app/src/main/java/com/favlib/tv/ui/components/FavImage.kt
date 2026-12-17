package com.favlib.tv.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.imageLoader
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.graphics.asImageBitmap
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import coil.request.ImageRequest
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
) {
    // Synced files can be added or replaced by a sync, so re-resolve on every photo revision.
    val revision = LocalPhotoEpoch.current
    val model: Any? = remember(ref, revision) { if (ref.isEmpty()) null else Graph.photos.model(ref) }
    val density = LocalDensity.current
    val wPx = with(density) { width.roundToPx() }.coerceAtLeast(1)
    val hPx = with(density) { height.roundToPx() }.coerceAtLeast(1)
    val context = LocalContext.current
    Box(modifier.background(Fav.surface2), contentAlignment = Alignment.Center) {
        if (placeholder.isNotEmpty()) {
            Text(placeholder, style = MaterialTheme.typography.headlineSmall, color = Fav.muted)
        }
        if (model != null) {
            val request = remember(model, wPx, hPx) {
                ImageRequest.Builder(context).data(model).size(wPx, hPx).crossfade(150).build()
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

/** One current bitmap and one pending decode per visible card. Keep the old one if loading fails. */
@Composable
internal fun RotatingPortrait(refs: List<String>, width: Dp, height: Dp, placeholder: String) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val revision = LocalPhotoEpoch.current
    val w = with(LocalDensity.current) { width.roundToPx().coerceAtLeast(1) }
    val h = with(LocalDensity.current) { height.roundToPx().coerceAtLeast(1) }
    val visible = remember(refs) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(refs, revision, lifecycle, w, h) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            var cursor = 0
            var deadline = android.os.SystemClock.elapsedRealtime()
            while (isActive && refs.isNotEmpty()) {
                val data = Graph.photos.model(refs[cursor])
                cursor = (cursor + 1) % refs.size
                val bitmap = data?.let {
                    val request = ImageRequest.Builder(context).data(it).size(w, h).crossfade(false).build()
                    (context.imageLoader.execute(request).drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap
                }
                delay((deadline - android.os.SystemClock.elapsedRealtime()).coerceAtLeast(0L))
                if (bitmap != null && isActive) visible.value = bitmap
                deadline = android.os.SystemClock.elapsedRealtime() + 1000L
            }
        }
    }
    androidx.compose.animation.Crossfade(visible.value, Modifier.size(width, height),
        animationSpec = androidx.compose.animation.core.tween(260), label = "portrait") { image ->
        if (image != null) androidx.compose.foundation.Image(image.asImageBitmap(), null,
            Modifier.fillMaxSize(), alignment = Alignment.TopCenter, contentScale = ContentScale.Crop)
        else Box(Modifier.fillMaxSize().background(Fav.surface2), contentAlignment = Alignment.Center) {
            Text(placeholder, color = Fav.muted)
        }
    }
}
