package com.favlib.tv

import android.app.Application
import com.favlib.tv.data.DataModule

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        // Keep the last crash (stack trace only, no URLs/keys are part of it) so Settings can show it — the owner can photograph it.
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            runCatching {
                var txt = java.time.LocalDateTime.now().toString() + " [" + t.name + "]\n"
                if (e is OutOfMemoryError) runCatching {
                    // which threads filled the process: name groups with counts
                    val all = Thread.getAllStackTraces().keys
                    val groups = all.groupingBy { it.name.replace(Regex("[-#\\s]*\\d+$"), "") }.eachCount()
                        .entries.sortedByDescending { it.value }.take(8).joinToString(" · ") { "${it.key}=${it.value}" }
                    val rt = Runtime.getRuntime()
                    txt += "threads=${all.size} · heap=${(rt.totalMemory() - rt.freeMemory()) / 1048576}MB/${rt.maxMemory() / 1048576}MB\n$groups\n"
                }
                txt = (txt + e.stackTraceToString()).take(4000)
                java.io.File(filesDir, "last_crash.txt").writeText(txt)
            }
            prev?.uncaughtException(t, e)
        }
        // Fills com.favlib.tv.data.Graph (library, watch state, pairing, photos) and starts the sync server.
        DataModule.init(this)
        com.favlib.tv.sites.Sites.init(this)
        com.favlib.tv.vpn.AppVpn.init(this)
        // «Play Next» row on the Android TV home (safe to call more than once; no-op on TVs without the provider).
        runCatching { com.favlib.tv.tvhome.WatchNextPublisher.start(this) }
    }
}
