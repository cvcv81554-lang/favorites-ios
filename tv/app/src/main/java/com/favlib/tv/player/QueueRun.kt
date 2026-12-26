package com.favlib.tv.player

import com.favlib.tv.data.LineStore
import com.favlib.tv.data.PlayLine
import com.favlib.tv.data.PlayQueue
import com.favlib.tv.data.WatchItem
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SitePlay

/**
 * What plays from «التالي», and which video was on before it: once his list is empty that one's channel or list goes on.
 * The order after every video, in both players: his list, then what was running, then the app's own pick. Main thread. (Phone: App/PlayChain.swift.)
 */
object QueueRun {
    /** The item from the list that plays or is being looked for. */
    var key = ""; private set
    private var from = ""
    /** What it is called in the list itself: a library work plays under another key ([became]). */
    private var asked = ""
    /** Didn't play in this sitting: not tried again. */
    private val failed = HashSet<String>()
    /** Handed to the page that finds its link ([com.favlib.tv.ui.screens.NextScreen]). */
    var pending: WatchItem? = null; private set

    fun playing(id: String): Boolean = key.isNotEmpty() && key == id
    /** The last video that was not from the list. */
    fun base(id: String): String = if (playing(id) && from.isNotEmpty()) from else id
    /** The channel knows a site video by its page. */
    fun onChannel(id: String): Boolean = Channel.playing(base(id).removePrefix("site:"))

    /** [after] = "": he starts it himself from a page. [queued] = false: the next of the list that was running. */
    fun go(n: WatchItem, after: String, queued: Boolean = true) {
        if (after.isEmpty()) failed.clear()
        from = if (after.isEmpty() || !queued) "" else base(after)
        key = if (queued) n.key else ""
        asked = key
        pending = n
    }
    /** A library work got a link: it plays under that key. */
    fun became(id: String) { if (key.isNotEmpty()) key = id }
    /** Something he chose himself. */
    fun off() { key = ""; from = ""; asked = ""; pending = null; failed.clear() }
    fun bad(id: String) { failed += id; if (playing(id)) failed += asked }
    /** It plays, or it can't: out of the list under the key it was put there with. */
    fun took(id: String) { if (playing(id)) PlayQueue.remove(asked) }

    fun next(after: String, work: String? = null): WatchItem? = PlayLine.next(PlayQueue.items, after, work) { it.key !in failed }
    /** The next one of the site list that was running before. */
    fun line(id: String): SiteHit? = SitePlay.pageOf(base(id))?.let { SitePlay.next(it) }
    fun item(h: SiteHit): WatchItem = WatchItem(SitePlay.historyKey(h.page), com.favlib.tv.sites.HitRules.display(h.title), poster = h.thumb, performerIds = SitePlay.who(h.page), studio = h.site.name)
}

/** It plays: out of the list, with the same work from anywhere else. */
fun LineStore.started(key: String, work: String?) {
    for (x in PlayLine.rows(all.value)) if (x.item.key == key || (!work.isNullOrEmpty() && x.item.workKey == work)) remove(x.item.key)
}
