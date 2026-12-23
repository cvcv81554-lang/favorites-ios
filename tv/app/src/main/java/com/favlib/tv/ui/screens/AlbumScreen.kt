package com.favlib.tv.ui.screens

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Wallpaper
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import android.view.KeyEvent as AKey
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private const val SLIDE_MS = 5_000L

/**
 * Her photos one by one, full screen: ◀ next, ▶ back, OK closer (twice, then whole again; the arrows move around while
 * it is close), ▼ the buttons, Back out. One photo is held at a time.
 */
@Composable
fun AlbumScreen(id: String, at: Int, nav: AppNav) {
    val snap by rememberSnapshot()
    val p = remember(snap, id) { Graph.library.performer(id) }
    val photos = remember(id, p != null) { p?.photos.orEmpty() }   // his new cover doesn't shuffle the album he is in
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    val bar = remember { FocusRequester() }
    var i by rememberSaveable { mutableIntStateOf(at) }
    var zoom by remember { mutableIntStateOf(1) }
    var x by remember { mutableFloatStateOf(0f) }
    var y by remember { mutableFloatStateOf(0f) }
    var slides by rememberSaveable { mutableStateOf(false) }
    var tools by remember { mutableStateOf(false) }
    if (p == null || photos.isEmpty()) { LaunchedEffect(Unit) { delay(400); nav.back() }; return }
    val now = Math.floorMod(i, photos.size)

    fun show(n: Int) { i = Math.floorMod(n, photos.size); zoom = 1; x = 0f; y = 0f }
    BackHandler(enabled = tools || zoom > 1) { if (tools) { tools = false; focus.tryFocus() } else { zoom = 1; x = 0f; y = 0f } }
    LaunchedEffect(Unit) { delay(60); focus.tryFocus() }
    LaunchedEffect(slides, now, zoom) { if (slides && zoom == 1 && photos.size > 1) { delay(SLIDE_MS); show(now + 1) } }
    LaunchedEffect(tools) { if (tools) { delay(40); bar.tryFocus() } }

    val z by animateFloatAsState(zoom.toFloat(), tween(220), label = "zoom")
    val px by animateFloatAsState(x, tween(180), label = "x")
    val py by animateFloatAsState(y, tween(180), label = "y")
    BoxWithConstraints(Modifier.fillMaxSize().background(Color.Black)) {
        val w = maxWidth
        val h = maxHeight
        Box(
            Modifier.fillMaxSize().focusRequester(focus).onPreviewKeyEvent { e ->
                val k = e.nativeKeyEvent
                val ours = k.keyCode in setOf(AKey.KEYCODE_DPAD_LEFT, AKey.KEYCODE_DPAD_RIGHT, AKey.KEYCODE_DPAD_UP, AKey.KEYCODE_DPAD_DOWN,
                    AKey.KEYCODE_DPAD_CENTER, AKey.KEYCODE_ENTER, AKey.KEYCODE_MEDIA_PLAY_PAUSE, AKey.KEYCODE_MENU)
                if (!ours) return@onPreviewKeyEvent false
                if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent true
                val step = 0.12f
                val room = (zoom - 1) / 2f
                when (k.keyCode) {
                    AKey.KEYCODE_DPAD_LEFT -> if (zoom > 1) x = (x + step).coerceAtMost(room) else show(now + 1)
                    AKey.KEYCODE_DPAD_RIGHT -> if (zoom > 1) x = (x - step).coerceAtLeast(-room) else show(now - 1)
                    AKey.KEYCODE_DPAD_UP -> if (zoom > 1) y = (y + step).coerceAtMost(room)
                    AKey.KEYCODE_DPAD_DOWN -> if (zoom > 1) y = (y - step).coerceAtLeast(-room) else tools = true
                    AKey.KEYCODE_MENU -> tools = true
                    AKey.KEYCODE_MEDIA_PLAY_PAUSE -> slides = !slides
                    else -> if (k.repeatCount == 0) { zoom = if (zoom >= 3) 1 else zoom + 1; if (zoom == 1) { x = 0f; y = 0f } }
                }
                true
            }.focusable(),
        ) {
            key(now) {
                FavImage(photos[now], w, h, Modifier.fillMaxSize().graphicsLayer {
                    scaleX = z; scaleY = z; translationX = px * size.width; translationY = py * size.height
                }, contentScale = ContentScale.Fit, alignment = Alignment.Center, bg = Color.Black)
            }
        }
        Text("${now + 1} من ${photos.size}", style = MaterialTheme.typography.titleSmall, color = Fav.text,
            modifier = Modifier.align(Alignment.TopStart).padding(horizontal = 48.dp, vertical = 27.dp).background(Fav.badgeBg, RoundedCornerShape(8.dp)).padding(horizontal = 10.dp, vertical = 4.dp))
        if (tools) Row(
            Modifier.align(Alignment.BottomCenter).padding(bottom = 27.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(14.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            FavButton(if (slides) "وقّف العرض" else "عرض تلقائي", { slides = !slides; tools = false; focus.tryFocus() }, Modifier.focusRequester(bar),
                icon = if (slides) Icons.Filled.Pause else Icons.Filled.PlayArrow, primary = true)
            val cover = p.photos.firstOrNull() == photos[now]
            FavButton(if (cover) "هذا غلافها" else "خلّه غلافها على التلفزيون", {
                val ref = photos[now]
                scope.launch(Dispatchers.IO) { (Graph.library as? LibraryStore)?.setCover(id, ref) }
                Toast.makeText(ctx.applicationContext, "صار غلافها على التلفزيون بس", Toast.LENGTH_SHORT).show()
                tools = false; focus.tryFocus()
            }, icon = Icons.Filled.Wallpaper, enabled = !cover)
        }
    }
}
