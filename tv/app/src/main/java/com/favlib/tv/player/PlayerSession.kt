package com.favlib.tv.player

import android.content.Context
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackGroup
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import com.favlib.tv.data.Graph
import com.favlib.tv.data.NowPlaying
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.watch.AddonClient
import com.favlib.tv.watch.AddonHealth
import com.favlib.tv.watch.AddonStream
import com.favlib.tv.watch.Addons
import com.favlib.tv.watch.RDResult
import com.favlib.tv.watch.RealDebrid
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import com.favlib.tv.watch.LinkMemory
import com.favlib.tv.watch.LinkSig
import com.favlib.tv.watch.Prefetch
import com.favlib.tv.watch.canPlay
import com.favlib.tv.watch.fmtBytes
import com.favlib.tv.watch.qualityLabel
import com.favlib.tv.watch.rdJobKey
import com.favlib.tv.watch.resLabel
import com.favlib.tv.data.FavLog
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import java.util.Locale
import java.util.concurrent.TimeUnit

/** Builds the ExoPlayer and per-stream media sources (OkHttp with the stream's own headers). */
@androidx.annotation.OptIn(UnstableApi::class)
internal object PlayerFactory {
    // no call timeout: a video is a long download
    // shares the app's one connection pool + dispatcher (sockets, TLS sessions, idle threads)
    private val http: OkHttpClient = com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(0, TimeUnit.SECONDS)
        .addInterceptor(com.favlib.tv.cloud.MegaClient.media)
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .retryOnConnectionFailure(true)
        .build()

    fun build(ctx: Context): ExoPlayer {
        // hardware decoders first (MediaCodec default order), fall back to the next decoder on init failure
        val renderers = SoundChain.renderers(ctx)
        // bigger buffer + 8 s refill after a stall (fewer stop-start cycles on slow Real-Debrid links); the bytes follow
        // the app heap (the buffer lives there): 96 MB on a 192 MB heap was an OutOfMemoryError while playing
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(30_000, 90_000, 3_000, 8_000)
            .setTargetBufferBytes(bufferTargetBytes(Runtime.getRuntime().maxMemory()))
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()
        return SoundChain.attach(ExoPlayer.Builder(ctx, renderers)
            .setLoadControl(load)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(30_000)
            .build(), renderers)
    }

    /** [mime]: HLS / DASH from the probe (content type); else from the URL. */
    fun source(url: String, headers: Map<String, String>, mime: String? = null): MediaSource {
        val ua = headers.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value ?: AddonClient.UA
        val props = headers.filterKeys { !it.equals("User-Agent", ignoreCase = true) }
        val ds = OkHttpDataSource.Factory(http).setUserAgent(ua).setDefaultRequestProperties(props)
        val b = MediaItem.Builder().setUri(url)
        (mime ?: streamMime(url))?.let { b.setMimeType(it) }
        if (url.startsWith("file:")) return DefaultMediaSourceFactory(androidx.media3.datasource.FileDataSource.Factory()).createMediaSource(b.build())   // «لمحات»: brought to the disk before its turn
        return DefaultMediaSourceFactory(ds).createMediaSource(b.build())
    }
}

internal enum class Phase { Preparing, Playing, RdWaiting, Failed, Rating, Missing }

/** One playable candidate (an add-on stream, or the last link saved in history). */
internal data class Cand(
    val key: String,
    val url: String,
    val headers: Map<String, String>,
    val hash: String,
    val filename: String,
    val addon: String,
    val label: String,
    /** Link memory signature (null for the saved history link). */
    val sig: LinkSig? = null,
    val bytes: Long = 0L,
    /** Already resolved in the background (instant start): played without RD / probe. */
    val ready: Boolean = false,
    /** File index inside the torrent (packs with several works). */
    val fileIdx: Int? = null,
) {
    /** RD job key of this file. */
    val rdKey: String get() = rdJobKey(hash, fileIdx)
}

internal class TrackOpt(val group: TrackGroup, val index: Int, val label: String, val selected: Boolean)

/**
 * Playback logic (port of iOS PlayerView): Real-Debrid first for torrents, probe, automatic failover on error/stall,
 * last resort, RD waiting card with polling, resume, progress saving, mark done at 90 %, rate card and auto-next.
 * All on the main thread; network calls suspend.
 */
@androidx.annotation.OptIn(UnstableApi::class)
internal class PlayerSession(ctx: Context, outer: CoroutineScope, private val request: PlayRequest) : Player.Listener {
    init {
        // never two video players at once (the item page trailer)
        HeroPlayback.releaseAll()
    }

    /**
     * The session's own jobs: a child of the screen scope (cancelled with it and in [close]), supervised, and an
     * unexpected exception in one of them (bad add-on data, a library call) ends in the «didn't work» card
     * instead of taking the whole app down.
     */
    private val scope: CoroutineScope = CoroutineScope(
        outer.coroutineContext + SupervisorJob(outer.coroutineContext[Job]) + CoroutineExceptionHandler { _, e ->
            FavLog.w("player: ${e.javaClass.simpleName}", e)
            if (!released) {
                try {
                    addReason("خطأ داخلي")
                    fail()
                } catch (_: Throwable) { }
            }
        },
    )

    val player: ExoPlayer = PlayerFactory.build(ctx)

    var item by mutableStateOf(WatchCache.get(request.itemKey))
        private set
    var phase by mutableStateOf(Phase.Preparing)
        private set
    var status by mutableStateOf("أجيب الروابط من إضافاتك…")
        private set
    var buffering by mutableStateOf(false)
        private set
    var isPlaying by mutableStateOf(false)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    val cands = mutableStateListOf<Cand>()
    var index by mutableIntStateOf(-1)
        private set
    var tried by mutableIntStateOf(0)
        private set
    var rdProgress by mutableDoubleStateOf(0.0)
        private set
    var rdSpeed by mutableLongStateOf(0L)
        private set
    var blocked by mutableIntStateOf(0)
        private set
    var reasons by mutableStateOf<Map<String, Int>>(emptyMap())
        private set
    var caching by mutableStateOf(false)
        private set
    var retryIn by mutableIntStateOf(0)
        private set
    var toast by mutableStateOf("")
        private set
    var next by mutableStateOf<WatchItem?>(null)
        private set
    var countdown by mutableIntStateOf(0)
        private set
    var stars by mutableIntStateOf(0)
        private set
    var audio by mutableStateOf<List<TrackOpt>>(emptyList())
        private set
    var subs by mutableStateOf<List<TrackOpt>>(emptyList())
        private set
    var subsOff by mutableStateOf(true)
        private set
    var finished = false
        private set

