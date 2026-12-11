package com.favlib.tv.sync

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
            if (l == null || r.updated > l.updated) out[key] = r
        }
        return out
    }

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
