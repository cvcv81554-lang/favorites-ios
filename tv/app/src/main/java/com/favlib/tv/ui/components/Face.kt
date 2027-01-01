package com.favlib.tv.ui.components

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.BiasAbsoluteAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer

/** How a picture is laid in a frame so that her face is in the middle and large enough: the alignment of the cut, then a zoom from the top left. */
internal data class FaceCut(val biasX: Float, val biasY: Float, val zoom: Float, val moveX: Float, val moveY: Float)

/** Pure (FaceTest). [face] = [Performer.face]; [frame] = width ÷ height of the frame; [want] = how much of its height the face takes. */
internal object FaceRules {
    fun cut(face: List<Double>, frame: Double = 1.0, want: Double = 0.62, most: Double = 2.6): FaceCut? {
        if (face.size < 4) return null
        val (x, y, h, r) = face
        if (h <= 0.0 || h > 1 || x !in 0.0..1.0 || y !in 0.0..1.0 || r < 0.2 || r > 5) return null
        // the picture's size in frame heights once it fills the frame
        val w = maxOf(frame, r)
        val ph = w / r
        val ox = (x * w - frame / 2).coerceIn(0.0, w - frame)
        val oy = (y * ph - 0.5).coerceIn(0.0, maxOf(0.0, ph - 1))
        val fx = (x * w - ox) / frame
        val fy = y * ph - oy
        val z = (want / (h * ph)).coerceIn(1.0, most)
        fun bias(o: Double, free: Double) = if (free < 1e-6) 0f else (o / free * 2 - 1).toFloat()
        return FaceCut(bias(ox, w - frame), bias(oy, ph - 1), z.toFloat(), (0.5 - fx * z).coerceIn(1 - z, 0.0).toFloat(), (0.48 - fy * z).coerceIn(1 - z, 0.0).toFloat())
    }

    @Volatile private var of: Pair<LibrarySnapshot, Map<String, List<Double>>>? = null
    /** Where the face is on a cover of the library. */
    fun face(ref: String): List<Double> {
        val s = Graph.library.snapshot.value
        val m = of?.takeIf { it.first === s }?.second ?: s.performers.filter { it.face.size == 4 }.associate { it.cover to it.face }.also { of = s to it }
        return m[ref].orEmpty()
    }
}

/** Her face in a circle. */
@Composable
internal fun FaceCircle(p: Performer, size: Dp, placeholder: String = "") {
    val c = remember(p.face) { FaceRules.cut(p.face) }
    Box(Modifier.size(size).clip(CircleShape)) {
        if (c == null) FavImage(p.cover, size, size, Modifier.fillMaxSize(), placeholder = placeholder)
        else FavImage(
            p.cover, size * c.zoom, size * c.zoom,
            Modifier.fillMaxSize().graphicsLayer {
                transformOrigin = TransformOrigin(0f, 0f)
                scaleX = c.zoom; scaleY = c.zoom
                translationX = c.moveX * this.size.width; translationY = c.moveY * this.size.height
            },
            placeholder = placeholder, alignment = androidx.compose.ui.Alignment { s, space, _ -> BiasAbsoluteAlignment(c.biasX, c.biasY).align(s, space, androidx.compose.ui.unit.LayoutDirection.Ltr) },
        )
    }
}
