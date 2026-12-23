package com.favlib.tv.ui.sites

import android.view.TextureView
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.drawable.toBitmap
import androidx.media3.common.Player
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.sites.Peek
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.Sites
import kotlinx.coroutines.delay

/**
 * Over the picture of the card he stopped on: after two seconds the site's own short silent clip, or, where there is none or
 * it does not start, pictures from other moments of the video in turn. One at a time in the whole app ([HeroPlayback]).
 */
@Composable
internal fun PeekLayer(h: SiteHit) {
    var go by remember(h.page) { mutableStateOf(false) }
    var stills by remember(h.page) { mutableStateOf(h.clip.isEmpty()) }
    LaunchedEffect(h.page) { delay(2_000); go = true }
    if (!go) return
    if (stills) Stills(h) else ClipLayer(h) { stills = true }
}

@Composable
private fun Stills(h: SiteHit) {
    val ctx = LocalContext.current
    var shown by remember(h.page) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(h.page) {
        val got = ArrayList<ImageBitmap>()
        for (u in Peek.stills(h)) {
            val r = ctx.imageLoader.execute(ImageRequest.Builder(ctx).data(u).size(400, 225).allowHardware(false).build())
            (r as? SuccessResult)?.drawable?.toBitmap()?.asImageBitmap()?.let { got += it; shown = it; delay(700) }
        }
        var i = 0
        while (got.size > 1) { shown = got[i++ % got.size]; delay(800) }
    }
    shown?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
}

@Composable
private fun ClipLayer(h: SiteHit, failed: () -> Unit) {
    val ctx = LocalContext.current
    var ready by remember { mutableStateOf(false) }
    val p = remember { HeroPlayback.acquire(ctx, h.clip, mapOf("Referer" to h.site.base + "/", "User-Agent" to Sites.DESKTOP_UA)) }
    DisposableEffect(p) {
        val l = object : Player.Listener {
            override fun onRenderedFirstFrame() { ready = true }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) { failed() }
        }
        p.addListener(l)
        onDispose { p.removeListener(l); HeroPlayback.release(p) }
    }
    LaunchedEffect(p) { delay(5_000); if (!ready) failed() }
    AndroidView({ c -> TextureView(c).apply { isFocusable = false; p.setVideoTextureView(this) } }, Modifier.fillMaxSize().alpha(if (ready) 1f else 0f))
}
