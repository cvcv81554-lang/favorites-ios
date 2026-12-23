package com.favlib.tv.ui.sites

import android.content.Context
import android.view.KeyEvent as AKeyEvent
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.player.InfoLine
import com.favlib.tv.player.PauseClock
import com.favlib.tv.player.SleepTimer
import com.favlib.tv.player.SleptCard
import com.favlib.tv.player.StillWatching
import com.favlib.tv.player.VideoSurface
import com.favlib.tv.player.rememberPlayWatch
import com.favlib.tv.player.resumeAt
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay

/**
 * The app's own player for a direct link read from a site page (Media3, the site's headers on every request).
 * Remote: OK = play/pause (held: black screen), ◀ ▶ = 10 s (held: faster), ▲ = the panel ([SitePanel]), ▼ = info, then black screen, Back = handled by the caller.
 * Any playback error → [onFail] (the caller opens the site's page instead). Kept small for a 2 GB TV:
 * one ExoPlayer, modest buffers, released when the screen leaves.
 */
@androidx.annotation.OptIn(UnstableApi::class)
@Composable
internal fun SiteVideoPlayer(
    media: SiteMedia,
    page: String,
    title: String,
    onFail: (String) -> Unit,
    onStarted: (Int) -> Unit,
    onPosition: (t: Double, dur: Double) -> Unit,
    /** Another copy can still be tried: a video cut much shorter than listed is given up for it. */
    strict: Boolean = false,
    onEnded: () -> Unit = {},
    /** The sleep timer or «لسا تتفرج؟» stopped it: nothing may start by itself. */
    onSlept: () -> Unit = {},
    /** Seconds really watched, once, when the player goes. */
    onWatched: (sec: Int, dur: Int) -> Unit = { _, _ -> },
    /** The same video on other sites, this one included, for the panel. */
    copies: List<SiteCopy> = emptyList(),
    onCopy: (SiteCopy, atSec: Double) -> Unit = { _, _ -> },
    /** His performers in it (library ids). */
    who: List<String> = emptyList(),
) {
    val ctx = LocalContext.current
    val player = remember(media.url) { buildPlayer(ctx, media) }
    var t by remember { mutableDoubleStateOf(0.0) }
    var dur by remember { mutableDoubleStateOf(0.0) }
    var paused by remember { mutableStateOf(false) }
    var buffering by remember { mutableStateOf(true) }
    var overlayAt by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val watched = remember(player) { androidx.compose.runtime.mutableIntStateOf(0) }
    // ◀ ▶ move a mark first (with the picture of that moment); the video jumps there once he stops pressing
    var target by remember(player) { mutableLongStateOf(-1L) }
    val focus = remember { FocusRequester() }
    var ready by remember(player) { mutableStateOf(false) }
    var failed by remember(player) { mutableStateOf(false) }
    var panel by remember(player) { mutableStateOf(false) }
    var asking by remember(player) { mutableStateOf(false) }       // «وش هذا الفيديو؟»
    var slept by remember(player) { mutableStateOf("") }           // why it stopped by itself, "" = it didn't
    var speed by remember(player) { androidx.compose.runtime.mutableFloatStateOf(1f) }
    val pause = remember(player) { PauseClock() }
    fun fail(why: String) {
        if (failed) return
        failed = true
        android.util.Log.i("FavSites", "player fail host=${siteHost(media.url)} why=$why")
        onFail(why)
    }

    DisposableEffect(player) {
        var started = false
        var counted = false
        var stalls = 0
        val l = object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                val status = (error.cause as? androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException)?.responseCode
                fail(error.errorCodeName + (status?.let { " HTTP $it" } ?: ""))
            }
            override fun onPlaybackStateChanged(state: Int) {
                buffering = state == Player.STATE_BUFFERING
                // starts at the best picture; a connection that can't keep up (two stops) goes back to adapting
                if (buffering && counted) {
                    stalls++
                    if (stalls == 2) player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setForceHighestSupportedBitrate(false).build()
                }
                if (state == Player.STATE_ENDED && started && !failed) {
                    panel = false
                    if (SleepTimer.mode == 2) { SleepTimer.set(0); slept = "مؤقت النوم" } else onEnded()
                }
                if (state == Player.STATE_READY && !started) {
                    started = true
                    ready = true
                    val d = player.duration
                    // a captured link that is a short clip is an ad / preview, not the video
                    val expected = com.favlib.tv.sites.SitePlay.hit(page)?.durSec ?: 0
                    if (media.web && d != C.TIME_UNSET && d in 1L..45_000L && expected !in 1..45) {
                        fail("preview"); return
                    }
                    if (strict && d != C.TIME_UNSET && d > 0 && expected >= 300 && d < expected * 500L) { fail("short"); return }
                    val at = Sites.position(page)
                    if (at > 30 && (d == C.TIME_UNSET || at * 1000 < d - 60_000)) player.seekTo((resumeAt(at) * 1000).toLong())
                }
            }
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                paused = !isPlaying && !player.playWhenReady
                if (isPlaying && ready && !failed && !counted) {
                    counted = true
                    val d = player.duration
                    com.favlib.tv.sites.SiteFacts.played(page, player.videoSize.height, if (d > 0) (d / 1000).toInt() else 0)
                    android.util.Log.i("FavSites", "started host=${siteHost(media.url)} h=${player.videoSize.height} s=${player.duration / 1000}")
                    onStarted(player.videoSize.height)
                }
            }
        }
        player.addListener(l)
        SleepTimer.opened()
        player.prepare()
        player.playWhenReady = true
        onDispose {
            StillWatching.cancel()
            onWatched(watched.intValue, if (player.duration > 0) (player.duration / 1000).toInt() else 0)
            onPosition(player.currentPosition / 1000.0, if (player.duration > 0) player.duration / 1000.0 else 0.0)
            player.removeListener(l)
            player.release()
        }
    }

    val watch = rememberPlayWatch(player)
    fun play(on: Boolean) {
        if (on) {
            val back = pause.playing(android.os.SystemClock.elapsedRealtime())
            if (back > 0) player.seekTo((player.currentPosition - back).coerceAtLeast(0))
        } else pause.paused(android.os.SystemClock.elapsedRealtime())
        player.playWhenReady = on
        paused = !on
    }
    fun stop(why: String) { play(false); panel = false; slept = why; onSlept() }

    val lifecycle = LocalLifecycleOwner.current
    DisposableEffect(lifecycle, player) {
        val obs = LifecycleEventObserver { _, ev -> if (ev == Lifecycle.Event.ON_STOP) { StillWatching.cancel(); play(false) } }
        lifecycle.lifecycle.addObserver(obs)
        onDispose { lifecycle.lifecycle.removeObserver(obs) }
    }

    LaunchedEffect(player) {
        delay(80)
        focus.tryFocus()
        var ticks = 0
        while (true) {
            if (!ready && ticks >= 25) fail("stall")       // never got ready (a link that hangs)
            t = player.currentPosition / 1000.0
            dur = if (player.duration > 0) player.duration / 1000.0 else 0.0
            if (player.isPlaying) watched.intValue++
            if (SleepTimer.tick()) { SleepTimer.set(0); stop("مؤقت النوم") }
            if (player.isPlaying && StillWatching.due()) { play(false); StillWatching.ask(onYes = { play(true) }, onNo = { stop("ما رد أحد") }) }
            // sound without a picture: a kind of video this TV can't show. Another link or copy is looked for
            if (watched.intValue in 7..12 && player.videoSize.height == 0) fail("no picture")
            if (++ticks % 15 == 0) onPosition(t, dur)
            delay(1_000)
        }
    }

    fun seek(by: Int) {
        val d = player.duration
        var to = (if (target >= 0) target else player.currentPosition) + by * 1000L
        if (d > 0) to = to.coerceAtMost(d - 1_000)
        target = to.coerceAtLeast(0)
    }
    fun land() { if (target >= 0) { player.seekTo(target); t = target / 1000.0; target = -1L } }
    LaunchedEffect(target) { if (target >= 0) { delay(600); land() } }
    fun dark(was: Boolean) {
        play(false)
        com.favlib.tv.player.Blackout.show { overlayAt = System.currentTimeMillis(); if (was) play(true) }
    }
    // «ريموت الجوال»: jump to a second
    val nowKey = "site:$page"
    LaunchedEffect(player) {
        com.favlib.tv.data.RemoteBus.controls.collect {
            if (it.workKey != null && it.workKey != nowKey) return@collect
            StillWatching.touched()   // answers the question first when it is up
            when (it.kind) {
                "seekCurrent" -> {
                    val end = player.duration
                    player.seekTo((it.startAt * 1000).toLong().coerceAtLeast(0).let { to -> if (end > 0) to.coerceAtMost((end - 1_000).coerceAtLeast(0)) else to })
                    overlayAt = System.currentTimeMillis()
                }
                "pauseCurrent" -> play(false)
                "resumeCurrent" -> { com.favlib.tv.player.Blackout.hide(resume = false); slept = ""; play(true) }
                "blackoutCurrent" -> dark(was = player.playWhenReady)
            }
        }
    }
    // what plays, for the phone's remote. Only once it really started: a dead link says nothing
    val publish = {
        if (watched.intValue > 0 && !failed) com.favlib.tv.data.RemoteBus.nowPlaying.value = com.favlib.tv.data.NowPlaying(
            item = com.favlib.tv.data.WatchItem(nowKey, title, poster = com.favlib.tv.sites.SitePlay.hit(page)?.thumb.orEmpty()),
            pos = player.currentPosition.coerceAtLeast(0) / 1000.0, len = if (player.duration > 0) player.duration / 1000.0 else 0.0,
            playing = player.playWhenReady, updated = System.currentTimeMillis(), page = page)
    }
    LaunchedEffect(player, paused) { publish(); while (true) { delay(5_000); publish() } }
    DisposableEffect(player) {
        onDispose { if (com.favlib.tv.data.RemoteBus.nowPlaying.value?.item?.key == nowKey) com.favlib.tv.data.RemoteBus.nowPlaying.value = null }
    }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) { while (true) { delay(500); now = System.currentTimeMillis() } }
    val show = !panel && !asking && slept.isEmpty() && (now - overlayAt < 4_000 || paused || buffering || target >= 0)
    BackHandler(enabled = panel || asking) { if (asking) asking = false else panel = false }
    LaunchedEffect(panel, asking) { if (!panel && !asking) { delay(40); focus.tryFocus() } }
    // its pictures are read without a second video open: the player lets go of its decoder meanwhile, and goes on after
    LaunchedEffect(asking) { if (asking) player.stop() else if (ready && player.playbackState == Player.STATE_IDLE) player.prepare() }

    Box(
        Modifier.fillMaxSize().background(Color.Black)
            .focusRequester(focus).focusable()
            .onPreviewKeyEvent { e ->
                val k = e.nativeKeyEvent
                if (panel || asking) {
                    // taken here: Compose spends a Back pressed inside the panel on moving the focus out of it
                    if (k.keyCode != AKeyEvent.KEYCODE_BACK) return@onPreviewKeyEvent false
                    if (e.type == KeyEventType.KeyDown && k.repeatCount == 0) { if (asking) asking = false else panel = false }
                    return@onPreviewKeyEvent true
                }
                if (slept.isNotEmpty() && k.keyCode != AKeyEvent.KEYCODE_BACK) {
                    if (e.type == KeyEventType.KeyDown && k.repeatCount == 0) { slept = ""; overlayAt = System.currentTimeMillis() }
                    return@onPreviewKeyEvent true
                }
                val ours = k.keyCode in setOf(AKeyEvent.KEYCODE_DPAD_CENTER, AKeyEvent.KEYCODE_ENTER, AKeyEvent.KEYCODE_DPAD_LEFT,
                    AKeyEvent.KEYCODE_DPAD_RIGHT, AKeyEvent.KEYCODE_DPAD_UP, AKeyEvent.KEYCODE_DPAD_DOWN, AKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                    AKeyEvent.KEYCODE_MEDIA_PLAY, AKeyEvent.KEYCODE_MEDIA_PAUSE, AKeyEvent.KEYCODE_MEDIA_FAST_FORWARD, AKeyEvent.KEYCODE_MEDIA_REWIND)
                if (!ours) return@onPreviewKeyEvent false
                if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent true
                val seen = show
                overlayAt = System.currentTimeMillis()
                val step = if (k.repeatCount > 8) 60 else if (k.repeatCount > 2) 30 else 10
                when (k.keyCode) {
                    AKeyEvent.KEYCODE_DPAD_CENTER, AKeyEvent.KEYCODE_ENTER, AKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                        when {
                            k.repeatCount == 1 && k.keyCode != AKeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> dark(was = !player.playWhenReady)
                            k.repeatCount > 0 -> Unit
                            target >= 0 -> land()
                            else -> play(!player.playWhenReady)
                        }
                    }
                    AKeyEvent.KEYCODE_MEDIA_PLAY -> play(true)
                    AKeyEvent.KEYCODE_MEDIA_PAUSE -> play(false)
                    AKeyEvent.KEYCODE_DPAD_UP -> if (k.repeatCount == 0) panel = true
                    AKeyEvent.KEYCODE_DPAD_RIGHT, AKeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> seek(step)
                    AKeyEvent.KEYCODE_DPAD_LEFT, AKeyEvent.KEYCODE_MEDIA_REWIND -> seek(-step)
                    AKeyEvent.KEYCODE_DPAD_DOWN -> if (seen && k.repeatCount == 0) dark(was = player.playWhenReady)
                    else -> Unit
                }
                true
            },
    ) {
        VideoSurface(player, keepOn = slept.isEmpty(), hdr = watch.hdr)
        InfoLine(watch, Modifier.align(Alignment.TopEnd))
        if (buffering && t < 1) {
            Text("يجهّز الفيديو…", style = MaterialTheme.typography.titleMedium, color = Color.White, modifier = Modifier.align(Alignment.Center))
        }
        if (show) {
            Box(
                Modifier.fillMaxWidth().align(Alignment.BottomCenter)
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                    .padding(horizontal = 48.dp, vertical = 28.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.PlayCircle, null, tint = Fav.gold, modifier = Modifier.size(22.dp))
                        Spacer(Modifier.width(8.dp))
                        val q = player.videoSize.height.let { if (it > 0) "${it}p" else media.label }
                        Text(siteHost(page) + " · مشغّل التطبيق" + (if (q.isNotEmpty()) " · $q" else ""),
                            style = MaterialTheme.typography.labelLarge, color = Fav.gold)
                    }
                    if (title.isNotBlank()) Text(title, style = MaterialTheme.typography.titleLarge, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (dur > 0) {
                        val at = if (target >= 0) target / 1000.0 else t
                        if (target >= 0) StoryBox(com.favlib.tv.sites.Story.at(media.story, at), clockText(at), media.headers,
                            Modifier.align(androidx.compose.ui.BiasAlignment.Horizontal((at / dur * 2 - 1).toFloat().coerceIn(-0.98f, 0.98f))))
                        Box(Modifier.fillMaxWidth().height(5.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(3.dp))) {
                            Box(Modifier.fillMaxWidth((at / dur).toFloat().coerceIn(0f, 1f)).height(5.dp).background(Fav.gold, RoundedCornerShape(3.dp)))
                        }
                        Text("${clockText(t)} / ${clockText(dur)}" + if (paused) "  ·  موقوف" else "",
                            style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.85f))
                    }
                    Text("OK تشغيل/إيقاف  ·  ◀ ▶ عشر ثواني (اضغط مطوّل أسرع)  ·  ▲ المزيد  ·  ▼ تعتيم  ·  رجوع للخروج",
                        style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f))
                }
            }
        }
        if (panel) SitePanel(watch, page, copies, speed,
            onCopy = { c -> panel = false; if (c.page != page) onCopy(c, player.currentPosition / 1000.0) },
            onSpeed = { speed = it; player.setPlaybackSpeed(it) },
            onSleep = { SleepTimer.set(it) },
            onDark = { panel = false; dark(was = player.playWhenReady) },
            onWhatIs = { panel = false; asking = true })
        if (asking) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.75f)), contentAlignment = Alignment.Center) {
            WhatIsCard(page, title, who, media) { asking = false }
        }
        if (slept.isNotEmpty()) SleptCard(slept)
    }
}

