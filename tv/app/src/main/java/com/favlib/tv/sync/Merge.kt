package com.favlib.tv.sync

import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.WatchFix
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.WatchQueue

/** Merge rules of tv/SYNC.md `/v1/state`. Pure functions; ties keep the local (TV) value. */
object Merge {

    /** Union by `item.key`; for a key on both sides the larger `updated` wins. */
    fun history(local: Map<String, WatchProgress>, remote: List<WatchProgress>): Map<String, WatchProgress> {
        val out = LinkedHashMap(local)
        for (r in remote) {
            val key = r.item.key
            if (key.isEmpty()) continue
            val l = out[key]
            if (l == null || r.updated > l.updated) {
                // The phone never sends its stream links (""): keep our own last link for «كمّل» on the TV.
                out[key] = if (l != null && r.streamURL.isEmpty()) r.copy(streamURL = l.streamURL, headers = l.headers) else r
            }
        }
        return out
    }

    /**
     * `updated` (seconds) for a change made on this TV now: always after the entry it replaces, so a TV clock that
     * runs behind the phone's does not make our newer progress lose the merge.
     */
    fun stampAfter(nowSec: Double, previous: Double?): Double =
        if (previous == null || nowSec > previous) nowSec else previous + 0.001

    /** Same cap as the phone (WatchHistory keeps 250); without it the two sides would keep re-sending trimmed entries. */
    const val HISTORY_MAX = 250

    /** Keeps only the [max] newest entries by `updated` (returns [h] itself when nothing is trimmed). */
    fun capHistory(h: Map<String, WatchProgress>, max: Int = HISTORY_MAX): Map<String, WatchProgress> {
        if (h.size <= max) return h
        val keep = h.entries.sortedByDescending { it.value.updated }.take(max).mapTo(HashSet()) { it.key }
        val out = LinkedHashMap<String, WatchProgress>()
        for ((k, v) in h) if (k in keep) out[k] = v
        return out
    }

    /** The whole queue from the side with the larger `updated` (items de-duplicated by key). */
    fun queue(local: WatchQueue, remote: WatchQueue?): WatchQueue {
        if (remote == null || remote.updated <= local.updated) return local
        return remote.copy(items = remote.items.distinctBy { it.key })
    }

    /** Union by meta id; the larger `updated` wins. */
    fun fixes(local: Map<String, WatchFix>, remote: Map<String, WatchFix>): Map<String, WatchFix> {
        val out = LinkedHashMap(local)
        for ((id, r) in remote) {
            val l = out[id]
            if (l == null || r.updated > l.updated) out[id] = r
        }
        return out
    }

    /** Clip marks (v2): union by clip id; the larger `updated` wins, ties keep the local mark. */
    fun clipMarks(local: Map<String, ClipMark>, remote: Map<String, ClipMark>): Map<String, ClipMark> {
        val out = LinkedHashMap(local)
        for ((id, r) in remote) {
            if (id.isEmpty()) continue
            val l = out[id]
            if (l == null || r.updated > l.updated) out[id] = r
        }
        return out
    }

    /**
     * Prefs / add-ons (v2): does the phone's value replace ours?
     * A stamp of 0 means a v1 phone, which always wins (v1 rule); otherwise the larger stamp wins, ties keep ours.
     */
    fun phoneWins(phoneStamp: Long, tvStamp: Long): Boolean = phoneStamp <= 0L || phoneStamp > tvStamp

    /** Should the TV send its own value back (only to a v2 phone, only when the TV's stamp is newer)? */
    fun tvNewer(phoneStamp: Long, tvStamp: Long): Boolean = phoneStamp > 0L && tvStamp > phoneStamp

    /**
     * Every "file:" photo ref of a snapshot in upload priority order (de-duplicated):
     * each performer's cover, then work posters, then the other performer photos.
     */
    fun photoRefsInOrder(snap: LibrarySnapshot): List<String> {
        val out = LinkedHashSet<String>()
        for (p in snap.performers) {
            val cover = p.photos.firstOrNull()
            if (cover != null && isFileRef(cover)) out.add(cover)
        }
        for (w in snap.works) if (isFileRef(w.p)) out.add(w.p)
        for (p in snap.performers) for (ref in p.photos.drop(1)) if (isFileRef(ref)) out.add(ref)
        return out.toList()
    }

    fun isFileRef(ref: String): Boolean = ref.startsWith("file:") && ref.length > 5
}