    /** > 0: ask «كمّل من …» / «من البداية» (seconds of the saved position) before starting. */
    var askResume by mutableDoubleStateOf(0.0)
        private set
    /** «التالي» card near the end, with its countdown (seconds). */
    var upNext by mutableStateOf(false)
        private set
    var upNextLeft by mutableIntStateOf(0)
        private set
    var speed by mutableStateOf(1f)
        private set
    /** 0 = off, 1 = at a time ([SleepTimer]), 2 = at the end of this video. */
    val sleepMode: Int get() = SleepTimer.mode
    /** Minutes left on the sleep timer (mode 1), for the panel / overlay. */
    val sleepLeftMin: Int get() = SleepTimer.leftMin
    /** The sleep timer or «لسا تتفرج؟» stopped playback (the screen may turn off), and which. */
    var slept by mutableStateOf(false)
        private set
    var sleptWhy by mutableStateOf("")
        private set

    private var retries = 0
    private var playedOK = false
    private var playingTicks = 0
    private var streamsDone = false
    private var streamGen = 0
    private var firstPartialAt = 0L
    private var begun = false
    private var savedCand: Cand? = null
    private var headCands: List<Cand> = emptyList()
    private var preferId: String? = null
    private var streamsJob: Job? = null
    private var flowJob: Job? = null
    private var ticker: Job? = null
    private var startMs = 0L
    private var patienceMs = 20_000L
    private var loadedAt = 0L
    private var lastPos = -1L
    private var lastMoveAt = 0L
    private var lastResort = false
    private var inLastResort = false
    private var nextIdx = 0
    private var waitIdx = -1
    private var pollTick = 0
    private var polling = false
    private var playUrl = ""
    private var playHeaders: Map<String, String> = emptyMap()
    /** What plays now, for the captions: nothing until it really plays. */
    fun nowLink(): Pair<String, Map<String, String>> = if (playedOK && phase == Phase.Playing) playUrl to playHeaders else "" to emptyMap()
    private var playAddon = ""
    private var secsSinceSave = 0
    private var released = false
    /** The app is in the background (ON_STOP … ON_START): nothing plays, polls or retries. */
    private var bg = false
    /** Consecutive RD polls that failed without a final answer (network / account). */
    private var rdFails = 0
    private var resumeGate: CompletableDeferred<Boolean>? = null
    private var upNextDismissed = false
    private var nextAsked = false
    private val pause = PauseClock()
    /** Real playback of the current link, for link memory (≥ 2 min = it works). */
    private var linkPlayedMs = 0L
    private var linkRecorded = false
    private var viaRd = false
    private var nowTicks = 0
    /** A part is being repeated, or the channel decides what comes next: no «التالي» card. */
    var hold = false
    /** The channel goes on after this video (true = it does). */
    var goOn: () -> Boolean = { false }
    /** Plays something this player can't: another player takes its place. */
    var hop: (WatchItem, queued: Boolean) -> Unit = { _, _ -> }
    /** [next] is from «التالي»: it plays by itself even with «شغّل التالي لحاله» off. */
    var nextQueued = false
        private set
    /** Started at his usual place (seconds): the line «من البداية» shows for a few seconds. */
    var usualAt by mutableIntStateOf(0)
        private set
    private var usualTicks = 0
    private var usualDue = false
    private var startWatch: StartWatch? = null
    /** Seconds of this work really watched, for the count of plays. */
    private var watchedSec = 0
    fun spent(): Int = watchedSec
    /** Where it is, for the private mark on the card at the end. */
    fun spot() = com.favlib.tv.data.PlaySpot((player.currentPosition / 1000).toInt(), (watchedSec + 59) / 60, item?.key.orEmpty())
    private var counted = false
    /** Candidate whose expired RD link was already refreshed once in this session. */
    private var refreshedKey: String? = null

    private fun now() = SystemClock.elapsedRealtime()

    // ---------- lifecycle ----------

    fun start() {
        player.addListener(this)
        SleepTimer.opened()
        StillWatching.opened()
        val w = item
        if (w != null && (w.metas.isNotEmpty() || w.key.startsWith("local:"))) {
            WatchCache.put(w)
            prepareFor(w, request.startAt, request.streamId, request.fromTop)
        } else {
            // a bare key (Android TV «Play Next» at app start): wait a moment for the history to load
            scope.launch {
                var full: WatchItem? = null
                var n = 0
                while (full == null && n < 30) {
                    full = Graph.watch.history.value[request.itemKey]?.item?.takeIf { it.metas.isNotEmpty() || it.key.startsWith("local:") }
                        ?: WatchCache.get(request.itemKey)?.takeIf { it.metas.isNotEmpty() || it.key.startsWith("local:") }
                    if (full == null) { delay(200); n++ }
                }
                val use = full ?: w
                if (released) return@launch
                if (use == null) { phase = Phase.Missing; return@launch }
                item = use
                WatchCache.put(use)
                prepareFor(use, request.startAt, request.streamId, request.fromTop)
            }
        }
        ticker = scope.launch {
            while (isActive) {
                delay(1000)
                tick()
            }
        }
    }

    /** App went to background (ON_STOP): save and pause; ticks, polls and retries stop until [onForeground]. */
    fun onBackground() {
        if (released) return
        bg = true
        StillWatching.cancel()
        save()
        player.pause()
        pause.paused(now())
        publishNow()
    }

    /** Back on screen (ON_START). A link that was still starting goes on starting; a running work stays paused. */
    fun onForeground() {
        if (released || !bg) return
        bg = false
        if (phase == Phase.Playing && !playedOK) {
            loadedAt = now()
            lastMoveAt = now()
            player.playWhenReady = true
        }
    }

