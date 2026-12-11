package com.favlib.tv.watch

import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import java.util.concurrent.ConcurrentHashMap

/** In-memory key → WatchItem for everything seen this session (feed, search, history, queue). */
object WatchCache {
    private const val MAX = 6000
    private val map = ConcurrentHashMap<String, WatchItem>()

    fun put(item: WatchItem) {
        if (map.size > MAX) map.clear()
        map[item.key] = item
    }

    fun putAll(items: Collection<WatchItem>) {
        if (map.size + items.size > MAX) map.clear()
        for (i in items) map[i.key] = i
    }

    fun get(key: String): WatchItem? {
        map[key]?.let { return it }
        val fromHistory = try { Graph.watch.history.value[key]?.item } catch (e: Exception) { null }
        if (fromHistory != null) { map[key] = fromHistory; return fromHistory }
        val fromQueue = try { Graph.watch.queue.value.items.firstOrNull { it.key == key } } catch (e: Exception) { null }
        if (fromQueue != null) { map[key] = fromQueue; return fromQueue }
        return WatchFeed.items.value.firstOrNull { it.key == key }
    }
}
