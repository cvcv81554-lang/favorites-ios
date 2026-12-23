package com.favlib.tv.sync

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteNews
import com.favlib.tv.watch.isMinorBirth
import java.time.LocalDate

/** `alerts` of `/v1/state`: new videos of his favourites on the sites and copies found of his library works. */
object Alerts {
    const val MAX = 60

    fun current(lib: LibrarySnapshot): List<Alert> = of(SiteNews.state.value, SiteMarks.state.value, lib, LocalDate.now())

    /** Pure. Newest first; nothing he hid, saw or asked not to be told about, and only confirmed adults. */
    internal fun of(news: SiteNews.State, marks: SiteMarks.State, lib: LibrarySnapshot, today: LocalDate): List<Alert> {
        val adults = lib.performers.filter { !isMinorBirth(it.birth, today) }.mapTo(HashSet()) { it.id }
        val works = lib.works.associateBy { it.key }
        fun fine(who: List<String>, page: String) = who.isNotEmpty() && who.all { it in adults } && who.none { "p:$it" in marks.ignored } && page !in marks.hidden && page !in marks.seen
        val fresh = news.items.filter { it.fresh && fine(it.hit.who, it.hit.page) && "${it.hit.who.first()}|${it.hit.page}" !in marks.notHer }.map { i ->
            Alert("siteNew:" + i.hit.page, "siteNew", i.hit.who.first(), null, i.hit.page, i.hit.title, https(i.hit.thumb), i.hit.at)
        }
        val found = news.found.mapNotNull { (key, h) ->
            val w = works[key]?.takeIf { !it.seen && fine(it.who, h.page) && "w:$key" !in marks.ignored } ?: return@mapNotNull null
            Alert("found:$key", "found", w.who.first(), key, h.page, w.t.ifBlank { h.title }, https(w.p).ifEmpty { https(h.thumb) }, h.at)
        }
        return (fresh + found).sortedByDescending { it.at }.distinctBy { it.id }.take(MAX)
    }
    private fun https(s: String) = s.takeIf { it.startsWith("https://") }.orEmpty()
}