    fun close() {
        if (released) return
        save()
        released = true
        com.favlib.tv.ui.watch.Asks.closed()
        StillWatching.cancel()
        RemoteBus.nowPlaying.value = null
        resumeGate?.cancel()
        ticker?.cancel()
        streamsJob?.cancel()
        flowJob?.cancel()
        scope.cancel()
        player.removeListener(this)
        player.release()
    }

    fun clearToast() { toast = "" }

    // ---------- streams ----------

    private fun prepareFor(w: WatchItem, startAt: Double, streamId: String?, fromTop: Boolean = false) {
        val hist = Graph.watch.history.value[w.key]
        val frac = if (hist != null && hist.len > 0) hist.pos / hist.len else 0.0
        val resumable = hist != null && !hist.done && hist.pos >= 20 && (hist.len <= 0 || (hist.remaining > 30 && frac < 0.95))
        // opened without a choice (continue row, launcher, phone): ask when there is a real position to come back to
        val ask = startAt < 0 && resumable && hist != null && hist.pos > 60
        startMs = when {
            // «كمّل من …» hands over the saved place itself
            startAt > 0 && hist != null && kotlin.math.abs(startAt - hist.pos) < 1.0 -> (resumeAt(startAt) * 1000).toLong()
            startAt >= 0 -> (startAt * 1000).toLong()
            resumable && hist != null -> (resumeAt(hist.pos) * 1000).toLong()
            else -> 0L
        }
        usualDue = startMs == 0L && !fromTop
        usualAt = 0
        startWatch = null
        cands.clear()
        index = -1
        nextIdx = 0
        begun = false
        preferId = streamId
        // the last link of this work: when resuming (explicitly or not) from its saved position
        // and when going to a place in it (a moment): one that has expired makes way for the next as always
        val resumingSaved = hist != null && (startAt > 0 || (resumable && startAt < 0))
        savedCand = if (streamId == null && resumingSaved && hist != null && hist.streamURL.startsWith("http")) {
            Cand("saved", hist.streamURL, hist.headers, "", "", "", "آخر رابط شغّلته")
        } else null
        // instant start: a link resolved in the background while the card was focused
        val pre = Prefetch.take(w.key)?.takeIf { streamId == null || it.streamId == streamId }
        val preCand = pre?.let {
            Cand(it.streamId, it.url, it.headers, "", it.filename, it.addon, it.label, it.sig, it.bytes, ready = true)
        }
        val privateFiles = if (streamId == null && w.key.startsWith("local:"))
            com.favlib.tv.cloud.Cloud.state.value.works[w.workKey].orEmpty() else emptyList()
        headCands = privateFiles.map { f ->
            Cand(f.id,f.url,emptyMap(),"","","MEGA",if(f.height>0) "MEGA · "+f.height+"p" else "MEGA",
                bytes=f.size,ready=true)
        } + listOfNotNull(preCand, savedCand)
        cands.addAll(headCands)
        phase = Phase.Preparing
        status = "أجيب الروابط من إضافاتك…"
        askResume = if (ask && hist != null) hist.pos else 0.0
        val gate = if (ask) CompletableDeferred<Boolean>() else null
        resumeGate = gate
        if (w.key.startsWith("local:")) streamsDone = true else loadStreams(w, force = false)
        flowJob?.cancel()
        flowJob = scope.launch {
            if (gate != null) {
                val resume = gate.await()
                askResume = 0.0
                if (!resume) {
                    startMs = 0L
                    usualDue = false
                    // the saved link is still a good link, from the start
                }
            }
            if (headCands.isEmpty()) awaitStreams()
            if (cands.isEmpty()) fail(noLinks = true) else begin(0)
        }
    }

    /** Answer to «كمّل من …» (true) / «من البداية» (false). */
    fun chooseResume(resume: Boolean) {
        val g = resumeGate ?: return
        resumeGate = null
        g.complete(resume)
    }

    private fun loadStreams(w: WatchItem, force: Boolean) {
        val gen = ++streamGen
        streamsDone = false
        firstPartialAt = 0L
        streamsJob?.cancel()
        streamsJob = scope.launch {
            try {
                WatchFeed.streams(w, force).collect { list -> if (gen == streamGen) merge(list) }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
            } finally {
                if (gen == streamGen) streamsDone = true
            }
        }
    }

    private fun toCand(s: AddonStream): Cand {
        val q = qualityLabel(s)
        val first = s.name.lineSequence().firstOrNull()?.trim() ?: ""
        val label = listOf(q.ifEmpty { first }, Addons.name(s.addon)).filter { it.isNotEmpty() }.joinToString(" — ")
        return Cand(s.id, s.url, s.headers, s.hash ?: "", s.filename, s.addon, label, LinkSig.of(s), s.bytes, fileIdx = s.fileIdx)
    }

    private fun merge(list: List<AddonStream>) {
        val ok = list.filter { canPlay(it) }
        if (ok.isNotEmpty() && firstPartialAt == 0L) firstPartialAt = now()
        if (!begun) {
            val head = ArrayList<Cand>(headCands)
            val pref = preferId?.let { id -> ok.firstOrNull { it.id == id } }
            if (pref != null && head.none { it.key == pref.id }) head.add(toCand(pref))
            for (s in ok) if (head.none { it.key == s.id }) head.add(toCand(s))
            cands.clear()
            cands.addAll(head)
        } else {
            for (s in ok) if (cands.none { it.key == s.id }) cands.add(toCand(s))
        }
    }

    /** Waits for the stream list: done, or 3 s after the first results (or the chosen stream arrived). */
    private suspend fun awaitStreams() {
        while (!streamsDone) {
            val p = preferId
            if (p != null && cands.any { it.key == p }) return
            if (p == null && firstPartialAt > 0 && now() - firstPartialAt > 3_000) return
            delay(150)
        }
    }

    private fun addReason(r: String) {
        if (r.isEmpty()) return
        val m = HashMap(reasons)
        m[r] = (m[r] ?: 0) + 1
        reasons = m
    }

