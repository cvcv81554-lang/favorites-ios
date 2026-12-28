package com.favlib.tv.player

import android.content.Context
import android.os.SystemClock
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** CI on the emulator only (`--ez demo true --ez ear true`): the captions' ear reads the drawn test video, and the log says how it went. */
internal object EarCheck {
    fun run(ctx: Context, url: String) {
        MainScope().launch(Dispatchers.Main) {
            val t = SystemClock.elapsedRealtime()
            val ear = CaptionEar(ctx, com.favlib.tv.watch.AddonClient.http, url, emptyMap(), 20_000)
            var n = 0
            val finder = com.favlib.tv.data.SpeechFinder(ctx.assets.open("speech.bin").use { it.readBytes() })
            var last = 0.0
            while (SystemClock.elapsedRealtime() - t < 40_000) {
                val p = ear.parts.poll()
                if (p != null) {
                    n++; last = p.to
                    val f0 = SystemClock.elapsedRealtime()
                    val spoken = kotlinx.coroutines.withContext(Dispatchers.Default) { finder.spans(p) }.sumOf { it.last - it.first + 1 } / 16_000.0
                    Log.i("FavEar", "speech ${spoken} s, found in ${SystemClock.elapsedRealtime() - f0} ms")
                    Log.i("FavEar", "part $n ${p.from}-${p.to} samples=${p.samples.size} silent=${p.silent} after ${SystemClock.elapsedRealtime() - t} ms")
                } else if (ear.ended || ear.failed) break
                delay(50)
            }
            Log.i("FavEar", "done parts=$n last=$last ended=${ear.ended} failed=${ear.failed} ms=${SystemClock.elapsedRealtime() - t}")
            ear.release()
        }
    }
}
