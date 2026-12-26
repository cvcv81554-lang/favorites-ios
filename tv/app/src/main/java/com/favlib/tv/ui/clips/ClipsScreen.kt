@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import android.content.Context
import android.view.TextureView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateDpAsState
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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Slideshow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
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
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import com.favlib.tv.clips.ClipDeck
import com.favlib.tv.clips.ClipExtras
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipFocus
import com.favlib.tv.clips.ClipMix
import com.favlib.tv.clips.ClipPrefs
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipTab
import com.favlib.tv.clips.ClipTaste
import com.favlib.tv.clips.ClipText
import com.favlib.tv.clips.ClipWall
import com.favlib.tv.clips.Clips
import com.favlib.tv.clips.FeedInput
import com.favlib.tv.clips.FullWork
import com.favlib.tv.clips.OneTaste
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.player.Blackout
import com.favlib.tv.player.SleepTimer
import com.favlib.tv.player.SleptCard
import com.favlib.tv.player.StartAt
import com.favlib.tv.player.StillWatching
import com.favlib.tv.sites.PicHash
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SiteTags
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.LocalPhotoEpoch
import com.favlib.tv.ui.components.enterAt
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.menus.Say
import com.favlib.tv.ui.menus.entryOf
import com.favlib.tv.ui.openClipLine
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.watch.SmartPlayDialogs
import com.favlib.tv.ui.watch.rememberSmartPlay
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.LocalDate
import java.time.LocalDateTime
import android.view.KeyEvent as AndroidKeyEvent

// «المقاطع» for the remote: one feed, a switch over it (الكل، الحسابات، لمحات، مفضلاتي، المحفوظة).
// Upright clips stand three beside each other: ◀ ▶ move between them (and on to the next three), ▲ ▼ go a row on or back.
// A wide clip fills the screen: ▲ ▼ last / next, ◀ ▶ five seconds. OK = pause with the panel, held OK = like, Back = leave.

/** Comes back to the same clip when the viewer returns within this time (Back from a work page). */
private const val RESUME_MS = 15 * 60_000L

/** width / height to assume before the video reports its size. */
internal fun defaultAspect(c: Clip): Float = when {
    c.w > 0 && c.h > 0 -> c.w.toFloat() / c.h.toFloat()
    ClipWall.tall(c) -> 9f / 16f
    else -> 16f / 9f
}

/** The accounts of the phone and the clips of his cloud. */
@Composable
internal fun rememberPhoneClips(): List<Clip> {
    val ctx = LocalContext.current
    val synced by remember { Clips.repo(ctx) }.phoneClips.collectAsState()
    val cloud by com.favlib.tv.cloud.Cloud.state.collectAsState()
    return remember(synced, cloud.clips) { if (cloud.clips.isEmpty()) synced else cloud.clips + synced }
}

/** Everything the rules ask for; off the main thread. */
internal fun clipInput(snap: LibrarySnapshot, phone: List<Clip>, marks: Map<String, ClipMark>, tab: Int = ClipTab.ALL, focus: ClipFocus? = null, limit: Int = 300) = FeedInput(
    performers = snap.performers, works = snap.works, phone = phone, marks = marks, tab = tab, failed = ClipSession.failed, seed = ClipSession.seed, limit = limit,
    focus = focus, ignored = SiteMarks.state.value.ignored.filter { it.startsWith("p:") }.mapTo(HashSet()) { it.drop(2) }, signs = ClipTaste.signs(), rated = OneTaste.works(snap.works), pics = PicHash::get,
)

