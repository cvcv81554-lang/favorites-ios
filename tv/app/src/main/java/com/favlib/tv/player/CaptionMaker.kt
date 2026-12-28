package com.favlib.tv.player

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.favlib.tv.data.CaptionBox
import com.favlib.tv.data.CaptionCloud
import com.favlib.tv.data.CaptionCue
import com.favlib.tv.data.CaptionLine
import com.favlib.tv.data.CaptionRules
import com.favlib.tv.data.Captions
import com.favlib.tv.data.SoundCutter
import com.favlib.tv.data.SoundPart
import com.favlib.tv.data.SpeechFinder
import com.favlib.tv.data.SpeechPack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentLinkedQueue

/** Reads the sound of a video faster than it plays, without a picture and without a sound: a second player whose sink only collects. */
@OptIn(UnstableApi::class)
internal class CaptionEar(ctx: Context, client: OkHttpClient, url: String, headers: Map<String, String>, fromMs: Long) {
    val parts = ConcurrentLinkedQueue<SoundPart>()
    @Volatile var held = false
    @Volatile var ended = false; private set
    @Volatile var failed = false; private set
    private val cutter = SoundCutter()

    private inner class Sink(base: AudioSink) : ForwardingAudioSink(base) {
        private var rate = 48_000
        private var channels = 2
        private var at = AudioSink.CURRENT_POSITION_NOT_SET
        private var over = false
        override fun supportsFormat(format: Format) = format.sampleMimeType == MimeTypes.AUDIO_RAW && format.pcmEncoding == C.ENCODING_PCM_16BIT
        override fun getFormatSupport(format: Format) = if (supportsFormat(format)) AudioSink.SINK_FORMAT_SUPPORTED_DIRECTLY else AudioSink.SINK_FORMAT_UNSUPPORTED
        override fun configure(inputFormat: Format, specifiedBufferSize: Int, outputChannels: IntArray?) { rate = inputFormat.sampleRate; channels = inputFormat.channelCount.coerceAtLeast(1) }
        override fun play() {}
        override fun pause() {}
        override fun handleDiscontinuity() {}
        override fun flush() { at = AudioSink.CURRENT_POSITION_NOT_SET; over = false }
        override fun reset() {}
        override fun release() {}
        override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
            if (held || parts.size >= 2) return false
            val us = if (presentationTimeUs >= OFFSET) presentationTimeUs - OFFSET else presentationTimeUs
            val frames = buffer.remaining() / (2 * channels)
            cutter.add(buffer, us / 1e6, rate, channels)
            while (cutter.ready) cutter.take()?.let(parts::add) ?: break
            at = presentationTimeUs + frames * 1_000_000L / rate
            return true
        }
        override fun playToEndOfStream() {
            if (over) return
            over = true
            cutter.take(all = true)?.let(parts::add)
            ended = true
        }
        override fun isEnded() = over
        override fun hasPendingData() = at != AudioSink.CURRENT_POSITION_NOT_SET
        override fun getCurrentPositionUs(sourceEnded: Boolean) = at
    }

    private val player: ExoPlayer

    init {
        val app = ctx.applicationContext
        val sink = Sink(DefaultAudioSink.Builder(app).build())
        val only = RenderersFactory { handler, _, audio, _, _ -> arrayOf(MediaCodecAudioRenderer(app, MediaCodecSelector.DEFAULT, handler, audio, sink)) }
        val load = DefaultLoadControl.Builder().setBufferDurationsMs(4_000, 15_000, 500, 500).setTargetBufferBytes(8 * 1024 * 1024).setPrioritizeTimeOverSizeThresholds(false).build()
        val ua = headers.entries.firstOrNull { it.key.equals("User-Agent", true) }?.value
        val ds = OkHttpDataSource.Factory(client).setDefaultRequestProperties(headers.filterKeys { !it.equals("User-Agent", true) })
        if (ua != null) ds.setUserAgent(ua)
        val item = MediaItem.Builder().setUri(url)
        streamMime(url)?.let { item.setMimeType(it) }
        player = ExoPlayer.Builder(app, only).setLoadControl(load).build()
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon().setForceLowestBitrate(true).build()
        player.addListener(object : Player.Listener { override fun onPlayerError(error: PlaybackException) { failed = true } })
        player.setMediaSource(DefaultMediaSourceFactory(ds).createMediaSource(item.build()))
        player.seekTo(fromMs)
        player.playWhenReady = true
        player.prepare()
    }
    /** Seconds, 0 = not known yet. Main thread. */
    fun length(): Double = player.duration.let { if (it > 0) it / 1000.0 else 0.0 }
    /** Main thread, like the constructor. */
    fun release() = player.release()

    private companion object { const val OFFSET = 1_000_000_000_000L }   // where Media3's renderers start counting
}

