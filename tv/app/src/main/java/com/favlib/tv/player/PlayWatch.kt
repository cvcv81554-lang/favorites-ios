package com.favlib.tv.player

import android.app.Activity
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.video.VideoFrameMetadataListener
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import kotlinx.coroutines.delay
import java.util.Collections
import java.util.Locale

/**
 * What both players do beside playing: the screen's rate, «صوت الليل» and the numbers of «معلومات التشغيل». One per
 * ExoPlayer, main thread; released with it.
 */
@androidx.annotation.OptIn(UnstableApi::class)
internal class PlayWatch(private val player: ExoPlayer, private val activity: Activity?) : AnalyticsListener {
    private val main = Handler(Looper.getMainLooper())
    private val night = NightSound()
    private var gone = false

    /** The video's own frame rate, 0 = not known yet or variable. */
    var fps by mutableStateOf(0f); private set
    var hdr by mutableStateOf(false); private set
    var nightWorks by mutableStateOf(true); private set
    /** This TV has more than one rate to choose from. */
    val rates: Boolean = activity?.let { a -> runCatching { DisplayRate.several(a) }.getOrDefault(false) } ?: false
    private var speed = 0L

    fun night(on: Boolean) { night.turn(on); nightWorks = night.works }
    fun smooth(on: Boolean) {
        player.videoChangeFrameRateStrategy = if (on) C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS else C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_OFF
        if (on) follow() else DisplayRate.letGo()
    }

    fun release() {
        gone = true
        player.removeAnalyticsListener(this)
        runCatching { player.clearVideoFrameMetadataListener(meter) }
        night.release()
        DisplayRate.letGo()
    }

    private fun follow() { if (!gone && PlayPrefs.smooth && rates && fps > 0f) activity?.let { DisplayRate.want(it, fps) } }

    // ── the video's frame rate: from the file, else measured over its first frames ──

    private fun seen(f: Format) {
        hdr = ColorInfo.isTransferHdr(f.colorInfo)
        val known = RateRules.real(f.frameRate)
        if (known > 0f) { fps = known; follow() } else { fps = 0f; meter.begin() }
    }

    private val meter = object : VideoFrameMetadataListener {
        private val stamps = Collections.synchronizedList(ArrayList<Long>())
        private var tries = 0
        fun begin() { stamps.clear(); tries = 0; player.setVideoFrameMetadataListener(this) }
        /** The player's own thread. */
        override fun onVideoFrameAboutToBeRendered(presentationTimeUs: Long, releaseTimeNs: Long, format: Format, mediaFormat: android.media.MediaFormat?) {
            stamps.add(presentationTimeUs)
            if (stamps.size != 96) return
            val r = RateRules.measure(stamps.toList())
            stamps.clear()
            main.post {
                if (gone) return@post
                // a jump inside the count spoils it: counted again, three times at most
                if (r > 0f) { fps = r; follow() }
                if (r > 0f || ++tries >= 3) player.clearVideoFrameMetadataListener(this)
            }
        }
    }

    init {
        player.addAnalyticsListener(this)
        night.bind(player.audioSessionId)
        player.videoFormat?.let { seen(it) }
    }

    override fun onVideoInputFormatChanged(eventTime: AnalyticsListener.EventTime, format: Format, decoderReuseEvaluation: DecoderReuseEvaluation?) = seen(format)
    override fun onAudioSessionIdChanged(eventTime: AnalyticsListener.EventTime, audioSessionId: Int) { night.bind(audioSessionId); nightWorks = night.works }
    override fun onBandwidthEstimate(eventTime: AnalyticsListener.EventTime, totalLoadTimeMs: Int, totalBytesLoaded: Long, bitrateEstimate: Long) { speed = bitrateEstimate }

    // ── «معلومات التشغيل» ──

    fun lines(): List<String> {
        val v = player.videoFormat
        val a = player.audioFormat
        val size = player.videoSize
        fun mbps(b: Long) = String.format(Locale.US, "%.1f Mbps", b / 1_000_000.0)
        val rate = if (fps > 0f) String.format(Locale.US, "%.3f", fps).trimEnd('0').trimEnd('.') + " fps" else ""
        val counters = player.videoDecoderCounters
        val screen = activity?.let { runCatching { DisplayRate.now(it) }.getOrNull() }
        val filtered = !PlayPrefs.look.off && !hdr
        return listOf(
            listOf(if (size.height > 0) "${size.width}×${size.height}" else "", codecName(v?.sampleMimeType, v?.codecs), rate, if (hdr) "HDR" else ""),
            listOf(v?.bitrate?.takeIf { it > 0 }?.let { "video " + mbps(it.toLong()) }.orEmpty(), codecName(a?.sampleMimeType, a?.codecs), if (speed > 0) "net " + mbps(speed) else ""),
            listOf("buffer ${player.totalBufferedDuration / 1000} s", "dropped ${counters?.droppedBufferCount ?: 0} / ${(counters?.renderedOutputBufferCount ?: 0) + (counters?.droppedBufferCount ?: 0)}"),
            listOf(screen?.let { "screen ${it.w}×${it.h} @ " + String.format(Locale.US, "%.2f Hz", it.hz) }.orEmpty(), if (filtered) "picture filter" else ""),
        ).map { l -> l.filter { it.isNotEmpty() }.joinToString(" · ") }.filter { it.isNotEmpty() }
    }
}

internal fun codecName(mime: String?, codecs: String?): String {
    val m = (mime ?: "").lowercase()
    val n = when {
        m.contains("hevc") || m.contains("h265") -> "HEVC (H.265)"
        m.contains("avc") || m.contains("h264") -> "H.264"
        m.contains("av01") || m.endsWith("/av1") -> "AV1"
        m.contains("vp9") -> "VP9"
        m.contains("eac3") -> "E-AC-3"
        m.contains("ac3") -> "AC-3"
        m.contains("mp4a") || m.contains("aac") -> "AAC"
        m.contains("opus") -> "Opus"
        m.contains("dts") -> "DTS"
        m.contains("truehd") -> "TrueHD"
        m.contains("flac") -> "FLAC"
        else -> mime?.substringAfter('/')?.uppercase(Locale.US) ?: ""
    }
    return if (n.isEmpty() && !codecs.isNullOrBlank()) codecs else n
}

/** Call it after the effect that releases [player]: effects end in reverse order. */
@Composable
internal fun rememberPlayWatch(player: ExoPlayer): PlayWatch {
    val ctx = LocalContext.current
    val w = remember(player) { PlayPrefs.attach(ctx); PlayWatch(player, DisplayRate.activity(ctx)) }
    DisposableEffect(w) { onDispose { w.release() } }
    LaunchedEffect(w, PlayPrefs.night) { w.night(PlayPrefs.night) }
    LaunchedEffect(w, PlayPrefs.smooth) { w.smooth(PlayPrefs.smooth) }
    return w
}

/** The numbers over the video, in the corner, renewed every second while they are on. */
@Composable
internal fun InfoLine(w: PlayWatch, modifier: Modifier = Modifier) {
    if (!PlayPrefs.info) return
    var lines by remember(w) { mutableStateOf(w.lines()) }
    LaunchedEffect(w) { while (true) { lines = w.lines(); delay(1_000) } }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
        Column(modifier.padding(24.dp).clip(RoundedCornerShape(10.dp)).background(Color(0x99000000)).padding(horizontal = 14.dp, vertical = 10.dp)) {
            for (l in lines) Text(l, style = MaterialTheme.typography.bodySmall, color = Color.White)
        }
    }
}
