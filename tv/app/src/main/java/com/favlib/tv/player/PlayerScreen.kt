package com.favlib.tv.player

import com.favlib.tv.ui.theme.FavType
import android.os.SystemClock
import android.view.KeyEvent as AndroidKeyEvent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Speed
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.produceState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.util.UnstableApi
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.Spinner
import com.favlib.tv.ui.watch.fmtTime
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.favlib.tv.ui.channelPlay
import com.favlib.tv.ui.instead
import com.favlib.tv.ui.upNext

// The TV player: Media3 ExoPlayer under a remote-first overlay.
// OK = pause/play + info · Left/Right = −10/+10 s on a scrub bar (hold = 30 s, then 60 s steps) ·
// Up = panel (audio, subtitles, speed, sound, picture, sleep timer, links, info) · Down = info, again = black screen (holding OK too) · Back = hide, then exit (saved).

private fun nowMs() = SystemClock.uptimeMillis()

/** Scrub step for a held key: 10 s, then 30 s, then 60 s. */
private fun scrubStep(repeat: Int): Long = when {
    repeat < 6 -> 10_000L
    repeat < 16 -> 30_000L
    else -> 60_000L
}

@OptIn(ExperimentalTvMaterial3Api::class)
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(request: PlayRequest, nav: AppNav) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val session = remember(request) { PlayerSession(ctx.applicationContext, scope, request) }
    LaunchedEffect(session) {
        com.favlib.tv.data.RemoteBus.controls.collect { command ->
            if (command.kind == "seekCurrent") { StillWatching.touched(); session.seekTo((command.startAt * 1000).toLong()) }
            else if (command.kind == "blackoutCurrent") {
                val was = session.player.playWhenReady
                session.applyPlaybackCommand(false)
                Blackout.show { if (was) session.applyPlaybackCommand(true) }
            }
            else session.remotePlayback(command.workKey, command.kind == "resumeCurrent")
        }
    }
    DisposableEffect(session) {
        session.start()
        onDispose { session.close() }
    }
    val watch = rememberPlayWatch(session.player)
    val item = session.item ?: com.favlib.tv.data.WatchItem(request.itemKey)
    val tools = rememberPlayTools(item, { session.player.currentPosition }, { session.durationMs }, { session.spent() }) { session.seekTo(it) }
    LaunchedEffect(watch, item.key, item.studio) { watch.tune(item.key, Zoom.studio(item.studio)) }
    val queue = com.favlib.tv.ui.screens.rememberLine(com.favlib.tv.data.PlayQueue)
    // his list goes before the channel, and the channel goes on after it
    val queued = remember(queue, item.key) { QueueRun.next(item.key, item.workKey) }
    val onChannel = QueueRun.onChannel(item.key)
    session.hold = (onChannel && queued == null) || tools.loop != PartLoop()
    // the next video of the channel: this player is let go first (one decoder at a time)
    var leaving by remember { mutableStateOf(false) }
    fun channelGo(auto: Boolean) {
        if (leaving) return
        leaving = true
        scope.launch {
            session.close()
            val n = Channel.next()
            if (auto) { StillWatching.next(); SoftStart.next() }
            if (n != null) nav.channelPlay(n) else {
                android.widget.Toast.makeText(ctx.applicationContext, "خلص اللي عند قناتك الحين", android.widget.Toast.LENGTH_SHORT).show()
                nav.back()
            }
        }
    }
    fun hop(n: com.favlib.tv.data.WatchItem, fromList: Boolean) {
        if (leaving) return
        leaving = true
        val was = item.key
        scope.launch { session.save(); session.close(); nav.upNext(n, was, fromList) }
    }
    session.hop = ::hop
    session.goOn = { if (onChannel) { val n = QueueRun.next(item.key, item.workKey); if (n != null) hop(n, true) else channelGo(auto = true); true } else false }
    LaunchedEffect(session.isPlaying, onChannel) { if (session.isPlaying && onChannel) Channel.started(item.key) }
    LaunchedEffect(session.phase, onChannel) {
        if (session.phase !in setOf(Phase.Failed, Phase.RdWaiting, Phase.Missing)) return@LaunchedEffect
        if (QueueRun.playing(item.key)) {
            // from «التالي»: he is told, and the next one goes on
            QueueRun.bad(item.key)
            val later = session.phase == Phase.RdWaiting
            val n = QueueRun.next(item.key, item.workKey)
            if (!later) { com.favlib.tv.data.PlayQueue.started(item.key, item.workKey); QueueRun.took(item.key) } else if (n != null) com.favlib.tv.data.PlayQueue.add(item)
            if (n != null || onChannel) android.widget.Toast.makeText(ctx.applicationContext,
                "«${item.title}» " + if (later) "ينزّل على الديبريد، خليته آخر القائمة" else "ما اشتغل، شلته من التالي", android.widget.Toast.LENGTH_LONG).show()
            if (n != null) hop(n, true) else if (onChannel) channelGo(auto = true)
        } else if (onChannel && Channel.failed()) channelGo(auto = true)
    }

    // The screen stays on through the video view's own keepScreenOn (see the PlayerView below), so it never
    // fights the clips screen over a shared window flag; off once the sleep timer stopped playback.
    val slept = session.slept

    // pause + save when the app leaves the screen; nothing plays, polls or retries until it is back
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner, session) {
        val obs = LifecycleEventObserver { _, e ->
            when (e) {
                Lifecycle.Event.ON_STOP -> session.onBackground()
                Lifecycle.Event.ON_START -> session.onForeground()
                else -> { }
            }
        }
        lifecycleOwner.lifecycle.addObserver(obs)
        onDispose { lifecycleOwner.lifecycle.removeObserver(obs) }
    }

    var controls by remember { mutableStateOf(false) }
    var panel by remember { mutableStateOf(false) }
    var lastInput by remember { mutableLongStateOf(0L) }
    /** Pending scrub target (ms), -1 = none. Committed 700 ms after the last press, or on OK. */
    var scrubTarget by remember { mutableLongStateOf(-1L) }
    var scrubTick by remember { mutableIntStateOf(0) }
    var swallowUp by remember { mutableIntStateOf(-1) }
    val rootFocus = remember { FocusRequester() }
    val phase = session.phase
    val upNext = session.upNext && phase == Phase.Playing
    val (pauseUp, closePause) = rememberPauseUp(watch.paused && phase == Phase.Playing, panel || upNext || session.slept || session.finished || leaving || scrubTarget >= 0, lastInput)
    val lib by com.favlib.tv.data.Graph.library.snapshot.collectAsState()
    val about by produceState<PauseInfo?>(null, pauseUp, item.key, lib) {
        value = if (!pauseUp) null else withContext(Dispatchers.Default) {
            val today = java.time.LocalDate.now()
            val w = item.workKey?.let { k -> lib.works.firstOrNull { it.key == k } }
            PauseInfo(item.title, listOf(w?.let { com.favlib.tv.ui.components.Fmt.workDate(it) } ?: com.favlib.tv.ui.components.Fmt.date(item.date), item.studio).filter { it.isNotBlank() }.joinToString(" · "),
                item.poster, PauseRules.people(item.performerIds, lib, today),
                PauseRules.works(item.performerIds, item.workKey, lib, today).map { o ->
                    PauseMore(o.key, o.p, o.t, listOf(o.s, com.favlib.tv.ui.components.Fmt.shortDate(o)).filter { it.isNotBlank() }) { session.save(); nav.instead { work(o.key) } }
                })
        }
    }

    fun exit() {
        session.save()
        nav.back()
    }

    fun commitScrub() {
        val t = scrubTarget
        if (t >= 0) {
            session.seekTo(t)
            scrubTarget = -1L
        }
    }

    // controls hide after 4 s while playing (they stay while paused or scrubbing)
    LaunchedEffect(controls, panel, lastInput, session.isPlaying, scrubTarget) {
        if (controls && !panel && session.isPlaying && scrubTarget < 0) {
            delay(4_000)
            controls = false
        }
    }
    LaunchedEffect(scrubTarget, scrubTick) {
        if (scrubTarget >= 0) {
            delay(700)
            commitScrub()
        }
    }
    LaunchedEffect(session.toast) {
        if (session.toast.isNotEmpty()) {
            delay(2_600)
            session.clearToast()
        }
    }
    LaunchedEffect(phase) {
        if (phase != Phase.Playing) { controls = false; panel = false; scrubTarget = -1L }
    }
    LaunchedEffect(upNext) {
        if (upNext) { controls = false; panel = false }
    }
    // the root holds focus whenever no button should (so the remote keys reach it)
    LaunchedEffect(controls, panel, phase, upNext, session.askResume, about != null) {
        if (!panel && !upNext && about == null && session.askResume <= 0.0 && (phase == Phase.Playing || phase == Phase.Preparing)) {
            delay(40)
            rootFocus.tryFocus()
        }
    }

    fun back() {
        when {
            // the sleep card says «رجوع للخروج»: Back leaves right away (any other key wakes)
            session.slept -> exit()
            upNext -> session.dismissUpNext()
            panel -> panel = false
            tools.loop.waiting -> tools.clearLoop()
            about != null -> closePause()
            scrubTarget >= 0 -> { scrubTarget = -1L; controls = false }
            controls && phase == Phase.Playing -> controls = false
            phase == Phase.Playing && session.finished -> session.openRate()
            else -> exit()
        }
    }
    BackHandler { back() }

    fun handleDown(ev: KeyEvent): Boolean {
        val code = ev.nativeKeyEvent.keyCode
        lastInput = nowMs()
        // taken here: Compose spends a Back pressed inside a panel or card on moving the focus out of it
        if (code == AndroidKeyEvent.KEYCODE_BACK) {
            if (ev.nativeKeyEvent.repeatCount == 0) back()
            swallowUp = code
            return true
        }
        if (session.slept) {
            session.wake()
            controls = true
            swallowUp = code
            return true
        }
        when (code) {
            AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_MEDIA_PLAY, AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> {
                if (phase == Phase.Playing && ev.nativeKeyEvent.repeatCount == 0) {
                    when (code) {
                        AndroidKeyEvent.KEYCODE_MEDIA_PLAY -> session.applyPlaybackCommand(true)
                        AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> session.applyPlaybackCommand(false)
                        else -> session.togglePlay()
                    }
                    controls = true
                }
                // held: twice as fast. The press itself has just turned play around, holding plays again
                if (phase == Phase.Playing && ev.nativeKeyEvent.repeatCount == 1 && code != AndroidKeyEvent.KEYCODE_MEDIA_PAUSE) { session.hurry(true); controls = false }
                return true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD, AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> {
                if (phase == Phase.Playing && !upNext) {
                    val sign = if (code == AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD) 1 else -1
                    val from = if (scrubTarget >= 0) scrubTarget else session.positionMs
                    scrubTarget = clampScrub(from + sign * 30_000L, session.durationMs)
                    scrubTick += 1
                    controls = true
                }
                return true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_NEXT -> {
                if (upNext) { session.upNextNow(); return true }
                if (queued != null && phase == Phase.Playing) { hop(queued, true); return true }
                if (onChannel) { channelGo(auto = false); return true }
            }
            AndroidKeyEvent.KEYCODE_CHANNEL_UP -> if (onChannel) { channelGo(auto = false); return true }
        }
        if (phase != Phase.Playing || panel || upNext) return false
        // the pause screen has the arrows and OK; ▲, ▼ and OK held do what they always do
        if (about != null && (code == AndroidKeyEvent.KEYCODE_DPAD_LEFT || code == AndroidKeyEvent.KEYCODE_DPAD_RIGHT || (code in OK_KEYS && ev.nativeKeyEvent.repeatCount == 0))) return false
        if (session.usualAt > 0 && scrubTarget < 0 && code == AndroidKeyEvent.KEYCODE_DPAD_LEFT && ev.nativeKeyEvent.repeatCount == 0) { session.fromTop(); swallowUp = code; return true }
        return when (code) {
            AndroidKeyEvent.KEYCODE_DPAD_LEFT, AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> {
                val sign = if (code == AndroidKeyEvent.KEYCODE_DPAD_RIGHT) 1 else -1
                val step = scrubStep(ev.nativeKeyEvent.repeatCount)
                val from = if (scrubTarget >= 0) scrubTarget else session.positionMs
                scrubTarget = clampScrub(from + sign * step, session.durationMs)
                scrubTick += 1
                controls = true
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER, AndroidKeyEvent.KEYCODE_NUMPAD_ENTER -> {
                when {
                    // held: black screen. The press itself has just turned play around, so «was playing» is the opposite of now
                    ev.nativeKeyEvent.repeatCount == 1 && session.finished.not() -> {
                        val was = !session.player.playWhenReady && about == null && !tools.loop.waiting
                        session.applyPlaybackCommand(false)
                        Blackout.show { if (was) session.applyPlaybackCommand(true) }
                    }
                    ev.nativeKeyEvent.repeatCount > 0 -> Unit
                    scrubTarget >= 0 -> commitScrub()
                    tools.loop.waiting -> tools.pressLoop()
                    else -> session.togglePlay()
                }
                controls = true
                swallowUp = code
                true
            }
            AndroidKeyEvent.KEYCODE_DPAD_UP -> { panel = true; swallowUp = code; true }
            AndroidKeyEvent.KEYCODE_DPAD_DOWN -> {
                if (ev.nativeKeyEvent.repeatCount == 0) {
                    if (!controls && about == null) controls = true else {
                        val was = session.player.playWhenReady
                        session.applyPlaybackCommand(false)
                        Blackout.show { if (was) session.applyPlaybackCommand(true) }
                    }
                }
                swallowUp = code; true
            }
            else -> false
        }
    }

    val onKey: (KeyEvent) -> Boolean = { ev ->
        val code = ev.nativeKeyEvent.keyCode
        when (ev.type) {
            KeyEventType.KeyUp -> if (session.hurrying && code in PLAY_KEYS) { session.hurry(false); true } else if (swallowUp == code) { swallowUp = -1; true } else false
            KeyEventType.KeyDown -> handleDown(ev)
            else -> false
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .onPreviewKeyEvent(onKey)
            .focusRequester(rootFocus)
            .focusable(),
    ) {
        if (!leaving) VideoSurface(session.player, keepOn = !slept, watch = watch)
        InfoLine(watch, Modifier.align(Alignment.TopEnd).padding(top = 96.dp))
        if (phase == Phase.Playing && !upNext) CaptionText(session.item?.key.orEmpty(), session.item?.studio.orEmpty(), session.player, lifted = controls || scrubTarget >= 0, hidden = panel, women = session.item?.performerIds?.size ?: 0, item = session.item, client = { com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(0, java.util.concurrent.TimeUnit.SECONDS).build() }) { session.nowLink() }
        if (session.hurrying) FastMark(session.speed)
        if (session.usualAt > 0 && !panel) FromStartLine()

        // spinner ONLY while ExoPlayer is really buffering
        if (phase == Phase.Playing && session.buffering && scrubTarget < 0) {
            Box(Modifier.align(Alignment.Center)) { Spinner(64.dp) }
        }

        when (phase) {
            Phase.Preparing -> if (session.askResume > 0.0) ResumeCard(session, onBack = { exit() }) else PreparingCard(session)
            Phase.Playing -> {
                val a = about
                if (a != null && !panel) PauseCard(a, "متوقف عند ${fmtTime(session.positionMs / 1000.0)}" + if (session.durationMs > 0) " من ${fmtTime(session.durationMs / 1000.0)}" else "",
                    onPlay = { session.applyPlaybackCommand(true) }, onPerson = { p -> session.save(); nav.instead { performer(p.id) } })
                else if ((controls || scrubTarget >= 0) && !panel && !upNext) Controls(session, tools, scrubTarget)
                if (panel) PlayerPanel(session, watch, tools, onChannel, queue.filter { it.key != item.key }, { hop(it, true) }, onNext = { panel = false; channelGo(auto = false) }, onDark = {
                    panel = false
                    val was = session.player.playWhenReady
                    session.applyPlaybackCommand(false)
                    Blackout.show { if (was) session.applyPlaybackCommand(true) }
                }, onClose = { panel = false })
                else if (!upNext) ToolNote(tools)
                if (upNext) UpNextCard(session)
            }
            Phase.RdWaiting -> RdCard(session, onBack = { exit() })
            Phase.Failed -> FailCard(session, onBack = { exit() })
            Phase.Rating -> RateCard(session, onClose = { exit() })
            Phase.Missing -> MissingCard(onBack = { exit() })
        }

        if (session.slept) SleptCard(session.sleptWhy)

        if (session.toast.isNotEmpty()) {
            Text(
                session.toast,
                style = MaterialTheme.typography.titleSmall,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 36.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Fav.badgeBg)
                    .padding(horizontal = 22.dp, vertical = 10.dp),
            )
        }
    }
}

private val PLAY_KEYS = setOf(AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_MEDIA_PLAY)
private val OK_KEYS = setOf(AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER, AndroidKeyEvent.KEYCODE_NUMPAD_ENTER)

private fun clampScrub(t: Long, len: Long): Long {
    var x = maxOf(0L, t)
    if (len > 0) x = minOf(x, maxOf(0L, len - 1_000))
    return x
}

// ---------- overlays ----------

/** Big LTR scrub bar: played part in gold, a pending target as a white marker with a time bubble above it. */
@Composable
private fun ScrubBar(pos: Long, len: Long, target: Long, tools: PlayTools) {
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column(Modifier.fillMaxWidth()) {
            BoxWithConstraints(Modifier.fillMaxWidth().height(56.dp)) {
                val w = maxWidth
                val frac = if (len > 0) (pos.toFloat() / len).coerceIn(0f, 1f) else 0f
                if (target >= 0 && len > 0) {
                    val tf = (target.toFloat() / len).coerceIn(0f, 1f)
                    val delta = (target - pos) / 1000
                    val sign = if (delta >= 0) "+" else "−"
                    val label = fmtTime(target / 1000.0) + "  (" + sign + fmtTime(kotlin.math.abs(delta).toDouble()) + ")"
                    val bubbleW = 220.dp
                    val x = (w * tf - bubbleW / 2).coerceIn(0.dp, w - bubbleW)
                    Text(
                        label,
                        style = MaterialTheme.typography.titleLarge,
                        color = Fav.onFocus,
                        textAlign = TextAlign.Center,
                        maxLines = 1,
                        modifier = Modifier
                            .offset(x = x)
                            .width(bubbleW)
                            .clip(RoundedCornerShape(10.dp))
                            .background(Fav.focus)
                            .padding(vertical = 6.dp),
                    )
                }
                Box(
                    Modifier
                        .align(Alignment.BottomStart)
                        .fillMaxWidth()
                        .height(6.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(Color(0x40FFFFFF)),
                ) {
                    if (target >= 0 && len > 0) {
                        val tf = (target.toFloat() / len).coerceIn(0f, 1f)
                        Box(Modifier.fillMaxWidth(maxOf(tf, frac)).fillMaxHeight().background(Color(0x66FFFFFF)))
                    }
                    Box(Modifier.fillMaxWidth(frac).fillMaxHeight().background(Fav.gold))
                    BarMarks(tools, len, Modifier.fillMaxHeight())
                }
                if (target >= 0 && len > 0) {
                    val tf = (target.toFloat() / len).coerceIn(0f, 1f)
                    Box(
                        Modifier
                            .align(Alignment.BottomStart)
                            .offset(x = (w * tf - 9.dp).coerceIn(0.dp, w - 18.dp), y = 6.dp)
                            .size(18.dp)
                            .clip(CircleShape)
                            .background(Color.White),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(fmtTime(pos / 1000.0), style = MaterialTheme.typography.titleMedium, color = Color.White)
                Spacer(Modifier.weight(1f))
                Text(if (len > 0) "-" + fmtTime((len - pos).coerceAtLeast(0L) / 1000.0) else "", style = MaterialTheme.typography.titleMedium, color = Color.White)
            }
        }
    }
}

@Composable
private fun Hint(icon: ImageVector?, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) {
            Icon(icon, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(19.dp))
            Spacer(Modifier.width(6.dp))
        }
        Text(text, style = FavType.meta, color = Fav.muted)
    }
}

/** Info overlay (no buttons: the remote keys act directly). */
@Composable
private fun BoxScope.Controls(s: PlayerSession, tools: PlayTools, scrubTarget: Long) {
    Column(
        Modifier
            .align(Alignment.TopCenter)
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color(0xCC000000), Color.Transparent)))
            .padding(horizontal = 48.dp, vertical = 28.dp),
    ) {
        Text(s.item?.title ?: "", style = FavType.pageTitle, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
        val cur = s.cands.getOrNull(s.index)
        val sub = listOfNotNull(cur?.label, if (s.tried > 0) "رابط بديل ${s.tried}" else null).joinToString("   ")
        if (sub.isNotEmpty()) Text(sub, style = FavType.meta, color = Fav.muted, maxLines = 1)
    }
    if (!s.isPlaying && !s.buffering && scrubTarget < 0) {
        Box(
            Modifier.align(Alignment.Center).size(96.dp).clip(CircleShape).background(Color(0x99000000)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Pause, contentDescription = "موقّف", tint = Color.White, modifier = Modifier.size(56.dp))
        }
    }
    Column(
        Modifier
            .align(Alignment.BottomCenter)
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xE6000000))))
            .padding(horizontal = 48.dp, vertical = 28.dp),
    ) {
        ScrubBar(s.positionMs.coerceAtMost(if (s.durationMs > 0) s.durationMs else Long.MAX_VALUE), s.durationMs, scrubTarget, tools)
        Spacer(Modifier.height(14.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(28.dp), verticalAlignment = Alignment.CenterVertically) {
            // short: «OK إيقاف · ◀▶ 10ث · ▲ المزيد» (holding ◀▶ still goes faster)
            Hint(if (s.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (s.isPlaying) "OK إيقاف" else "OK تشغيل")
            Hint(null, "\u2066◀▶\u2069 10ث")
            Hint(null, "▲ المزيد")
            Hint(Icons.Filled.Bedtime, "▼ تعتيم")
            if (s.speed != 1f) Hint(Icons.Filled.Speed, speedLabel(s.speed))
            if (s.sleepMode == 1) Hint(Icons.Filled.Bedtime, "نوم بعد ${s.sleepLeftMin} د")
            if (s.sleepMode == 2) Hint(Icons.Filled.Bedtime, "نوم مع النهاية")
        }
    }
}

internal fun speedLabel(v: Float): String =
    if (v == 1f) "عادي" else (if (v % 1f == 0f) v.toInt().toString() else v.toString()) + "×"

/** «التالي» in the corner near the end: OK = play now, Back = cancel. */
@Composable
private fun BoxScope.UpNextCard(s: PlayerSession) {
    val n = s.next ?: return
    val fr = remember { FocusRequester() }
    LaunchedEffect(n.key) { delay(40); fr.tryFocus() }
    Column(
        Modifier
            .align(Alignment.BottomEnd)
            .padding(end = 48.dp, bottom = 40.dp)
            .width(460.dp)
            .clip(com.favlib.tv.ui.theme.Radius.panel)
            .background(Fav.surface.copy(alpha = 0.96f))
            .padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            FavImage(httpsRef(n.poster), 144.dp, 81.dp, Modifier.width(144.dp).height(81.dp).clip(RoundedCornerShape(10.dp)))
            Column(Modifier.weight(1f)) {
                Text("التالي بعد ${s.upNextLeft.coerceAtLeast(0)} ث", style = FavType.meta, color = Fav.muted)
                Text(n.title, style = FavType.cardTitle, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            FavButton("شغّل الحين", { s.upNextNow() }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
            FavButton("إلغاء", { s.dismissUpNext() })
        }
    }
}

/** «كمّل من 12:30» (focused) / «من البداية» — the links keep loading meanwhile. */
@Composable
private fun BoxScope.ResumeCard(s: PlayerSession, onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(60); fr.tryFocus() }
    CenterCard {
        val w = s.item
        if (w != null && w.poster.isNotEmpty()) {
            FavImage(httpsRef(w.poster), 320.dp, 180.dp, Modifier.width(320.dp).height(180.dp).clip(RoundedCornerShape(14.dp)))
        }
        Text(w?.title ?: "", style = MaterialTheme.typography.headlineSmall, color = Fav.text, maxLines = 2, textAlign = TextAlign.Center, overflow = TextOverflow.Ellipsis)
        Text("وقفت عند ${fmtTime(s.askResume)}", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            FavButton(
                "كمّل من ${fmtTime(s.askResume)}", { s.chooseResume(true) },
                modifier = Modifier.focusRequester(fr), icon = Icons.Filled.PlayArrow, primary = true,
            )
            FavButton("من البداية", { s.chooseResume(false) }, icon = Icons.Filled.Replay)
            FavButton("رجوع", onBack)
        }
    }
}

@Composable
internal fun BoxScope.SleptCard(why: String) {
    Box(Modifier.fillMaxSize().background(Color(0xCC000000)))
    Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(Icons.Filled.Bedtime, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(48.dp))
        Text("وقّفته لك: $why", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text("اضغط أي زر وتكمل، أو رجوع للخروج.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
    }
}