    private fun runBegin(from: Int) {
        flowJob?.cancel()
        flowJob = scope.launch { begin(from) }
    }

    /** Tries candidates in order until one really holds the work (max 10 per round). */
    private suspend fun begin(from: Int) {
        begun = true
        phase = Phase.Preparing
        player.stop()
        caching = false
        retryIn = 0
        var i = from
        var steps = 0
        var waiting = -1
        var firstUntested = -1
        // probe ahead: the next two direct links are checked at the same time, so moving on is instant
        val probes = HashMap<String, Deferred<StreamProbe.Result>>()
        fun probeOf(x: Cand): Deferred<StreamProbe.Result> =
            probes.getOrPut(x.key) { scope.async { StreamProbe.check(x.url, x.headers) } }
        try {
        while (steps < 10) {
            if (i >= cands.size) {
                while (!streamsDone && i >= cands.size) delay(200)
                if (i >= cands.size) break
            }
            val c = cands[i]
            steps++
            for (j in (i + 1)..minOf(i + 2, cands.size - 1)) {
                val n = cands[j]
                if (!n.ready && n.url.startsWith("http") && (!RealDebrid.enabled || n.hash.isEmpty())) probeOf(n)
            }
            if (c.ready) {
                viaRd = c.addon != "MEGA"
                startPlayback(i, c.url, 20_000L)
                return
            }
            var tryAddon = c.url.isNotEmpty()
            if (RealDebrid.enabled && c.hash.isNotEmpty()) {
                status = "أسأل الريل ديبريد…"
                when (val r = RealDebrid.resolve(c.hash, c.filename, keepIfDownloading = waiting < 0, fileIdx = c.fileIdx)) {
                    is RDResult.Ready -> {
                        // another torrent we left downloading is not needed any more
                        if (waiting >= 0) {
                            val wc = cands.getOrNull(waiting)
                            if (wc != null && wc.hash.isNotEmpty() && wc.rdKey != c.rdKey) scope.launch { RealDebrid.delete(wc.rdKey) }
                        }
                        viaRd = true
                        startPlayback(i, r.url, 20_000L)
                        return
                    }
                    is RDResult.Downloading -> {
                        caching = true
                        tryAddon = false
                        if (waiting < 0) { waiting = i; rdProgress = r.progress; rdSpeed = r.speed }
                    }
                    is RDResult.Blocked -> { blocked += 1; tryAddon = false; addReason("محجوب من الريل ديبريد") }
                    is RDResult.Failed -> { /* try the add-on link itself */ }
                }
            }
            if (tryAddon) {
                status = if (tried == 0) "أتأكد إن الرابط جاهز…" else "أجرب الرابط ${i + 1} من ${cands.size}…"
                when (val r = probeOf(c).await()) {
                    is StreamProbe.Result.Ok -> { viaRd = false; startPlayback(i, r.url, 20_000L, mime = r.mime); return }
                    is StreamProbe.Result.Unknown -> { viaRd = false; startPlayback(i, c.url, 60_000L); return }
                    is StreamProbe.Result.NotReady -> { caching = true; AddonHealth.play(c.addon, false); addReason("مو جاهز على الديبريد") }
                    is StreamProbe.Result.Http -> {
                        AddonHealth.play(c.addon, false)
                        LinkMemory.fail(c.sig)
                        addReason(if (r.code == 403 || r.code == 404 || r.code == 410) "رابط منتهي" else if (r.code == 415) "مو فيديو" else "خطأ ${r.code}")
                        if (firstUntested < 0) firstUntested = i
                    }
                }
            }
            i++
            tried++
        }
        } finally {
            for (d in probes.values) d.cancel()
        }
        nextIdx = i
        if (waiting >= 0) {
            // nothing ready: the work downloads on RD now and starts by itself when done
            waitIdx = waiting
            pollTick = 0
            rdFails = 0
            phase = Phase.RdWaiting
            return
        }
        // last resort: let the player open the first link directly (the probe may be wrong)
        if (firstUntested >= 0 && !lastResort) {
            lastResort = true
            toast = "آخر محاولة: أفتح الرابط مباشرة"
            startPlayback(firstUntested, cands[firstUntested].url, 45_000L, last = true)
            return
        }
        fail()
    }

    private fun startPlayback(idx: Int, url: String, patience: Long, last: Boolean = false, mime: String? = null) {
        if (released) return
        val c = cands.getOrNull(idx) ?: run { fail(); return }
        index = idx
        nextIdx = idx + 1
        inLastResort = last
        playUrl = url
        playHeaders = c.headers
        playAddon = c.addon
        playedOK = false
        playingTicks = 0
        linkPlayedMs = 0L
        linkRecorded = false
        patienceMs = patience
        loadedAt = now()
        lastPos = -1L
        lastMoveAt = now()
        durationMs = 0L
        positionMs = startMs
        try {
            player.setMediaSource(PlayerFactory.source(url, c.headers, mime), startMs)
            player.prepare()
            player.playWhenReady = !bg
            phase = Phase.Playing
        } catch (e: Exception) {
            phase = Phase.Playing
            failover(false, "رابط غير صالح")
        }
    }

    private fun fail(noLinks: Boolean = false) {
        if (released) return
        player.stop()
        if (noLinks) addReason("ما لقيت روابط تشتغل")
        phase = Phase.Failed
        if (caching && retries < 5) retryIn = 60
    }

    /** Error / stall while playing ⇒ the next link. */
    private fun failover(placeholder: Boolean, why: String, expired: Boolean = false) {
        if (phase != Phase.Playing || released) return
        AddonHealth.play(playAddon, false)
        val cur = cands.getOrNull(index)
        if (!placeholder && !linkRecorded) LinkMemory.fail(cur?.sig)
        if (cur?.ready == true) item?.let { Prefetch.invalidate(it.key) }
        if (placeholder) { caching = true; addReason("مو جاهز على الديبريد") } else addReason(why)
        if (playedOK) startMs = player.currentPosition.coerceAtLeast(0L)
        player.stop()
        tried += 1
        // an RD link that expired after playing: unrestrict the same file again (same quality, same place) once
        if (expired && playedOK && cur != null && cur.hash.isNotEmpty() && RealDebrid.enabled && refreshedKey != cur.key) {
            refreshedKey = cur.key
            runBegin(index)
            return
        }
        if (inLastResort || (nextIdx >= cands.size && streamsDone)) { fail(); return }
        toast = if (placeholder) "مو جاهز على الديبريد — أجرب رابط ثاني" else "الرابط ما اشتغل — أجرب رابط ثاني"
        runBegin(nextIdx)
    }

