package com.favlib.tv.sites

import android.os.SystemClock
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.diag.DiagMonitor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request
import java.util.concurrent.TimeUnit

/** Links found before they are needed: a few, for a few minutes, each used once (PictureHashTest). */
internal class AheadStore<T>(private val max: Int = 4, private val ttlMs: Long = 4 * 60_000L) {
    private val all = LinkedHashMap<String, Pair<T, Long>>()
    @Synchronized fun put(page: String, v: T, now: Long) {
        all.remove(page)
        all[page] = v to now
        while (all.size > max) all.remove(all.keys.first())
    }
    @Synchronized fun has(page: String, now: Long) = all[page]?.let { now - it.second < ttlMs } == true
    @Synchronized fun take(page: String, now: Long): T? = all.remove(page)?.takeIf { now - it.second < ttlMs }?.first
}

/**
 * «يبدأ على طول»: the card he stops on for a second and a half gets its site link read ahead (the page extractor only,
 * never a WebView) and the video server's connection opened, so OK starts at once. One at a time, never beside a video,
 * dropped when he moves on. Nothing is downloaded but the page and two bytes of the video.
 */
object Ahead {
    private const val DWELL = 1_500L
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val store = AheadStore<SiteMedia>()
    private var job: Job? = null
    private var page = ""

    private fun now() = SystemClock.elapsedRealtime()
    private fun free() = !Cloud.playback.value && DiagMonitor.foreground && SitePrep.routeOk()

    /** For a card: [on] = it has the focus. */
    fun focus(page: String?, on: Boolean) { if (page != null) { if (on) warm(page) else cancel(page) } }

    @Synchronized fun warm(p: String) {
        if (p == page && job?.isActive == true) return
        job?.cancel()
        page = p
        if (store.has(p, now())) return
        job = scope.launch {
            delay(DWELL)
            if (!free() || !Extract.supports(p)) return@launch
            val m = Extract.quick(p, 10_000).media ?: return@launch
            if (isActive && free() && touch(m)) store.put(p, m, now())
        }
    }

    @Synchronized fun cancel(p: String) { if (p == page) { job?.cancel(); job = null; page = "" } }

    /** The link of [p] if it is ready; it is his now (a retry reads the page again). */
    @Synchronized fun take(p: String): SiteMedia? {
        job?.cancel(); job = null; page = ""
        // CI screenshots: a file served by the test machine
        if (DemoLaunch.active && p.endsWith(".mp4")) return SiteMedia(p, emptyMap())
        return store.take(p, now())
    }

    /** Opens the connection the player will use. false = the server already says no. */
    private suspend fun touch(m: SiteMedia): Boolean = withTimeoutOrNull(5_000) {
        try {
            val b = Request.Builder().url(m.url).header("Range", "bytes=0-1")
            for ((k, v) in m.headers) b.header(k, v)
            runInterruptible(Dispatchers.IO) {
                Sites.http.newBuilder().callTimeout(5, TimeUnit.SECONDS).build().newCall(b.build()).execute().use { it.code < 400 }
            }
        } catch (e: java.io.IOException) { false } catch (e: IllegalArgumentException) { false }
    } ?: false
}
