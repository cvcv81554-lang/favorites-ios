package com.favlib.tv.player

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.SystemClock
import android.view.KeyEvent as AndroidKeyEvent
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.CloudDownload
import androidx.compose.material.icons.filled.ErrorOutline
import androidx.compose.material.icons.filled.Forward30
import androidx.compose.material.icons.filled.HourglassTop
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.StarBorder
import androidx.compose.material.icons.filled.Tune
import androidx.compose.foundation.BorderStroke
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.ProgressLine
import com.favlib.tv.ui.watch.Spinner
import com.favlib.tv.ui.watch.fmtTime
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.fmtBytes
import kotlinx.coroutines.delay

// The TV player: Media3 ExoPlayer under a remote-first overlay.
// OK = play/pause + controls · Left/Right = −10 s / +30 s (controls hidden) · Up = links/audio/subtitles panel ·
// Down = controls · Back = hide, then exit (progress saved).

private fun Context.findActivity(): Activity? {
    var c: Context? = this
    while (c is ContextWrapper) {
        if (c is Activity) return c
        c = c.baseContext
    }
    return null
}

private fun nowMs() = SystemClock.uptimeMillis()

@OptIn(ExperimentalTvMaterial3Api::class)
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
fun PlayerScreen(request: PlayRequest, nav: AppNav) {
    val ctx = LocalContext.current
    val scope = rememberCoroutineScope()
    val session = remember(request) { PlayerSession(ctx.applicationContext, scope, request) }
    DisposableEffect(session) {
        session.start()
        onDispose { session.close() }
    }

    // keep the screen on while the player is open
    val hostView = LocalView.current
    DisposableEffect(Unit) {
        val act = ctx.findActivity()
        act?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        hostView.keepScreenOn = true
        onDispose {
            act?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            hostView.keepScreenOn = false
        }
    }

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
    var seekFlash by remember { mutableStateOf("") }
    var swallowUp by remember { mutableIntStateOf(-1) }
    val rootFocus = remember { FocusRequester() }
    val phase = session.phase

    fun exit() {
        session.save()
        nav.back()
    }

    LaunchedEffect(controls, panel, lastInput, session.isPlaying) {
        if (controls && !panel && session.isPlaying) {
            delay(5_000)
            controls = false
        }
    }
    LaunchedEffect(seekFlash, lastInput) {
        if (seekFlash.isNotEmpty()) {
            delay(1_500)
            seekFlash = ""
        }
    }
    LaunchedEffect(session.toast) {
        if (session.toast.isNotEmpty()) {
            delay(2_600)
            session.clearToast()
        }
    }
    LaunchedEffect(phase) {
        if (phase != Phase.Playing) { controls = false; panel = false }
    }
    // the root holds focus whenever no button should (so the remote keys reach it)
    LaunchedEffect(controls, panel, phase) {
        if (!controls && !panel && (phase == Phase.Playing || phase == Phase.Preparing)) {
            delay(40)
            rootFocus.tryFocus()
        }
    }

    BackHandler {
        when {
            panel -> panel = false
            controls && phase == Phase.Playing -> controls = false
            phase == Phase.Playing && session.finished -> session.openRate()
            else -> exit()
        }
    }

    fun handleDown(code: Int): Boolean {
        lastInput = nowMs()
        when (code) {
            AndroidKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, AndroidKeyEvent.KEYCODE_MEDIA_PLAY, AndroidKeyEvent.KEYCODE_MEDIA_PAUSE -> {
                if (phase == Phase.Playing) { session.togglePlay(); controls = true }
                return true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                if (phase == Phase.Playing) { session.seekBy(30_000); seekFlash = "+30 ث" }
                return true
            }
            AndroidKeyEvent.KEYCODE_MEDIA_REWIND -> {
                if (phase == Phase.Playing) { session.seekBy(-10_000); seekFlash = "−10 ث" }
                return true
            }
        }
        if (phase != Phase.Playing || panel) return false
        if (!controls) {
            return when (code) {
                AndroidKeyEvent.KEYCODE_DPAD_CENTER, AndroidKeyEvent.KEYCODE_ENTER, AndroidKeyEvent.KEYCODE_NUMPAD_ENTER -> {
                    session.togglePlay(); controls = true; swallowUp = code; true
                }
                AndroidKeyEvent.KEYCODE_DPAD_LEFT -> { session.seekBy(-10_000); seekFlash = "−10 ث"; true }
                AndroidKeyEvent.KEYCODE_DPAD_RIGHT -> { session.seekBy(30_000); seekFlash = "+30 ث"; true }
                AndroidKeyEvent.KEYCODE_DPAD_UP -> { panel = true; swallowUp = code; true }
                AndroidKeyEvent.KEYCODE_DPAD_DOWN -> { controls = true; swallowUp = code; true }
                else -> false
            }
        }
        if (code == AndroidKeyEvent.KEYCODE_DPAD_UP) { panel = true; swallowUp = code; return true }
        return false
    }

    val onKey: (KeyEvent) -> Boolean = { ev ->
        val code = ev.nativeKeyEvent.keyCode
        when (ev.type) {
            KeyEventType.KeyUp -> if (swallowUp == code) { swallowUp = -1; true } else false
            KeyEventType.KeyDown -> handleDown(code)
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
        AndroidView(
            factory = { c ->
                PlayerView(c).apply {
                    useController = false
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShutterBackgroundColor(android.graphics.Color.BLACK)
                    setKeepContentOnPlayerReset(true)
                    isFocusable = false
                    isFocusableInTouchMode = false
                    descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                    keepScreenOn = true
                    player = session.player
                }
            },
            onRelease = { v -> v.player = null },
            modifier = Modifier.fillMaxSize(),
        )

        // spinner ONLY while ExoPlayer is really buffering
        if (phase == Phase.Playing && session.buffering) {
            Box(Modifier.align(Alignment.Center)) { Spinner(64.dp) }
        }

        when (phase) {
            Phase.Preparing -> PreparingCard(session)
            Phase.Playing -> {
                if (controls && !panel) {
                    Controls(session, onPanel = { panel = true }, onAction = { lastInput = nowMs() })
                } else if (seekFlash.isNotEmpty() && !panel) {
                    SeekFlash(session, seekFlash)
                }
                if (panel) SidePanel(session, onClose = { panel = false })
            }
            Phase.RdWaiting -> RdCard(session, onBack = { exit() })
            Phase.Failed -> FailCard(session, onBack = { exit() })
            Phase.Rating -> RateCard(session, onClose = { exit() })
            Phase.Missing -> MissingCard(onBack = { exit() })
        }

        if (session.toast.isNotEmpty()) {
            Text(
                session.toast,
                style = MaterialTheme.typography.titleSmall,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 36.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color(0xCC1B1317))
                    .padding(horizontal = 22.dp, vertical = 10.dp),
            )
        }
    }
}

