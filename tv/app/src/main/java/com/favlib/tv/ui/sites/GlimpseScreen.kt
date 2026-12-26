package com.favlib.tv.ui.sites

import com.favlib.tv.ui.theme.FavType
import android.view.KeyEvent
import android.view.TextureView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.BookmarkAdded
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.drawable.toBitmap
import androidx.media3.common.Player
import androidx.tv.material3.Text
import coil.imageLoader
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.data.Graph
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.sites.Glimpse
import com.favlib.tv.sites.GlimpseRules
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Peek
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.Facts
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.Space
import com.favlib.tv.watch.Browse
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Kept while he watches one of them whole: Back continues at the same place. Main thread. */
private object GlimpseVisit {
    var items: List<GlimpseRules.Item> = emptyList()
    var at = 0
    var asked: Set<String> = emptySet()
    /** Every performer was asked and nothing more came. */
    var dry = false
    fun fresh() { items = emptyList(); at = 0; asked = emptySet(); dry = false }
}

/**
 * «لمحات»: one silent look fills the screen, ▲ ▼ go to the last and the next, OK plays the whole video. One decoder
 * ([HeroPlayback]); the next clip is on the disk before its turn.
 */
@Composable
fun GlimpseScreen(nav: AppNav, /** The switch of «المقاطع» over it. */ tabs: @Composable (Modifier, FocusRequester) -> Unit = { _, _ -> }, onAll: () -> Unit = {}) {
    val tabFocus = remember { FocusRequester() }
    Box(Modifier.fillMaxSize()) {
        GlimpsePage(nav, toTabs = { tabFocus.tryFocus() }, onAll = onAll)
        Box(Modifier.fillMaxWidth().align(Alignment.TopCenter).background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.7f), Color.Transparent))).padding(top = Space.top, bottom = Space.xxl), contentAlignment = Alignment.Center) {
            tabs(Modifier, tabFocus)
        }
    }
}

