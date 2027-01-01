package com.favlib.tv.ui.sites

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.core.graphics.drawable.toBitmap
import androidx.tv.material3.Text
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.sites.StoryFrame
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.theme.Fav

/** One picture of the video, whole or a cell of a sheet. */
@Composable
internal fun StoryPic(f: StoryFrame, referer: String, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    var img by remember(f.url) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(f.url) {
        val b = ImageRequest.Builder(ctx).data(f.url).allowHardware(false)
        // a sheet is cut by its own pixels; a single picture comes at the card's size
        if (f.w > 0) b.size(coil.size.Size.ORIGINAL) else b.size(360, 202)
        if (referer.isNotEmpty()) b.addHeader("Referer", referer)
        ((ctx.imageLoader.execute(b.build())) as? SuccessResult)?.drawable?.toBitmap()?.let { img = it.asImageBitmap() }
    }
    Canvas(modifier) {
        val b = img ?: return@Canvas
        val whole = IntSize(size.width.toInt(), size.height.toInt())
        if (f.w > 0 && f.x + f.w <= b.width && f.y + f.h <= b.height) drawImage(b, IntOffset(f.x, f.y), IntSize(f.w, f.h), dstSize = whole)
        else if (f.w == 0) drawImage(b, dstSize = whole)
    }
}

/** «لقطات منه»: pictures along a site video; a press starts it there. Empty when the site has none. */
@Composable
internal fun StillsRow(page: String, hit: com.favlib.tv.sites.SiteHit, mem: com.favlib.tv.ui.components.FocusMemory, play: (Double) -> Unit) {
    val l by androidx.compose.runtime.produceState(emptyList<StoryFrame>(), page) {
        if (com.favlib.tv.data.DemoLaunch.active) return@produceState
        kotlinx.coroutines.delay(600)   // he may only pass by
        val p = com.favlib.tv.sites.SiteFacts.open(hit)
        val all = if (p.html.isEmpty()) emptyList() else com.favlib.tv.sites.Story.read(p.html, p.url)
        value = StillRules.pick(all, (p.fact?.d ?: 0).takeIf { it > 0 } ?: hit.durSec)
    }
    if (l.isEmpty()) return
    val from = hit.site.base.ifEmpty { page }
    com.favlib.tv.ui.components.Shelf("لقطات منه", l, { it.from.toString() }, subtitle = "اضغط على اللقطة ويبدأ منها") { f ->
        com.favlib.tv.ui.components.PictureCard(
            { play(f.from) }, Modifier.width(com.favlib.tv.ui.components.Dims.workW * 0.8f).focusKey(mem, "still:" + f.from), null,
            frame = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
            picture = { StoryPic(f, from, Modifier.fillMaxSize()) },
            text = { Text(f.from.toInt().let { s -> (if (s >= 3600) "${s / 3600}:%02d:%02d".format(java.util.Locale.ENGLISH, s / 60 % 60, s % 60) else "%d:%02d".format(java.util.Locale.ENGLISH, s / 60, s % 60)) }, style = com.favlib.tv.ui.theme.FavType.meta, color = Fav.muted, modifier = Modifier.padding(top = 6.dp)) },
        )
    }
}

internal object StillRules {
    /** Twelve, evenly along it, without its first and last moments. */
    fun pick(all: List<StoryFrame>, len: Int, n: Int = 12): List<StoryFrame> {
        val end = if (len > 60) len.toDouble() else (all.lastOrNull()?.from ?: 0.0)
        val l = all.filter { it.from >= end * 0.03 && it.from <= end * 0.97 }
        if (l.size < 4) return emptyList()
        if (l.size <= n) return l
        return (0 until n).map { l[it * (l.size - 1) / (n - 1)] }.distinctBy { it.from }
    }
}

/** Where ◀ ▶ would land: the picture of that moment (when the site has them) and its time. */
@Composable
internal fun StoryBox(f: StoryFrame?, time: String, headers: Map<String, String>, modifier: Modifier = Modifier) {
    val ctx = LocalContext.current
    var img by remember { mutableStateOf<Pair<String, ImageBitmap>?>(null) }
    LaunchedEffect(f?.url) {
        val u = f?.url ?: return@LaunchedEffect
        if (img?.first == u) return@LaunchedEffect
        val b = ImageRequest.Builder(ctx).data(u).size(coil.size.Size.ORIGINAL).allowHardware(false)
        headers["Referer"]?.let { b.addHeader("Referer", it) }
        ((ctx.imageLoader.execute(b.build())) as? SuccessResult)?.drawable?.toBitmap()?.let { img = u to it.asImageBitmap() }
    }
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        val now = img
        if (f != null && now != null) Canvas(Modifier.size(256.dp, 144.dp).clip(RoundedCornerShape(10.dp)).border(2.dp, Fav.focus, RoundedCornerShape(10.dp))) {
            val b = now.second
            // the next sheet may still be on its way: the last picture stays meanwhile
            val cell = f.w > 0 && now.first == f.url && f.x + f.w <= b.width && f.y + f.h <= b.height
            if (cell) drawImage(b, IntOffset(f.x, f.y), IntSize(f.w, f.h), dstSize = IntSize(size.width.toInt(), size.height.toInt()))
            else if (f.w == 0) drawImage(b, dstSize = IntSize(size.width.toInt(), size.height.toInt()))
        }
        Text(time, style = com.favlib.tv.ui.theme.FavType.number, color = Color.White)
    }
}
