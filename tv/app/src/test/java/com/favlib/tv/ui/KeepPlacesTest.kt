package com.favlib.tv.ui

import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.watch.keepPlaces
import com.favlib.tv.watch.BrowseEntry
import org.junit.Assert.assertEquals
import org.junit.Test

class KeepPlacesTest {
    private fun e(p: String, vararg others: String) = Sites.builtin.first().let { d ->
        BrowseEntry(id = "site:$p", title = p, page = p, siteHit = SiteHit(d, p, p, others = others.map { SiteHit(d, it, it) }))
    }
    @Test fun cardsStayWhereTheyAre() {
        val old = listOf(e("a"), e("b"), e("c"))
        // x is better and comes first; b is now listed under y; c was hidden
        val out = keepPlaces(old, listOf(e("x"), e("y", "b"), e("a")))
        assertEquals(listOf("site:a", "site:b", "site:x"), out.map { it.id })
        assertEquals("y", out[1].page)
        assertEquals(out.size, out.map { it.id }.toSet().size)
    }
}
