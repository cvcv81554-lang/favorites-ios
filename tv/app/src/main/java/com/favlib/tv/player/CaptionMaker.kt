package com.favlib.tv.player

import android.content.Context
import androidx.annotation.OptIn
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
import com.favlib.tv.data.CaptionCloud
import com.favlib.tv.data.CaptionRules
import com.favlib.tv.data.Captions
import com.favlib.tv.data.SoundCutter
import com.favlib.tv.data.SoundPart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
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
    /** Main thread, like the constructor. */
    fun release() = player.release()

    private companion object { const val OFFSET = 1_000_000_000_000L }   // where Media3's renderers start counting
}

/** Captions on the TV itself: the ear above → [CaptionCloud] hears and translates → [Captions]. Lives as long as its video. */
internal class CaptionMaker(
    private val ctx: Context, private val client: OkHttpClient, private val url: String, private val headers: Map<String, String>, private val len: Double,
    /** Where he is, in seconds. */
    private val pos: () -> Double,
    /** The video itself has enough: the ear may load. */
    private val smooth: () -> Boolean,
) {
    private var language: String? = null
    private val votes = HashMap<String, Int>()
    private var said: List<String> = emptyList()

    suspend fun run() {
        var bad = 0
        while (true) {
            val hole = Captions.track?.gap(pos() - 2)
            if (hole == null) { Captions.say("جاهزة"); delay(1_500); continue }
            if (hole.first > pos() + AHEAD) { Captions.say("جاهزة لقدّام"); delay(1_500); continue }
            if (!smooth()) { delay(1_000); continue }
            try {
                if (read(hole.first, hole.second)) bad = 0 else bad++
            } catch (e: CaptionCloud.Trouble) {
                Captions.say(e.why)
                if (!CaptionCloud.ready) { if (CaptionCloud.trouble.startsWith("خلص") || CaptionCloud.trouble.startsWith("المفتاح") || CaptionCloud.trouble.startsWith("رقم")) return }
                bad++
            }
            if (bad >= 4) { Captions.say("ما قدرت أترجم هالفيديو"); return }
            if (bad > 0) delay(6_000L * bad)
        }
    }

    /** true = something was heard. */
    private suspend fun read(from: Double, to: Double): Boolean {
        val ear = withContext(Dispatchers.Main) { CaptionEar(ctx, client, url, headers, (from * 1000).toLong()) }
        var reached = from
        var any = false
        var quietSince = System.currentTimeMillis()
        try {
            Captions.say("تسمع وتترجم")
            while (true) {
                val p = pos()
                // he went somewhere else
                val hole = Captions.track?.gap(p - 2) ?: return true
                if (hole.first < from - 5 || hole.first > reached + 45) return true
                ear.held = !smooth() || reached > p + AHEAD
                val part = ear.parts.poll()
                if (part == null) {
                    if (ear.failed) return any
                    if (ear.ended) { Captions.add(emptyList(), reached, len); return true }
                    if (ear.held) quietSince = System.currentTimeMillis() else if (System.currentTimeMillis() - quietSince > 60_000) return any
                    delay(250)
                    continue
                }
                val a = if (kotlin.math.abs(part.from - reached) < 3) reached else part.from
                val lines = if (part.silent) emptyList() else lines(part)
                Captions.add(lines, a, part.to)
                reached = part.to; any = true; quietSince = System.currentTimeMillis()
                if (reached >= to - 0.5) return true
            }
        } finally { withContext(NonCancellable + Dispatchers.Main) { ear.release() } }
    }

    private suspend fun lines(part: SoundPart): List<com.favlib.tv.data.CaptionCue> {
        val heard = CaptionCloud.hear(part, language)
        if (heard.lines.isEmpty()) return emptyList()
        if (language == null && heard.language.isNotEmpty()) {
            val n = (votes[heard.language] ?: 0) + heard.lines.sumOf { it.t.length }
            votes[heard.language] = n
            if (n > 200) language = heard.language
        }
        if (heard.language == "ar") return CaptionRules.spread(heard.lines)
        val text = heard.lines.map { it.t }
        val arabic = CaptionCloud.arabic(text, said)
        said = (said + text).takeLast(6)
        return CaptionRules.spread(heard.lines.mapIndexedNotNull { i, c -> arabic[i]?.let { c.copy(t = it) } })
    }
    private companion object { const val AHEAD = 480.0 }
}
