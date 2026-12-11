@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import android.view.KeyEvent as AndroidKeyEvent
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.snap as snapSpec
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.PlaylistAddCheck
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipPrefs
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipTab
import com.favlib.tv.clips.Clips
import com.favlib.tv.clips.FeedInput
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.LocalPhotoEpoch
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.initials
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import java.time.LocalDate

// «المقاطع»: full-screen vertical clips for the remote.
// Up / Down = previous / next (slide) · OK = pause / resume (the side panel takes focus while paused) ·
// long OK = like · Left / Right = −5 s / +5 s · Back = leave the panel, then leave the screen.

/** Comes back to the same clip when the viewer returns within this time (Back from a work page). */
private const val RESUME_MS = 15 * 60_000L

/** width / height to assume before the video reports its size. */
internal fun defaultAspect(c: Clip): Float = when {
    c.w > 0 && c.h > 0 -> c.w.toFloat() / c.h.toFloat()
    c.src == ClipFeed.TRAILER -> 16f / 9f
    else -> 9f / 16f
}

private class Built(val list: List<Clip>, val start: Int, val posMs: Long)

@Composable
fun ClipsScreen(startId: String?, nav: AppNav) {
    val ctx = LocalContext.current
    val repo = remember { Clips.repo(ctx) }
    val prefs = remember { ClipPrefs(ctx) }
    val controller = remember { ClipsController(ctx, repo, prefs) }

    val snap by rememberSnapshot()
    val phone by repo.phoneClips.collectAsState()
    val marks by repo.marks.collectAsState()

    val initialTab = remember {
        val r = ClipSession.resume
        if (startId == null && r != null && System.currentTimeMillis() - r.at < RESUME_MS) r.tab else ClipTab.ALL
    }
    var tab by remember { mutableIntStateOf(initialTab) }
    var builtTab by remember { mutableIntStateOf(-1) }
    var ready by remember { mutableStateOf(false) }

    DisposableEffect(controller) {
        onDispose {
            val f = controller.feed
            if (f.isNotEmpty()) {
                ClipSession.resume = ClipSession.Resume(
                    controller.tab, f.map { it.id }, controller.index, controller.position(), System.currentTimeMillis(),
                )
            }
            controller.close()
        }
    }

    // Release the players in the background; come back at the same place.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, controller) {
        val obs = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_STOP -> controller.onBackground()
                Lifecycle.Event.ON_START -> controller.onForeground()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    val hostView = LocalView.current
    DisposableEffect(Unit) {
        hostView.keepScreenOn = true
        onDispose { hostView.keepScreenOn = false }
    }

    // Build the feed: on open and on tab change; a later sync only fills an empty feed (no reshuffle under the viewer).
    LaunchedEffect(tab, snap, phone) {
        if (builtTab == tab && controller.feed.isNotEmpty()) return@LaunchedEffect
        val first = builtTab == -1
        val input = FeedInput(
            performers = snap.performers, works = snap.works, phone = phone, marks = repo.marks.value,
            tab = tab, failed = ClipSession.failed, seed = ClipSession.seed,
        )
        val extra = if (first) ClipSession.takeExtra(startId) else null
        val resume = ClipSession.resume
        val built = withContext(Dispatchers.Default) {
            var list = ClipFeed.build(input)
            var start = 0
            var pos = 0L
            if (first && startId == null && extra == null && resume != null && resume.tab == tab &&
                System.currentTimeMillis() - resume.at < RESUME_MS
            ) {
                val byId = list.associateBy { it.id }
                val kept = resume.ids.mapNotNull { byId[it] }
                if (kept.isNotEmpty()) {
                    val keptIds = kept.mapTo(HashSet()) { it.id }
                    val wanted = resume.ids.getOrNull(resume.index)
                    list = kept + list.filter { it.id !in keptIds }
                    val i = list.indexOfFirst { it.id == wanted }
                    if (i >= 0) { start = i; pos = resume.posMs }
                }
            }
            if (first) list = ClipFeed.withStart(list, startId, extra, input.performers)
            Built(list, start, pos)
        }
        controller.setFeed(built.list, tab, built.start, built.posMs)
        builtTab = tab
        ready = true
    }

    // A clip sent from the phone while this screen is open.
    LaunchedEffect(controller) {
        ClipSession.jump.collect { c ->
            if (c != null) {
                ClipSession.jump.value = null
                val byId = Graph.library.snapshot.value.performers.associateBy { it.id }
                if (ClipFeed.allowed(c, byId, LocalDate.now())) controller.jumpTo(c)
            }
        }
    }

    LaunchedEffect(controller) {
        while (isActive) {
            delay(500)
            controller.tick()
        }
    }

    LaunchedEffect(controller.toast) {
        if (controller.toast.isNotEmpty()) {
            delay(2_400)
            controller.toast = ""
        }
    }

    // ---------- focus & keys ----------
    val rootFocus = remember { FocusRequester() }
    val playFocus = remember { FocusRequester() }
    val tabFocus = remember { FocusRequester() }
    var panelHas by remember { mutableStateOf(false) }
    var tabsHas by remember { mutableStateOf(false) }
    val overlay = panelHas || tabsHas
    val overlayNow by rememberUpdatedState(overlay)
    var infoVisible by remember { mutableStateOf(true) }
    var inputTick by remember { mutableIntStateOf(0) }
    var panelAsk by remember { mutableIntStateOf(0) }
    var heartTick by remember { mutableIntStateOf(0) }
    var seekFlash by remember { mutableStateOf("") }
    var seekTick by remember { mutableIntStateOf(0) }
    var okDown by remember { mutableStateOf(false) }
    var okLong by remember { mutableStateOf(false) }

    fun poke() { infoVisible = true; inputTick++ }

    LaunchedEffect(inputTick) {
        delay(3_000)
        infoVisible = false
    }
    LaunchedEffect(seekTick) {
        if (seekFlash.isNotEmpty()) { delay(900); seekFlash = "" }
    }
    LaunchedEffect(heartTick) {
        if (heartTick > 0) { delay(800); heartTick = 0 }
    }
    LaunchedEffect(panelAsk) {
        if (panelAsk > 0) { withFrameNanos { }; playFocus.tryFocus() }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; rootFocus.tryFocus() }
    // Keep the remote's keys on the root whenever neither the panel nor the tabs hold focus.
    val hasFeed = controller.feed.isNotEmpty() && !controller.allFailed
    LaunchedEffect(overlay, hasFeed) {
        if (!overlay && hasFeed) {
            delay(80)
            if (!overlayNow) rootFocus.tryFocus()
        }
    }
    val panelVisible = hasFeed && (infoVisible || controller.userPaused || overlay)

    fun like() {
        if (controller.toggleLike()) heartTick++ else controller.toast = "شلت الإعجاب"
    }

    fun togglePause() {
        controller.togglePause()
        if (controller.userPaused) panelAsk++
    }

    fun backToVideo() {
        rootFocus.tryFocus()
        controller.resume()
        poke()
    }

    BackHandler {
        if (overlay && hasFeed) backToVideo() else nav.back()
    }

    val onKey: (KeyEvent) -> Boolean = handler@{ ev ->
        if (overlay || !hasFeed) return@handler false
        val ne = ev.nativeKeyEvent
        val down = ev.type == KeyEventType.KeyDown
        val up = ev.type == KeyEventType.KeyUp
        when (ne.keyCode) {
            AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER, AndroidKeyEvent.KEYCODE_NUMPAD_ENTER -> {
                if (down) {
                    if (ne.repeatCount == 0) { okDown = true; okLong = false }
                    else if (okDown && !okLong) { okLong = true; like() }
                } else if (up) {
                    // A key-up whose key-down happened on the previous screen is ignored.
                    if (okDown && !okLong) togglePause()
                    okDown = false
                }
                poke()
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_UP, AndroidKeyEvent.KEYCODE_CHANNEL_UP, AndroidKeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                if (down && ne.repeatCount == 0) { controller.go(-1); poke() }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_DOWN, AndroidKeyEvent.KEYCODE_CHANNEL_DOWN, AndroidKeyEvent.KEYCODE_MEDIA_NEXT -> {
                if (down && ne.repeatCount == 0) { controller.go(1); poke() }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> {
                if (down) { controller.seekBy(-5_000); seekFlash = "−5 ث"; seekTick++; poke() }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_RIGHT, AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                if (down) { controller.seekBy(5_000); seekFlash = "+5 ث"; seekTick++; poke() }
                true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_MEDIA_PLAY, AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> {
                if (down) { controller.togglePause(); poke() }
                true
            }
            else -> {
                if (down) poke()
                false
            }
        }
    }

    val clip = controller.current

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .onPreviewKeyEvent(onKey)
            .focusRequester(rootFocus)
            .focusable(),
    ) {
        if (hasFeed && clip != null) {
            // Pages slide; the video sits on top and fades in on its first frame.
            AnimatedContent(
                targetState = clip,
                contentKey = { it.id },
                transitionSpec = {
                    val d = controller.dir
                    (slideInVertically(tween(260)) { h -> h * d } + fadeIn(tween(200))) togetherWith
                        (slideOutVertically(tween(260)) { h -> -h * d } + fadeOut(tween(200)))
                },
                label = "clip",
                modifier = Modifier.fillMaxSize(),
            ) { c ->
                val a = if (c.id == controller.current?.id && controller.aspect > 0f) controller.aspect else defaultAspect(c)
                ClipPage(c, a)
            }

            val aspect = if (controller.aspect > 0f) controller.aspect else defaultAspect(clip)
            val videoAlpha by animateFloatAsState(
                targetValue = if (controller.firstFrame) 1f else 0f,
                animationSpec = if (controller.firstFrame) tween<Float>(200) else snapSpec<Float>(),
                label = "video",
            )
            BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                val (vw, vh) = fit(maxWidth, maxHeight, aspect)
                AndroidView(
                    factory = { c ->
                        TextureView(c).apply {
                            isFocusable = false
                            isFocusableInTouchMode = false
                            controller.attach(this)
                        }
                    },
                    onRelease = { v -> controller.detach(v) },
                    modifier = Modifier.size(vw, vh).graphicsLayer { alpha = videoAlpha },
                )
            }

            if (!controller.userPaused && (controller.buffering || !controller.firstFrame)) {
                Box(Modifier.align(Alignment.Center)) { ClipSpinner() }
            }
            if (controller.userPaused) {
                Box(
                    Modifier.align(Alignment.Center).size(84.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) { Icon(Icons.Filled.Pause, contentDescription = null, tint = Color.White, modifier = Modifier.size(46.dp)) }
            }
            if (heartTick > 0) {
                Icon(
                    Icons.Filled.Favorite, contentDescription = null, tint = Fav.rose,
                    modifier = Modifier.align(Alignment.Center).size(120.dp),
                )
            }
            if (seekFlash.isNotEmpty()) {
                Text(
                    seekFlash, style = MaterialTheme.typography.titleLarge, color = Color.White,
                    modifier = Modifier.align(Alignment.Center).padding(top = 150.dp)
                        .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(50))
                        .padding(horizontal = 18.dp, vertical = 6.dp),
                )
            }

            ClipInfo(clip, controller, snap.performers, Modifier.align(Alignment.BottomStart))

            if (panelVisible) {
                val mark = marks[clip.id]
                val work = remember(clip.id, snap) { clip.workKey?.let { k -> Graph.library.work(k) } }
                val people = remember(clip.id, snap) { clip.who.mapNotNull { Graph.library.performer(it) }.take(2) }
                SidePanel(
                    controller = controller,
                    mark = mark,
                    work = work,
                    people = people,
                    labels = overlay,
                    playFocus = playFocus,
                    onPlay = {
                        controller.togglePause()
                        if (!controller.userPaused) backToVideo()
                    },
                    onLike = { like() },
                    onSave = {
                        val on = controller.toggleSave()
                        controller.toast = if (on) "انحفظ في «المحفوظة»" else "شلته من المحفوظة"
                    },
                    onQueue = { w ->
                        Graph.library.setWorkQueued(w.key, !w.q)
                        controller.toast = if (!w.q) "انضاف لقائمة المشاهدة" else "انشال من قائمة المشاهدة"
                    },
                    onWork = { k -> nav.work(k) },
                    onPerformer = { id -> nav.performer(id) },
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .onFocusChanged { panelHas = it.hasFocus },
                )
            }
        }

        // Tabs: with the panel, and always when a tab is empty.
        if ((panelVisible || (ready && !hasFeed && !(tab == ClipTab.ALL && controller.feed.isEmpty()))) && !controller.allFailed) {
            Row(
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 27.dp)
                    .onFocusChanged { tabsHas = it.hasFocus }
                    .enterAt(tabFocus),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                ClipTab.labels.forEachIndexed { i, label ->
                    FavChip(
                        text = label,
                        selected = i == tab,
                        onClick = {
                            if (i != tab) { tab = i; builtTab = -2 }
                            rootFocus.tryFocus()
                            poke()
                        },
                        modifier = if (i == tab) Modifier.focusRequester(tabFocus) else Modifier,
                    )
                }
            }
        }

        if (ready && !hasFeed) EmptyClips(tab, controller, nav, onAll = { tab = ClipTab.ALL; builtTab = -2 }, Modifier.align(Alignment.Center))
        if (!ready) Box(Modifier.align(Alignment.Center)) { ClipSpinner() }

        if (panelVisible && !overlay) {
            Text(
                "▲▼ مقطع ثاني  ·  ◀▶ 5 ثواني  ·  OK إيقاف  ·  ضغطة طويلة = إعجاب",
                style = MaterialTheme.typography.labelMedium,
                color = Color.White.copy(alpha = 0.8f),
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 76.dp)
                    .background(Color.Black.copy(alpha = 0.45f), RoundedCornerShape(50))
                    .padding(horizontal = 14.dp, vertical = 4.dp),
            )
        }

        if (controller.toast.isNotEmpty()) {
            Text(
                controller.toast,
                style = MaterialTheme.typography.titleSmall,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 110.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color(0xCC1B1317))
                    .padding(horizontal = 22.dp, vertical = 10.dp),
            )
        }
    }
}