@Composable
private fun GlimpsePage(nav: AppNav, toTabs: () -> Unit, onAll: () -> Unit) {
    val ctx = LocalContext.current
    remember { Sites.init(ctx); true }
    val marks by SiteMarks.state.collectAsState()
    var items by remember { mutableStateOf(GlimpseVisit.items) }
    var at by remember { mutableIntStateOf(GlimpseVisit.at) }
    var dry by remember { mutableStateOf(GlimpseVisit.dry) }
    var round by remember { mutableIntStateOf(0) }
    val now = items.getOrNull(at)
    val view = LocalView.current
    DisposableEffect(Unit) { onDispose { view.keepScreenOn = false } }
    // looks go round without an end: after ten minutes without a button the TV may show its own screensaver
    LaunchedEffect(view) { while (true) { view.keepScreenOn = android.os.SystemClock.elapsedRealtime() - com.favlib.tv.player.Blackout.lastKey < 10 * 60_000L; delay(20_000) } }

    // more of them before he reaches the end
    LaunchedEffect(round) {
        snapshotFlow { at }.collect {
            while (!GlimpseVisit.dry && GlimpseVisit.items.size - GlimpseVisit.at < 5) {
                val have = GlimpseVisit.items.flatMapTo(HashSet()) { i -> listOf(i.hit.page) + i.hit.others.map { it.page } }
                val (more, asked) = Glimpse.more(GlimpseVisit.asked, have, GlimpseVisit.items.lastOrNull()?.who.orEmpty())
                if (more.isEmpty() && asked == GlimpseVisit.asked) GlimpseVisit.dry = true
                GlimpseVisit.asked = asked
                GlimpseVisit.items = GlimpseVisit.items + more
                items = GlimpseVisit.items; dry = GlimpseVisit.dry
            }
        }
    }
    LaunchedEffect(now?.hit?.page) {
        val h = now?.hit ?: return@LaunchedEffect
        SitePlay.note(listOf(h)); SitePlay.setWho(h.page, now.who)
        delay(1_200)
        withContext(Dispatchers.IO) { Glimpse.shown(h) }
        items.getOrNull(at + 1)?.hit?.let { next ->
            for (u in listOf(next.thumb) + if (next.clip.isEmpty()) Peek.stills(next).take(4) else emptyList()) if (u.isNotEmpty()) ctx.imageLoader.enqueue(ImageRequest.Builder(ctx).data(u).size(1280, 720).build())
            Glimpse.preload(next, ctx.cacheDir)
        }
    }
    fun go(d: Int): Boolean {
        val n = at + d
        if (n !in items.indices) return true
        at = n; GlimpseVisit.at = n
        return true
    }
    val focus = remember { FocusRequester() }
    Box(
        Modifier.fillMaxSize().background(Color.Black).onPreviewKeyEvent { e ->
            val code = e.nativeKeyEvent.keyCode
            if (code != KeyEvent.KEYCODE_DPAD_UP && code != KeyEvent.KEYCODE_DPAD_DOWN && code != KeyEvent.KEYCODE_CHANNEL_UP && code != KeyEvent.KEYCODE_CHANNEL_DOWN) return@onPreviewKeyEvent false
            // a held button moves one at a time
            val up = code == KeyEvent.KEYCODE_DPAD_UP && at == 0
            if (up && e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) toTabs()
            else if (!up && e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount % 8 == 0) go(if (code == KeyEvent.KEYCODE_DPAD_DOWN || code == KeyEvent.KEYCODE_CHANNEL_DOWN) 1 else -1)
            true
        },
    ) {
        if (now == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                if (dry) EmptyState(Icons.Filled.Slideshow, "خلصت اللمحات", "شفت كل الجديد لمفضلاتك. تطلع لك غيرها أول ما ينزل شي، وفتح مواقع أكثر يزيدها.",
                    actionLabel = "دوّر مرة ثانية", onAction = { GlimpseVisit.fresh(); items = emptyList(); at = 0; dry = false; round++ }, actionFocus = focus)
                else EmptyState(Icons.Filled.Slideshow, "أجهّز لك لمحات…", "فيديوهات كاملة وجديدة لمفضلاتك، ثواني من كل واحد.", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = focus)
            }
            LaunchedEffect(dry) { delay(80); focus.tryFocus() }
            return@Box
        }
        val h = now.hit
        key(h.page) { Look(h) }
        Box(Modifier.fillMaxWidth().align(Alignment.BottomCenter).background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.85f)))).padding(horizontal = Space.free, vertical = Space.xl)) {
            Column(verticalArrangement = Arrangement.spacedBy(Space.s)) {
                val who = remember(now) { now.who.mapNotNull { id -> runCatching { Graph.library.performer(id)?.name }.getOrNull() } }
                if (who.isNotEmpty()) Text(who.take(3).joinToString("، "), style = FavType.lead, color = Fav.text, maxLines = 1)
                Text(HitRules.display(h.title), style = FavType.pageTitle, color = Color.White, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 860.dp))
                val q = SourceChoice.quality(h)
                Facts(listOf(h.site.name, Fmt.duration(h.durSec), if (q > 0) Browse.qualityLabel(q) else "", now.why))
                Row(horizontalArrangement = Arrangement.spacedBy(Space.s), verticalAlignment = Alignment.CenterVertically) {
                    FavButton("شغّله كامل", { SitePlay.line(items.drop(at).map { it.hit }); nav.web(h.page, h.title) }, Modifier.focusRequester(focus), icon = Icons.Filled.PlayArrow, primary = true, dense = true)
                    val saved = marks.saved.any { it.page == h.page }
                    FavButton(com.favlib.tv.ui.menus.Say.queue(saved), { SiteMarks.toggleSaved(h, now.who) }, icon = if (saved) Icons.Filled.BookmarkAdded else Icons.Filled.BookmarkAdd, dense = true)
                    FavButton("مثل هذا", { nav.similar(h.page) }, icon = Icons.Filled.AutoAwesome, dense = true)
                    FavButton("مو ذوقي", {
                        SiteMarks.hide(h)
                        focus.tryFocus()
                        // gone from the list: what comes after it takes its place
                        GlimpseVisit.items = GlimpseVisit.items.filterNot { it.hit.page == h.page }; items = GlimpseVisit.items
                        if (at > items.size) { at = items.size; GlimpseVisit.at = at }
                        round++
                    }, icon = Icons.Filled.ThumbDown, dense = true)
                    FavButton("كل المقاطع", onAll, icon = Icons.Filled.Slideshow, dense = true, brief = true)
                    Text("▲ ▼ للي قبله وبعده", style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Space.m))
                }
            }
        }
        LaunchedEffect(Unit) { delay(80); focus.tryFocus() }
    }
}

