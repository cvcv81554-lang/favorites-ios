package com.favlib.tv

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import com.favlib.tv.data.DataModule
import kotlinx.coroutines.Dispatchers
import java.util.concurrent.TimeUnit

class App : Application(), ImageLoaderFactory {
    override fun onCreate() {
        super.onCreate()
        // «الأداء والأعطال»: exits Android recorded for the previous runs, memory, freezes (see diag/DiagMonitor.kt).
        com.favlib.tv.diag.DiagMonitor.start(this)
        // Keep the last crash (stack trace only, no URLs/keys are part of it) so Settings can show it — the owner can photograph it.
        val prev = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { t, e ->
            runCatching {
                var txt = java.time.LocalDateTime.now().toString() + " [" + t.name + "]\n"
                val rt = Runtime.getRuntime()
                if (e is OutOfMemoryError) runCatching {
                    // which threads filled the process: name groups with counts
                    val all = Thread.getAllStackTraces().keys
                    val groups = all.groupingBy { it.name.replace(Regex("[-#:\\s]*\\d+$"), "") }.eachCount()
                        .entries.sortedByDescending { it.value }.take(10).joinToString(" · ") { "${it.key}=${it.value}" }
                    txt += "threads=${all.size} · heap=${(rt.totalMemory() - rt.freeMemory()) / 1048576}MB/${rt.maxMemory() / 1048576}MB\n$groups\n"
                } else {
                    txt += "heap=${(rt.totalMemory() - rt.freeMemory()) / 1048576}MB/${rt.maxMemory() / 1048576}MB\n"
                }
                // native side: all threads (Java + native) and the address space used (32-bit TVs run out of it first)
                runCatching {
                    val st = java.io.File("/proc/self/status").readLines()
                        .filter { it.startsWith("Threads:") || it.startsWith("VmSize:") || it.startsWith("VmRSS:") }
                        .joinToString(" · ") { it.replace(Regex("\\s+"), " ") }
                    if (st.isNotEmpty()) txt += st + "\n"
                }
                txt = (txt + e.stackTraceToString()).take(4000)
                java.io.File(filesDir, "last_crash.txt").writeText(txt)
                // same text in «الأداء والأعطال», written now (the process dies right after)
                com.favlib.tv.diag.Diag.record(
                    com.favlib.tv.diag.DiagEvent(
                        System.currentTimeMillis(), "crash",
                        "التطبيق طاح · " + (e.javaClass.simpleName.ifEmpty { "خطأ" }),
                        com.favlib.tv.diag.DiagRules.redact(txt),
                    ),
                    sync = true,
                )
            }
            prev?.uncaughtException(t, e)
        }
        // Fills com.favlib.tv.data.Graph (library, watch state, pairing, photos) and starts the sync server.
        DataModule.init(this)
        com.favlib.tv.cloud.Cloud.init(this)
        com.favlib.tv.sites.Sites.init(this)
        com.favlib.tv.watch.WatchLocalPrefs.attach(this)
        com.favlib.tv.data.Moments.init(filesDir)
        com.favlib.tv.data.PlayQueue.init(filesDir)
        com.favlib.tv.data.Tonight.init(filesDir)
        com.favlib.tv.data.Captions.attach(this)
        com.favlib.tv.player.CaptionAhead.start(this)
        com.favlib.tv.player.UsualStarts.init(filesDir)
        com.favlib.tv.data.SeriesRuns.init(filesDir)
        com.favlib.tv.sites.Upgrades.init(filesDir)
        com.favlib.tv.ui.watch.Asks.init(filesDir)
        com.favlib.tv.clips.ClipTaste.init(filesDir)
        com.favlib.tv.data.Fx.init(filesDir)
        com.favlib.tv.data.Takes.init(filesDir)
        com.favlib.tv.ui.lock.Private.init(this)
        com.favlib.tv.sites.SiteWorks.start(kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default))
        com.favlib.tv.player.Levels.init(filesDir)
        com.favlib.tv.player.Channel.init(filesDir)
        com.favlib.tv.ui.games.Games.init(filesDir)
        com.favlib.tv.watch.MyRows.attach(this)
        com.favlib.tv.sync.TvBackup.init(this)
        com.favlib.tv.vpn.AppVpn.init(this)
        com.favlib.tv.sites.SitePrep.start(this)
        com.favlib.tv.ui.settings.AutoUpdate.start(this)
        // «Play Next» row on the Android TV home (safe to call more than once; no-op on TVs without the provider).
        runCatching { com.favlib.tv.tvhome.WatchNextPublisher.start(this) }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        com.favlib.tv.diag.DiagMonitor.trim(level)
    }

    override fun onLowMemory() {
        super.onLowMemory()
        com.favlib.tv.diag.DiagMonitor.trim(-1)
    }

    /**
     * The one image loader of the app (every AsyncImage / context.imageLoader), tuned for a ~2 GB TV:
     * - memory cache 12% of the app heap (Coil's default is 20%) — posters are decoded at card size anyway;
     * - disk cache bounded at 120 MB (default: 2% of the disk, up to 250 MB);
     * - RGB_565 for opaque photos (half the bytes of ARGB_8888);
     * - at most 3 downloads and 1 decode at once: Coil's default runs both on Dispatchers.IO (up to 64 threads),
     *   so scrolling a long grid could start dozens of threads — the TV already died once of pthread_create OOM;
     * - the app's OkHttp connection pool, with its own small dispatcher so posters never take the add-on slots.
     */
    override fun newImageLoader(): ImageLoader = ImageLoader.Builder(this)
        .memoryCache { MemoryCache.Builder(this).maxSizePercent(0.12).build() }
        .diskCache {
            DiskCache.Builder().directory(cacheDir.resolve("image_cache")).maxSizeBytes(120L * 1024 * 1024).build()
        }
        .okHttpClient {
            com.favlib.tv.watch.AddonClient.http.newBuilder()
                .addInterceptor(com.favlib.tv.cloud.MegaClient.media)
                .dispatcher(okhttp3.Dispatcher().apply { maxRequests = 8; maxRequestsPerHost = 4 })
                .callTimeout(20, TimeUnit.SECONDS)
                .build()
        }
        .fetcherDispatcher(Dispatchers.IO.limitedParallelism(3))
        .decoderDispatcher(Dispatchers.IO.limitedParallelism(1))
        .allowRgb565(true)
        .respectCacheHeaders(false)
        .build()
}
