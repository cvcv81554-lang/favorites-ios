package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Moments
import com.favlib.tv.sites.Extract
import com.favlib.tv.sites.Glimpse
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.Sites
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** What the TV adds to the feed by itself while it plays: looks at site videos, and moments of his. One visit of the clips screen. */
class ClipExtras(private val prefs: ClipPrefs) {
    private var asked: Set<String> = emptySet()
    private var dry = false
    private var cuts: ArrayDeque<MomentClips.Cut>? = null

    /** Some looks not in the feed yet ([have]: their pages). Empty = nothing now. */
    suspend fun looks(have: Set<String>): List<Clip> {
        if (dry || Sites.enabled.value.isEmpty()) return emptyList()
        val (items, now) = Glimpse.more(asked, have, emptyList())
        if (items.isEmpty() && now == asked) dry = true
        asked = now
        val byId = Graph.library.snapshot.value.performers.associateBy { it.id }
        SitePlay.note(items.map { it.hit })
        for (i in items) SitePlay.setWho(i.hit.page, i.who)
        return items.take(12).mapNotNull { ClipDeck.look(it) }.filter { ClipFeed.fine(it, byId, ClipDeck.today()) }
    }

    /** The next moment whose video can play right now; a moment without a link at hand is passed over, never waited for on the screen. */
    suspend fun moment(): Clip? = withContext(Dispatchers.Default) {
        val byId = Graph.library.snapshot.value.performers.associateBy { it.id }
        val all = Moments.all.value
        val ignored = com.favlib.tv.sites.SiteMarks.state.value.ignored
        val queue = cuts ?: ArrayDeque(MomentClips.pick(all, prefs.moments(), System.currentTimeMillis() / 1000.0) { k -> all[k]?.i?.performerIds.orEmpty().let { it.isNotEmpty() && Moments.adult(it) && it.none { id -> "p:$id" in ignored } } }).also { cuts = it }
        var tries = 0
        while (queue.isNotEmpty() && tries < 3) {
            val cut = queue.removeFirst()
            val item = all[cut.item]?.i ?: continue
            tries++
            val (url, headers) = link(cut.item) ?: continue
            val c = Clip(
                id = cut.id, url = url, thumb = httpsRef(item.poster), title = item.title, src = ClipFeed.MOMENT, who = item.performerIds, workKey = item.workKey,
                dur = cut.len.toDouble(), headers = headers, page = cut.item, from = cut.start.toDouble(), to = (cut.start + cut.len).toDouble(),
            )
            if (ClipFeed.fine(c, byId, ClipDeck.today())) return@withContext c
        }
        null
    }

    private suspend fun link(key: String): Pair<String, Map<String, String>>? {
        val page = SitePlay.pageOf(key)
        if (page == null) return Graph.watch.history.value[key]?.takeIf { it.streamURL.isNotEmpty() }?.let { it.streamURL to it.headers }
        val def = Sites.byHost(android.net.Uri.parse(page).host.orEmpty()) ?: return null
        if (def.id !in Sites.enabled.value) return null
        return Extract.quick(page, 12_000).media?.let { it.url to it.headers }
    }
}
