package com.favlib.tv.ui.sites

import android.graphics.Bitmap
import android.text.format.Formatter
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Text
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.sites.Recognize
import com.favlib.tv.sites.SiteFacts
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.components.CardText
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.PictureCard
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.BrowseEntry
import kotlinx.coroutines.delay

private const val MOST = 8

/** One copy as it was read. [image] null = no frame could be had: the site's own picture stays. */
private class Copy(val image: Bitmap?, val height: Int, val bytes: Long)

/**
 * «قارنها بالصور»: a real frame of each copy at the same moment, side by side, the clearest first. Read only while this is open, one after the
 * other with the one decoder, 480×270 in two bytes a pixel: eight take 2 MB. The order doesn't change under him when a frame says another height.
 */
@Composable
internal fun CopyFrames(e: BrowseEntry, back: () -> Unit, pick: (all: List<SiteHit>, SiteHit) -> Unit) {
    val ctx = LocalContext.current
    val all = remember(e.page) { e.page?.let { SitePlay.options(it) }.orEmpty() }
    val copies = remember(all) { all.sortedByDescending { SourceChoice.quality(it) }.take(MOST) }
    val read = remember(all) { mutableStateMapOf<String, Copy>() }
    val first = remember { FocusRequester() }
    LaunchedEffect(copies) {
        for (h in copies) {
            if (DemoLaunch.active) { read[h.page] = Copy(null, h.q, h.q.toLong() * maxOf(60, h.durSec) * 320); continue }
            val s = Recognize.shot(h.page)
            read[h.page] = Copy(s?.image, s?.height ?: 0, s?.bytes ?: 0)
            // the next look for a better copy knows its true height
            if (s != null && s.height > 0) SiteFacts.played(h.page, s.height, h.durSec)
        }
    }
    LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    Dialog(onDismissRequest = back, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.freshPress().requiredWidth(880.dp).heightIn(max = 500.dp).background(Fav.surface, Radius.panel).padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(e.title, style = FavType.section, color = Fav.text, maxLines = 1)
            Text("نفس اللحظة من كل نسخة، الأوضح أول", style = FavType.meta, color = Fav.muted, maxLines = 1)
            LazyVerticalGrid(GridCells.Fixed(4), Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                itemsIndexed(copies, key = { _, h -> h.page }) { i, h ->
                    val c = read[h.page]
                    val px = c?.height?.takeIf { it > 0 } ?: SourceChoice.quality(h)
                    val facts = listOf(
                        if (px > 0) Browse.qualityLabel(px) else "", if (c != null && c.bytes > 0) Formatter.formatShortFileSize(ctx, c.bytes) else "", Fmt.duration(h.durSec),
                    ).filter { it.isNotEmpty() }.joinToString("   ")
                    PictureCard(
                        { pick(all, h) }, (if (i == 0) Modifier.focusRequester(first) else Modifier).fillMaxWidth(),
                        frame = Modifier.fillMaxWidth().aspectRatio(16f / 9f),
                        picture = {
                            val b = c?.image
                            if (b != null) Image(remember(b) { b.asImageBitmap() }, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                            else FavImage(h.thumb, 200.dp, 112.dp, Modifier.fillMaxSize())
                        },
                        text = { CardText(h.site.name, listOf(facts, if (c == null) "أجيب لقطته…" else if (c.image == null) "صورة الموقع" else "")) },
                    )
                }
            }
        }
    }
}