/**
 * Captions on the TV itself: the ear above → [SpeechFinder] keeps what is spoken → [CaptionCloud] hears and translates → [box],
 * then an editor reads the scenes again and betters the lines. Lives as long as its video.
 */
internal class CaptionMaker(
    private val ctx: Context, private val client: OkHttpClient, private val url: String, private val headers: Map<String, String>, private val len: Double,
    private val box: CaptionBox,
    /** How many of the women are known. */
    women: Int,
    /** Where he is, in seconds. */
    private val pos: () -> Double,
    /** The video itself has enough: the ear may load. */
    private val smooth: () -> Boolean,
    /** Seconds kept ready before him. */
    private val ahead: Double = 480.0,
    /** Made before he opens it: the whole, then done. */
    private val once: Boolean = false,
) {
    private var language: String? = null
    private val votes = HashMap<String, Int>()
    private var said: List<String> = emptyList()
    private val cast = CaptionRules.cast(women)
    private val finder: SpeechFinder? by lazy {
        try { SpeechFinder(ctx.applicationContext.assets.open("speech.bin").use { it.readBytes() }) } catch (e: java.io.IOException) { null }
    }
    private var noted = 0

    /** true = all of it is there. */
    suspend fun run(): Boolean {
        var bad = 0
        try {
            while (true) {
                val hole = box.now?.gap(pos() - 2)
                if (hole == null || hole.first > pos() + ahead) {
                    if (review(hole?.first ?: len, hole == null)) continue
                    if (once) return hole == null
                    box.tell(if (box.now?.whole == true) "جاهزة لكل الفيديو" else "جاهزة لقدّام")
                    note()
                    delay(1_500); continue
                }
                if (!smooth()) { delay(1_000); continue }
                try {
                    if (read(hole.first, hole.second)) bad = 0 else bad++
                } catch (e: CaptionCloud.Trouble) {
                    box.tell(e.why)
                    if (!CaptionCloud.ready && (e.why.startsWith("خلص") || e.why.startsWith("المفتاح") || e.why.startsWith("رقم"))) return false
                    bad++
                }
                if (bad >= 4) { box.tell("ما قدرت أترجم هالفيديو"); return false }
                if (bad > 0) delay(6_000L * bad)
            }
        } finally { note() }
    }
    /** The phone may take it. */
    private fun note() {
        val t = box.now ?: return
        val mark = t.src.size * 4 + t.src.sumOf { it.c }
        if (mark != noted && t.src.isNotEmpty()) { noted = mark; Captions.noteMade(t) }
    }

    /** true = something was heard. */
    private suspend fun read(from: Double, to: Double): Boolean {
        val ear = withContext(Dispatchers.Main) { CaptionEar(ctx, client, url, headers, (from * 1000).toLong()) }
        finder?.reset()
        var pack = SpeechPack()
        var reached = from
        var any = false
        var quietSince = System.currentTimeMillis()
        suspend fun flush() {
            if (pack.start.isNaN()) return
            val done = pack
            pack = SpeechPack()
            val a = if (kotlin.math.abs(done.start - reached) < 3) reached else done.start
            val lines = if (done.seconds < 0.3) emptyList() else lines(done)
            box.now?.let { box.put(it.plusLines(lines, a, done.end)) }
            reached = done.end; any = true; quietSince = System.currentTimeMillis()
        }
        try {
            box.tell("تسمع وتترجم")
            while (true) {
                val p = pos()
                // he went somewhere else
                val hole = box.now?.gap(p - 2) ?: return true
                if (hole.first < from - 5 || hole.first > reached + 45) return true
                ear.held = !smooth() || reached > p + ahead
                val part = ear.parts.poll()
                if (part == null) {
                    if (ear.failed) { flush(); return any }
                    if (ear.ended) {
                        flush()
                        box.now?.let { box.put(it.plusLines(emptyList(), reached, len)) }
                        return true
                    }
                    if (ear.held) { flush(); quietSince = System.currentTimeMillis() } else if (System.currentTimeMillis() - quietSince > 60_000) return any
                    delay(250)
                    continue
                }
                val f = finder
                pack.add(part, if (part.silent) emptyList() else if (f == null) listOf(part.samples.indices) else f.spans(part))
                // near him every part goes at once; further on several go together
                if (part.to < p + 45 || pack.seconds >= 24 || pack.covers > 150 || part.to >= to - 0.5) flush()
                if (reached >= to - 0.5) return true
            }
        } finally { withContext(NonCancellable + Dispatchers.Main) { ear.release() } }
    }

    private suspend fun lines(pack: SpeechPack): List<CaptionLine> {
        val heard = CaptionCloud.hear(pack.sound(), language)
        if (heard.lines.isEmpty()) return emptyList()
        if (language == null && heard.language.isNotEmpty()) {
            val n = (votes[heard.language] ?: 0) + heard.lines.sumOf { it.t.length }
            votes[heard.language] = n
            if (n > 200) language = heard.language
        }
        fun back(c: CaptionCue): CaptionCue { val s = pack.real(c.s); return c.copy(s = s, e = maxOf(pack.real(c.e, closing = true), s + 0.05)) }
        val said1 = if (heard.words.isNotEmpty()) CaptionRules.sentences(heard.words.map(::back)) else heard.lines.map(::back).filter { it.e > it.s }
        if (said1.isEmpty()) return emptyList()
        val text = said1.map { it.t }
        if (heard.language == "ar") return said1.map { CaptionLine(it.s, it.e, it.t, it.t, 1) }
        val arabic = CaptionCloud.arabic(text, said, cast)
        said = (said + text).takeLast(6)
        return said1.mapIndexedNotNull { i, c -> arabic[i]?.let { CaptionLine(c.s, c.e, c.t, it) } }
    }

    /** One scene looked at again. true = there was one. */
    private suspend fun review(upTo: Double, over: Boolean): Boolean {
        val t = box.now ?: return false
        if (!CaptionCloud.ready || CaptionCloud.used > CaptionCloud.FREE * 7 / 10) return false
        val from = t.src.indexOfFirst { it.c == 0 && it.s < upTo }
        if (from < 0) return false
        val end = minOf(t.src.size, from + 40)
        if (end - from < 40 && !over) return false   // the rest of the scene is still to come
        val part = t.src.subList(from, end)
        box.tell("تراجع الترجمة")
        val got = try { CaptionCloud.review(part, t.src.subList(maxOf(0, from - 12), from), t.src.subList(end, minOf(t.src.size, end + 8)), cast) } catch (e: CaptionCloud.Trouble) { return false }
        val better = HashMap<Double, CaptionLine>()
        part.forEachIndexed { i, l -> if (l.c == 0) better[l.s] = l.copy(a = got[i] ?: l.a, c = 1) }
        box.now?.let { box.put(it.with(better)) }
        return true
    }
}

