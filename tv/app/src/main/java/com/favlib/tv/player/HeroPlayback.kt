package com.favlib.tv.player

import android.content.Context
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer

/**
 * The one muted, looping trailer player behind an item page. Never two at once: acquiring a new one releases
 * the previous; the main player releases it on start. Small buffers and ≤ 720p (a ~2 GB TV).
 */
@androidx.annotation.OptIn(UnstableApi::class)
object HeroPlayback {
    private var current: ExoPlayer? = null

    /** Main thread only. */
    fun acquire(ctx: Context, url: String, headers: Map<String, String> = emptyMap()): ExoPlayer {
        releaseAll()
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(4_000, 12_000, 1_000, 2_000)
            .setTargetBufferBytes(12 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        val p = ExoPlayer.Builder(ctx.applicationContext).setLoadControl(load).build()
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon().setMaxVideoSize(1280, 720).build()
        p.volume = 0f
        p.repeatMode = Player.REPEAT_MODE_ONE
        try {
            p.setMediaSource(PlayerFactory.source(url, headers))
            p.prepare()
            p.playWhenReady = true
        } catch (e: Exception) { }
        current = p
        return p
    }

    /** Releases [p] if it is still the current one (main thread). */
    fun release(p: ExoPlayer) {
        if (current === p) current = null
        try { p.release() } catch (e: Exception) { }
    }

    fun releaseAll() {
        val c = current ?: return
        current = null
        try { c.release() } catch (e: Exception) { }
    }
}
