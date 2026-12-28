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
            var last = 0.0
            while (SystemClock.elapsedRealtime() - t < 40_000) {
                val p = ear.parts.poll()
                if (p != null) {
                    n++; last = p.to
                    Log.i("FavEar", "part $n ${p.from}-${p.to} samples=${p.samples.size} silent=${p.silent} after ${SystemClock.elapsedRealtime() - t} ms")
                } else if (ear.ended || ear.failed) break
                delay(50)
            }
            Log.i("FavEar", "done parts=$n last=$last ended=${ear.ended} failed=${ear.failed} ms=${SystemClock.elapsedRealtime() - t}")
            ear.release()
        }
    }
}
