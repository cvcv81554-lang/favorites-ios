package com.favlib.tv.ui.clips

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.TextureView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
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
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipFocus
import com.favlib.tv.clips.ClipPrefs
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipWall
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipRepo
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.player.SleepTimer
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/** Small shared OkHttp + media source builder for clips (headers per clip: User-Agent / Referer …). */
@androidx.annotation.OptIn(UnstableApi::class)
internal object ClipSources {
    const val UA = "Mozilla/5.0 (Linux; Android 11; TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    private val http: OkHttpClient by lazy {
        // shares the app's one connection pool + dispatcher (sockets, TLS sessions, idle threads)
        com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(0, TimeUnit.SECONDS)
            .addInterceptor(com.favlib.tv.cloud.MegaClient.media)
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
        if (c.to > c.from) b.setClippingConfiguration(
            MediaItem.ClippingConfiguration.Builder().setStartPositionMs((c.from * 1000).toLong()).setEndPositionMs((c.to * 1000).toLong()).build(),
        )
        val path = c.url.substringBefore('?').lowercase()
        if (path.endsWith(".m3u8") || path.endsWith(".m3u")) b.setMimeType(MimeTypes.APPLICATION_M3U8)
        return DefaultMediaSourceFactory(ds).createMediaSource(b.build())
    }

    /**
     * The one clips player: small buffers, at most 1080p (a weak ~2 GB TV). Audio focus is not requested
     * (same as the work player): a TV that refuses it would never start a clip.
     */
    fun player(ctx: Context): ExoPlayer {
        val renderers = DefaultRenderersFactory(ctx)
            .setEnableDecoderFallback(true)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(2_500, 12_000, 1_000, 1_500)
            .setTargetBufferBytes(12 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        val audio = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build()
        val p = ExoPlayer.Builder(ctx, renderers).setLoadControl(load).setAudioAttributes(audio, false).build()
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon().setMaxVideoSize(1920, 1080).build()
        return p
    }
}

/** logcat lines (tag FavClips): states, error code names and the host only — never a URL path / query or headers. */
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

    fun state(from: ClipState, to: ClipState, index: Int, c: Clip?, why: String) {
        runCatching { Log.i(TAG, "state $from>$to #$index src=${c?.src.orEmpty()} host=${host(c?.url.orEmpty())} $why") }
    }

    fun note(msg: String) { runCatching { Log.w(TAG, msg) } }
}

/**
 * The clips screen's playback states. Only one clip at a time can be in WAITING / LOADING / PLAYING / PAUSED.
 * WAITING = the card changed and the load is debounced (nothing audible, the old clip is already silent).
 */
internal enum class ClipState { IDLE, WAITING, LOADING, PLAYING, PAUSED, FAILED, BACKGROUND, CLOSED }

