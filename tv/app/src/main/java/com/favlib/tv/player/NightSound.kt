package com.favlib.tv.player

import android.media.audiofx.AudioEffect
import android.media.audiofx.DynamicsProcessing
import android.media.audiofx.LoudnessEnhancer
import android.os.Build
import com.favlib.tv.data.FavLog

/**
 * «صوت الليل»: quiet parts louder, loud parts held down, on one player's audio session. Android's compressor + limiter
 * (API 28), else its loudness effect; a TV with neither plays as usual. Sound passed to a receiver undecoded isn't touched.
 */
internal class NightSound {
    private var fx: AudioEffect? = null
    private var session = 0
    private var on = false

    fun bind(id: Int) { if (id != session) { session = id; apply() } }
    fun turn(v: Boolean) { if (v != on) { on = v; apply() } }

    /** false = turned on, but this TV refused both effects. */
    var works = true
        private set

    private fun apply() {
        release()
        works = true
        if (!on || session <= 0) return
        fx = make { if (Build.VERSION.SDK_INT >= 28) dynamics(session) else null } ?: make { LoudnessEnhancer(session).apply { setTargetGain(700) } }
        works = fx != null
        FavLog.i("night sound: ${fx?.javaClass?.simpleName ?: "none"}")
    }

    private fun make(build: () -> AudioEffect?): AudioEffect? {
        var e: AudioEffect? = null
        return try {
            e = build()
            if (e != null && e.setEnabled(true) == AudioEffect.SUCCESS) e else { e?.release(); null }
        } catch (x: RuntimeException) {
            // an effect this TV lists but can't start
            FavLog.w("night sound: ${x.javaClass.simpleName} ${x.message.orEmpty().take(120)}")
            runCatching { e?.release() }
            null
        }
    }

    @androidx.annotation.RequiresApi(28)
    // the other variant (time resolution) is refused by Android's own effect
    private fun dynamics(id: Int): AudioEffect {
        val c = DynamicsProcessing.Config.Builder(DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION, 2, false, 0, true, 1, false, 0, true).build()
        val band = DynamicsProcessing.MbcBand(true, 20_000f, 8f, 250f, 4f, -34f, 8f, -70f, 1f, 0f, 11f)
        c.setMbcAllChannelsTo(DynamicsProcessing.Mbc(true, true, 1).apply { setBand(0, band) })
        c.setLimiterAllChannelsTo(DynamicsProcessing.Limiter(true, true, 0, 1f, 80f, 10f, -3f, 0f))
        return DynamicsProcessing(0, id, c)
    }

    fun release() { runCatching { fx?.release() }; fx = null }
}
