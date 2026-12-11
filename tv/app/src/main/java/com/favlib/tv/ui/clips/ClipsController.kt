package com.favlib.tv.ui.clips

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.util.Log
import android.view.TextureView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import com.favlib.tv.clips.ClipPrefs
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipRepo
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** Small shared OkHttp + media source builder for clips (headers per clip: User-Agent / Referer …). */
@androidx.annotation.OptIn(UnstableApi::class)
internal object ClipSources {
    const val UA = "Mozilla/5.0 (Linux; Android 11; TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    private val http: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(20, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .retryOnConnectionFailure(true)
            .build()
    }

    /** Headers the HTTP stack sets itself: a copy from the phone would break ranges / gzip / the host. */
    private val NOT_FORWARDED = setOf("user-agent", "host", "range", "content-length", "accept-encoding", "connection", "transfer-encoding")

    fun source(c: Clip): MediaSource {
        val ua = c.headers.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value?.takeIf { it.isNotBlank() } ?: UA
        val props = c.headers.filterKeys { it.isNotBlank() && it.lowercase() !in NOT_FORWARDED }
        val ds = OkHttpDataSource.Factory(http).setUserAgent(ua).setDefaultRequestProperties(props)
        val b = MediaItem.Builder().setUri(c.url.trim()).setMediaId(c.id)
        val path = c.url.substringBefore('?').lowercase()
        if (path.endsWith(".m3u8") || path.endsWith(".m3u")) b.setMimeType(MimeTypes.APPLICATION_M3U8)
        return DefaultMediaSourceFactory(ds).createMediaSource(b.build())
    }

    /** Short clips need little buffer: keeps two players well inside a ~2 GB TV. */
    fun player(ctx: Context): ExoPlayer {
        val renderers = DefaultRenderersFactory(ctx)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(2_500, 12_000, 1_000, 1_500)
            .setTargetBufferBytes(12 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        return ExoPlayer.Builder(ctx, renderers).setLoadControl(load).build()
    }
}

/** Failure lines for logcat (CI): the error code name and the host only — never the URL path / query or headers. */
internal object ClipLog {
    private const val TAG = "FavClips"

    fun host(url: String): String = runCatching { Uri.parse(url.trim()).host }.getOrNull().orEmpty().ifEmpty { "?" }

    @androidx.annotation.OptIn(UnstableApi::class)
    fun error(what: String, c: Clip?, e: PlaybackException) {
        val http = (e.cause as? HttpDataSource.InvalidResponseCodeException)?.responseCode
        val cause = e.cause?.javaClass?.simpleName.orEmpty()
        runCatching {
            Log.w(TAG, "$what ${e.errorCodeName} host=${host(c?.url.orEmpty())}" + (if (http != null) " http=$http" else "") + (if (cause.isNotEmpty()) " cause=$cause" else ""))
        }
    }

    fun timeout(c: Clip?, ms: Long, buffering: Boolean) {
        runCatching { Log.w(TAG, "no first frame after ${ms / 1000}s host=${host(c?.url.orEmpty())} buffering=$buffering") }
    }

    fun note(msg: String) { runCatching { Log.w(TAG, msg) } }
}

/**
 * Plays the clips feed with at most two ExoPlayers: the current one and one preloading the next clip.
 * Moving forward swaps them, so the next clip usually starts at once. Everything runs on the main thread.
 * Any decoder error drops to a single player for the rest of the visit (weak TVs and emulators often can
 * not run two video decoders at once).
 */
@androidx.annotation.OptIn(UnstableApi::class)
internal class ClipsController(context: Context, private val repo: ClipRepo, private val prefs: ClipPrefs) {
    private val ctx = context.applicationContext

