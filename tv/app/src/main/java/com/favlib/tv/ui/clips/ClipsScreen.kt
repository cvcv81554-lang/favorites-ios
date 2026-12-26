@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import com.favlib.tv.ui.components.ButtonLook
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.theme.FavType
import android.content.Context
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
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.PlaylistAddCheck
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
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
import androidx.compose.runtime.snapshotFlow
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
import androidx.compose.ui.text.style.TextAlign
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
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.LocalPhotoEpoch
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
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
    val synced by repo.phoneClips.collectAsState()
    val privateMedia by com.favlib.tv.cloud.Cloud.state.collectAsState()
    val phone = if (privateMedia.clips.isEmpty()) synced else privateMedia.clips + synced
    val marks by repo.marks.collectAsState()

    val initialTab = remember {
        // after the TV killed the app: the place saved on the last exit / background
        if (ClipSession.resume == null) ClipSession.resume = runCatching { prefs.loadResume() }.getOrNull()
        val r = ClipSession.resume
        if (startId == null && r != null && System.currentTimeMillis() - r.at < RESUME_MS) r.tab else ClipTab.ALL
    }
    var tab by remember { mutableIntStateOf(initialTab) }
    var builtTab by remember { mutableIntStateOf(-1) }
    var ready by remember { mutableStateOf(false) }

    fun keepPlace() {
        val f = controller.feed
        if (f.isEmpty() || controller.allFailed) return
        val r = ClipSession.Resume(controller.tab, f.map { it.id }, controller.index, controller.position(), System.currentTimeMillis())
        ClipSession.resume = r
        runCatching { prefs.saveResume(r) }
    }

    DisposableEffect(controller) {
        onDispose {
            keepPlace()
            controller.close()
        }
    }

    // Release the players in the background; come back at the same place.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, controller) {
        val obs = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_STOP -> { keepPlace(); controller.onBackground() }
                Lifecycle.Event.ON_START -> controller.onForeground()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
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
        val sent = if (first && extra != null) ClipSession.takeLine(extra.id) else null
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
            if (first) list = ClipFeed.withStart(list, startId, extra, input.performers, line = sent?.rest.orEmpty())
            if (sent != null && list.firstOrNull()?.id == sent.first.id) pos = sent.posMs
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
                val sent = ClipSession.takeLine(c.id)
                if (!ClipFeed.allowed(c, byId, LocalDate.now())) return@collect
                if (sent == null) controller.jumpTo(c)
                else controller.setFeed(ClipFeed.withStart(controller.feed, null, c, byId.values.toList(), line = sent.rest), controller.tab, 0, sent.posMs)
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
    var panelAsk by remember { mutableIntStateOf(0) }
    var moreOpen by remember { mutableStateOf(false) }
    val moreFocus = remember { FocusRequester() }
    var retrying by remember { mutableStateOf(false) }
    val showHints = remember { ClipHints.thisRun(ctx) }
    var hintOn by remember { mutableStateOf(showHints) }
    var heartTick by remember { mutableIntStateOf(0) }
    var seekFlash by remember { mutableStateOf("") }
    var seekTick by remember { mutableIntStateOf(0) }
    var okDown by remember { mutableStateOf(false) }
    var okLong by remember { mutableStateOf(false) }

    // the key hints: only in the first sessions, for a few seconds once the first clip plays
    LaunchedEffect(Unit) {
        if (!hintOn) return@LaunchedEffect
        snapshotFlow { controller.feed.isNotEmpty() && !controller.allFailed && controller.firstFrame }.first { it }
        delay(6_000)
        hintOn = false
    }
    LaunchedEffect(retrying) {
        if (retrying) { delay(1_500); retrying = false }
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
    // While playing only the clip info and its progress show; the side panel and the tabs come with a pause.
    val panelVisible = hasFeed && (controller.userPaused || overlay)
    LaunchedEffect(panelVisible, controller.current?.id) { if (!panelVisible) moreOpen = false }

    fun like() {
        if (controller.toggleLike()) heartTick++ else controller.toast = "شلت الإعجاب"
    }

    fun togglePause() {
        controller.togglePause()
        if (controller.userPaused) panelAsk++
    }

    fun backToVideo() {
        moreOpen = false
        rootFocus.tryFocus()
        controller.resume()
    }

    BackHandler {
        when {
            moreOpen -> { moreOpen = false; moreFocus.tryFocus() }
            overlay && hasFeed -> backToVideo()
            else -> nav.back()
        }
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
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_UP, AndroidKeyEvent.KEYCODE_CHANNEL_UP, AndroidKeyEvent.KEYCODE_MEDIA_PREVIOUS -> {
                if (down && ne.repeatCount == 0) { controller.go(-1) }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_DOWN, AndroidKeyEvent.KEYCODE_CHANNEL_DOWN, AndroidKeyEvent.KEYCODE_MEDIA_NEXT -> {
                if (down && ne.repeatCount == 0) { controller.go(1) }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> {
                // a held key repeats ~20 times a second: every seek flushes the decoder, so only every 4th counts
                if (down && ne.repeatCount % 4 == 0) { controller.seekBy(-5_000); seekFlash = "−5 ث"; seekTick++ }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_RIGHT, AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                if (down && ne.repeatCount % 4 == 0) { controller.seekBy(5_000); seekFlash = "+5 ث"; seekTick++ }
                true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_MEDIA_PLAY, AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> {
                // «play» and «pause» mean what they say; only the one button turns it around
                if (down && ne.keyCode != (if (controller.userPaused) AndroidKeyEvent.KEYCODE_MEDIA_PAUSE else AndroidKeyEvent.KEYCODE_MEDIA_PLAY)) togglePause()
                true
            }
            else -> false
        }
    }

    val clip = controller.current

    Box(
        Modifier
            .fillMaxSize()
            .background(if (hasFeed) Color.Black else Fav.bg)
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
                    if (controller.quickNav) {
                        // skimming: a quick cross-fade, so pages never pile up mid-slide
                        fadeIn(tween(90)) togetherWith fadeOut(tween(90))
                    } else {
                        (slideInVertically(tween(240)) { h -> h * d } + fadeIn(tween(180))) togetherWith
                            (slideOutVertically(tween(240)) { h -> -h * d } + fadeOut(tween(180)))
                    }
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
                            // the screen stays on while this video view is shown (no shared window flag)
                            keepScreenOn = true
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
                    labels = panelHas && !moreOpen,
                    moreOpen = moreOpen,
                    onMore = { moreOpen = !moreOpen },
                    moreFocus = moreFocus,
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

        // Tabs: with the panel, and always when a tab is empty or every clip failed (never a dead end).
        if (panelVisible || (ready && !hasFeed && !(tab == ClipTab.ALL && controller.feed.isEmpty()))) {
            Row(
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 27.dp)
                    .onFocusChanged { tabsHas = it.hasFocus }
                    .enterAt(tabFocus),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                ClipTab.labels.forEachIndexed { i, label ->
                    FavChip(
                        text = label,
                        selected = i == tab,
                        onClick = {
                            // on an empty / failed screen, OK on the current tab keeps focus on the page
                            if (i != tab || hasFeed) rootFocus.tryFocus()
                            if (i != tab) { tab = i; builtTab = -2 }
                        },
                        modifier = if (i == tab) Modifier.focusRequester(tabFocus) else Modifier, tab = true,
                    )
                }
            }
        }

        if (ready && !hasFeed && !retrying) {
            EmptyClips(
                tab, controller, nav,
                onAll = { tab = ClipTab.ALL; builtTab = -2 },
                onRetry = { retrying = true; controller.retryAll() },
                modifier = Modifier.align(Alignment.Center),
            )
        }
        if (!ready || (retrying && !hasFeed)) Box(Modifier.align(Alignment.Center)) { ClipSpinner() }

        if (hintOn && hasFeed && !overlay && !controller.userPaused) {
            Text(
                "▲▼ مقطع ثاني    ◀▶ خمس ثواني    OK إيقاف، ومطوّل إعجاب",
                style = MaterialTheme.typography.labelMedium,
                color = Color.White.copy(alpha = 0.8f),
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 27.dp)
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
                    .background(Fav.badgeBg)
                    .padding(horizontal = 22.dp, vertical = 10.dp),
            )
        }
    }
}