/** The site's short clip, or its pictures in turn while it has none or doesn't start. */
@Composable
private fun Look(h: SiteHit) {
    var stills by remember { mutableStateOf(h.clip.isEmpty()) }
    Pictures(h, still = !stills)
    if (!stills) Clip(h) { stills = true }
}

@Composable
private fun Pictures(h: SiteHit, /** Only the cover, under the clip. */ still: Boolean) {
    val ctx = LocalContext.current
    var shown by remember { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(still) {
        suspend fun load(u: String): ImageBitmap? = if (u.isEmpty()) null else
            (ctx.imageLoader.execute(ImageRequest.Builder(ctx).data(u).size(1280, 720).allowHardware(false).build()) as? SuccessResult)?.drawable?.toBitmap()?.asImageBitmap()
        if (shown == null) load(h.thumb)?.let { shown = it }
        if (still) return@LaunchedEffect
        // six pictures of this size at most stay in memory
        val got = ArrayList<ImageBitmap>()
        for (u in Peek.stills(h).take(6)) load(u)?.let { got += it; shown = it; delay(1_300) }
        var i = 0
        while (got.size > 1) { shown = got[i++ % got.size]; delay(1_500) }
    }
    shown?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Fit) }
}

@Composable
private fun Clip(h: SiteHit, failed: () -> Unit) {
    val ctx = LocalContext.current
    var ready by remember { mutableStateOf(false) }
    var file by remember { mutableStateOf<String?>(null) }
    // usually there already; else it is brought (or streamed when it is too big)
    LaunchedEffect(Unit) { file = Glimpse.preload(h, ctx.cacheDir)?.let { android.net.Uri.fromFile(it).toString() } ?: h.clip }
    val url = file ?: return
    val p = remember(url) { HeroPlayback.acquire(ctx, url, mapOf("Referer" to h.site.base + "/", "User-Agent" to Sites.DESKTOP_UA)) }
    DisposableEffect(p) {
        val l = object : Player.Listener {
            override fun onRenderedFirstFrame() { ready = true }
            override fun onPlayerError(error: androidx.media3.common.PlaybackException) { failed() }
        }
        p.addListener(l)
        onDispose { p.removeListener(l); HeroPlayback.release(p) }
    }
    val life = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    DisposableEffect(p, life) {
        val o = androidx.lifecycle.LifecycleEventObserver { _, e ->
            if (e == androidx.lifecycle.Lifecycle.Event.ON_STOP) p.pause() else if (e == androidx.lifecycle.Lifecycle.Event.ON_START) p.play()
        }
        life.addObserver(o)
        onDispose { life.removeObserver(o) }
    }
    LaunchedEffect(p) { delay(6_000); if (!ready) failed() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        AndroidView({ c -> TextureView(c).apply { isFocusable = false; p.setVideoTextureView(this) } }, Modifier.fillMaxSize().alpha(if (ready) 1f else 0f))
    }
}