    private fun pollRD() {
        if (polling) return
        val idx = waitIdx
        val c = cands.getOrNull(idx) ?: return
        polling = true
        scope.launch {
            try {
                val r = RealDebrid.resolve(c.hash, c.filename, true, fileIdx = c.fileIdx)
                // the user moved on (next link / other candidate) or left while this poll ran
                if (released || phase != Phase.RdWaiting || waitIdx != idx) return@launch
                when (r) {
                    is RDResult.Ready -> {
                        rdFails = 0
                        toast = "جهز على الديبريد ✓"
                        startPlayback(idx, r.url, 20_000L)
                    }
                    is RDResult.Downloading -> { rdFails = 0; rdProgress = r.progress; rdSpeed = r.speed }
                    is RDResult.Blocked -> { blocked += 1; addReason("محجوب من الريل ديبريد"); fail() }
                    is RDResult.Failed -> {
                        // a dead torrent ends the wait; a network hiccup does not (3 in a row do)
                        rdFails += 1
                        if (r.dead || rdFails >= 3) { addReason(r.why); fail() }
                    }
                }
            } finally {
                polling = false
            }
        }
    }

    // ---------- user actions ----------

    /** Stops waiting on RD: the torrent we were waiting for is removed from the account. */
    private fun dropWaiting() {
        val wc = cands.getOrNull(waitIdx)
        waitIdx = -1
        rdFails = 0
        if (wc != null && wc.hash.isNotEmpty()) scope.launch { RealDebrid.delete(wc.rdKey) }
    }

    /** «جرّب الرابط التالي». */
    fun nextLink() {
        val from = when (phase) {
            Phase.RdWaiting -> waitIdx + 1
            Phase.Playing -> index + 1
            else -> nextIdx
        }
        if (phase == Phase.RdWaiting) dropWaiting()
        if (phase == Phase.Playing && playedOK) startMs = player.currentPosition.coerceAtLeast(0L)
        lastResort = false
        inLastResort = false
        retryIn = 0
        if (from >= cands.size && streamsDone) { refetch(); return }
        tried += 1
        runBegin(from)
    }

    /** Picks a specific candidate from the panel. */
    fun switchTo(idx: Int) {
        if (idx == index && phase == Phase.Playing) return
        if (phase == Phase.RdWaiting && idx != waitIdx) dropWaiting()
        if (playedOK) startMs = player.currentPosition.coerceAtLeast(0L)
        lastResort = false
        inLastResort = false
        runBegin(idx)
    }

    /** Fetches the links again (after RD finished downloading) and retries. */
    fun refetch() {
        val w = item ?: return
        retries += 1
        tried = 0
        caching = false
        retryIn = 0
        lastResort = false
        inLastResort = false
        blocked = 0
        reasons = emptyMap()
        player.stop()
        cands.clear()
        index = -1
        begun = false
        savedCand = null
        headCands = emptyList()
        preferId = null
        phase = Phase.Preparing
        status = "أجيب الروابط من جديد…"
        loadStreams(w, force = true)
        flowJob?.cancel()
        flowJob = scope.launch {
            awaitStreams()
            if (cands.isEmpty()) fail(noLinks = true) else begin(0)
        }
    }

    fun togglePlay() = applyPlaybackCommand(!player.playWhenReady)

    fun remotePlayback(key: String?, play: Boolean) {
        if (bg || released || slept || finished || RemoteBus.locked.value || key == null || item?.key != key) return
        // the cover and the question go first: their own «go on» must not come after this command
        StillWatching.touched()
        if (play) Blackout.hide(resume = false)
        applyPlaybackCommand(play)
        RemoteBus.touch()
    }

    fun applyPlaybackCommand(play: Boolean) {
        if (phase != Phase.Playing) return
        if (play) {
            val back = pause.playing(now())
            if (back > 0) seekBy(-back)
            player.play()
        } else {
            player.pause()
            pause.paused(now())
        }
        publishNow()
    }

    /** Absolute seek (the scrub bar commits here). */
    fun seekTo(ms: Long) {
        if (phase != Phase.Playing) return
        val d = player.duration
        var t = ms
        if (d > 0) t = minOf(t, d - 1_000)
        t = maxOf(0L, t)
        player.seekTo(t)
        positionMs = t
        lastMoveAt = now()
        usualAt = 0   // he moved: ◀ is ten seconds again
        // seeking back before the end card: it may come again
        if (upNext) { upNext = false; upNextLeft = 0 }
    }

    fun changeSpeed(v: Float) {
        speed = v
        try { player.setPlaybackSpeed(v) } catch (e: Exception) { }
    }

    /** [minutes] > 0: stop after that long; -1: at the end of this video; 0: off. */
    fun setSleep(minutes: Int) { toast = SleepTimer.set(minutes) }

    private fun sleepNow(why: String = "مؤقت النوم") {
        SleepTimer.set(0)
        upNext = false
        countdown = 0
        save()
        player.pause()
        pause.paused(now())
        sleptWhy = why
        slept = true
        publishNow()
    }

    private fun askStill() {
        applyPlaybackCommand(false)
        StillWatching.ask(onYes = { applyPlaybackCommand(true) }, onNo = { sleepNow("ما رد أحد") })
    }

    /** From his list, else what was running, else the app's own pick. */
    private suspend fun choose(w: WatchItem): WatchItem? =
        QueueRun.next(w.key, w.workKey)?.also { nextQueued = true } ?: QueueRun.line(w.key)?.let { QueueRun.item(it) } ?: WatchFeed.pickNext(w)
    /** His list can change while this one plays, from the phone too. */
    private fun refreshNext(w: WatchItem) {
        val mine = QueueRun.next(w.key, w.workKey)
        if (mine != null) { if (next?.key != mine.key) next = mine; nextQueued = true }
        else if (nextQueued) { next = null; nextQueued = false; nextAsked = false; upNext = false; upNextLeft = 0 }
    }