// ---------- overlays ----------

@Composable
private fun TimeBar(s: PlayerSession) {
    val len = s.durationMs
    val pos = s.positionMs.coerceAtMost(if (len > 0) len else Long.MAX_VALUE)
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
            Text(fmtTime(pos / 1000.0), style = MaterialTheme.typography.titleSmall, color = Color.White)
            Spacer(Modifier.width(16.dp))
            Box(Modifier.weight(1f)) {
                ProgressLine(if (len > 0) pos.toFloat() / len.toFloat() else 0f, height = 6.dp)
            }
            Spacer(Modifier.width(16.dp))
            Text(if (len > 0) "-" + fmtTime((len - pos) / 1000.0) else "", style = MaterialTheme.typography.titleSmall, color = Color.White)
        }
    }
}

@Composable
private fun BoxScope.SeekFlash(s: PlayerSession, text: String) {
    Column(
        Modifier
            .align(Alignment.BottomCenter)
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xCC000000))))
            .padding(horizontal = 48.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(text, style = MaterialTheme.typography.headlineMedium, color = Color.White)
        Spacer(Modifier.height(12.dp))
        TimeBar(s)
    }
}

@Composable
private fun BoxScope.Controls(s: PlayerSession, onPanel: () -> Unit, onAction: () -> Unit) {
    val playFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        delay(30)
        playFocus.tryFocus()
    }
    Column(
        Modifier
            .align(Alignment.TopCenter)
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color(0xCC000000), Color.Transparent)))
            .padding(horizontal = 48.dp, vertical = 28.dp),
    ) {
        Text(s.item?.title ?: "", style = MaterialTheme.typography.headlineSmall, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
        val cur = s.cands.getOrNull(s.index)
        val sub = listOfNotNull(cur?.label, if (s.tried > 0) "رابط بديل ${s.tried}" else null).joinToString(" · ")
        if (sub.isNotEmpty()) Text(sub, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, maxLines = 1)
    }
    Column(
        Modifier
            .align(Alignment.BottomCenter)
            .fillMaxWidth()
            .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xE6000000))))
            .padding(horizontal = 48.dp, vertical = 28.dp),
    ) {
        TimeBar(s)
        Spacer(Modifier.height(18.dp))
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                FavButton("−10 ث", { s.seekBy(-10_000); onAction() }, icon = Icons.Filled.Replay10)
                FavButton(
                    if (s.isPlaying) "إيقاف" else "تشغيل",
                    { s.togglePlay(); onAction() },
                    modifier = Modifier.focusRequester(playFocus),
                    icon = if (s.isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    primary = true,
                )
                FavButton("+30 ث", { s.seekBy(30_000); onAction() }, icon = Icons.Filled.Forward30)
                Spacer(Modifier.width(24.dp))
                FavButton("الروابط والصوت", onPanel, icon = Icons.Filled.Tune)
                FavButton("الرابط التالي", { s.nextLink() }, icon = Icons.Filled.SkipNext)
            }
        }
    }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun PanelRow(text: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, sub: String? = null) {
    val shape = RoundedCornerShape(12.dp)
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(shape = shape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (selected) Fav.surface2 else Color.Transparent,
            contentColor = Fav.text,
            focusedContainerColor = Fav.text,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.02f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = shape)),
    ) {
        Row(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.width(30.dp)) {
                if (selected) Icon(Icons.Filled.Check, contentDescription = null, modifier = Modifier.size(22.dp))
            }
            Column {
                Text(text, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (!sub.isNullOrEmpty()) Text(sub, style = MaterialTheme.typography.labelMedium, maxLines = 1)
            }
        }
    }
}