    var feed by mutableStateOf<List<Clip>>(emptyList())
        private set
    var tab by mutableIntStateOf(0)
        private set
    var index by mutableIntStateOf(0)
        private set
    /** +1 when the last move was forward, -1 backward (slide direction). */
    var dir by mutableIntStateOf(1)
        private set
    var playing by mutableStateOf(false)
        private set
    var userPaused by mutableStateOf(false)
        private set
    var buffering by mutableStateOf(false)
        private set
    var firstFrame by mutableStateOf(false)
        private set
    /** width / height of the current video; 0 = unknown yet. */
    var aspect by mutableFloatStateOf(0f)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    var toast by mutableStateOf("")
    var muted by mutableStateOf(prefs.muted)
        private set
    var autoplay by mutableStateOf(prefs.autoplay)
        private set
    /** Every clip of the feed failed. */
    var allFailed by mutableStateOf(false)
        private set

    val current: Clip? get() = feed.getOrNull(index)

    private val players = arrayOfNulls<ExoPlayer>(2)
    private val listeners = arrayOfNulls<Player.Listener>(2)
    private val slotClip = arrayOfNulls<String>(2)
    private val slotAspect = FloatArray(2)
    private var cur = 0
    private var texture: TextureView? = null
    private var preloadOn = true
    private var background = false
    private var closed = false
    private var currentSince = 0L
    private var seenDone = HashSet<String>()
    private var savedPos = 0L
    /** A frame was shown in this visit; until then the network may be cold (longer first-frame timeout). */
    private var anyFrame = false

    // ---------- feed ----------

    fun setFeed(list: List<Clip>, newTab: Int, start: Int = 0, startPosMs: Long = 0L) {
        feed = list
        tab = newTab
        allFailed = false
        userPaused = false
        if (list.isEmpty()) {
            index = 0
            stopAll()
            return
        }
        index = start.coerceIn(0, list.size - 1)
        dir = 1
        val failed = ClipSession.failed
        if (list[index].id in failed) {
            val n = nextPlayable(index, 1, failed)
            if (n < 0) { allFailed = true; stopAll(); return }
            index = n
        }
        loadCurrent(startPosMs)
    }

    /** Jumps to [clip], inserting it at the current place when it is not in the feed. */
    fun jumpTo(clip: Clip) {
        val i = feed.indexOfFirst { it.id == clip.id }
        if (i >= 0) {
            dir = if (i >= index) 1 else -1
            index = i
        } else {
            val l = feed.toMutableList()
            val at = if (feed.isEmpty()) 0 else (index + 1).coerceAtMost(feed.size)
            l.add(at, clip)
            feed = l
            dir = 1
            index = at
        }
        allFailed = false
        userPaused = false
        loadCurrent(0L)
    }

    private fun nextPlayable(from: Int, step: Int, failed: Set<String>): Int {
        val n = feed.size
        if (n == 0) return -1
        var i = from
        repeat(n) {
            i = Math.floorMod(i + step, n)
            if (feed[i].id !in failed) return i
        }
        return -1
    }

    /** Up / down. Wraps around at the ends; failed clips are skipped. */
    fun go(step: Int) {
        if (feed.isEmpty() || closed) return
        val failed = ClipSession.failed
        val n = nextPlayable(index, step, failed)
        if (n < 0) { allFailed = true; stopAll(); return }
        if (step > 0 && n <= index && feed.size > 1) toast = "رجعنا لأول المقاطع"
        dir = if (step >= 0) 1 else -1
        index = n
        userPaused = false
        loadCurrent(0L)
    }

    fun retryAll() {
        ClipSession.clearFailed()
        allFailed = false
        if (feed.isNotEmpty()) loadCurrent(0L)
    }

    // ---------- players ----------

    private fun playerAt(slot: Int): ExoPlayer {
        players[slot]?.let { return it }
        val p = ClipSources.player(ctx)
        val l = SlotListener(slot)
        p.addListener(l)
        p.volume = if (muted) 0f else 1f
        p.repeatMode = if (autoplay) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
        players[slot] = p
        listeners[slot] = l
        return p
    }