    /** The same while the card at the end is up. Taken out of his list: what comes instead is shown and waits for him. */
    private fun ratingNext(w: WatchItem) {
        val had = next
        refreshNext(w)
        if (had != null && next == null) {
            countdown = 0
            scope.launch { val n = choose(w); if (next == null && phase == Phase.Rating && item?.key == w.key) next = n }
        }
    }

    /** «من البداية» in the first seconds after starting at his usual place. */
    fun fromTop() { if (usualAt > 0) { usualAt = 0; seekTo(0) } }

    private var speedBefore by mutableStateOf(0f)
    /** ▶ held: twice as fast until he lets go. */
    fun hurry(on: Boolean) {
        if (on == (speedBefore > 0f)) return
        if (on) { speedBefore = speed; applyPlaybackCommand(true); changeSpeed(if (speed >= 2f) 3f else 2f) } else { changeSpeed(speedBefore); speedBefore = 0f }
    }
    val hurrying: Boolean get() = speedBefore > 0f

    /** Any key after the sleep timer stopped playback. */
    fun wake() { slept = false }

    /** «التالي» card: OK = play it now. */
    fun upNextNow() {
        val n = next ?: return
        upNext = false
        // moving on from the end card = this one is finished (short videos may still be under 90 %)
        save()
        checkFinish(force = true)
        playNext(n)
    }

    /** «التالي» card: Back = not this time. */
    fun dismissUpNext() {
        upNext = false
        upNextLeft = 0
        upNextDismissed = true
    }

    /** What is playing, for the info panel: (label, value). */
    fun info(): List<Pair<String, String>> {
        val out = ArrayList<Pair<String, String>>()
        val v = player.videoFormat
        if (v != null && v.width > 0 && v.height > 0) {
            val rl = resLabel(
                when {
                    v.width >= 3000 -> 2160
                    v.width >= 1900 -> 1080
                    v.width >= 1200 -> 720
                    else -> v.height
                },
            )
            out.add(Pair("الدقة", "${v.width}×${v.height}" + if (rl.isNotEmpty()) " ($rl)" else ""))
        }
        val vc = codecName(v?.sampleMimeType, v?.codecs)
        if (vc.isNotEmpty()) out.add(Pair("ترميز الفيديو", vc))
        val a = player.audioFormat
        val ac = codecName(a?.sampleMimeType, a?.codecs)
        if (ac.isNotEmpty()) {
            val ch = a?.channelCount ?: 0
            out.add(Pair("الصوت", ac + if (ch >= 6) " · 5.1" else if (ch == 2) " · ستيريو" else ""))
        }
        val c = cands.getOrNull(index)
        val bytes = c?.bytes ?: 0L
        if (bytes > 0) out.add(Pair("الحجم", fmtBytes(bytes)))
        val src = when {
            c == null -> ""
            c.key == "saved" -> "آخر رابط شغّلته"
            else -> Addons.name(c.addon)
        }
        if (src.isNotEmpty()) out.add(Pair("المصدر", src + if (viaRd) " · الريل ديبريد" else ""))
        val br = v?.bitrate ?: 0
        if (br > 0) out.add(Pair("معدل البت", String.format(Locale.US, "%.1f Mbps", br / 1_000_000.0)))
        return out
    }

    /** RemoteBus «now playing» for the phone (every ~5 s and on pause/stop). */
    private fun publishNow() {
        val w = item ?: return
        if (released) { RemoteBus.nowPlaying.value = null; return }
        if (phase != Phase.Playing || !playedOK) return
        val d = player.duration
        RemoteBus.nowPlaying.value = NowPlaying(
            item = w,
            pos = player.currentPosition.coerceAtLeast(0L) / 1000.0,
            len = (if (d > 0) d else durationMs) / 1000.0,
            // playWhenReady, not isPlaying: isPlaying flips off while rebuffering, which is not a pause
            playing = player.playWhenReady,
            updated = System.currentTimeMillis(),
        )
    }

    fun seekBy(deltaMs: Long) {
        if (phase != Phase.Playing) return
        val d = player.duration
        var t = player.currentPosition + deltaMs
        if (d > 0) t = minOf(t, d - 1_000)
        t = maxOf(0L, t)
        player.seekTo(t)
        positionMs = t
        lastMoveAt = now()
    }

    fun selectTrack(o: TrackOpt, type: Int) {
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(type, false)
            .setOverrideForType(TrackSelectionOverride(o.group, o.index))
            .build()
    }

    fun subtitlesOff() {
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .build()
    }

    fun cancelCountdown() { countdown = 0 }
    /** He rates: the next one waits for him. */
    fun rating() { countdown = 0; stars = maxOf(stars, 1) }

    /** Shows «finished» with stars and the next item (auto-next countdown when enabled). */
    fun openRate() {
        player.pause()
        upNext = false
        publishNow()
        val w = item
        stars = w?.workKey?.let { k -> try { Graph.library.work(k)?.r } catch (e: Exception) { null } } ?: 0
        phase = Phase.Rating
        if (w != null) scope.launch {
            refreshNext(w)
            val n = next ?: choose(w)
            next = n
            if (n != null && phase == Phase.Rating && (Graph.watch.prefs.value.autonext || nextQueued) && !upNextDismissed && countdown == 0 && stars == 0) countdown = 10
        }
    }