@Composable
fun ClipsScreen(startId: String?, nav: AppNav, lineId: Int = 0, startTab: Int = -1) {
    val ctx = LocalContext.current
    val line = remember(lineId) { ClipSession.strip(lineId) }
    var tab by rememberSaveable {
        // after the TV killed the app: the place saved on the last exit / background
        if (ClipSession.resume == null) ClipSession.resume = runCatching { ClipPrefs(ctx).loadResume() }.getOrNull()
        val r = ClipSession.resume
        mutableIntStateOf(when {
            startTab >= 0 -> startTab
            startId == null && r != null && System.currentTimeMillis() - r.at < RESUME_MS -> r.tab
            else -> ClipTab.ALL
        })
    }
    /** The tabs take the focus of a page he came to through them. */
    var fromTabs by remember { mutableStateOf(false) }
    val digest = if (line == null) rememberDigest() else null
    fun pick(t: Int) {
        if (t == ClipTab.WEEK) digest?.let { d -> ClipPrefs(ctx).week = d.week; nav.openClipLine(ClipSession.Strip(d.clips, ClipTab.label(ClipTab.WEEK), handsFree = true)) }
        else { fromTabs = true; tab = t }
    }
    if (line != null) { ClipsFeedPage(null, nav, ClipTab.ALL, line, null, {}); return }
    val tabs: @Composable (Modifier, FocusRequester) -> Unit = { m, f -> ClipTabs(tab, digest != null, f, m, ::pick) }
    when (tab) {
        ClipTab.LOOKS -> com.favlib.tv.ui.sites.GlimpseScreen(nav, tabs) { pick(ClipTab.ALL) }
        ClipTab.SAVED -> SavedClips(nav, tabs, fromTabs) { pick(ClipTab.ALL) }
        else -> ClipsFeedPage(startId, nav, tab, null, digest, ::pick)
    }
}

/** Under words at the top edge of a picture: dark as far as the words go, then gone. */
internal val TOP_SHADE = Brush.verticalGradient(0f to Color.Black.copy(alpha = 0.86f), 0.52f to Color.Black.copy(alpha = 0.78f), 1f to Color.Transparent)

/** The switch over the clips. */
@Composable
private fun ClipTabs(tab: Int, week: Boolean, focus: FocusRequester, modifier: Modifier, pick: (Int) -> Unit) {
    Row(modifier.enterAt(focus), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        for (t in ClipTab.order + (if (week) listOf(ClipTab.WEEK) else emptyList()))
            FavChip(ClipTab.label(t), t == tab, { pick(t) }, if (t == tab) Modifier.focusRequester(focus) else Modifier, tab = true)
    }
}

/** This week's digest, on its two days only. */
@Composable
internal fun rememberDigest(): ClipDeck.Digest? {
    val ctx = LocalContext.current
    val snap by rememberSnapshot()
    val phone = rememberPhoneClips()
    val repo = remember { Clips.repo(ctx) }
    // the marks of the moment: the digest doesn't shrink while he watches it
    val d by produceState<ClipDeck.Digest?>(null, snap.rev, phone) {
        value = withContext(Dispatchers.Default) { ClipDeck.digest(clipInput(snap, phone, repo.marks.value), com.favlib.tv.data.DemoLaunch.day ?: LocalDateTime.now()) }
    }
    return d
}

private class Built(val list: List<Clip>, val start: Int, val posMs: Long, val copies: Map<String, List<Clip>>)