/** Largest size of aspect [a] that fits in [maxW] x [maxH]. */
private fun fit(maxW: Dp, maxH: Dp, a: Float): Pair<Dp, Dp> {
    if (a <= 0f || maxH.value <= 0f) return maxW to maxH
    return if (maxW.value / maxH.value > a) (maxH * a) to maxH else maxW to (maxW / a)
}

/** One page: a blurred, darkened copy of the thumbnail fills the screen; the sharp thumbnail sits where the video plays. */
@Composable
private fun ClipPage(c: Clip, aspect: Float) {
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        BlurredBackdrop(c.thumb)
        BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            val (w, h) = fit(maxWidth, maxHeight, aspect)
            if (c.thumb.isNotEmpty()) {
                FavImage(c.thumb, w, h, Modifier.size(w, h), alignment = Alignment.Center)
            }
        }
    }
}

/**
 * A blur that also works on Android 11 (Modifier.blur needs 12+): the thumbnail is decoded tiny and scaled up
 * with bilinear filtering, then darkened.
 */
@Composable
private fun BlurredBackdrop(ref: String) {
    if (ref.isEmpty()) return
    val revision = LocalPhotoEpoch.current
    val model: Any? = remember(ref, revision) { runCatching { Graph.photos.model(ref) }.getOrNull() }
    val ctx = LocalContext.current
    if (model != null) {
        val req = remember(model) { ImageRequest.Builder(ctx).data(model).size(40, 24).build() }
        AsyncImage(model = req, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.62f)))
}