    fun playNext(n: WatchItem) {
        if (released) return
        StillWatching.next()
        SoftStart.next()
        if (nextQueued || n.key.startsWith("site:") || (n.metas.isEmpty() && !n.key.startsWith("local:"))) { hop(n, nextQueued); return }
        QueueRun.off()
        watchedSec = 0
        counted = false
        countdown = 0
        item = n
        WatchCache.put(n)
        finished = false
        playedOK = false
        caching = false
        next = null
        stars = 0
        tried = 0
        retries = 0
        lastResort = false
        inLastResort = false
        blocked = 0
        reasons = emptyMap()
        retryIn = 0
        waitIdx = -1
        refreshedKey = null
        upNext = false
        upNextLeft = 0
        upNextDismissed = false
        nextAsked = false
        player.stop()
        // the next work starts from its saved place without asking (you are in a flow)
        val h = Graph.watch.history.value[n.key]
        val start = if (h != null && !h.done && h.len > 0 && h.pos > 60 && h.pos / h.len < 0.95) h.pos else 0.0
        prepareFor(n, start, null)
        status = "أجهّز «${n.title}»…"
    }

    // ---------- player events ----------

    override fun onPlaybackStateChanged(playbackState: Int) {
        buffering = playbackState == Player.STATE_BUFFERING
        if (phase != Phase.Playing) return
        if (playbackState == Player.STATE_READY) {
            val d = player.duration
            if (d > 0) durationMs = d
            // a short clip instead of the work = «caching on your debrid» placeholder
            if (!playedOK && d in 1L..90_000L) { failover(true, ""); return }
        }
        if (playbackState == Player.STATE_ENDED) ended()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        this.isPlaying = isPlaying
        publishNow()
    }

    override fun onPlayerError(error: PlaybackException) {
        if (phase != Phase.Playing) return
        val http = (error.cause as? androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException)?.responseCode ?: 0
        val why = playErrorReason(error.errorCode, http)
        // a link that expired after playing a while (RD / host links have a life): fresh links, same place
        val expired = isExpiredHttp(http)
        if (playedOK && expired) toast = "الرابط انتهى — أجيب رابط جديد"
        failover(false, why, expired = expired)
    }

    override fun onTracksChanged(tracks: Tracks) {
        readTracks(tracks)
        if (phase != Phase.Playing) return
        when (unsupportedTracks(tracks)) {
            // Media3 plays the sound with a black screen when the TV cannot decode the video (HEVC 10-bit / AV1 / DV only)
            C.TRACK_TYPE_VIDEO -> {
                toast = "صيغة الفيديو ما يدعمها التلفزيون — أجرب رابط ثاني"
                failover(false, "صيغة فيديو ما يدعمها التلفزيون")
            }
            // video without sound (DTS / TrueHD without a decoder): another link if there is one
            C.TRACK_TYPE_AUDIO -> {
                if (!(nextIdx >= cands.size && streamsDone)) {
                    toast = "صيغة الصوت ما يدعمها التلفزيون — أجرب رابط ثاني"
                    failover(false, "صيغة صوت ما يدعمها التلفزيون")
                } else {
                    toast = "صيغة الصوت ما يدعمها التلفزيون (يشتغل بدون صوت)"
                }
            }
            else -> { }
        }
    }

    /** The track type the device cannot play at all (video or audio exists, none supported), or -1. */
    private fun unsupportedTracks(t: Tracks): Int {
        var hasV = false; var okV = false; var hasA = false; var okA = false
        for (g in t.groups) {
            val sup = (0 until g.length).any { g.isTrackSupported(it) }
            when (g.type) {
                C.TRACK_TYPE_VIDEO -> { hasV = true; if (sup) okV = true }
                C.TRACK_TYPE_AUDIO -> { hasA = true; if (sup) okA = true }
            }
        }
        return when {
            hasV && !okV -> C.TRACK_TYPE_VIDEO
            hasA && !okA && !linkRecorded -> C.TRACK_TYPE_AUDIO
            else -> -1
        }
    }

    private fun ended() {
        if (!playedOK) { failover(true, ""); return }
        countPlay(ended = true)
        checkFinish(force = true)
        if (sleepMode == 2) { upNextDismissed = true; sleepNow(); openRate(); return }
        if (goOn()) return
        val n = next
        if (upNext && n != null) { upNext = false; playNext(n); return }
        openRate()
    }

    private fun tick() {
        if (released || bg) return
        if (SleepTimer.tick()) sleepNow()
        when (phase) {
            Phase.Playing -> tickPlaying()
            Phase.RdWaiting -> { pollTick += 1; if (pollTick % 5 == 0) pollRD() }
            Phase.Failed -> if (retryIn > 0) { retryIn -= 1; if (retryIn == 0) refetch() }
            Phase.Rating -> {
                item?.let { ratingNext(it) }
                if (countdown > 0) {
                    countdown -= 1
                    if (countdown == 0) next?.let { playNext(it) }
                }
            }
            else -> { }
        }
    }

    private fun tickPlaying() {
        val pos = player.currentPosition.coerceAtLeast(0L)
        positionMs = pos
        val d = player.duration
        if (d > 0) durationMs = d
        val t = now()
        if (pos != lastPos || !player.playWhenReady) { lastPos = pos; lastMoveAt = t }
        // paused by you before it started: the «didn't start» clock waits too
        if (!player.playWhenReady) loadedAt = t
        if (player.isPlaying) playingTicks += 1
        if (!playedOK && playingTicks >= 3) onPlayedOK()
        if (!playedOK) {
            if (t - loadedAt > patienceMs) { failover(false, "ما بدأ"); return }
        } else if (player.playWhenReady && player.playbackState != Player.STATE_ENDED && t - lastMoveAt > 20_000) {
            // no progress for 20 s
            failover(false, "علّق")
            return
        }
        if (playedOK && player.isPlaying) {
            secsSinceSave += 1
            if (secsSinceSave >= 10) { secsSinceSave = 0; save() }
            nowTicks += 1
            if (nowTicks >= 5) { nowTicks = 0; publishNow() }
            // link memory: this link really plays
            linkPlayedMs += 1000L
            if (!linkRecorded && linkPlayedMs >= LinkMemory.PLAYED_MS) {
                linkRecorded = true
                LinkMemory.ok(cands.getOrNull(index)?.sig)
            }
        }
        if (playedOK && player.isPlaying && StillWatching.due()) { askStill(); return }
        if (playedOK && player.isPlaying) { watchedSec += 1; countPlay(ended = false) }
        if (playedOK && player.isPlaying) tickStart(pos / 1000.0)
        if (playedOK && player.isPlaying) item?.let { w -> val sig = cands.getOrNull(index)?.sig; com.favlib.tv.ui.watch.Asks.tick(w, pos / 1000.0, durationMs / 1000.0) { LinkMemory.fail(sig) } }
        checkFinish(force = false)
        tickUpNext(pos)
    }

