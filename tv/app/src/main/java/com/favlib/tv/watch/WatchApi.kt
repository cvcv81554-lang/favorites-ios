package com.favlib.tv.watch

import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work

/**
 * The surface the rest of the app (library UI) uses from the watch layer.
 * Owned and implemented by the watch layer; signatures are a contract — keep them.
 */
object WatchApi {
    /** Looks for a playable add-on result for a library work (title/date/performers). Null if none. */
    suspend fun findForWork(work: Work): WatchItem? = WatchFeed.findForWork(work)

    /** Add-on results for one performer (newest first). */
    suspend fun forPerformer(performerId: String): List<WatchItem> = WatchFeed.forPerformer(performerId)

    /** A watch item seen in this session (feed, search, history or queue), by key. */
    fun item(key: String): WatchItem? = WatchCache.get(key)
}
