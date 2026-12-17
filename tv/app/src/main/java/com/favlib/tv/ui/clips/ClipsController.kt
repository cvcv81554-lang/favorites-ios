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

    /** Short clips need little buffer: limit memory on a 2 GB TV. */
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

/** A single decoder owns the texture. Only the current generation can advance the feed. */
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

    private var player: ExoPlayer? = null
    private var listener: Player.Listener? = null
    private var texture: TextureView? = null
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())
    private var generation = 0L
    private var lastMovement = 0L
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

    private fun loadCurrent(startPosMs: Long) {
        if (background || closed) { savedPos = startPosMs; return }
        val c = current ?: return
        stopAll()
        val ticket = generation
        positionMs = startPosMs
        durationMs = (c.dur * 1000).toLong().coerceAtLeast(0L)
        aspect = if (c.w > 0 && c.h > 0) c.w.toFloat() / c.h.toFloat() else 0f
        currentSince = SystemClock.elapsedRealtime()
        lastMovement = currentSince
        buffering = true
        // Coalesce rapid remote presses. No stale player is audible while the card changes.
        handler.postDelayed({
            if (ticket != generation || background || closed) return@postDelayed
            try {
                val p = player ?: ClipSources.player(ctx).also { player = it }
                p.volume = if (muted) 0f else 1f
                p.repeatMode = if (autoplay) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
                listener = ClipListener(ticket).also { p.addListener(it) }
                texture?.let { p.setVideoTextureView(it) }
                p.setMediaSource(ClipSources.source(c), startPosMs.coerceAtLeast(0L))
                p.prepare()
                p.playWhenReady = !userPaused && texture != null
            } catch (_: RuntimeException) {
                ClipLog.note("Unable to prepare clip")
                releaseAll()
                failCurrent()
            }
        }, 125L)
    }

    fun attach(tv: TextureView) {
        if (texture === tv) return
        texture?.let { old -> player?.clearVideoTextureView(old) }
        texture = tv
        player?.setVideoTextureView(tv)
        if (!userPaused && !background && listener != null) player?.play()
        // The first clip is usually prepared before the view exists (no surface yet): its first-frame
        // timeout counts from when it can actually show a frame.
        if (!firstFrame) currentSince = SystemClock.elapsedRealtime()
    }

    fun detach(tv: TextureView) {
        if (texture !== tv) return
        player?.pause()
        player?.clearVideoTextureView(tv)
        texture = null
    }

    private fun stopAll() {
        generation++
        handler.removeCallbacksAndMessages(null)
        player?.let { p ->
            listener?.let { p.removeListener(it) }
            p.pause()
            p.stop()
            p.clearMediaItems()
        }
        listener = null
        playing = false
        firstFrame = false
        buffering = false
    }

    private fun releaseAll() {
        stopAll()
        player?.let { p ->
            texture?.let { p.clearVideoTextureView(it) }
            p.release()
        }
        player = null
    }

    // ---------- controls ----------

    fun togglePause() {
        userPaused = !userPaused
        if (listener != null) player?.playWhenReady = !userPaused && texture != null
        if (!userPaused) currentSince = SystemClock.elapsedRealtime()
    }

    fun resume() {
        if (!userPaused) return
        togglePause()
    }

    fun seekBy(ms: Long) {
        val p = player ?: return
        val len = p.duration
        var to = p.currentPosition + ms
        if (len > 0) to = to.coerceAtMost(len - 500)
        p.seekTo(to.coerceAtLeast(0L))
        positionMs = p.currentPosition
    }

    fun toggleMute() {
        muted = !muted
        prefs.muted = muted
        player?.volume = if (muted) 0f else 1f
    }

    fun toggleAutoplay() {
        autoplay = !autoplay
        prefs.autoplay = autoplay
        player?.repeatMode = if (autoplay) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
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
        val p = player ?: return
        val c = current ?: return
        if (listener == null) return
        val now = SystemClock.elapsedRealtime()
        if (p.currentPosition != positionMs || userPaused || !p.playWhenReady) lastMovement = now
        if (firstFrame && now - lastMovement > 20_000L) { failCurrent(); return }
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
        toast = "المقطع ما اشتغل — أنتقل للي بعده"
        go(if (dir < 0) -1 else 1)
    }

    private inner class ClipListener(val ticket: Long) : Player.Listener {
        private fun valid() = generation == ticket && !closed && !background
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (!valid()) return
            buffering = playbackState == Player.STATE_BUFFERING
            if (playbackState == Player.STATE_ENDED && autoplay) {
                handler.post { if (valid() && !userPaused) go(1) }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (valid()) playing = isPlaying
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (!valid() || videoSize.width <= 0 || videoSize.height <= 0) return
            val pixelRatio = videoSize.pixelWidthHeightRatio.takeIf { it.isFinite() && it > 0f } ?: 1f
            val raw = videoSize.width.toFloat() * pixelRatio / videoSize.height
            aspect = if (videoSize.unappliedRotationDegrees % 180 != 0) 1f / raw else raw
        }

        override fun onRenderedFirstFrame() {
            if (valid()) { firstFrame = true; anyFrame = true; lastMovement = SystemClock.elapsedRealtime() }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (!valid()) return
            ClipLog.error("clip failed", current, error)
            handler.post {
                if (valid()) {
                    if (error.errorCode in 4000..4999 || error.errorCode == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED) releaseAll()
                    failCurrent()
                }
            }
        }
    }

    // ---------- lifecycle ----------

    fun onBackground() {
        if (background) return
        background = true
        savedPos = player?.currentPosition ?: positionMs
        releaseAll()
    }

    fun onForeground() {
        if (!background || closed) return
        background = false
        if (feed.isNotEmpty() && !allFailed) loadCurrent(savedPos)
    }

    /** Position to come back to (Back from a work / performer page). */
    fun position(): Long = player?.currentPosition ?: positionMs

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