    /** His usual place at the start of this studio's videos, and learning it. */
    private fun tickStart(sec: Double) {
        val studio = item?.studio.orEmpty()
        if (usualDue && durationMs > 0) {
            usualDue = false
            val at = UsualStarts.start(studio = studio, length = durationMs / 1000.0)
            startWatch = StartWatch(if (at > 0) at.toDouble() else sec, at > 0)
            if (at > 0) { seekTo(at * 1000L); usualAt = at; usualTicks = 0; return }
        }
        if (usualAt > 0 && ++usualTicks >= 8) usualAt = 0
        startWatch?.tick(sec)?.let { UsualStarts.note(studio = studio, sec = it) }
    }

    private fun countPlay(ended: Boolean) {
        val w = item ?: return
        if (counted || !com.favlib.tv.data.PlayRules.counts(watchedSec, (durationMs / 1000).toInt(), ended)) return
        counted = true
        com.favlib.tv.data.Moments.played(w.workKey ?: w.key)
        com.favlib.tv.data.Tonight.started(w.key, w.workKey)
    }

    /** Near the end (last 25 s, 40 s on long videos for the credits): «التالي» with a 10 s countdown. */
    private fun tickUpNext(pos: Long) {
        val w = item ?: return
        val d = durationMs
        if (!playedOK || d <= 120_000) return
        val left = d - pos
        if (left <= 120_000) refreshNext(w)
        val autonext = try { Graph.watch.prefs.value.autonext } catch (e: Exception) { true }
        if ((!autonext && !nextQueued) || upNextDismissed || sleepMode == 2 || hold) {
            if (upNext) { upNext = false; upNextLeft = 0 }
            return
        }
        if (left <= 120_000 && next == null && !nextAsked) {
            nextAsked = true
            scope.launch { if (next == null) next = choose(w) }
        }
        val credits = if (d >= 40 * 60_000L) 40_000L else 25_000L
        if (!upNext && left in 1..credits && next != null) {
            upNext = true
            upNextLeft = 10
            return
        }
        if (upNext && player.isPlaying) {
            upNextLeft -= 1
            if (upNextLeft <= 0) upNextNow()
        }
    }

    private fun onPlayedOK() {
        playedOK = true
        caching = false
        AddonHealth.play(playAddon, true)
        item?.let { com.favlib.tv.data.PlayQueue.started(it.key, it.workKey); QueueRun.took(it.key) }
        save()
    }

    /** Saves the position (every 10 s, on exit, on background). */
    fun save() {
        val w = item ?: return
        if (finished || !playedOK || released) return
        val pos = player.currentPosition / 1000.0
        if (pos <= 5) return
        val d = player.duration
        val len = if (d > 0) d / 1000.0 else durationMs / 1000.0
        val keepUrl = playUrl.startsWith("http") && !playUrl.startsWith("https://cloud.invalid/")
        try {
            Graph.watch.saveProgress(
                WatchProgress(
                    item = w,
                    pos = pos,
                    len = len,
                    updated = System.currentTimeMillis() / 1000.0,
                    done = false,
                    streamURL = if (keepUrl) playUrl else "",
                    headers = if (keepUrl) playHeaders else emptyMap(),
                ),
            )
        } catch (e: Exception) { }
    }

    /** Reached 90 % (or the end) ⇒ «seen» once. */
    private fun checkFinish(force: Boolean) {
        val w = item ?: return
        if (finished || !playedOK) return
        val d = durationMs
        if (force || (d > 120_000 && positionMs.toDouble() / d >= 0.9)) {
            finished = true
            try {
                Graph.watch.markDone(w, true)
                w.workKey?.let { k -> Graph.library.setWorkSeen(k, true) }
                if (Graph.watch.queue.value.items.any { q -> q.key == w.key }) Graph.watch.toggleQueue(w)
            } catch (e: Exception) { }
            com.favlib.tv.data.Tonight.started(w.key, w.workKey)
            scope.launch { if (next == null) next = choose(w) }
        }
    }

    private fun readTracks(t: Tracks) {
        val a = ArrayList<TrackOpt>()
        val s = ArrayList<TrackOpt>()
        var anyText = false
        for (g in t.groups) {
            val type = g.type
            if (type != C.TRACK_TYPE_AUDIO && type != C.TRACK_TYPE_TEXT) continue
            for (i in 0 until g.length) {
                if (!g.isTrackSupported(i)) continue
                val f = g.getTrackFormat(i)
                val parts = ArrayList<String>()
                val lbl = f.label
                if (!lbl.isNullOrBlank()) parts.add(lbl)
                val lang = f.language
                if (!lang.isNullOrBlank() && lang != "und") {
                    val n = langName(lang)
                    if (n.isNotEmpty() && n !in parts) parts.add(n)
                }
                if (type == C.TRACK_TYPE_AUDIO && f.channelCount > 0) {
                    parts.add(if (f.channelCount >= 6) "5.1" else if (f.channelCount == 2) "ستيريو" else "${f.channelCount}ch")
                }
                val list = if (type == C.TRACK_TYPE_AUDIO) a else s
                val label = parts.joinToString(" · ").ifEmpty { (if (type == C.TRACK_TYPE_AUDIO) "صوت " else "ترجمة ") + (list.size + 1) }
                val sel = g.isTrackSelected(i)
                if (type == C.TRACK_TYPE_TEXT && sel) anyText = true
                list.add(TrackOpt(g.mediaTrackGroup, i, label, sel))
            }
        }
        audio = a
        subs = s
        subsOff = !anyText
    }

    private fun langName(code: String): String = try {
        val n = Locale.forLanguageTag(code).getDisplayLanguage(Locale.forLanguageTag("ar"))
        if (n.isNullOrBlank()) code else n
    } catch (e: Exception) { code }
}
