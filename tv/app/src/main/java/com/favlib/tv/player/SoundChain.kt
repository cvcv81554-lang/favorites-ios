package com.favlib.tv.player

import android.content.Context
import android.os.Handler
import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer
import java.util.WeakHashMap

/** [Leveler] inside a player. Sound that goes to a receiver undecoded never comes through here. */
@androidx.annotation.OptIn(UnstableApi::class)
internal class LevelProcessor : BaseAudioProcessor() {
    private class Start(val level: Float?)
    private val chain = Leveler()
    private var buf = ShortArray(0)
    /** Set by the main thread, taken by the player's sound thread before its next piece. */
    @Volatile private var start: Start? = Start(null)
    @Volatile private var result: Pair<Float, Float>? = null

    fun turn(even: Boolean, night: Boolean) { chain.even = even; chain.night = night }
    fun begin(level: Float?) { result = null; start = Start(level) }
    fun measured(): Pair<Float, Float>? = result

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat =
        if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT) inputAudioFormat else AudioProcessor.AudioFormat.NOT_SET

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val out = replaceOutputBuffer(size)
        start?.let { start = null; chain.begin(it.level) }
        if (!chain.even && !chain.night) out.put(inputBuffer) else {
            val n = size / 2
            if (buf.size < n) buf = ShortArray(n)
            inputBuffer.asShortBuffer().get(buf, 0, n)
            chain.format(inputAudioFormat.channelCount, inputAudioFormat.sampleRate)
            chain.process(buf, n)
            out.asShortBuffer().put(buf, 0, n)
            inputBuffer.position(inputBuffer.limit())
            out.position(size)
            chain.measured()?.let { result = it }
        }
        out.flip()
    }

    override fun onReset() { buf = ShortArray(0) }
}

/** Builds players whose sound goes through a [LevelProcessor], and finds it again. */
@androidx.annotation.OptIn(UnstableApi::class)
internal object SoundChain {
    private val of = WeakHashMap<ExoPlayer, LevelProcessor>()

    class Renderers(ctx: Context) : DefaultRenderersFactory(ctx) {
        val level = LevelProcessor()
        override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink? =
            DefaultAudioSink.Builder(context).setEnableFloatOutput(enableFloatOutput).setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .setAudioProcessors(arrayOf<AudioProcessor>(level)).build()
    }
    /** Hardware decoders first, the next one when the first refuses to start. */
    fun renderers(ctx: Context): Renderers = Renderers(ctx).apply {
        setEnableDecoderFallback(true)
        setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF)
    }
    fun attach(p: ExoPlayer, r: Renderers): ExoPlayer { of[p] = r.level; return p }
    fun of(p: ExoPlayer): LevelProcessor? = of[p]
}

/**
 * «بداية هادية»: the sound rises from low to normal when he opens a video, and when it goes on after a pause or a black screen.
 * With the player's own volume, so what already waits in the TV's sound buffer rises too.
 */
internal class SoftStart(private val player: ExoPlayer, private val main: Handler) {
    private var from = 0L
    private var ms = 0L
    private var armed = false
    private var stoppedAt = -1L

    private val tick = object : Runnable {
        override fun run() {
            val x = curve(SystemClock.elapsedRealtime() - from, ms)
            player.volume = x
            if (x < 1f) main.postDelayed(this, 50)
        }
    }

    fun paused() { stoppedAt = SystemClock.elapsedRealtime(); main.removeCallbacks(tick) }
    /** He (or a video opening) said play; the sound itself starts a moment later: [sounding]. */
    fun play() {
        main.removeCallbacks(tick)
        val auto = stoppedAt < 0 && SystemClock.elapsedRealtime() - byItself < 20_000
        if (!PlayPrefs.soft || auto) { armed = false; player.volume = 1f; return }
        ms = length(if (stoppedAt < 0) -1 else SystemClock.elapsedRealtime() - stoppedAt)
        armed = true
        player.volume = LOW
    }
    fun sounding() { if (armed) { armed = false; from = SystemClock.elapsedRealtime(); tick.run() } }
    fun release() { main.removeCallbacks(tick) }

    companion object {
        private const val LOW = 0.06f
        /** When the last video started by itself: no rise from one video of a sitting to the next. */
        @Volatile private var byItself = -60_000L
        fun next() { byItself = SystemClock.elapsedRealtime() }

        /** A press on pause and back is not a new start. [away] ms, -1 = the video is opening. */
        fun length(away: Long): Long = if (away in 0 until 5_000) 600 else 2_500
        fun curve(t: Long, ms: Long): Float = if (t >= ms) 1f else (LOW + (1 - LOW) * (t.coerceAtLeast(0) / ms.toFloat()).let { it * it }).coerceIn(LOW, 1f)
    }
}
