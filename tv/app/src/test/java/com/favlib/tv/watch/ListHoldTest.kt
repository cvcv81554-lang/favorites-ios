package com.favlib.tv.watch

import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.Sites
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** What he has seen never moves. The same cases as FavCore's ListHoldTests. */
class ListHoldTest {
    private fun e(p: String, vararg others: String) = Sites.builtin.first().let { d ->
        BrowseEntry(id = "site:$p", title = p, page = p, siteHit = SiteHit(d, p, p, others = others.map { SiteHit(d, it, it) }))
    }
    private fun pages(l: List<BrowseEntry>) = l.joinToString(" ") { it.id.removePrefix("site:") }
    private fun held(vararg p: String) = ListHold().apply { take(p.map { e(it) }, false) }

    @Test fun bestOrderUntilHeMoves() {
        val h = held("a", "b")
        assertEquals("x b a", pages(h.take(listOf(e("x"), e("b"), e("a")), false)))
        assertEquals(0, h.fresh)
    }

    @Test fun wavesGoAfterWhatHeSaw() {
        val h = held("a", "b", "c")
        assertEquals("a b c x", pages(h.take(listOf(e("x"), e("c"), e("a"), e("b")), true)))
        assertEquals(1, h.fresh)
        val more = listOf(e("y"), e("x"), e("c"), e("a"), e("b"), e("z"))
        assertEquals("a b c x y z", pages(h.take(more, true)))
        assertEquals(2, h.fresh)
        assertEquals("y x c a b z", pages(h.take(more, false)))
        assertEquals(0, h.fresh)
    }

    @Test fun moreAtTheEndIsNotWorthReordering() {
        val h = held("a", "b")
        assertEquals("a b c", pages(h.take(listOf(e("a"), e("b"), e("c")), true)))
        assertEquals(0, h.fresh)
    }

    @Test fun copyMergesIntoTheCardHeSaw() {
        val h = held("a", "b", "c")
        h.take(listOf(e("y", "b"), e("a"), e("c")), true)
        assertEquals("a b c", pages(h.shown))
        assertEquals("y", h.shown[1].page)
        assertEquals("a b c", pages(h.take(listOf(e("a", "c"), e("y", "b")), true)))
        assertEquals("a b", pages(h.take(listOf(e("a", "c"), e("y", "b")), true, hidden = setOf("c"))))
    }

    @Test fun hiddenCardGivesItsPlaceToANewOne() {
        assertEquals("a c", pages(held("a", "b", "c").take(listOf(e("a"), e("c")), true, all = listOf(e("a"), e("c")))))
        assertEquals("a n c m", pages(held("a", "b", "c").take(listOf(e("n"), e("a"), e("c"), e("m")), true)))
    }

    @Test fun cardThatNoLongerFitsTheFilterStays() {
        val h = held("a", "b", "c")
        h.take(listOf(e("a"), e("c")), true, all = listOf(e("a"), e("b").copy(seen = true), e("c")))
        assertEquals("a b c", pages(h.shown))
        assertTrue(h.shown[1].seen)
    }

    @Test fun neverTwiceTheSameCard() {
        val l = held("a", "b").take(listOf(e("b", "a"), e("a"), e("x", "b")), true)
        assertEquals(l.size, l.map { it.id }.toSet().size)
    }

    @Test fun steadyOrder() {
        assertEquals(listOf(3, 1, 2, 9, 8), Steady.order(listOf(3, 1, 2), listOf(1, 2, 9, 3, 8)) { it })
        assertEquals(listOf(2, 9), Steady.order(listOf(3, 1, 2), listOf(9, 2)) { it })
        assertEquals(listOf(2, 1), Steady.order(emptyList(), listOf(2, 1)) { it })
    }
}