    private fun loadCurrent(startPosMs: Long) {
        if (background || closed) { savedPos = startPosMs; return }
        val c = current ?: return
        firstFrame = false
        buffering = true
        positionMs = startPosMs
        durationMs = (c.dur * 1000).toLong().coerceAtLeast(0L)
        aspect = if (c.w > 0 && c.h > 0) c.w.toFloat() / c.h.toFloat() else 0f
        currentSince = SystemClock.elapsedRealtime()

        val other = 1 - cur
        val old = players[cur]
        if (slotClip[other] == c.id && players[other] != null) {
            // The preloaded player already has this clip: swap.
            old?.let { it.playWhenReady = false; texture?.let { t -> it.clearVideoTextureView(t) } }
            cur = other
            val p = playerAt(cur)
            if (slotAspect[cur] > 0f) aspect = slotAspect[cur]
            texture?.let { p.setVideoTextureView(it) }
            if (startPosMs > 0) p.seekTo(startPosMs) else if (p.currentPosition > 0) p.seekTo(0)
            p.playWhenReady = !userPaused
            if (p.playbackState == Player.STATE_IDLE) p.prepare()
        } else {
            val p = playerAt(cur)
            texture?.let { p.setVideoTextureView(it) }
            slotClip[cur] = c.id
            slotAspect[cur] = 0f
            p.setMediaSource(ClipSources.source(c), startPosMs.coerceAtLeast(0L))
            p.prepare()
            p.playWhenReady = !userPaused
        }
        val p = players[cur]
        playing = p?.isPlaying == true
        preloadNext()
    }

    private fun preloadNext() {
        if (!preloadOn || feed.size < 2) return
        val n = nextPlayable(index, 1, ClipSession.failed)
        if (n < 0 || n == index) return
        val c = feed[n]
        val slot = 1 - cur
        if (slotClip[slot] == c.id && players[slot] != null) return
        val p = playerAt(slot)
        texture?.let { p.clearVideoTextureView(it) }
        p.playWhenReady = false
        slotClip[slot] = c.id
        slotAspect[slot] = 0f
        runCatching {
            p.setMediaSource(ClipSources.source(c))
            p.prepare()
        }
    }

    fun attach(tv: TextureView) {
        if (texture === tv) return
        texture?.let { old -> players[cur]?.clearVideoTextureView(old) }
        texture = tv
        players[cur]?.setVideoTextureView(tv)
        // The first clip is usually prepared before the view exists (no surface yet): its first-frame
        // timeout counts from when it can actually show a frame.
        if (!firstFrame) currentSince = SystemClock.elapsedRealtime()
    }

    fun detach(tv: TextureView) {
        if (texture !== tv) return
        players.forEach { it?.clearVideoTextureView(tv) }
        texture = null
    }

    private fun stopAll() {
        players.forEach { it?.let { p -> p.playWhenReady = false; p.stop(); p.clearMediaItems() } }
        slotClip[0] = null
        slotClip[1] = null
        playing = false
        buffering = false
    }

    private fun releaseAll() {
        for (i in 0..1) {
            val p = players[i] ?: continue
            listeners[i]?.let { p.removeListener(it) }
            texture?.let { p.clearVideoTextureView(it) }
            p.release()
            players[i] = null
            listeners[i] = null
            slotClip[i] = null
        }
        playing = false
    }

    // ---------- controls ----------

    fun togglePause() {
        val p = players[cur] ?: return
        userPaused = !userPaused
        p.playWhenReady = !userPaused
        if (!userPaused) currentSince = SystemClock.elapsedRealtime()
    }

    fun resume() {
        if (!userPaused) return
        togglePause()
    }

    fun seekBy(ms: Long) {
        val p = players[cur] ?: return
        val len = p.duration
        var to = p.currentPosition + ms
        if (len > 0) to = to.coerceAtMost(len - 500)
        p.seekTo(to.coerceAtLeast(0L))
        positionMs = p.currentPosition
    }

    fun toggleMute() {
        muted = !muted
        prefs.muted = muted
        players.forEach { it?.volume = if (muted) 0f else 1f }
    }

    fun toggleAutoplay() {
        autoplay = !autoplay
        prefs.autoplay = autoplay
        players.forEach { it?.repeatMode = if (autoplay) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE }
    }

    fun toggleLike(): Boolean {
        val c = current ?: return false
        val on = repo.marks.value[c.id]?.like != true
        repo.setLike(c.id, on)
        return on
    }

    fun toggleSave(): Boolean {
        val c = current ?: return false
        val on = repo.marks.value[c.id]?.save != true
        repo.setSave(c.id, on)
        return on
    }

