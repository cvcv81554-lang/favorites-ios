package com.favlib.tv.ui.watch

import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.Lifecycle
import android.view.TextureView
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import com.favlib.tv.player.HeroPlayback

/**
 * The work's trailer, muted and looping, as the page background. Fades in on the first frame; released when it
 * leaves composition (one at a time — see [HeroPlayback]). A TextureView so the fade works.
 */
@Composable
fun TrailerHero(url: String, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    var player by remember(url) { mutableStateOf<ExoPlayer?>(null) }
    var shown by remember(url) { mutableStateOf(false) }
    var ratio by remember(url) { mutableFloatStateOf(16f / 9f) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(url) {
        val p = HeroPlayback.acquire(ctx.applicationContext, url)
        val l = object : Player.Listener {
            override fun onRenderedFirstFrame() { shown = true }
            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (videoSize.width > 0 && videoSize.height > 0) {
                    ratio = videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height
                }
            }
            override fun onPlayerError(error: PlaybackException) { shown = false }
        }
        p.addListener(l)
        player = p
        // Released right here: the pages switch the trailer off on ON_STOP too, but recomposition is paused by then,
        // so it went on playing (decoder + network) behind the TV's home screen.
        val obs = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_STOP) { shown = false; HeroPlayback.release(p) }
        }
        lifecycle.addObserver(obs)
        onDispose {
            lifecycle.removeObserver(obs)
            p.removeListener(l)
            HeroPlayback.release(p)
            player = null
            shown = false
        }
    }
    val alpha by animateFloatAsState(if (shown) 1f else 0f, animationSpec = tween(700), label = "trailer")
    val p = player ?: return
    BoxWithConstraints(modifier.clipToBounds(), contentAlignment = Alignment.Center) {
        // cover the box (crop, never letterbox): the larger of width-fit and height-fit
        val r = ratio.coerceIn(0.4f, 3f)
        var w = maxWidth
        var h = maxWidth / r
        if (h < maxHeight) { h = maxHeight; w = maxHeight * r }
        val size = Modifier.requiredSize(w, h)
        AndroidView(
            factory = { c ->
                TextureView(c).apply {
                    isFocusable = false
                    isFocusableInTouchMode = false
                    p.setVideoTextureView(this)
                }
            },
            update = { v -> p.setVideoTextureView(v) },
            onRelease = { v -> try { p.clearVideoTextureView(v) } catch (e: Exception) { } },
            modifier = size.graphicsLayer { this.alpha = alpha },
        )
    }
}