/** Largest size of aspect [a] that fits in [maxW] x [maxH]. */
private fun fit(maxW: Dp, maxH: Dp, a: Float): Pair<Dp, Dp> {
    if (!a.isFinite() || a <= 0f || maxH.value <= 0f) return maxW to maxH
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
                FavImage(c.thumb, w, h, Modifier.size(w, h), contentScale = ContentScale.Fit, alignment = Alignment.Center)
            }
        }
    }
}

/**
 * A blur that also works on Android 11 (Modifier.blur needs 12+): the thumbnail is decoded tiny and scaled up
 * with bilinear filtering, then darkened by [dim]. Also used behind the watch home header.
 */
@Composable
internal fun BlurredBackdrop(ref: String, dim: Float = 0.62f) {
    if (ref.isEmpty() || !com.favlib.tv.diag.Perf.backdrops) return
    val revision = LocalPhotoEpoch.current
    val model: Any? = remember(ref, revision) { runCatching { Graph.photos.model(ref) }.getOrNull() }
    val ctx = LocalContext.current
    if (model != null) {
        val req = remember(model) { ImageRequest.Builder(ctx).data(model).size(40, 24).build() }
        AsyncImage(model = req, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
    }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = dim)))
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
            // LRM keeps "@" on the left of a Latin handle; Fmt.meta keeps «3 من 5» in Arabic order.
            val meta = com.favlib.tv.ui.components.Fmt.meta(
                src,
                c.handle.ifEmpty { "" }.let { if (it.isEmpty()) "" else "\u200E" + (if (it.startsWith("@")) it else "@$it") + "\u200E" },
                "${controller.index + 1} من ${controller.feed.size}",
            )
            Text(names.ifEmpty { c.title.ifEmpty { src } }, style = FavType.pageTitle, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (names.isNotEmpty() && c.title.isNotEmpty()) Text(c.title, style = FavType.lead, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(meta, style = FavType.meta, color = Color.White.copy(alpha = 0.72f), maxLines = 1)
            Spacer(Modifier.height(8.dp))
            val len = controller.durationMs
            val frac = if (len > 0) (controller.positionMs.toFloat() / len.toFloat()).coerceIn(0f, 1f) else 0f
            Box(Modifier.width(360.dp).height(4.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(2.dp))) {
                Box(Modifier.fillMaxHeight().fillMaxWidth(frac).background(Fav.gold, RoundedCornerShape(2.dp)))
            }
        }
    }
}

