package com.favlib.tv.player

import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.view.LayoutInflater
import android.view.TextureView
import android.view.ViewGroup
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import com.favlib.tv.R

/** Picture settings in steps: -5…5 each, warmth 0…5. All zero = the picture as it is. */
data class Look(val bright: Int = 0, val contrast: Int = 0, val color: Int = 0, val warm: Int = 0) {
    val off: Boolean get() = this == Look()

    fun text() = "$bright,$contrast,$color,$warm"

    /** Rows of R, G, B, A for android.graphics.ColorMatrix: saturation, then contrast around the middle grey, light, warmth. */
    fun matrix(): FloatArray {
        val s = 1f + color * 0.15f
        val c = 1f + contrast * 0.06f
        val shift = 128f * (1f - c) + bright * 9f
        val lum = floatArrayOf(0.213f, 0.715f, 0.072f)
        val tint = floatArrayOf(1f, 1f - warm * 0.035f, 1f - warm * 0.1f)
        val m = FloatArray(20)
        for (row in 0..2) {
            for (col in 0..2) m[row * 5 + col] = (lum[col] * (1f - s) + if (row == col) s else 0f) * c * tint[row]
            m[row * 5 + 4] = shift * tint[row]
        }
        m[18] = 1f
        return m
    }

    companion object {
        val EVENING = Look(bright = -1, warm = 3)
        val VIVID = Look(contrast = 1, color = 2)
        val NAMED = listOf("الأصلية" to Look(), "دافية للمساء" to EVENING, "ألوان أقوى" to VIVID)

        fun read(s: String?): Look {
            val v = s?.split(',')?.map { it.trim().toIntOrNull() ?: return Look() } ?: return Look()
            if (v.size != 4) return Look()
            return Look(v[0].coerceIn(-5, 5), v[1].coerceIn(-5, 5), v[2].coerceIn(-5, 5), v[3].coerceIn(0, 5))
        }
    }
}

/**
 * The video of either player. Normally a SurfaceView (the TV's own video path, costs nothing). While a picture setting is
 * on it is a TextureView with a colour filter: the GPU draws each frame once more with the matrix. Chosen over Media3's
 * effects, which add a whole GL pipeline and three or more 1080p buffers and need the video prepared again to switch.
 * HDR video stays on the SurfaceView (a TextureView would wash it out).
 */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun VideoSurface(player: Player, keepOn: Boolean, watch: PlayWatch) {
    val hdr = watch.hdr
    val zoom = Zoom.of(PlayPrefs.zooms, watch.group)
    val look = PlayPrefs.look
    val filtered = !look.off && !hdr
    key(player, filtered) {
        BoxWithConstraints(Modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
        val z = maxOf(zoom, Zoom.FIT) / 100f
        AndroidView(
            modifier = Modifier.requiredSize(maxWidth * z, maxHeight * z),
            factory = { c ->
                val v = if (filtered) LayoutInflater.from(c).inflate(R.layout.player_texture, null) as PlayerView else PlayerView(c)
                v.apply {
                    useController = false
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShutterBackgroundColor(android.graphics.Color.BLACK)
                    setKeepContentOnPlayerReset(true)
                    isFocusable = false
                    isFocusableInTouchMode = false
                    descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                    this.player = player
                    watch.view = this
                }
            },
            update = { v ->
                v.resizeMode = if (zoom == Zoom.FILL) AspectRatioFrameLayout.RESIZE_MODE_ZOOM else AspectRatioFrameLayout.RESIZE_MODE_FIT
                // subtitles stay on the screen when the picture's edge has left it
                v.subtitleView?.setBottomPaddingFraction(androidx.media3.ui.SubtitleView.DEFAULT_BOTTOM_PADDING_FRACTION + (1 - 1 / z) / 2)
                v.keepScreenOn = keepOn
                (v.videoSurfaceView as? TextureView)?.setLayerPaint(Paint().apply { colorFilter = ColorMatrixColorFilter(look.matrix()) })
            },
            onRelease = { v -> v.player = null; if (watch.view === v) watch.view = null },
        )
        }
    }
}
