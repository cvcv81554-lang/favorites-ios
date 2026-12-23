package com.favlib.tv.ui.sites

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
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
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.sites.StoryFrame
import com.favlib.tv.ui.theme.Fav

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