@Composable
private fun PanelHeader(t: String) {
    Text(t, style = MaterialTheme.typography.titleLarge, color = Fav.gold, modifier = Modifier.padding(top = 14.dp, bottom = 4.dp, start = 8.dp))
}

@Composable
private fun BoxScope.SidePanel(s: PlayerSession, onClose: () -> Unit) {
    val first = remember { FocusRequester() }
    val startIdx = s.index.coerceAtLeast(0)
    val state = rememberLazyListState(initialFirstVisibleItemIndex = startIdx)
    LaunchedEffect(Unit) {
        delay(40)
        first.tryFocus()
    }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)))
    LazyColumn(
        state = state,
        modifier = Modifier
            .align(Alignment.CenterStart)
            .fillMaxHeight()
            .width(480.dp)
            .background(Color(0xF21B1317)),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        item(key = "h-links") { PanelHeader("الروابط (${s.cands.size})") }
        itemsIndexed(s.cands, key = { i, _ -> "c$i" }) { i, c ->
            PanelRow(
                text = c.label.ifEmpty { "رابط ${i + 1}" },
                selected = i == s.index,
                onClick = { s.switchTo(i); onClose() },
                modifier = if (i == startIdx) Modifier.focusRequester(first) else Modifier,
            )
        }
        if (s.audio.isNotEmpty()) {
            item(key = "h-audio") { PanelHeader("الصوت") }
            itemsIndexed(s.audio, key = { i, _ -> "a$i" }) { _, a ->
                PanelRow(a.label, a.selected, onClick = { s.selectTrack(a, C.TRACK_TYPE_AUDIO) })
            }
        }
        if (s.subs.isNotEmpty()) {
            item(key = "h-subs") { PanelHeader("الترجمة") }
            item(key = "s-off") { PanelRow("بدون ترجمة", s.subsOff, onClick = { s.subtitlesOff() }) }
            itemsIndexed(s.subs, key = { i, _ -> "s$i" }) { _, t ->
                PanelRow(t.label, t.selected && !s.subsOff, onClick = { s.selectTrack(t, C.TRACK_TYPE_TEXT) })
            }
        }
    }
}