/**
 * Four big buttons (play / pause, like, save, «افتح العمل») and «المزيد»; the rest (watch list, performers,
 * sound, autoplay) sits in the «المزيد» menu that opens beside the column.
 */
@Composable
private fun SidePanel(
    controller: ClipsController,
    mark: ClipMark?,
    work: Work?,
    people: List<Performer>,
    labels: Boolean,
    moreOpen: Boolean,
    onMore: () -> Unit,
    moreFocus: FocusRequester,
    playFocus: FocusRequester,
    onPlay: () -> Unit,
    onLike: () -> Unit,
    onSave: () -> Unit,
    onQueue: (Work) -> Unit,
    onWork: (String) -> Unit,
    onPerformer: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier.padding(end = 34.dp, start = 12.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        if (moreOpen) MoreMenu(controller, work, people, onQueue, onPerformer)
        Column(
            verticalArrangement = Arrangement.spacedBy(12.dp),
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
            PanelButton(Icons.Filled.Bedtime, "تعتيم", { val was = !controller.userPaused; if (was) controller.togglePause(); com.favlib.tv.player.Blackout.show { if (was) controller.togglePause() } }, labels)
            if (work != null) PanelButton(Icons.Filled.Movie, "افتح العمل", { onWork(work.key) }, labels)
            PanelButton(Icons.Filled.MoreHoriz, "المزيد", onMore, labels, Modifier.focusRequester(moreFocus))
        }
    }
}

