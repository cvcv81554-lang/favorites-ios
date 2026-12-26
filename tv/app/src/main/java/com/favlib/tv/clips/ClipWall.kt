package com.favlib.tv.clips

import com.favlib.tv.data.Clip

/**
 * Upright clips stand beside each other, up to three; a wide one has the screen for itself. The feed stays one flat list:
 * a row is a range of it. Pure (ClipWallTest).
 */
object ClipWall {
    const val ACROSS = 3
    /** How far ahead a partner for an upright clip is looked for: the ranking stays nearly as it was. */
    private const val LOOK = 12
    /** Site looks among the accounts' clips: one after so many. */
    const val EVERY = 5
    private val WIDE = setOf(ClipFeed.TRAILER, ClipFeed.STASH, ClipFeed.GLIMPSE, ClipFeed.MOMENT)

    fun tall(c: Clip): Boolean = if (c.w > 0 && c.h > 0) c.h > c.w else c.src !in WIDE

    /** [list] with upright clips brought together in threes; the first [keep] stay where they are. */
    fun arrange(list: List<Clip>, keep: Int = 0): List<Clip> {
        val rest = java.util.LinkedList(list.drop(keep))
        val out = ArrayList<Clip>(list.size)
        out += list.take(keep)
        while (rest.isNotEmpty()) {
            val first = rest.removeFirst()
            out += first
            if (!tall(first)) continue
            var missing = ACROSS - 1
            var looked = 0
            val i = rest.iterator()
            while (missing > 0 && looked < LOOK && i.hasNext()) {
                val c = i.next(); looked++
                if (tall(c)) { out += c; i.remove(); missing-- }
            }
        }
        return out
    }

    fun rows(list: List<Clip>): List<IntRange> {
        val out = ArrayList<IntRange>()
        var i = 0
        while (i < list.size) {
            var end = i
            if (tall(list[i])) while (end + 1 < list.size && end - i + 1 < ACROSS && tall(list[end + 1])) end++
            out += i..end
            i = end + 1
        }
        return out
    }

    /** One clip a row: the wall is off. */
    fun singles(list: List<Clip>): List<IntRange> = list.indices.map { it..it }

    /**
     * [more] spread through [feed], one after every [every] clips, never before place [from] (what he has seen and the row he is
     * in stay as they are), never inside a row.
     */
    fun mixIn(feed: List<Clip>, more: List<Clip>, from: Int, every: Int = EVERY): List<Clip> {
        val ids = feed.mapTo(HashSet()) { it.id }
        val new = ArrayDeque(more.filter { it.id.isNotEmpty() && ids.add(it.id) })
        if (new.isEmpty()) return feed
        val out = ArrayList<Clip>(feed.size + new.size)
        var since = 0
        for (r in rows(feed)) {
            if (r.first >= from && since >= every && new.isNotEmpty()) { out += new.removeFirst(); since = 0 }
            for (i in r) { out += feed[i]; if (i >= from) since++ }
        }
        // what found no place: only when the feed is short, so it doesn't end in a long tail of one kind
        out += new.take(every * 2)
        return out
    }
}
