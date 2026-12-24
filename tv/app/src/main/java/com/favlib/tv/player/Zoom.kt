package com.favlib.tv.player

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.TextureView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Crop
import androidx.compose.ui.unit.dp
import androidx.media3.ui.PlayerView
import com.favlib.tv.data.DataJson
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.watch.normTitle
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlin.coroutines.resume

/** How big the picture is: 100 = whole, more = percent of that, [FILL] = until the screen is full. Pure (ZoomTest). */
internal object Zoom {
    const val FIT = 100
    const val FILL = 0
    const val ALL = "*"
    private const val KEPT = 150
    val STEPS = listOf(FIT to "كاملة", 110 to "أقرب شوي", 120 to "أقرب", 135 to "أقرب أكثر", FILL to "تملي الشاشة")
    private val ser = MapSerializer(String.serializer(), Int.serializer())

    fun site(host: String) = "site:" + host.removePrefix("www.").lowercase()
    fun studio(name: String) = normTitle(name).let { if (it.isEmpty()) "" else "st:$it" }
    fun ok(v: Int) = v == FILL || v in FIT..200

    fun read(s: String?): Map<String, Int> =
        if (s.isNullOrBlank()) emptyMap() else runCatching { DataJson.json.decodeFromString(ser, s) }.getOrDefault(emptyMap()).filter { it.key.isNotBlank() && ok(it.value) }
    fun text(m: Map<String, Int>): String = DataJson.json.encodeToString(ser, m)

    /** The choice for this site / studio, else the one for everything. */
    fun of(m: Map<String, Int>, key: String): Int = m[key] ?: m[ALL] ?: FIT
    fun put(m: Map<String, Int>, key: String, v: Int): Map<String, Int> {
        val rest = m - key
        // the same as without a choice of its own: nothing to remember
        if (key == ALL && v == FIT) return rest
        return (rest + (key to v)).let { x -> if (x.size <= KEPT) x else x.entries.drop(x.size - KEPT).associate { it.key to it.value } }
    }
}

/** Black edges that belong to the picture itself (a wide film inside a square video…), seen in a few small frames. Pure. */
internal object BlackBars {
    const val W = 160
    const val H = 90
    private const val DARK = 26

    /** Parts of the picture (0…1) that are black on each side. */
    data class Bars(val top: Float, val bottom: Float, val left: Float, val right: Float)

    /** [luma]: W × H, 0…255. null = the frame is too dark to tell. */
    fun of(luma: IntArray, w: Int = W, h: Int = H): Bars? {
        if (luma.size < w * h || luma.sum() < 22L * w * h) return null
        fun row(y: Int): Boolean { var bright = 0; for (x in 0 until w) if (luma[y * w + x] > DARK) bright++; return bright * 50 <= w }
        fun col(x: Int): Boolean { var bright = 0; for (y in 0 until h) if (luma[y * w + x] > DARK) bright++; return bright * 50 <= h }
        fun count(n: Int, black: (Int) -> Boolean): Int { var i = 0; while (i < n && black(i)) i++; return i }
        return Bars(count(h / 2) { row(it) } / h.toFloat(), count(h / 2) { row(h - 1 - it) } / h.toFloat(),
            count(w / 2) { col(it) } / w.toFloat(), count(w / 2) { col(w - 1 - it) } / w.toFloat())
    }

    /** The edges every frame has: the narrowest seen. Three frames at least. */
    fun common(l: List<Bars>): Bars? = if (l.size < 3) null else Bars(l.minOf { it.top }, l.minOf { it.bottom }, l.minOf { it.left }, l.minOf { it.right })

    /**
     * How much bigger the picture can be so the edges leave the screen, 0 = nothing worth it. Edges all around: until the picture
     * touches the screen; on two sides only: until they are gone, when that cuts little of the rest.
     */
    fun zoom(b: Bars, videoAspect: Float, screenAspect: Float = 16f / 9f): Int {
        if (videoAspect <= 0f) return 0
        // both edges of a pair must be black, or it is a dark corner of the scene
        val v = minOf(b.top, b.bottom) * 2; val h = minOf(b.left, b.right) * 2
        val wide = minOf(1f, videoAspect / screenAspect) * (1 - h)
        val high = minOf(1f, screenAspect / videoAspect) * (1 - v)
        if ((v < 0.03f && h < 0.03f) || wide <= 0.2f || high <= 0.2f) return 0
        val whole = minOf(1 / wide, 1 / high)
        val full = maxOf(1 / wide, 1 / high)
        val z = when { whole >= 1.05f -> whole; full in 1.05f..1.4f -> full; else -> return 0 }
        return (z * 100).toInt().coerceAtMost(200)
    }

    /** A small copy of the frame on screen; null when this TV doesn't give one. Main thread. */
    suspend fun frame(v: PlayerView?): IntArray? {
        val s = v?.videoSurfaceView ?: return null
        if (s.width <= 0 || s.height <= 0) return null
        val bmp = when (s) {
            is TextureView -> runCatching { s.getBitmap(W, H) }.getOrNull()
            is SurfaceView -> copy(s)
            else -> null
        } ?: return null
        val px = IntArray(W * H)
        bmp.getPixels(px, 0, W, 0, 0, W, H)
        bmp.recycle()
        for (i in px.indices) { val c = px[i]; px[i] = (((c shr 16) and 255) * 54 + ((c shr 8) and 255) * 183 + (c and 255) * 19) shr 8 }
        return px
    }
    private suspend fun copy(s: SurfaceView): Bitmap? = suspendCancellableCoroutine { k ->
        val b = Bitmap.createBitmap(W, H, Bitmap.Config.ARGB_8888)
        try {
            if (!s.holder.surface.isValid) k.resume(null)
            else PixelCopy.request(s, b, { r -> if (k.isActive) k.resume(b.takeIf { r == PixelCopy.SUCCESS }) }, Handler(Looper.getMainLooper()))
        } catch (e: IllegalArgumentException) { if (k.isActive) k.resume(null) }
    }
}

/** «حجم الصورة»: remembered for this site or studio; a work can also set it for everything. */
internal fun LazyListScope.zoomSection(w: PlayWatch) {
    val key = w.group
    item(key = "h-zoom") { PanelHeader("حجم الصورة") }
    item(key = "zoom") {
        val now = Zoom.of(PlayPrefs.zooms, key)
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PaddingValues(horizontal = 4.dp, vertical = 6.dp)) {
            if (w.trim > 0 && w.trim != now) item(key = "z-trim") { FavChip("شيل الحواف السوداء", false, { PlayPrefs.chooseZoom(key, w.trim) }, icon = Icons.Filled.Crop) }
            items(Zoom.STEPS, key = { "z" + it.first }) { (v, t) -> FavChip(t, now == v, { PlayPrefs.chooseZoom(key, v) }) }
            if (Zoom.STEPS.none { it.first == now }) item(key = "z-now") { FavChip("\u2066$now%\u2069", true, { }) }
        }
    }
    item(key = "zoom-all") {
        val now = Zoom.of(PlayPrefs.zooms, key)
        val all = Zoom.of(PlayPrefs.zooms, Zoom.ALL)
        PanelRow(if (all == now) "نفس الحجم لكل الفيديوهات" else "خلّه لكل الفيديوهات", all == now, { PlayPrefs.zoomForAll(now) },
            icon = if (all == now) null else Icons.Filled.Crop, sub = if (key.startsWith("site:")) "وإلا ينحفظ لهذا الموقع بس" else if (key.isEmpty() || key == Zoom.ALL) null else "وإلا ينحفظ لهذا الاستديو بس")
    }
}