/**
 * Plays the clips feed with ONE ExoPlayer for the whole visit (a weak TV can not run two video decoders):
 * the next clip is set on the same player (`setMediaSource`), the TextureView is attached once, a single
 * listener ignores anything that is not about the clip on screen, rapid Up / Down presses are coalesced
 * (only the clip you stop on loads), failures skip to the next clip (a short chain of failures stops and
 * offers a retry instead of spinning through the feed), and the player is released in the background.
 * Everything runs on the main thread.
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
    /** What stands side by side ([ClipWall]); a range of [feed] each. */
    var rows by mutableStateOf<List<IntRange>>(emptyList())
        private set
    var wall by mutableStateOf(prefs.wall)
        private set
    /** An upright clip that turned out to be wide: it takes the whole screen while it is the current one. */
    private var wideId by mutableStateOf("")
    val row: IntRange get() = rows.firstOrNull { index in it } ?: index..index
    /** The current clip has the screen for itself. */
    val solo: Boolean get() = row.first == row.last || current?.id == wideId
    /** +1 when the last move was forward, -1 backward (slide direction). */
    var dir by mutableIntStateOf(1)
        private set
    /** The last move came right after another one: the screen swaps pages without the slide (no pile-up). */
    var quickNav by mutableStateOf(false)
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
    /** Every clip of the feed failed (or a chain of failures in a row: the network is probably down). */
    var allFailed by mutableStateOf(false)
        private set
    var state by mutableStateOf(ClipState.IDLE)
        private set

    /** «جلسة»، a line that plays by itself: goes on whatever «تشغيل متواصل» says, and nothing stays too long ([ClipFocus.stay]). */
    var handsFree by mutableStateOf(false)
        private set
    /** Why it stopped by itself («مؤقت النوم»), "" = it didn't. */
    var slept by mutableStateOf("")
        private set
    /** Times the current clip came to its end and started again. */
    private var loops = 0
    /** The furthest place he has met; what comes after it may still change. */
    var met = 0
        private set
    /** A clip was really shown and left: how far it was seen (0…, more than 1 = again) and for how many seconds. */
    var onLeft: (Clip, Double, Double) -> Unit = { _, _, _ -> }

    private val goesOn: Boolean get() = autoplay || handsFree
    val current: Clip? get() = feed.getOrNull(index)

    private var player: ExoPlayer? = null
    private val listener = Listener()
    private var texture: TextureView? = null
    private val handler = Handler(Looper.getMainLooper())
    /** Token of this controller's delayed runnables (so only ours are removed). */
    private val token = Any()
    /** Bumped on every clip change / stop: callbacks of an older load are ignored. */
    private var generation = 0L
    /** Generation whose clip is set on the player; -1 = nothing loaded. */
    private var loadedGen = -1L
    private var lastNavAt = 0L
    private var background = false
    private var closed = false
    private var currentSince = 0L
    private var bufferingSince = 0L
    private val seenDone = HashSet<String>()
    private var savedPos = 0L
    /** A frame was shown in this visit; until then the network may be cold (longer first-frame timeout). */
    private var anyFrame = false
    /** Clips that failed one after another without a frame in between. */
    private var failChain = 0
    /** The clip already retried once after a decoder error (another app or screen may have held the decoder). */
    private var decoderRetried: String? = null

    private fun loaded(): Boolean = loadedGen == generation && player != null

    private fun wantPlay(): Boolean = !userPaused && texture != null && !background && !closed

    private fun moveTo(to: ClipState, why: String = "") {
        val from = state
        if (from == to) return
        state = to
        ClipLog.state(from, to, index, current, why)
    }

    // ---------- feed ----------

    private fun lay(list: List<Clip>) {
        feed = list
        rows = if (wall) ClipWall.rows(list) else ClipWall.singles(list)
        settle()
    }

    /** The rows were cut anew: [met] ends where a row ends, or [layAfter] would cut the row he is in. */
    private fun settle() { met = rows.firstOrNull { met in it }?.last ?: 0 }

    /** What comes after [met] is new; the rows he has seen stay as they were. */
    private fun layAfter(tail: List<Clip>) {
        val from = met + 1
        val kept = rows.filter { it.last < from }
        feed = feed.take(from) + tail
        rows = kept + (if (wall) ClipWall.rows(tail) else ClipWall.singles(tail)).map { it.first + from..it.last + from }
    }

    /** «ثلاثة جنب بعض» on or off; the clip goes on. */
    fun toggleWall() {
        wall = !wall
        prefs.wall = wall
        rows = if (wall) ClipWall.rows(feed) else ClipWall.singles(feed)
        settle()
    }

    /** More clips after the ones he has met: nothing he has seen moves. */
    fun mixIn(more: List<Clip>) {
        if (feed.isEmpty() || closed) return
        val ids = feed.mapTo(HashSet()) { it.id }
        val new = more.filter { it.id !in ids }
        if (new.isNotEmpty()) layAfter(ClipWall.mixIn(feed.drop(met + 1), new, from = 0))
    }

    /** One clip right after what he has met. */
    fun insertNext(c: Clip) {
        if (feed.isEmpty() || closed || feed.any { it.id == c.id }) return
        layAfter(listOf(c) + feed.drop(met + 1))
    }

    /** Copies found meanwhile: out of what he has not met yet. */
    fun drop(ids: Set<String>) {
        if (closed || feed.drop(met + 1).none { it.id in ids }) return
        layAfter(feed.drop(met + 1).filter { it.id !in ids })
    }

    /** «نسخة ثانية» in the place of the clip on the screen. */
    fun swap(c: Clip) {
        if (index !in feed.indices) return
        feed = feed.toMutableList().also { it[index] = c }
        userPaused = false
        loadCurrent(0L)
    }

    /** The timer ran out or nobody answered: it stops where it is, the TV may switch its screen off. */
    fun sleep(why: String) {
        if (!userPaused) togglePause()
        slept = why
    }
    fun wake() { slept = "" }

    private fun left() {
        val c = current ?: return
        if (!firstFrame || !loaded()) return
        val pos = position().coerceAtLeast(0L)
        val secs = (loops * durationMs + pos) / 1000.0
        if (durationMs > 0) onLeft(c, (loops * durationMs + pos).toDouble() / durationMs, secs)
    }

    fun setFeed(list: List<Clip>, newTab: Int, start: Int = 0, startPosMs: Long = 0L, byItself: Boolean = false) {
        lay(list)
        tab = newTab
        handsFree = byItself
        slept = ""
        met = 0
        allFailed = false
        userPaused = false
        failChain = 0
        if (list.isEmpty()) {
            index = 0
            stopPlayback(ClipState.IDLE, "empty feed")
            return
        }
        index = start.coerceIn(0, list.size - 1)
        dir = 1
        quickNav = false
        val failed = ClipSession.failed
        if (list[index].id in failed) {
            val n = nextPlayable(index, 1, failed)
            if (n < 0) { allFailed = true; stopPlayback(ClipState.FAILED, "all failed"); return }
            index = n
        }
        loadCurrent(startPosMs)
    }

    /** Jumps to [clip], inserting it at the current place when it is not in the feed. */
    fun jumpTo(clip: Clip) {
        left()
        val i = feed.indexOfFirst { it.id == clip.id }
        if (i >= 0) {
            dir = if (i >= index) 1 else -1
            index = i
        } else {
            val l = feed.toMutableList()
            val at = if (feed.isEmpty()) 0 else (row.last + 1).coerceAtMost(feed.size)   // never into the row he is in
            l.add(at, clip)
            lay(l)
            dir = 1
            index = at
        }
        allFailed = false
        userPaused = false
        failChain = 0
        quickNav = false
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

    /** Up / down from the remote. Wraps around at the ends; failed clips are skipped. */
    fun go(step: Int) {
        failChain = 0
        left()
        move(step)
    }

    /** The next or the last row, at its first clip. */
    fun goRow(step: Int) {
        failChain = 0
        left()
        val r = row
        val failed = ClipSession.failed
        if (step > 0) { move(1, from = r.last); return }
        val i = rows.indexOf(r)
        val up = rows.getOrNull(if (i > 0) i - 1 else rows.lastIndex)
        val first = up?.firstOrNull { feed[it].id !in failed }
        if (first == null) move(-1, from = r.first) else move(-1, to = first)
    }

    private fun move(step: Int, from: Int = index, to: Int? = null) {
        if (feed.isEmpty() || closed) return
        val failed = ClipSession.failed
        val n = to ?: nextPlayable(from, step, failed)
        if (n < 0) { allFailed = true; stopPlayback(ClipState.FAILED, "all failed"); return }
        if (step > 0 && n <= index && feed.size > 1) toast = "رجعنا لأول المقاطع"
        val now = SystemClock.elapsedRealtime()
        quickNav = now - lastNavAt < QUICK_NAV_MS
        lastNavAt = now
        dir = if (step >= 0) 1 else -1
        index = n
        userPaused = false
        loadCurrent(0L)
    }

    fun retryAll() {
        ClipSession.clearFailed(prefs)
        allFailed = false
        failChain = 0
        if (feed.isNotEmpty()) loadCurrent(0L)
    }

    // ---------- the player ----------

    private fun ensurePlayer(): ExoPlayer {
        player?.let { return it }
        // never two video decoders: a work page's trailer may still be fading out
        runCatching { HeroPlayback.releaseAll() }
        val p = ClipSources.player(ctx)
        p.addListener(listener)
        p.volume = if (muted) 0f else 1f
        p.repeatMode = if (goesOn) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
        texture?.let { p.setVideoTextureView(it) }
        player = p
        ClipLog.note("player created")
        return p
    }

    /**
     * Shows the current clip: the old one goes silent at once; the new one loads after a short pause so a run
     * of Up / Down presses loads only the clip the viewer stops on.
     */
    private fun loadCurrent(startPosMs: Long) {
        met = maxOf(met, row.last)
        loops = 0
        if (background || closed) { savedPos = startPosMs; return }
        val c = current ?: return
        generation++
        val ticket = generation
        handler.removeCallbacksAndMessages(token)
        player?.playWhenReady = false
        playing = false
        firstFrame = false
        buffering = true
        positionMs = startPosMs.coerceAtLeast(0L)
        durationMs = (c.dur * 1000).toLong().coerceAtLeast(0L)
        aspect = if (c.w > 0 && c.h > 0) c.w.toFloat() / c.h.toFloat() else 0f
        wideId = ""
        moveTo(ClipState.WAITING)
        val delay = if (quickNav) QUICK_LOAD_DELAY_MS else LOAD_DELAY_MS
        handler.postAtTime({ start(ticket, c, startPosMs) }, token, SystemClock.uptimeMillis() + delay)
    }

    private fun start(ticket: Long, c: Clip, startPosMs: Long) {
        if (ticket != generation || background || closed || current?.id != c.id) return
        try {
            val p = ensurePlayer()
            p.volume = if (muted) 0f else 1f
            p.repeatMode = if (goesOn) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
            p.setMediaSource(ClipSources.source(c), startPosMs.coerceAtLeast(0L))
            loadedGen = ticket
            p.prepare()
            p.playWhenReady = wantPlay()
            currentSince = SystemClock.elapsedRealtime()
            bufferingSince = 0L
            moveTo(ClipState.LOADING)
        } catch (e: Exception) {
            ClipLog.note("unable to prepare clip: ${e.javaClass.simpleName}")
            releasePlayer()
            skipFailed(c, dead = false)
        }
    }

    fun attach(tv: TextureView) {
        if (texture === tv) return
        texture?.let { old -> runCatching { player?.clearVideoTextureView(old) } }
        texture = tv
        player?.setVideoTextureView(tv)
        if (loaded()) player?.playWhenReady = wantPlay()
        // The first clip is usually prepared before the view exists (no surface yet): its first-frame
        // timeout counts from when it can actually show a frame.
        if (!firstFrame) currentSince = SystemClock.elapsedRealtime()
    }

    fun detach(tv: TextureView) {
        if (texture !== tv) return
        player?.playWhenReady = false
        runCatching { player?.clearVideoTextureView(tv) }
        texture = null
    }

    /** Stops the clip (nothing loaded, nothing audible); the player itself is kept for the next clip. */
    private fun stopPlayback(to: ClipState, why: String) {
        generation++
        handler.removeCallbacksAndMessages(token)
        player?.let { p ->
            runCatching {
                p.playWhenReady = false
                p.stop()
                p.clearMediaItems()
            }
        }
        loadedGen = -1L
        playing = false
        firstFrame = false
        buffering = false
        moveTo(to, why)
    }

    /** Frees the decoder and the buffers (background, close, after decoder trouble). */
    private fun releasePlayer() {
        val p = player ?: return
        player = null
        loadedGen = -1L
        runCatching {
            p.removeListener(listener)
            texture?.let { p.clearVideoTextureView(it) }
            p.release()
        }
        playing = false
        ClipLog.note("player released")
    }

    // ---------- controls ----------

    fun togglePause() {
        userPaused = !userPaused
        if (loaded()) player?.playWhenReady = wantPlay()
        if (!userPaused) currentSince = SystemClock.elapsedRealtime()
        if (state == ClipState.PLAYING || state == ClipState.PAUSED || state == ClipState.LOADING) {
            moveTo(if (userPaused) ClipState.PAUSED else if (firstFrame) ClipState.PLAYING else ClipState.LOADING, "user")
        }
    }

    fun resume() {
        if (!userPaused) return
        togglePause()
    }

    fun seekBy(ms: Long) {
        if (!loaded()) return
        val p = player ?: return
        val len = p.duration
        var to = p.currentPosition + ms
        if (len > 0) to = to.coerceAtMost(len - 500)
        p.seekTo(to.coerceAtLeast(0L))
        positionMs = p.currentPosition.coerceAtLeast(0L)
    }

    fun toggleMute() {
        muted = !muted
        prefs.muted = muted
        player?.volume = if (muted) 0f else 1f
    }

    fun toggleAutoplay() {
        autoplay = !autoplay
        prefs.autoplay = autoplay
        player?.repeatMode = if (goesOn) Player.REPEAT_MODE_OFF else Player.REPEAT_MODE_ONE
    }

    fun toggleLike(): Boolean {
        val c = current ?: return false
        if (c.src == ClipFeed.GLIMPSE || c.src == ClipFeed.MOMENT) return false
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

    /**
     * Called every 500 ms by the screen: position, seen marking (70 % or 15 s), the first-frame timeout
     * (15 s for the first clip of a visit, then 8 s) and a stall watchdog (buffering 20 s after it played).
     */
    fun tick() {
        if (!loaded()) return
        val p = player ?: return
        val c = current ?: return
        val now = SystemClock.elapsedRealtime()
        positionMs = p.currentPosition.coerceAtLeast(0L)
        val len = p.duration
        if (len > 0) durationMs = len
        if (c.id !in seenDone && firstFrame) {
            val pos = positionMs
            when (c.src) {
                // each has its own memory of what was shown; the marks go to the phone and are for its clips
                ClipFeed.GLIMPSE -> if (pos >= 1_500) { seenDone.add(c.id); com.favlib.tv.sites.SitePlay.hit(c.page)?.let { h -> io.execute { com.favlib.tv.sites.Glimpse.shown(h) } } }
                ClipFeed.MOMENT -> if (pos >= 3_000) { seenDone.add(c.id); prefs.momentShown(c.id, System.currentTimeMillis()) }
                else -> if (pos >= 15_000 || (durationMs > 0 && pos >= durationMs * 7 / 10)) { seenDone.add(c.id); repo.markSeen(c.id) }
            }
        }
        if (!wantPlay()) return
        if (handsFree && firstFrame && durationMs > 90_000 && positionMs >= ClipFocus.stay(durationMs / 1000.0) * 1000) { left(); move(1); return }
        val limit = if (anyFrame) FIRST_FRAME_MS else COLD_FIRST_FRAME_MS
        if (!firstFrame && now - currentSince > limit) {
            ClipLog.timeout(c, limit, buffering)
            skipFailed(c, dead = false)
            return
        }
        if (firstFrame && bufferingSince > 0L && now - bufferingSince > STALL_MS) {
            ClipLog.note("stalled ${STALL_MS / 1000}s host=${ClipLog.host(c.url)}")
            skipFailed(c, dead = false)
        }
    }

    /**
     * The clip on screen can not play: remember it (a 4xx answer = dead for a few days), then go on in the same
     * direction. A chain of failures without a single frame stops on the retry card instead.
     */
    private fun skipFailed(c: Clip, dead: Boolean) {
        if (dead) ClipSession.markDead(prefs, c.id) else ClipSession.fail(c.id)
        failChain++
        if (failChain >= MAX_FAIL_CHAIN) {
            allFailed = true
            stopPlayback(ClipState.FAILED, "$failChain failures in a row")
            return
        }
        moveTo(ClipState.FAILED, "skip")
        toast = "المقطع ما اشتغل — أنتقل للي بعده"
        move(if (dir < 0) -1 else 1)
    }

    private fun onError(ticket: Long, e: PlaybackException) {
        if (ticket != generation || closed || background) return
        val c = current ?: return
        ClipLog.error("clip failed", c, e)
        val decoder = e.errorCode in 4000..4999 || e.errorCode == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED
        if (decoder) {
            // a fresh codec next time; the same clip once more (the decoder may have been busy for a moment)
            releasePlayer()
            if (decoderRetried != c.id) {
                decoderRetried = c.id
                generation++
                val again = generation
                moveTo(ClipState.WAITING, "decoder retry")
                handler.postAtTime({ start(again, c, 0L) }, token, SystemClock.uptimeMillis() + DECODER_RETRY_MS)
                return
            }
        }
        val http = (e.cause as? HttpDataSource.InvalidResponseCodeException)?.responseCode ?: 0
        skipFailed(c, dead = http == 403 || http == 404 || http == 410)
    }

    /** One listener for the one player; anything about another clip / an older load is ignored. */
    private inner class Listener : Player.Listener {
        private fun fresh(): Boolean {
            if (closed || background || !loaded()) return false
            val id = player?.currentMediaItem?.mediaId
            return id == null || id == current?.id
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (!fresh()) return
            buffering = playbackState == Player.STATE_BUFFERING
            bufferingSince = if (buffering) SystemClock.elapsedRealtime() else 0L
            if (playbackState == Player.STATE_READY) {
                val len = player?.duration ?: 0L
                if (len > 0) durationMs = len
            }
            if (playbackState == Player.STATE_ENDED) {
                val ticket = generation
                loops++
                val again = handsFree && durationMs > 0 && loops * durationMs < ClipFocus.stay(durationMs / 1000.0) * 1000 - 200
                if (SleepTimer.mode == 2) { SleepTimer.set(0); handler.post { if (ticket == generation) sleep("مؤقت النوم") } }
                else if (goesOn && !again) handler.post { if (ticket == generation && !userPaused && !closed && !background) { failChain = 0; loops--; left(); move(1) } }   // [left] adds the round that just ended
                else player?.let { it.seekTo(0); it.playWhenReady = wantPlay() }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (!fresh()) return
            playing = isPlaying
            if (isPlaying && firstFrame) moveTo(ClipState.PLAYING)
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (!fresh() || videoSize.width <= 0 || videoSize.height <= 0) return
            val pixelRatio = videoSize.pixelWidthHeightRatio.takeIf { it.isFinite() && it > 0f } ?: 1f
            val raw = videoSize.width.toFloat() * pixelRatio / videoSize.height
            val a = if (videoSize.unappliedRotationDegrees % 180 != 0) 1f / raw else raw
            if (a.isFinite() && a > 0f) { aspect = a; if (a > 1.05f) current?.let { wideId = it.id } }
        }

        override fun onRenderedFirstFrame() {
            if (!fresh()) return
            firstFrame = true
            anyFrame = true
            failChain = 0
            decoderRetried = null
            moveTo(if (userPaused) ClipState.PAUSED else ClipState.PLAYING, "first frame")
        }

        override fun onPlayerError(error: PlaybackException) {
            if (!fresh()) return
            val ticket = generation
            // handled after this callback returns (never release the player from inside its own listener)
            handler.post { onError(ticket, error) }
        }
    }

    // ---------- lifecycle ----------

    fun onBackground() {
        if (background || closed) return
        savedPos = position()
        background = true
        generation++
        handler.removeCallbacksAndMessages(token)
        releasePlayer()
        firstFrame = false
        buffering = false
        moveTo(ClipState.BACKGROUND)
    }

    fun onForeground() {
        if (!background || closed) return
        background = false
        if (feed.isNotEmpty() && !allFailed) loadCurrent(savedPos) else moveTo(ClipState.IDLE)
    }

    /** Position to come back to (Back from a work / performer page). */
    fun position(): Long = if (loaded()) player?.currentPosition ?: positionMs else positionMs

    fun close() {
        if (closed) return
        generation++
        handler.removeCallbacksAndMessages(token)
        releasePlayer()
        moveTo(ClipState.CLOSED)
        closed = true
        texture = null
    }

    private companion object {
        /** Small writes to the disk, one after the other. */
        val io: java.util.concurrent.ExecutorService = java.util.concurrent.Executors.newSingleThreadExecutor { r -> Thread(r, "clips-io").apply { isDaemon = true } }
        const val FIRST_FRAME_MS = 8_000L
        /** The first clip of a visit: DNS / TLS / a cold CDN on a weak TV or emulator. */
        const val COLD_FIRST_FRAME_MS = 15_000L
        const val STALL_MS = 20_000L
        const val MAX_FAIL_CHAIN = 6
        /** Two moves within this time = the viewer is skimming. */
        const val QUICK_NAV_MS = 450L
        const val LOAD_DELAY_MS = 60L
        const val QUICK_LOAD_DELAY_MS = 260L
        const val DECODER_RETRY_MS = 700L
    }
}