/** «هذا السطر غلط»: the line he just saw, translated again with its scene. */
internal object CaptionFix {
    /** What the panel says under the button. */
    var note by androidx.compose.runtime.mutableStateOf(""); private set
    private var job: kotlinx.coroutines.Job? = null

    fun line(women: Int) {
        val at = Captions.lastAt
        val t = Captions.track ?: return
        if (job?.isActive == true || at < 0) return
        if (!CaptionCloud.ready) { note = "المترجم الذكي مو جاهز الحين"; return }
        val i = t.src.indexOfLast { it.s <= at + 0.3 }.takeIf { it >= 0 && at < t.src[it].e + 3 }
        if (i == null) { note = "هالسطر جا من الجوال، ما أقدر أصلحه من هنا"; return }
        note = "يترجمه من جديد…"
        job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
            val l = t.src[i]
            val a = try { CaptionCloud.again(l, t.src.subList(maxOf(0, i - 8), i), t.src.subList(i + 1, minOf(t.src.size, i + 7)), CaptionRules.cast(women)) } catch (e: CaptionCloud.Trouble) { null }
            val cur = Captions.track
            if (a == null || cur == null || cur.key != t.key) { note = "ما ضبط، جرّب مرة ثانية"; return@launch }
            Captions.put(cur.with(mapOf(l.s to l.copy(a = a, c = 2))))
            Captions.lastLine = a
            note = "صار: «$a»"
            Captions.track?.let { Captions.noteMade(it) }
        }
    }
    fun clear() { note = "" }
}