/** The feed of a tab, or a [line] that was made elsewhere. */
@Composable
private fun ClipsFeedPage(startId: String?, nav: AppNav, tab: Int, line: ClipSession.Strip?, digest: ClipDeck.Digest?, pick: (Int) -> Unit) {
    val ctx = LocalContext.current
    val repo = remember { Clips.repo(ctx) }
    val prefs = remember { ClipPrefs(ctx) }
    val controller = remember { ClipsController(ctx, repo, prefs) }
    val snap by rememberSnapshot()
    val phone = rememberPhoneClips()
    val marks by repo.marks.collectAsState()
    val byId = remember(snap) { snap.performers.associateBy { it.id } }
    val scope = rememberCoroutineScope()
    var builtTab by remember { mutableIntStateOf(-1) }
    var ready by remember { mutableStateOf(false) }
    var copies by remember { mutableStateOf<Map<String, List<Clip>>>(emptyMap()) }

    fun keepPlace() {
        val f = controller.feed
        if (f.isEmpty() || controller.allFailed) return
        if (line != null) { ClipSession.leaveStrip(line.id, ClipSession.StripAt(f, controller.index, controller.position())); return }
        val r = ClipSession.Resume(controller.tab, f.map { it.id }, controller.index, controller.position(), System.currentTimeMillis(), f)
        ClipSession.resume = r
        runCatching { prefs.saveResume(r) }
    }

    DisposableEffect(controller) {
        controller.onLeft = { c, frac, secs ->
            // passing over a clip on the way to its neighbour says nothing about it; looks and moments have their own memory
            if (secs >= 1.5 && c.src != ClipFeed.GLIMPSE && c.src != ClipFeed.MOMENT) ClipTaste.seen(c.who, frac, secs)
        }
        SleepTimer.opened()
        StillWatching.opened()
        onDispose {
            StillWatching.cancel()
            keepPlace()
            controller.close()
        }
    }

    // Release the players in the background; come back at the same place.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, controller) {
        val obs = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_STOP -> { StillWatching.cancel(); keepPlace(); controller.onBackground() }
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
        val extra = if (first && line == null) ClipSession.takeExtra(startId) else null
        val sent = if (first && extra != null) ClipSession.takeLine(extra.id) else null
        val resume = ClipSession.resume
        val built = withContext(Dispatchers.Default) {
            val today = LocalDate.now()
            val input = clipInput(snap, phone, repo.marks.value, tab, line?.focus)
            val known = snap.performers.associateBy { it.id }
            if (line != null) {
                // the gate of the feed for every clip of it, wherever the line came from
                val back = ClipSession.stripAt(line.id)
                val l = (back?.clips ?: line.clips).filter { ClipFeed.allowed(it, known, today) }.distinctBy { it.id }
                if (back != null) return@withContext Built(l, back.index, back.posMs, emptyMap())
                return@withContext Built(ClipWall.arrange(if (l.isEmpty() && line.focus != null) ClipFeed.build(input) else l), 0, line.startMs, emptyMap())
            }
            var list = ClipWall.arrange(ClipFeed.build(input))
            var start = 0
            var pos = 0L
            if (first && startId == null && extra == null && resume != null && resume.tab == tab && System.currentTimeMillis() - resume.at < RESUME_MS) {
                val new = list.associateBy { it.id }
                val kept = if (resume.clips.isNotEmpty()) resume.clips.filter { it.id !in input.failed && ClipFeed.fine(it, known, today) } else resume.ids.mapNotNull { new[it] }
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
            Built(list, start, pos, ClipFeed.copies(input))
        }
        copies = built.copies
        controller.setFeed(built.list, tab, built.start, built.posMs, byItself = line?.handsFree == true)
        builtTab = tab
        ready = true
    }

    // Once it plays: the same clip from several accounts once, looks at site videos and his moments between the clips. Never
    // in the place of something he has seen, never waited for.
    LaunchedEffect(controller, tab) {
        if (line != null) return@LaunchedEffect
        snapshotFlow { controller.firstFrame && builtTab == tab }.first { it }
        delay(1_500)
        if (com.favlib.tv.diag.Perf.prepare) {
            val next = controller.feed.drop(controller.met + 1).filter { it.thumb.startsWith("https://") && ClipDeck.lane(it) == com.favlib.tv.clips.ClipLane.ACCOUNTS }.take(60)
            if (withContext(Dispatchers.IO) { PicHash.fill(next.map { it.thumb }) }) {
                val once = withContext(Dispatchers.Default) { ClipDeck.once(controller.feed) }
                if (once.copies.isNotEmpty()) { copies = copies + once.copies; controller.drop(once.copies.values.flatten().mapTo(HashSet()) { it.id }) }
            }
        }
        if (tab != ClipTab.ALL || !com.favlib.tv.diag.Perf.prepare) return@LaunchedEffect
        val extras = ClipExtras(prefs)
        launch {
            repeat(3) { n ->
                if (n > 0) snapshotFlow { controller.feed.drop(controller.index).none { it.src == ClipFeed.GLIMPSE } }.first { it }
                controller.mixIn(extras.looks(controller.feed.mapNotNullTo(HashSet()) { it.page.ifEmpty { null } }))
            }
        }
        var gone = 0
        var wait = ClipMix.FIRST_MOMENT
        snapshotFlow { controller.index }.collect {
            gone++
            if (gone < wait) return@collect
            val m = extras.moment()
            if (m != null) { controller.insertNext(m); wait = ClipMix.EVERY_MOMENT; gone = 0 } else wait += ClipMix.EVERY_MOMENT
        }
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
            if (SleepTimer.tick()) { SleepTimer.set(0); controller.sleep("مؤقت النوم") }
            if (controller.playing && StillWatching.due()) {
                controller.togglePause()
                StillWatching.ask(onYes = { controller.resume() }, onNo = { controller.sleep("ما رد أحد") })
            }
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
    var hint by remember { mutableStateOf("") }
    var heartTick by remember { mutableIntStateOf(0) }
    var seekFlash by remember { mutableStateOf("") }
    var seekTick by remember { mutableIntStateOf(0) }
    var okDown by remember { mutableStateOf(false) }
    var okLong by remember { mutableStateOf(false) }
    /** «العمل كامل»: being looked for, or what he may choose from. */
    var looking by remember { mutableStateOf(false) }
    var near by remember { mutableStateOf<List<FullWork.Found>?>(null) }
    var search by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    val smart = rememberSmartPlay(nav)

    // a line says what it is; the digest is offered once a week; the key hints come only in the first sessions
    LaunchedEffect(digest != null) {
        snapshotFlow { controller.feed.isNotEmpty() && !controller.allFailed && controller.firstFrame }.first { it }
        val d = digest
        hint = when {
            line != null -> line.title
            d != null && prefs.week != d.week -> { prefs.week = d.week; "خلاصة الأسبوع جاهزة فوق: ${com.favlib.tv.ui.components.Fmt.count(d.clips.size.toLong(), "مقطع", "مقطعين", "مقاطع", "مقطع")}" }
            !showHints -> ""
            controller.solo -> "▲▼ مقطع ثاني    ◀▶ خمس ثواني    OK إيقاف، ومطوّل إعجاب"
            else -> "◀▶ اللي جنبه    ▲▼ اللي بعدهم    OK إيقاف، ومطوّل إعجاب"
        }
        if (hint.isEmpty()) return@LaunchedEffect
        delay(6_000)
        hint = ""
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
    val asking = looking || near != null || smart.busy != null || smart.ask != null
    LaunchedEffect(overlay, hasFeed, asking) {
        if (!overlay && hasFeed && !asking) {
            delay(80)
            if (!overlayNow) rootFocus.tryFocus()
        }
    }
    // While playing only the clip info and its progress show; the side panel and the tabs come with a pause.
    val panelVisible = hasFeed && controller.slept.isEmpty() && (controller.userPaused || overlay)
    LaunchedEffect(panelVisible, controller.current?.id) { if (!panelVisible) moreOpen = false }

    fun like() {
        val c = controller.current ?: return
        if (c.src == ClipFeed.GLIMPSE || c.src == ClipFeed.MOMENT) return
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

    fun open(f: FullWork.Found) {
        near = null
        controller.current?.let { ClipTaste.opened(it.who) }
        when (f) {
            is FullWork.InLibrary -> smart.play(entryOf(f.work))
            is FullWork.OnSite -> { SitePlay.note(listOf(f.hit)); SitePlay.setWho(f.hit.page, f.who); nav.web(f.hit.page, f.hit.title) }
        }
    }

    fun full() {
        val c = controller.current ?: return
        if (looking) return
        if (c.src == ClipFeed.MOMENT) { playFrom(nav, c); return }
        looking = true
        search = scope.launch {
            try {
                val a = FullWork.find(c)
                val sure = a.sure
                if (controller.current?.id != c.id) return@launch   // he has gone on meanwhile
                if (sure != null) open(sure) else if (a.near.isEmpty()) controller.toast = "ما لقيت له عمل كامل" else near = a.near
            } finally { looking = false }
        }
    }

    fun session(f: ClipFocus) = nav.openClipLine(ClipSession.Strip(emptyList(), "جلسة ${f.title}", focus = f, handsFree = true))

    fun back() {
        when {
            looking -> search?.cancel()
            moreOpen -> { moreFocus.tryFocus(); moreOpen = false }
            overlay && hasFeed -> backToVideo()
            else -> nav.back()
        }
    }
    BackHandler { back() }
    var backDown by remember { mutableStateOf(false) }

    val onKey: (KeyEvent) -> Boolean = handler@{ ev ->
        val ne = ev.nativeKeyEvent
        val down = ev.type == KeyEventType.KeyDown
        if (controller.slept.isNotEmpty() && ne.keyCode != AndroidKeyEvent.KEYCODE_BACK) {
            // any button brings it back; its release does nothing more
            if (down && ne.repeatCount == 0) { okDown = false; controller.wake(); controller.resume() }
            return@handler true
        }
        // Compose takes the focus out of the panel on the press of Back, before the handler on its release knows where it was
        if (ne.keyCode == AndroidKeyEvent.KEYCODE_BACK && (backDown || (hasFeed && (overlay || moreOpen || looking)))) {
            if (down && ne.repeatCount == 0) { backDown = true; back() } else if (!down) backDown = false
            return@handler true
        }
        if (overlay || !hasFeed) return@handler false
        val up = ev.type == KeyEventType.KeyUp
        // a held key goes on a few at a time: every step would otherwise load a clip or flush the decoder
        val step = down && ne.repeatCount % 4 == 0
        val beside = !controller.solo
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
            AndroidKeyEvent.KEYCODE_DPAD_UP -> {
                if (down && ne.repeatCount == 0) { if (controller.row.first != controller.row.last && !beside) controller.go(-1) else controller.goRow(-1) }
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_DOWN -> {
                if (down && ne.repeatCount == 0) { if (controller.row.first != controller.row.last && !beside) controller.go(1) else controller.goRow(1) }
                true
            }
            AndroidKeyEvent.KEYCODE_CHANNEL_UP, AndroidKeyEvent.KEYCODE_MEDIA_PREVIOUS -> { if (down && ne.repeatCount == 0) controller.go(-1); true }
            AndroidKeyEvent.KEYCODE_CHANNEL_DOWN, AndroidKeyEvent.KEYCODE_MEDIA_NEXT -> { if (down && ne.repeatCount == 0) controller.go(1); true }
            // the page reads from the right: the next clip stands on the left
            AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> {
                val left = ne.keyCode == AndroidKeyEvent.KEYCODE_DPAD_LEFT
                if (step) {
                    if (beside) controller.go(if (left) 1 else -1)
                    else { controller.seekBy(if (left) -5_000 else 5_000); seekFlash = if (left) "−5 ث" else "+5 ث"; seekTick++ }
                }
                true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_REWIND, AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                val back = ne.keyCode == AndroidKeyEvent.KEYCODE_MEDIA_REWIND
                if (step) { controller.seekBy(if (back) -5_000 else 5_000); seekFlash = if (back) "−5 ث" else "+5 ث"; seekTick++ }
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
    val row = controller.row
    val solo = controller.solo
    // paused, the three make room for the panel
    val shift by animateDpAsState(if (panelVisible) (-44).dp else 0.dp, if (com.favlib.tv.diag.Perf.lift) tween(180) else snapSpec(), label = "shift")

    Box(
        Modifier
            .fillMaxSize()
            .background(if (hasFeed) Color.Black else Fav.bg)
            .onPreviewKeyEvent(onKey)
            .focusRequester(rootFocus)
            .focusable(),
    ) {
        if (hasFeed && clip != null) {
            val page = remember(controller.feed, row, solo, if (solo) clip.id else "") { ClipPageOf(if (solo) listOf(clip) else controller.feed.subList(row.first, row.last + 1).toList(), solo) }
            // Pages slide; the video sits on top and fades in on its first frame.
            AnimatedContent(
                targetState = page,
                contentKey = { it.key },
                transitionSpec = {
                    val d = controller.dir
                    if (!com.favlib.tv.diag.Perf.fades) fadeIn(snapSpec()) togetherWith fadeOut(snapSpec())
                    // skimming: a quick cross-fade, so pages never pile up mid-slide
                    // a clip of the row that turned out to be wide takes the screen: nothing to slide
                    else if (controller.quickNav || initialState.clips.any { it in targetState.clips }) fadeIn(tween(90)) togetherWith fadeOut(tween(90))
                    else (slideInVertically(tween(240)) { h -> h * d } + fadeIn(tween(180))) togetherWith
                        (slideOutVertically(tween(240)) { h -> -h * d } + fadeOut(tween(180)))
                },
                label = "clip",
                modifier = Modifier.fillMaxSize(),
            ) { p ->
                val c = p.clips.first()
                if (p.solo) ClipPage(c, if (c.id == controller.current?.id && controller.aspect > 0f) controller.aspect else defaultAspect(c))
                else ClipWallPage(p.clips, controller.current?.id, byId, shift)
            }

            ClipVideo(controller, clip, if (solo) null else (index(controller, row) to row.last - row.first + 1), shift)

            val place = if (solo) Modifier else Modifier.offset(x = WallSize.x(index(controller, row), row.last - row.first + 1) + shift)
            Box(Modifier.align(Alignment.Center).then(place), contentAlignment = Alignment.Center) {
                if (!solo) ClipFactsIn(clip, controller, byId)
                if (looking || smart.busy != null) Note("أدوّر على العمل كامل…")
                else if (controller.userPaused && controller.slept.isEmpty()) {
                    Box(Modifier.size(84.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape), contentAlignment = Alignment.Center) {
                        Icon(Icons.Filled.Pause, contentDescription = null, tint = Color.White, modifier = Modifier.size(46.dp))
                    }
                } else if (controller.buffering || !controller.firstFrame) ClipSpinner()
                if (heartTick > 0) Icon(Icons.Filled.Favorite, contentDescription = null, tint = Fav.rose, modifier = Modifier.size(120.dp))
                if (seekFlash.isNotEmpty()) Note(seekFlash, Modifier.padding(top = 150.dp))
            }

            if (solo) ClipInfo(clip, controller, byId, Modifier.align(Alignment.BottomStart))

            if (panelVisible) {
                // the tabs and the panel stay readable over bright pictures
                Box(Modifier.align(Alignment.TopCenter).fillMaxWidth().height(130.dp).background(TOP_SHADE))
                val siteMarks by SiteMarks.state.collectAsState()
                val facts = remember(clip.id, snap, copies, marks[clip.id], siteMarks.saved) {
                    val look = clip.src == ClipFeed.GLIMPSE
                    PanelFacts(
                        clip, liked = marks[clip.id]?.like == true, saved = if (look) siteMarks.saved.any { it.page == clip.page } else marks[clip.id]?.save == true,
                        work = clip.workKey?.let { Graph.library.work(it) }, people = clip.who.mapNotNull { byId[it] }.take(2), copies = copies[clip.id].orEmpty(),
                        sessions = if (line?.focus != null) emptyList() else sessionsOf(clip, byId, clip.workKey?.let { Graph.library.work(it) }?.tg.orEmpty()),
                    )
                }
                SidePanel(
                    controller, facts,
                    PanelActions(
                        play = { controller.togglePause(); if (!controller.userPaused) backToVideo() },
                        like = { like() },
                        save = {
                            if (clip.src == ClipFeed.GLIMPSE) SitePlay.hit(clip.page)?.let { SiteMarks.toggleSaved(it, clip.who); controller.toast = if (SiteMarks.isSaved(it.page)) "انحفظ في «للمشاهدة»" else "شلته من «للمشاهدة»" }
                            else controller.toast = if (controller.toggleSave()) "انحفظ في «المحفوظة»" else "شلته من المحفوظة"
                        },
                        dark = { val was = !controller.userPaused; if (was) controller.togglePause(); Blackout.show { if (was) controller.togglePause() } },
                        full = { full() },
                        session = { session(it) },
                        copy = { c ->
                            val rest = copies[clip.id].orEmpty().drop(1) + clip
                            copies = copies - clip.id + (c.id to rest)
                            controller.swap(c)
                            backToVideo()
                        },
                        queue = { w ->
                            Graph.library.setWorkQueued(w.key, !w.q)
                            controller.toast = if (!w.q) "انضاف لقائمة المشاهدة" else "انشال من قائمة المشاهدة"
                        },
                        page = { k -> nav.work(k) },
                        performer = { id -> nav.performer(id) },
                        sleep = { controller.toast = SleepTimer.set(when { SleepTimer.mode != 1 -> 15; SleepTimer.minutes < 30 -> 30; SleepTimer.minutes < 60 -> 60; else -> 0 }) },
                    ),
                    labels = panelHas && !moreOpen, moreOpen = moreOpen, onMore = { moreOpen = !moreOpen }, moreFocus = moreFocus, playFocus = playFocus,
                    modifier = Modifier.align(Alignment.CenterEnd).onFocusChanged { panelHas = it.hasFocus },
                )
            }
        }

        // Tabs: with the panel, and always when a tab is empty or every clip failed (never a dead end).
        if (line == null && (panelVisible || (ready && !hasFeed && !(tab == ClipTab.ALL && controller.feed.isEmpty())))) {
            ClipTabs(tab, digest != null, tabFocus, Modifier.align(Alignment.TopCenter).padding(top = 27.dp).onFocusChanged { tabsHas = it.hasFocus }) { t ->
                // on an empty / failed screen, OK on the current tab keeps focus on the page
                if (t != tab || hasFeed) rootFocus.tryFocus()
                if (t != tab) { if (t != ClipTab.WEEK) builtTab = -2; pick(t) }
            }
        } else if (line != null && panelVisible && line.title.isNotEmpty()) {
            Text(line.title, style = FavType.section, color = Color.White, maxLines = 1, modifier = Modifier.align(Alignment.TopCenter).padding(top = 27.dp))
        }

        if (ready && !hasFeed && !retrying) {
            EmptyClips(
                tab, line, controller, nav,
                onAll = { if (line != null) nav.back() else { builtTab = -2; pick(ClipTab.ALL) } },
                onRetry = { retrying = true; controller.retryAll() },
                modifier = Modifier.align(Alignment.Center),
            )
        }
        if (!ready || (retrying && !hasFeed)) Box(Modifier.align(Alignment.Center)) { ClipSpinner() }

        if (hint.isNotEmpty() && hasFeed && !overlay && !controller.userPaused) Text(
            hint, style = FavType.meta, color = Color.White,
            modifier = Modifier.align(Alignment.TopCenter).padding(top = 27.dp).background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(50)).padding(horizontal = 16.dp, vertical = 5.dp),
        )

        if (controller.toast.isNotEmpty()) Text(
            controller.toast, style = MaterialTheme.typography.titleSmall, color = Color.White,
            modifier = Modifier.align(Alignment.TopCenter).padding(top = 80.dp).clip(RoundedCornerShape(50)).background(Fav.badgeBg).padding(horizontal = 22.dp, vertical = 10.dp),
        )
        if (controller.slept.isNotEmpty()) SleptCard(controller.slept)
    }
    near?.let { l -> NearDialog(l, byId, onPick = { open(it) }) { near = null; panelAsk++ } }
    SmartPlayDialogs(smart) { false }
}

private fun index(c: ClipsController, row: IntRange): Int = (c.index - row.first).coerceAtLeast(0)

/** The whole video of a moment, from that moment. */
private fun playFrom(nav: AppNav, c: Clip) {
    val at = c.from
    val page = SitePlay.pageOf(c.page)
    val item = com.favlib.tv.data.Moments.all.value[c.page]?.i
    if (page != null) { StartAt.ask(page, at); SitePlay.setWho(page, c.who); nav.web(page, c.title) }
    else if (item != null) {
        if (item.metas.isNotEmpty() || com.favlib.tv.watch.WatchCache.get(item.key) == null) com.favlib.tv.watch.WatchCache.put(item)
        nav.play(com.favlib.tv.player.PlayRequest(item.key, startAt = at))
    }
}

/** «جلسة» of her, and of what the clip is about. */
internal fun sessionsOf(c: Clip, byId: Map<String, Performer>, tags: List<String>): List<ClipFocus> {
    val names = ClipDeck.names(c.who, byId)
    return c.who.mapNotNull { byId[it] }.filter { it.name.isNotEmpty() }.take(2).map { ClipFocus("pf", it.id, it.name) } +
        ClipText.known(ClipDeck.facts(c, pics = { null }).copy(tags = tags), names).take(1).map { ClipFocus("tg", it, SiteTags.title(it)) }
}

/** The one video surface: over the whole screen, or over the current clip of a row ([at] = its place and how many stand there). */
@Composable
private fun ClipVideo(controller: ClipsController, clip: Clip, at: Pair<Int, Int>?, shift: Dp) {
    val fade by animateFloatAsState(
        targetValue = if (controller.firstFrame) 1f else 0f,
        animationSpec = if (controller.firstFrame && com.favlib.tv.diag.Perf.fades) tween<Float>(200) else snapSpec<Float>(),
        label = "video",
    )
    // gone in the same frame the clip changes: the last picture never shows in the new place
    val shown = if (controller.firstFrame) fade else 0f
    val aspect = if (controller.aspect > 0f) controller.aspect else defaultAspect(clip)
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val room = if (at == null) maxWidth to maxHeight else WallSize.w to WallSize.h
        // nearly the shape of its place: fills it, else whole on black
        val near = at != null && aspect in 0.5f..0.64f
        val (vw, vh) = if (near) (if (aspect > room.first / room.second) room.second * aspect to room.second else room.first to room.first / aspect) else fit(room.first, room.second, aspect)
        val m = if (at == null) Modifier.fillMaxSize() else Modifier.offset(x = WallSize.x(at.first, at.second) + shift).size(WallSize.w, WallSize.h).clip(com.favlib.tv.ui.theme.Radius.card)
        Box(m.graphicsLayer { alpha = shown }.then(if (at == null) Modifier else Modifier.background(Color.Black)), contentAlignment = Alignment.Center) {
            AndroidView(
                factory = { c ->
                    TextureView(c).apply {
                        isFocusable = false
                        isFocusableInTouchMode = false
                        controller.attach(this)
                    }
                },
                // the screen stays on while something plays (no shared window flag); paused or asleep the TV may do as it likes
                update = { it.keepScreenOn = !controller.userPaused },
                onRelease = { v -> controller.detach(v) },
                modifier = Modifier.requiredSize(vw, vh),
            )
        }
    }
}

@Composable
private fun Note(text: String, modifier: Modifier = Modifier) = Text(
    text, style = MaterialTheme.typography.titleMedium, color = Color.White, maxLines = 1,
    modifier = modifier.background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(50)).padding(horizontal = 18.dp, vertical = 6.dp),
)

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

/** «X  @name  3 من 40» */
private fun factsLine(c: Clip, controller: ClipsController, narrow: Boolean = false): String {
    val hit = if (c.src == ClipFeed.GLIMPSE) SitePlay.hit(c.page) else null
    return com.favlib.tv.ui.components.Fmt.meta(
        // the width of one of three: the account says enough about where it is from
        if (narrow && c.handle.isNotEmpty()) "" else ClipFeed.sourceLabel(c.src),
        // LRM keeps "@" on the left of a Latin handle; Fmt.meta keeps «3 من 5» in Arabic order.
        if (hit != null) ClipDeck.lookFacts(hit) else if (c.handle.isEmpty()) "" else "\u200E" + (if (c.handle.startsWith("@")) c.handle else "@" + c.handle) + "\u200E",
        "${controller.index + 1} من ${controller.feed.size}",
    )
}

private fun progress(controller: ClipsController): Float = controller.durationMs.let { if (it > 0) controller.positionMs.toFloat() / it else 0f }

@Composable
private fun ClipFactsIn(c: Clip, controller: ClipsController, byId: Map<String, Performer>) =
    WallInfo(namesOf(c, byId, 2), c.title, factsLine(c, controller, narrow = true), progress(controller))

/** Title, performers, source and a slim progress line, small at the bottom. */
@Composable
private fun ClipInfo(c: Clip, controller: ClipsController, byId: Map<String, Performer>, modifier: Modifier) {
    val names = remember(c.id, byId) { namesOf(c, byId) }
    Box(
        modifier.fillMaxWidth().height(170.dp)
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.78f)))),
    ) {
        Column(Modifier.align(Alignment.BottomStart).padding(start = 48.dp, end = 120.dp, bottom = 27.dp).widthIn(max = 560.dp)) {
            Text(names.ifEmpty { c.title.ifEmpty { ClipFeed.sourceLabel(c.src) } }, style = FavType.pageTitle, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (names.isNotEmpty() && c.title.isNotEmpty()) Text(c.title, style = FavType.lead, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(factsLine(c, controller), style = FavType.meta, color = Color.White.copy(alpha = 0.72f), maxLines = 1)
            ClipProgress(progress(controller), Modifier.padding(top = 8.dp).width(360.dp))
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
    line: ClipSession.Strip?,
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
        line != null -> EmptyState(
            Icons.Filled.Slideshow, if (line.focus != null) "ما فيه مقاطع لهالجلسة" else "ما عاد فيه هالمقاطع",
            if (line.focus != null) "تكثر مع كل مزامنة من جوالك." else "افتحها من جديد من مكانها.",
            modifier, actionLabel = "رجوع", onAction = onAll, actionFocus = action,
        )
        tab == ClipTab.ALL -> EmptyState(
            Icons.Filled.Slideshow, "ما فيه مقاطع للحين",
            "المقاطع تجي من إعلانات الأعمال اللي لها معاينة في مكتبتك، ومن حساباتك اللي في الجوال بعد المزامنة. " +
                "افتح التطبيق في جوالك وخلّه يزامن مع التلفزيون.",
            modifier, actionLabel = "الإعدادات", onAction = { nav.settings() }, actionFocus = action,
        )
        else -> EmptyState(
            Icons.Filled.Slideshow,
            if (tab == ClipTab.FAVS) "ما فيه مقاطع لمفضلاتك" else "ما فيه مقاطع من الحسابات",
            if (tab == ClipTab.FAVS) "أضف ممثلات للمفضلة، أو استنى المزامنة الجاية." else "مقاطع الحسابات توصل من جوالك بعد ما تسجّل دخولك فيها هناك وتزامن.",
            modifier, actionLabel = "اعرض الكل", onAction = onAll, actionFocus = action,
        )
    }
}
