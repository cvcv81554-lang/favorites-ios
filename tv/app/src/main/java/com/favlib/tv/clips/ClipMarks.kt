package com.favlib.tv.clips

import com.favlib.tv.data.ClipMark

/** Pure helpers for per-clip marks (like / save / seen). Merge rule: the larger `updated` (ms) wins. */
object ClipMarks {
    /**
     * Upper bound of stored marks; the oldest plain "seen" marks go first. Same cap and rule as the phone's
     * mirror (TVLive.phoneMarks), so neither side keeps sending marks the other one prunes again.
     */
    const val MAX = 1500

    /**
     * Merges [remote] into [local]: per id the mark with the larger `updated` wins; on a tie the local one stays
     * (both sides then converge on the next round because the phone applies the same rule).
     */
    fun merge(local: Map<String, ClipMark>, remote: Map<String, ClipMark>): Map<String, ClipMark> {
        if (remote.isEmpty()) return local
        val out = HashMap<String, ClipMark>(local.size + remote.size)
        out.putAll(local)
        for ((id, r) in remote) {
            if (id.isEmpty()) continue
            val l = out[id]
            if (l == null || r.updated > l.updated) out[id] = r
        }
        return prune(out)
    }

    /**
     * The part of [merged] the phone should get back: ids it did not send, and ids where our copy is
     * strictly newer than the one it sent (the rest it already has).
     */
    fun newerThan(merged: Map<String, ClipMark>, sent: Map<String, ClipMark>): Map<String, ClipMark> =
        merged.filter { (id, m) ->
            val s = sent[id]
            s == null || m.updated > s.updated
        }

    /** Applies [change] to [old] (or an empty mark) and stamps it strictly newer than before. */
    fun bump(old: ClipMark?, now: Long, change: (ClipMark) -> ClipMark): ClipMark {
        val base = old ?: ClipMark()
        return change(base).copy(updated = maxOf(now, base.updated + 1))
    }

    /** Keeps at most [max] marks; liked / saved ones are always kept, then the most recently updated. */
    fun prune(marks: Map<String, ClipMark>, max: Int = MAX): Map<String, ClipMark> {
        if (marks.size <= max) return marks
        val keep = marks.filter { it.value.like || it.value.save }
        val room = (max - keep.size).coerceAtLeast(0)
        val rest = marks.entries.filter { !it.value.like && !it.value.save }
            .sortedByDescending { it.value.updated }
            .take(room)
        val out = HashMap<String, ClipMark>(keep.size + rest.size)
        out.putAll(keep)
        for (e in rest) out[e.key] = e.value
        return out
    }
}