@Composable
private fun BoxScope.CenterCard(content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().background(Color(0x99000000)))
    Column(
        Modifier
            .align(Alignment.Center)
            .width(680.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(Fav.surface)
            .padding(32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(14.dp),
        content = content,
    )
}

@Composable
private fun BoxScope.PreparingCard(s: PlayerSession) {
    Column(Modifier.align(Alignment.Center).padding(48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(s.item?.title ?: "", style = MaterialTheme.typography.headlineSmall, color = Color.White, maxLines = 2, textAlign = TextAlign.Center)
        Spacer(Modifier.height(14.dp))
        Text(s.status, style = MaterialTheme.typography.titleMedium, color = Fav.gold, textAlign = TextAlign.Center)
        if (s.reasons.isNotEmpty()) {
            Spacer(Modifier.height(8.dp))
            Text(reasonLine(s.reasons), style = MaterialTheme.typography.bodyMedium, color = Fav.muted, textAlign = TextAlign.Center)
        }
    }
}

private fun reasonLine(r: Map<String, Int>): String =
    r.entries.sortedByDescending { it.value }.joinToString(" · ") { "${it.value} ${it.key}" }

@Composable
private fun BoxScope.RdCard(s: PlayerSession, onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(Icons.Filled.CloudDownload, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        Text("الديبريد ينزّل العمل الحين", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        ProgressLine((s.rdProgress / 100.0).toFloat(), Modifier.width(360.dp), height = 8.dp)
        val speed = if (s.rdSpeed > 0) " · " + fmtBytes(s.rdSpeed) + "/ث" else ""
        Text("${s.rdProgress.toInt()}%$speed", style = MaterialTheme.typography.titleMedium, color = Fav.text)
        Text(
            "ما لقيت رابط جاهز، فأرسلته للريل ديبريد. أول ما يخلص يشتغل هنا لحاله.",
            style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center,
        )
        if (s.blocked > 0) Text("${s.blocked} رابط محجوب من الريل ديبريد", style = MaterialTheme.typography.bodyMedium, color = Fav.rose)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            FavButton("جرّب الرابط التالي", { s.nextLink() }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
            FavButton("رجوع (يكمل التنزيل)", onBack)
        }
    }
}

@Composable
private fun BoxScope.FailCard(s: PlayerSession, onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(if (s.caching) Icons.Filled.HourglassTop else Icons.Filled.ErrorOutline, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        val title = when {
            s.caching -> "العمل يتجهز على الديبريد"
            s.blocked > 0 -> "الريل ديبريد حاجب الملف"
            else -> "ما اشتغل الرابط"
        }
        Text(title, style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        val n = s.tried.coerceAtLeast(1)
        Text(
            if (s.caching) "جرّبت $n رابط وكلها مو جاهزة. الديبريد ينزّلها الحين — عادة دقيقة لين كم دقيقة."
            else "جرّبت $n رابط وما اشتغل منها شي. جرّب الرابط التالي أو ارجع بعد شوي.",
            style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center,
        )
        if (s.reasons.isNotEmpty()) Text(reasonLine(s.reasons), style = MaterialTheme.typography.bodyMedium, color = Fav.gold, textAlign = TextAlign.Center)
        if (s.retryIn > 0) Text("بعيد المحاولة لحالي بعد ${s.retryIn} ث", style = MaterialTheme.typography.titleSmall, color = Fav.gold)
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            FavButton("جرّب الرابط التالي", { s.nextLink() }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
            FavButton("جرّب الحين", { s.refetch() }, icon = Icons.Filled.Refresh)
            FavButton("رجوع", onBack)
        }
    }
}

@OptIn(ExperimentalTvMaterial3Api::class)
@Composable
private fun StarButton(on: Boolean, onClick: () -> Unit) {
    Surface(
        onClick = onClick,
        shape = ClickableSurfaceDefaults.shape(shape = RoundedCornerShape(50)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = Fav.gold,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.gold,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.2f),
        border = ClickableSurfaceDefaults.border(focusedBorder = Border(border = BorderStroke(2.dp, Fav.gold), shape = RoundedCornerShape(50))),
    ) {
        Icon(if (on) Icons.Filled.Star else Icons.Filled.StarBorder, contentDescription = null, modifier = Modifier.padding(8.dp).size(40.dp))
    }
}

@Composable
private fun BoxScope.RateCard(s: PlayerSession, onClose: () -> Unit) {
    val fr = remember { FocusRequester() }
    val next = s.next
    LaunchedEffect(next != null) { delay(40); fr.tryFocus() }
    val w = s.item
    CenterCard {
        Icon(Icons.Filled.CheckCircle, contentDescription = null, tint = Fav.ok, modifier = Modifier.size(52.dp))
        Text(
            if (w?.workKey != null) "خلصته! انسجّل «شاهدته» في مكتبتك" else "خلصته!",
            style = MaterialTheme.typography.headlineSmall, color = Fav.text, textAlign = TextAlign.Center,
        )
        Text(w?.title ?: "", style = MaterialTheme.typography.bodyLarge, color = Fav.muted, maxLines = 2, textAlign = TextAlign.Center)
        if (w?.workKey != null) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    for (i in 1..5) StarButton(on = i <= s.stars) { s.rate(i) }
                }
            }
        }
        if (next != null) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                FavImage(httpsRef(next.poster), 128.dp, 72.dp, Modifier.width(128.dp).height(72.dp).clip(RoundedCornerShape(10.dp)))
                Column(Modifier.width(380.dp)) {
                    Text(if (s.countdown > 0) "التالي بعد ${s.countdown}" else "التالي", style = MaterialTheme.typography.labelLarge, color = Fav.gold)
                    Text(next.title, style = MaterialTheme.typography.titleMedium, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            if (next != null) {
                FavButton("شغّل التالي", { s.playNext(next) }, modifier = Modifier.focusRequester(fr), icon = Icons.Filled.SkipNext, primary = true)
                FavButton("إغلاق", { s.cancelCountdown(); onClose() })
            } else {
                FavButton("تم", onClose, modifier = Modifier.focusRequester(fr), primary = true)
            }
        }
    }
}

@Composable
private fun BoxScope.MissingCard(onBack: () -> Unit) {
    val fr = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); fr.tryFocus() }
    CenterCard {
        Icon(Icons.Filled.ErrorOutline, contentDescription = null, tint = Fav.gold, modifier = Modifier.size(48.dp))
        Text("ما لقيت هذا العمل", style = MaterialTheme.typography.headlineSmall, color = Fav.text)
        Text("ارجع وافتحه من صفحة المشاهدة مرة ثانية.", style = MaterialTheme.typography.bodyLarge, color = Fav.muted, textAlign = TextAlign.Center)
        FavButton("رجوع", onBack, modifier = Modifier.focusRequester(fr), primary = true)
    }
}