/** «المزيد»: labelled rows; the first takes focus when it opens, Back closes it. */
@Composable
private fun MoreMenu(
    controller: ClipsController,
    work: Work?,
    people: List<Performer>,
    onQueue: (Work) -> Unit,
    onPerformer: (String) -> Unit,
) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { withFrameNanos { }; first.tryFocus() }
    androidx.compose.runtime.CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) { Column(
        Modifier
            .width(290.dp)
            .background(Fav.surface.copy(alpha = 0.96f), RoundedCornerShape(20.dp))
            .padding(10.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        val wide = Modifier.fillMaxWidth()
        FavButton(
            if (controller.muted) "شغّل الصوت" else "اكتم الصوت", { controller.toggleMute() },
            wide.focusRequester(first),
            icon = if (controller.muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
        )
        FavButton(
            "تشغيل متواصل", { controller.toggleAutoplay() }, wide,
            icon = if (controller.autoplay) Icons.AutoMirrored.Filled.PlaylistPlay else Icons.Filled.RepeatOne,
            sub = if (controller.autoplay) "شغّال" else "طافي، يعيد المقطع",
        )
        if (work != null) {
            FavButton(
                com.favlib.tv.ui.menus.Say.queue(work.q), { onQueue(work) }, wide,
                icon = if (work.q) Icons.AutoMirrored.Filled.PlaylistAddCheck else Icons.AutoMirrored.Filled.PlaylistAdd,
            )
        }
        for (p in people) {
            FavButton(p.name.ifEmpty { "ملفها" }, { onPerformer(p.id) }, wide, icon = Icons.Filled.Person)
        }
    } }
}

/** Round 56 dp button; its label shows toward the centre of the screen while the panel has focus. */
@Composable
private fun PanelButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    showLabel: Boolean,
    modifier: Modifier = Modifier,
    tint: Color? = null,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (showLabel) {
            Text(
                label, style = MaterialTheme.typography.labelLarge, color = Color.White, maxLines = 1,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(8.dp))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
            Spacer(Modifier.width(10.dp))
        }
        Surface(
            onClick = onClick,
            modifier = modifier.size(56.dp),
            shape = ClickableSurfaceDefaults.shape(CircleShape),
            colors = ClickableSurfaceDefaults.colors(
                containerColor = Color.Black.copy(alpha = 0.5f),
                contentColor = Color.White,
                focusedContainerColor = Fav.focus,
                focusedContentColor = Fav.onFocus,
                pressedContainerColor = Fav.focus,
                pressedContentColor = Fav.onFocus,
            ),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.1f),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = label, tint = tint ?: LocalContentColor.current, modifier = Modifier.size(28.dp))
            }
        }
    }
}

/** Shows the key hints only in the first two app runs that open «المقاطع» (counter in prefs). */
private object ClipHints {
    private var decided: Boolean? = null

    fun thisRun(ctx: Context): Boolean {
        decided?.let { return it }
        val sp = ctx.applicationContext.getSharedPreferences("clips_ui", Context.MODE_PRIVATE)
        val n = sp.getInt("hint_sessions", 0)
        val show = n < 2
        if (show) sp.edit().putInt("hint_sessions", n + 1).apply()
        decided = show
        return show
    }
}

@Composable
private fun EmptyClips(
    tab: Int,
    controller: ClipsController,
    nav: AppNav,
    onAll: () -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier,
) {
    val action = remember { FocusRequester() }
    LaunchedEffect(tab, controller.allFailed, controller.feed.isEmpty()) { withFrameNanos { }; action.tryFocus() }
    when {
        controller.allFailed -> Column(modifier.padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Filled.ErrorOutline, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(44.dp))
            Spacer(Modifier.height(12.dp))
            Text("ما اشتغل ولا مقطع", style = MaterialTheme.typography.titleLarge, color = Fav.text, textAlign = TextAlign.Center)
            Spacer(Modifier.height(6.dp))
            Text(
                "يمكن الشبكة فيها شي أو المصادر ما ترد الحين.",
                style = MaterialTheme.typography.bodyMedium, color = Fav.muted, textAlign = TextAlign.Center,
                modifier = Modifier.width(420.dp),
            )
            Spacer(Modifier.height(18.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                FavButton("جرّب مرة ثانية", onRetry, Modifier.focusRequester(action), icon = Icons.Filled.Refresh, primary = true)
                FavButton("ارجع", { nav.back() }, icon = Icons.AutoMirrored.Filled.ArrowBack)
            }
        }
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