@Composable
internal fun ClipSpinner(size: Dp = 54.dp) {
    val t = rememberInfiniteTransition(label = "spin")
    val angle by t.animateFloat(0f, 360f, infiniteRepeatable(tween(900, easing = LinearEasing)), label = "angle")
    Canvas(Modifier.size(size)) {
        val s = 5.dp.toPx()
        drawArc(
            color = Fav.gold, startAngle = angle, sweepAngle = 260f, useCenter = false,
            topLeft = Offset(s / 2, s / 2), size = Size(this.size.width - s, this.size.height - s),
            style = Stroke(width = s, cap = StrokeCap.Round),
        )
    }
}

/** Title, performers, source and a slim progress line, small at the bottom. */
@Composable
private fun ClipInfo(c: Clip, controller: ClipsController, performers: List<Performer>, modifier: Modifier) {
    val names = remember(c.id, performers) {
        val byId = performers.associateBy { it.id }
        c.who.mapNotNull { byId[it]?.name?.takeIf { n -> n.isNotEmpty() } }.take(3).joinToString("، ")
    }
    Box(
        modifier.fillMaxWidth().height(150.dp)
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.75f)))),
    ) {
        Column(Modifier.align(Alignment.BottomStart).padding(start = 48.dp, end = 120.dp, bottom = 24.dp).widthIn(max = 560.dp)) {
            val src = ClipFeed.sourceLabel(c.src)
            val meta = listOfNotNull(
                src.ifEmpty { null },
                c.handle.ifEmpty { null }?.let { if (it.startsWith("@")) it else "@$it" },
                "${controller.index + 1} من ${controller.feed.size}",
            ).joinToString("  ·  ")
            Text(meta, style = MaterialTheme.typography.labelMedium, color = Fav.gold, maxLines = 1)
            if (c.title.isNotEmpty()) {
                Text(c.title, style = MaterialTheme.typography.titleMedium, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (names.isNotEmpty()) {
                Text(names, style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.8f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Spacer(Modifier.height(8.dp))
            val len = controller.durationMs
            val frac = if (len > 0) (controller.positionMs.toFloat() / len.toFloat()).coerceIn(0f, 1f) else 0f
            Box(Modifier.width(320.dp).height(3.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(2.dp))) {
                Box(Modifier.fillMaxHeight().fillMaxWidth(frac).background(Fav.gold, RoundedCornerShape(2.dp)))
            }
        }
    }
}

@Composable
private fun SidePanel(
    controller: ClipsController,
    mark: ClipMark?,
    work: Work?,
    people: List<Performer>,
    labels: Boolean,
    playFocus: FocusRequester,
    onPlay: () -> Unit,
    onLike: () -> Unit,
    onSave: () -> Unit,
    onQueue: (Work) -> Unit,
    onWork: (String) -> Unit,
    onPerformer: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier.padding(end = 34.dp, start = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        horizontalAlignment = Alignment.End,
    ) {
        PanelButton(
            if (controller.userPaused) Icons.Filled.PlayArrow else Icons.Filled.Pause,
            if (controller.userPaused) "كمّل" else "وقّف", onPlay, labels, Modifier.focusRequester(playFocus),
        )
        val liked = mark?.like == true
        PanelButton(
            if (liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
            if (liked) "عجبك" else "أعجبني", onLike, labels, tint = if (liked) Fav.rose else null,
        )
        val saved = mark?.save == true
        PanelButton(
            if (saved) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder,
            if (saved) "محفوظ" else "احفظ", onSave, labels, tint = if (saved) Fav.gold else null,
        )
        if (work != null) {
            PanelButton(
                if (work.q) Icons.AutoMirrored.Filled.PlaylistAddCheck else Icons.AutoMirrored.Filled.PlaylistAdd,
                if (work.q) "في قائمتك" else "للمشاهدة", { onQueue(work) }, labels,
            )
            PanelButton(Icons.Filled.Movie, "افتح العمل", { onWork(work.key) }, labels)
        }
        for (p in people) {
            PanelButton(Icons.Filled.Movie, p.name.ifEmpty { "ملفها" }, { onPerformer(p.id) }, labels) {
                FavImage(p.cover, 42.dp, 42.dp, Modifier.fillMaxSize().clip(CircleShape), placeholder = initials(p.name))
            }
        }
        PanelButton(
            if (controller.muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
            if (controller.muted) "الصوت مكتوم" else "اكتم الصوت", { controller.toggleMute() }, labels,
        )
        PanelButton(
            if (controller.autoplay) Icons.AutoMirrored.Filled.PlaylistPlay else Icons.Filled.RepeatOne,
            if (controller.autoplay) "تشغيل متواصل: شغّال" else "تشغيل متواصل: طافي (يعيد المقطع)",
            { controller.toggleAutoplay() }, labels,
        )
    }
}

/** Round icon button; its label shows toward the centre of the screen while the panel has focus. */
@Composable
private fun PanelButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    showLabel: Boolean,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    content: (@Composable () -> Unit)? = null,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (showLabel) {
            Text(
                label, style = MaterialTheme.typography.labelMedium, color = Color.White, maxLines = 1,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(6.dp))
                    .padding(horizontal = 8.dp, vertical = 3.dp),
            )
            Spacer(Modifier.width(8.dp))
        }
        Surface(
            onClick = onClick,
            modifier = modifier.size(42.dp),
            shape = ClickableSurfaceDefaults.shape(CircleShape),
            colors = ClickableSurfaceDefaults.colors(
                containerColor = Color.Black.copy(alpha = 0.45f),
                contentColor = Color.White,
                focusedContainerColor = Fav.gold,
                focusedContentColor = Color.Black,
                pressedContainerColor = Fav.gold,
                pressedContentColor = Color.Black,
            ),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.12f),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                if (content != null) content()
                else Icon(icon, contentDescription = label, tint = tint ?: LocalContentColor.current, modifier = Modifier.size(22.dp))
            }
        }
    }
}