@androidx.annotation.OptIn(UnstableApi::class)
private fun buildPlayer(ctx: Context, media: SiteMedia): ExoPlayer {
    val renderers = DefaultRenderersFactory(ctx).setEnableDecoderFallback(true)
        .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
    val load = DefaultLoadControl.Builder()
        .setBufferDurationsMs(10_000, 25_000, 2_000, 4_000)
        .setTargetBufferBytes(24 * 1024 * 1024)
        .setPrioritizeTimeOverSizeThresholds(false)
        .build()
    val ua = media.headers["User-Agent"] ?: Sites.DESKTOP_UA
    // the site's client: its cookie jar answers the CDN's cookies; our headers ride on every segment request
    val ds = OkHttpDataSource.Factory(media.client()).setUserAgent(ua)
        .setDefaultRequestProperties(media.headers.filterKeys { !it.equals("User-Agent", true) && !it.equals("Cookie", true) })
    val item = MediaItem.Builder().setUri(media.url)
    val path = media.url.substringBefore('?').lowercase()
    if (media.hls || path.endsWith(".m3u8")) item.setMimeType(MimeTypes.APPLICATION_M3U8)
    else if (path.endsWith(".mpd")) item.setMimeType(MimeTypes.APPLICATION_MPD)
    runCatching { HeroPlayback.releaseAll() }   // 2 GB TV: free the home preview decoder first
    return ExoPlayer.Builder(ctx, renderers).setLoadControl(load).build().also {
        it.trackSelectionParameters = it.trackSelectionParameters.buildUpon().setMaxVideoSize(1920, 1080).setForceHighestSupportedBitrate(true).build()
        it.setMediaSource(DefaultMediaSourceFactory(ds).createMediaSource(item.build()))
    }
}

internal fun siteHost(u: String) = (android.net.Uri.parse(u).host ?: u).removePrefix("www.")

internal fun clockText(sec: Double): String {
    val s = sec.toInt().coerceAtLeast(0)
    val h = s / 3600; val m = (s % 3600) / 60; val ss = s % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, ss) else "%d:%02d".format(m, ss)
}
