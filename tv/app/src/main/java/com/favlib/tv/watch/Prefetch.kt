package com.favlib.tv.watch

import android.content.Context
import android.net.ConnectivityManager
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.WatchItem
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.ConcurrentHashMap

/**
 * Instant start: when an item page stays open ~600 ms, the best stream is resolved in the background
 * (add-on streams, then Real-Debrid unrestrict of the top cached torrent) and the ready URL is kept ~10 min.
 * Item page only (never from row cards: scrolling would add a torrent per card to the RD account).
 * One prefetch at a time; a new focus cancels the previous one. Never runs without Real-Debrid or on a metered network.
 * A ready link that expires (or is evicted) without being played has its torrent removed from RD again,
 * when the prefetch was what added it.
 * Nothing here is logged (RD links and add-on URLs are secrets).
 */
object Prefetch {
    class Ready(
        val itemKey: String,
        val streamId: String,
        val url: String,
        val headers: Map<String, String>,
        val addon: String,
        val label: String,
        val filename: String,
        val bytes: Long,
        val sig: LinkSig,
        val at: Long,
        /** Torrent hash, and whether this prefetch added it to the RD account (then it is removed if unused). */
        val hash: String = "",
        val added: Boolean = false,
    ) {
        /** Handed to the player at least once: its torrent is never removed here. */
        @Volatile var used: Boolean = false
    }

    private const val DWELL_MS = 600L
    private const val TTL_MS = 10 * 60_000L
    private const val MAX = 12

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val gate = Semaphore(1)
    private val ready = ConcurrentHashMap<String, Ready>()
    private val _readyKeys = MutableStateFlow<Set<String>>(emptySet())

    /** Item keys with a ready link (for a small «يبدأ فورًا» hint). */
    val readyKeys: StateFlow<Set<String>> = _readyKeys.asStateFlow()

    @Volatile private var app: Context? = null
    private val lock = Any()
    private var job: Job? = null
    private var jobKey: String? = null

    fun attach(ctx: Context) {
        if (app == null) app = ctx.applicationContext
    }

    private fun metered(): Boolean {
        val c = app ?: return true
        return try {
            val cm = c.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return true
            cm.isActiveNetworkMetered
        } catch (e: Exception) { true }
    }

    private fun allowed(): Boolean = RealDebrid.enabled && Addons.enabled().isNotEmpty() && !metered()

    /** A card / page got focus. Cheap; call from the main thread. */
    fun focus(item: WatchItem) {
        if (!RealDebrid.enabled) return
        if (fresh(item.key) != null) return
        synchronized(lock) {
            if (jobKey == item.key && job?.isActive == true) return
            job?.cancel()
            jobKey = item.key
            job = scope.launch {
                delay(DWELL_MS)
                if (allowed()) run(item)
            }
        }
    }

    /** Focus left [item]: drop its pending prefetch (an RD unrestrict already running still finishes). */
    fun blur(item: WatchItem) {
        synchronized(lock) {
            if (jobKey == item.key) {
                job?.cancel()
                job = null
                jobKey = null
            }
        }
    }

    private suspend fun run(item: WatchItem): Unit = gate.withPermit {
        var last: List<AddonStream> = emptyList()
        withTimeoutOrNull(14_000L) { WatchFeed.streams(item).collect { last = it } }
        val top = last.firstOrNull { canPlay(it) } ?: return@withPermit
        val hash = top.hash ?: return@withPermit
        // only links the add-on marks as ready on the debrid: an uncached one would start a download
        if (!top.cached) return@withPermit
        val jobKey = rdJobKey(hash, top.fileIdx)
        val added = !RealDebrid.hasJob(jobKey)
        // not cancelled half-way: a magnet added to the account is always followed through (or removed by RD.resolve)
        val r = withContext(NonCancellable) {
            withTimeoutOrNull(15_000L) { RealDebrid.resolve(hash, top.filename, keepIfDownloading = false, fileIdx = top.fileIdx) }
        }
        if (r is RDResult.Ready) {
            prune()
            val first = top.name.lineSequence().firstOrNull()?.trim() ?: ""
            val label = listOf(qualityLabel(top).ifEmpty { first }, Addons.name(top.addon)).filter { it.isNotEmpty() }.joinToString(" — ")
            ready[item.key] = Ready(
                itemKey = item.key, streamId = top.id, url = r.url, headers = top.headers, addon = top.addon,
                label = label, filename = r.filename.ifEmpty { top.filename }, bytes = if (r.size > 0) r.size else top.bytes,
                sig = LinkSig.of(top), at = System.currentTimeMillis(), hash = jobKey, added = added,
            )
            publish()
            // expire on time even if nothing asks for it again (frees the RD torrent when unused)
            scope.launch { delay(TTL_MS + 1_000L); fresh(item.key) }
        }
    }

    /** An entry left the cache: remove its torrent when this prefetch added it and it was never played. */
    private fun dropped(r: Ready) {
        if (!r.added || r.used || r.hash.isEmpty()) return
        // the player may have resolved the same torrent itself (play pressed before the prefetch finished)
        if (RemoteBus.nowPlaying.value?.item?.key == r.itemKey) return
        scope.launch { withContext(NonCancellable) { RealDebrid.delete(r.hash) } }
    }

    private fun fresh(key: String): Ready? {
        val r = ready[key] ?: return null
        if (System.currentTimeMillis() - r.at >= TTL_MS) {
            if (ready.remove(key, r)) { publish(); dropped(r) }
            return null
        }
        return r
    }

    /** The ready link for an item (kept for its 10 minutes, so a replay starts fast too). */
    fun take(itemKey: String): Ready? = fresh(itemKey)?.also { it.used = true }

    /** The ready link did not play: forget it. */
    fun invalidate(itemKey: String) {
        if (ready.remove(itemKey) != null) publish()
    }

    private fun prune() {
        val t = System.currentTimeMillis()
        for ((k, r) in ready.entries.toList()) {
            if (t - r.at >= TTL_MS && ready.remove(k, r)) dropped(r)
        }
        while (ready.size >= MAX) {
            val oldest = ready.entries.minByOrNull { it.value.at } ?: break
            if (ready.remove(oldest.key, oldest.value)) dropped(oldest.value)
        }
    }

    private fun publish() {
        _readyKeys.value = HashSet(ready.keys)
    }
}
