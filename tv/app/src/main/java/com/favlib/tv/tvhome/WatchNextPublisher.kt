package com.favlib.tv.tvhome

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import androidx.tvprovider.media.tv.TvContractCompat
import androidx.tvprovider.media.tv.WatchNextProgram
import com.favlib.tv.data.Graph
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.ui.lock.PinStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Android TV home «Play Next» (Watch Next row): the newest 10 in-progress items (1 %–95 %) from the watch history.
 * Re-synced 4 s after the history settles, off the main thread; every provider call is guarded because some
 * TVs ship without the TV provider. Entries the user removed from the launcher stay away until watched again.
 * Off unless he turns it on in Settings (anyone who turns the TV on sees that row): then, and with the app PIN set, it is
 * emptied (it would bypass the lock); paused while something plays.
 */
object WatchNextPublisher {
    private const val MAX = 10
    private const val DEBOUNCE_MS = 4_000L
    private const val PREFS = "favtv_watchnext"
    private const val K_PUBLISHED = "published"

    // TvContractCompat constants (raw values: the constant holders are interfaces in some versions)
    private const val WATCH_NEXT_TYPE_CONTINUE = 0
    private const val TYPE_MOVIE = 0
    private const val ASPECT_RATIO_16_9 = 0

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val started = AtomicBoolean(false)

    /** Idempotent; call with any context (App.onCreate is best). */
    fun start(ctx: Context) {
        if (!started.compareAndSet(false, true)) return
        val app = ctx.applicationContext
        com.favlib.tv.watch.WatchLocalPrefs.attach(app)
        scope.launch {
            try {
                // Re-sync when the history settles, when the PIN is set / removed, and when playback stops.
                // Nothing is touched while something plays (the history changes every few seconds then).
                val playing = RemoteBus.nowPlaying.map { it?.playing == true }.distinctUntilChanged()
                combine(Graph.watch.history, PinStore.changes, playing, com.favlib.tv.watch.WatchLocalPrefs.tvHome) { h, _, p, _ -> h to p }.collectLatest { (h, p) ->
                    if (p) return@collectLatest
                    delay(DEBOUNCE_MS)
                    runCatching { sync(app, h) }
                }
            } catch (e: Exception) {
                started.set(false)
            }
        }
    }

    /** What belongs in the row, newest first (pure). */
    fun desired(h: Map<String, WatchProgress>): List<WatchProgress> =
        h.values.asSequence()
            .filter { it.item.key.isNotBlank() && !it.done && it.len > 0 }
            .filter { val f = it.pos / it.len; f >= 0.01 && f <= 0.95 }
            .sortedByDescending { it.updated }
            .distinctBy { it.item.key }
            .take(MAX)
            .toList()

    @SuppressLint("RestrictedApi")
    private fun sync(ctx: Context, h: Map<String, WatchProgress>) {
        val pm = ctx.packageManager
        if (!pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK) && !pm.hasSystemFeature("android.software.live_tv")) return
        val cr = ctx.contentResolver
        val sp = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        // App lock on: nothing on the TV home may show or open what is behind the PIN. Remove every row we
        // published and forget them (so they come back as fresh rows, not «removed by the user», once unlocked).
        if (PinStore(ctx).isSet() || !com.favlib.tv.watch.WatchLocalPrefs.tvHome.value) {
            cr.query(TvContractCompat.WatchNextPrograms.CONTENT_URI, null, null, null, null)?.use { c ->
                while (c.moveToNext()) {
                    val p = runCatching { WatchNextProgram.fromCursor(c) }.getOrNull() ?: continue
                    runCatching { cr.delete(TvContractCompat.buildWatchNextProgramUri(p.id), null, null) }
                }
            }
            sp.edit().remove(K_PUBLISHED).apply()
            return
        }
        val want = LinkedHashMap<String, WatchProgress>()
        for (p in desired(h)) want[p.item.key] = p
        val existing = HashMap<String, WatchNextProgram>()
        cr.query(TvContractCompat.WatchNextPrograms.CONTENT_URI, null, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val p = runCatching { WatchNextProgram.fromCursor(c) }.getOrNull() ?: continue
                val k = p.internalProviderId
                if (k.isNullOrEmpty()) continue
                if (existing.containsKey(k)) runCatching { cr.delete(TvContractCompat.buildWatchNextProgramUri(p.id), null, null) }
                else existing[k] = p
            }
        }
        val published = HashMap<String, Long>()
        for (line in sp.getStringSet(K_PUBLISHED, emptySet()).orEmpty()) {
            val i = line.lastIndexOf('\t')
            if (i > 0) published[line.substring(0, i)] = line.substring(i + 1).toLongOrNull() ?: 0L
        }
        // gone from history / finished / beyond the newest 10
        for ((k, p) in existing) if (k !in want) runCatching { cr.delete(TvContractCompat.buildWatchNextProgramUri(p.id), null, null) }
        val nextPublished = HashMap<String, Long>()
        for ((k, wp) in want) {
            val eng = (wp.updated * 1000).toLong()
            val old = existing[k]
            val visible = old != null && old.isBrowsable
            // the user removed it from the launcher and has not watched it since: leave it out
            if (!visible && published[k] == eng) { nextPublished[k] = eng; continue }
            val prog = build(ctx, wp, eng)
            if (visible && old != null) {
                if (old.lastEngagementTimeUtcMillis != eng || old.lastPlaybackPositionMillis != (wp.pos * 1000).toInt()) {
                    runCatching { cr.update(TvContractCompat.buildWatchNextProgramUri(old.id), prog.toContentValues(), null, null) }
                }
            } else {
                if (old != null) runCatching { cr.delete(TvContractCompat.buildWatchNextProgramUri(old.id), null, null) }
                runCatching { cr.insert(TvContractCompat.WatchNextPrograms.CONTENT_URI, prog.toContentValues()) }
            }
            nextPublished[k] = eng
        }
        sp.edit().putStringSet(K_PUBLISHED, nextPublished.map { it.key + "\t" + it.value }.toSet()).apply()
    }

    private fun build(ctx: Context, wp: WatchProgress, eng: Long): WatchNextProgram {
        val item = wp.item
        val open = Intent(Intent.ACTION_VIEW, DeepLinks.uriFor(item.key)).setPackage(ctx.packageName)
        val b = WatchNextProgram.Builder()
        b.setWatchNextType(WATCH_NEXT_TYPE_CONTINUE)
        b.setLastEngagementTimeUtcMillis(eng)
        b.setType(TYPE_MOVIE)
        b.setTitle(item.title.ifEmpty { "المفضلة" })
        if (item.date.isNotEmpty() || item.studio.isNotEmpty()) {
            b.setDescription(listOf(item.studio, item.date).filter { it.isNotEmpty() }.joinToString(" · "))
        }
        val poster = item.poster.let { if (it.startsWith("http://")) "https://" + it.substring(7) else it }
        if (poster.startsWith("https://")) {
            b.setPosterArtUri(Uri.parse(poster))
            b.setPosterArtAspectRatio(ASPECT_RATIO_16_9)
        }
        b.setLastPlaybackPositionMillis((wp.pos * 1000).toInt())
        b.setDurationMillis((wp.len * 1000).toInt())
        b.setInternalProviderId(item.key)
        b.setIntentUri(Uri.parse(open.toUri(Intent.URI_INTENT_SCHEME)))
        return b.build()
    }
}