@Composable
private fun EmptyClips(tab: Int, controller: ClipsController, nav: AppNav, onAll: () -> Unit, modifier: Modifier) {
    val action = remember { FocusRequester() }
    LaunchedEffect(tab, controller.allFailed, controller.feed.isEmpty()) { withFrameNanos { }; action.tryFocus() }
    when {
        controller.allFailed -> EmptyState(
            Icons.Filled.ErrorOutline, "ما اشتغل ولا مقطع",
            "يمكن الشبكة فيها شي أو المصادر ما ترد الحين. جرّب مرة ثانية بعد شوي.",
            modifier, actionLabel = "جرّب مرة ثانية", onAction = { controller.retryAll() }, actionFocus = action,
        )
        tab == ClipTab.ALL -> EmptyState(
            Icons.Filled.Slideshow, "ما فيه مقاطع للحين",
            "المقاطع تجي من إعلانات الأعمال اللي لها معاينة في مكتبتك، ومن حساباتك اللي في الجوال بعد المزامنة. " +
                "افتح التطبيق في جوالك وخلّه يزامن مع التلفزيون.",
            modifier, actionLabel = "الإعدادات", onAction = { nav.settings() }, actionFocus = action,
        )
        else -> EmptyState(
            Icons.Filled.Slideshow,
            when (tab) {
                ClipTab.FAVS -> "ما فيه مقاطع لمفضلاتك"
                ClipTab.SOCIAL -> "ما فيه مقاطع من الحسابات"
                else -> "ما حفظت أي مقطع"
            },
            when (tab) {
                ClipTab.FAVS -> "أضف ممثلات للمفضلة، أو استنى المزامنة الجاية."
                ClipTab.SOCIAL -> "مقاطع الحسابات توصل من جوالك بعد ما تسجّل دخولك فيها هناك وتزامن."
                else -> "وقّف أي مقطع واضغط «احفظ» عشان يطلع هنا."
            },
            modifier, actionLabel = "اعرض الكل", onAction = onAll, actionFocus = action,
        )
    }
}
