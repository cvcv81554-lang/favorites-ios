package com.favlib.tv.watch

import com.favlib.tv.data.WatchItem

// «التالي» selection (pure, unit-tested): next in the «للمشاهدة» queue, else another unseen work of the same performer.

/**
 * [queue]: your watch queue in order. [pool]: candidate items, newest first (feed + per-performer results).
 * [isSeen]: finished in history or marked seen in the library.
 * Queue: the item after [after] when it is queued (wrapping round), else the first one; seen items are skipped.
 * Performers: her first performer is tried first, then the others; never the same work again.
 */
fun chooseNext(
    after: WatchItem,
    queue: List<WatchItem>,
    pool: List<WatchItem>,
    isSeen: (WatchItem) -> Boolean,
): WatchItem? {
    fun same(x: WatchItem) = x.key == after.key || (x.workKey != null && x.workKey == after.workKey)
    val i = queue.indexOfFirst { it.key == after.key }
    val ordered = if (i >= 0) queue.drop(i + 1) + queue.take(i) else queue
    ordered.firstOrNull { !same(it) && !isSeen(it) }?.let { return it }
    for (pid in after.performerIds) {
        pool.firstOrNull { x -> pid in x.performerIds && !same(x) && !isSeen(x) }?.let { return it }
    }
    return null
}