    /** Called every 500 ms by the screen: position, seen marking (70 % or 15 s) and the first-frame timeout (15 s for the first clip, then 8 s). */
    fun tick() {
        val p = players[cur] ?: return
        val c = current ?: return
        positionMs = p.currentPosition.coerceAtLeast(0L)
        val len = p.duration
        if (len > 0) durationMs = len
        if (c.id !in seenDone) {
            val pos = positionMs
            if (pos >= 15_000 || (durationMs > 0 && pos >= durationMs * 7 / 10 && firstFrame)) {
                seenDone.add(c.id)
                repo.markSeen(c.id)
            }
        }
        val limit = if (anyFrame) FIRST_FRAME_MS else COLD_FIRST_FRAME_MS
        if (!firstFrame && !userPaused && !background && SystemClock.elapsedRealtime() - currentSince > limit) {
            ClipLog.timeout(c, limit, buffering)
            failCurrent()
        }
    }

    private fun failCurrent() {
        val c = current ?: return
        ClipSession.fail(c.id)
        slotClip[cur] = null
        players[cur]?.let { it.playWhenReady = false; it.stop() }
        toast = "المقطع ما اشتغل — أنتقل للي بعده"
        go(if (dir < 0) -1 else 1)
    }

    private fun onEnded(slot: Int) {
        if (slot != cur) return
        if (autoplay) go(1) else players[cur]?.let { it.seekTo(0); it.playWhenReady = !userPaused }
    }

    private inner class SlotListener(val slot: Int) : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (slot != cur) return
            buffering = playbackState == Player.STATE_BUFFERING
            if (playbackState == Player.STATE_READY) {
                val len = players[slot]?.duration ?: 0L
                if (len > 0) durationMs = len
            }
            if (playbackState == Player.STATE_ENDED) onEnded(slot)
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (slot == cur) playing = isPlaying
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width <= 0 || videoSize.height <= 0) return
            val a = videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height
            slotAspect[slot] = a
            if (slot == cur) aspect = a
        }

        override fun onRenderedFirstFrame() {
            if (slot == cur) { firstFrame = true; anyFrame = true }
        }

        override fun onPlayerError(error: PlaybackException) {
            val id = slotClip[slot]
            ClipLog.error(if (slot == cur) "clip failed" else "preload failed", feed.firstOrNull { it.id == id }, error)
            // Any decoder (4xxx) or audio-track init error: two players at once may be too much for this device.
            val decoderTrouble = error.errorCode in 4000..4999 ||
                error.errorCode == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED
            if (decoderTrouble && preloadOn) {
                // Weak TVs may not open two video decoders: stop preloading for this visit and retry plainly.
                ClipLog.note("decoder trouble: single player from now on")
                preloadOn = false
                val other = 1 - cur
                players[other]?.let { p -> listeners[other]?.let { p.removeListener(it) }; p.release() }
                players[other] = null
                listeners[other] = null
                slotClip[other] = null
                if (slot == cur) { slotClip[cur] = null; loadCurrent(0L) }
                return
            }
            if (slot != cur) {
                // The preloaded clip is broken: remember it so it is skipped.
                if (id != null) ClipSession.fail(id)
                slotClip[slot] = null
                return
            }
            failCurrent()
        }
    }

    // ---------- lifecycle ----------

    fun onBackground() {
        if (background) return
        background = true
        savedPos = players[cur]?.currentPosition ?: positionMs
        releaseAll()
    }

    fun onForeground() {
        if (!background || closed) return
        background = false
        if (feed.isNotEmpty() && !allFailed) loadCurrent(savedPos)
    }

    /** Position to come back to (Back from a work / performer page). */
    fun position(): Long = players[cur]?.currentPosition ?: positionMs

    fun close() {
        closed = true
        releaseAll()
        texture = null
    }

    private companion object {
        const val FIRST_FRAME_MS = 8_000L
        /** The first clip of a visit: DNS / TLS / a cold CDN on a weak TV or emulator. */
        const val COLD_FIRST_FRAME_MS = 15_000L
    }
}
