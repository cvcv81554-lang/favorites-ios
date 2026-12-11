package com.favlib.tv.watch

import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem

/**
 * In-memory key → WatchItem for everything seen this session (feed, search, history, queue).
 * Small LRU (a ~2 GB TV): the least recently used items go first instead of clearing everything.
 */
object WatchCache {
    private const val MAX = 1500

    private val map = object : LinkedHashMap<String, WatchItem>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, WatchItem>?): Boolean = size > MAX
    }

    fun put(item: WatchItem) {
        synchronized(map) { map[item.key] = item }
    }

    fun putAll(items: Collection<WatchItem>) {
        synchronized(map) { for (i in items) map[i.key] = i }
    }

    fun get(key: String): WatchItem? {
        synchronized(map) { map[key] }?.let { return it }
        val fromHistory = try { Graph.watch.history.value[key]?.item } catch (e: Exception) { null }
        if (fromHistory != null) { put(fromHistory); return fromHistory }
        val fromQueue = try { Graph.watch.queue.value.items.firstOrNull { it.key == key } } catch (e: Exception) { null }
        if (fromQueue != null) { put(fromQueue); return fromQueue }
        return WatchFeed.items.value.firstOrNull { it.key == key }
    }
}