/** Captions before he opens it: «موعد الليلة» and the first of «التالي», while nothing plays and more than half of the day's credit is there. */
internal object CaptionAhead {
    private val tried = HashSet<String>()

    fun start(ctx: Context) {
        val app = ctx.applicationContext
        kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + Dispatchers.Default).launch {
            delay(60_000)
            withContext(Dispatchers.Main) { PlayPrefs.attach(app) }
            while (true) {
                delay(20_000)
                if (!idle()) continue
                val x = (com.favlib.tv.data.Tonight.items.take(2) + com.favlib.tv.data.PlayQueue.items.take(2)).firstOrNull { it.key !in tried } ?: continue
                tried += x.key
                try { make(app, x) } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { com.favlib.tv.data.FavLog.w("captions ahead: ${e.javaClass.simpleName}") }
            }
        }
    }
    private fun idle() = PlayPrefs.captions && CaptionCloud.ready && CaptionCloud.used < CaptionCloud.FREE / 2 && !com.favlib.tv.data.DemoLaunch.active &&
        com.favlib.tv.diag.DiagMonitor.foreground && !busy()
    private fun busy() = Captions.playing > 0 || com.favlib.tv.cloud.Cloud.playback.value || com.favlib.tv.data.RemoteBus.nowPlaying.value != null

    private class Link(val key: String, val url: String, val headers: Map<String, String>, val client: OkHttpClient)

    private suspend fun link(x: com.favlib.tv.data.WatchItem): Link? {
        if (!com.favlib.tv.data.Moments.adult(x.performerIds)) return null
        com.favlib.tv.data.LineStore.sitePage(x)?.let { page ->
            val m = com.favlib.tv.sites.Extract.resolve(page) ?: return null
            return Link("site:$page", m.url, com.favlib.tv.ui.sites.captionHeaders(m), m.client())
        }
        val item = if (x.metas.isNotEmpty()) x else x.workKey?.let { com.favlib.tv.data.Graph.library.work(it) }?.let { com.favlib.tv.watch.WatchApi.findForWork(it) } ?: return null
        com.favlib.tv.watch.WatchCache.put(item)
        com.favlib.tv.watch.Prefetch.focus(item)
        repeat(45) {
            if (item.key in com.favlib.tv.watch.Prefetch.readyKeys.value) {
                val r = com.favlib.tv.watch.Prefetch.take(item.key) ?: return null
                return Link(item.key, r.url, r.headers, com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(0, java.util.concurrent.TimeUnit.SECONDS).build())
            }
            delay(1_000)
        }
        return null
    }

    private suspend fun make(app: Context, x: com.favlib.tv.data.WatchItem) {
        val l = link(x) ?: return
        val probe = withContext(Dispatchers.Main) { CaptionEar(app, l.client, l.url, l.headers, 0).also { it.held = true } }
        var len = 0.0
        try {
            repeat(60) { if (len <= 0 && !probe.failed) { delay(500); len = withContext(Dispatchers.Main) { probe.length() } } }
        } finally { withContext(NonCancellable + Dispatchers.Main) { probe.release() } }
        if (len < 30) return
        val box = object : CaptionBox {
            @Volatile private var t = Captions.read(l.key, len) ?: com.favlib.tv.data.CaptionTrack(l.key, len)
            override val now get() = t
            override fun put(t: com.favlib.tv.data.CaptionTrack) { this.t = t; Captions.save(t) }
            override fun tell(text: String) {}
        }
        if (box.now.whole) return
        kotlinx.coroutines.coroutineScope {
            val job = launch { CaptionMaker(app, l.client, l.url, l.headers, len, box, x.performerIds.size, { 0.0 }, { true }, ahead = 1e9, once = true).run() }
            // he opens something, or the credit goes down: his watching comes first; what is made stays
            while (job.isActive) { delay(1_000); if (!idle()) { job.cancel(); tried -= x.key } }
        }
    }
}
