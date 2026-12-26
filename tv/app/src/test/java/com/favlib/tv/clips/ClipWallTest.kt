package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipWallTest {
    private fun up(id: String) = Clip(id = id, url = "https://a.example/$id.mp4", src = "x")
    private fun wide(id: String) = Clip(id = id, url = "https://a.example/$id.mp4", src = ClipFeed.TRAILER)
    private fun ids(l: List<Clip>) = l.joinToString(" ") { it.id }

    @Test
    fun sizeDecidesBeforeTheSource() {
        assertTrue(ClipWall.tall(up("a")))
        assertFalse(ClipWall.tall(up("a").copy(w = 1280, h = 720)))
        assertTrue(ClipWall.tall(wide("t").copy(w = 720, h = 1280)))
        assertFalse(ClipWall.tall(up("s").copy(src = ClipFeed.STASH)))
        assertFalse(ClipWall.tall(up("g").copy(src = ClipFeed.GLIMPSE)))
    }

    @Test
    fun uprightClipsComeInThrees() {
        val l = listOf(up("a"), wide("1"), up("b"), wide("2"), up("c"), up("d"))
        assertEquals("a b c 1 2 d", ids(ClipWall.arrange(l)))
        assertEquals(listOf(0..2, 3..3, 4..4, 5..5), ClipWall.rows(ClipWall.arrange(l)))
        assertEquals(6, ClipWall.singles(l).size)
    }

    @Test
    fun arrangingKeepsEverythingAndIsStable() {
        val l = (0 until 60).map { if (it % 4 == 1) wide("w$it") else up("u$it") }
        val a = ClipWall.arrange(l)
        assertEquals(l.map { it.id }.toSet(), a.map { it.id }.toSet())
        assertEquals(ids(a), ids(ClipWall.arrange(a)))
        assertEquals(ids(l.take(7)), ids(ClipWall.arrange(l, 7).take(7)))
        assertEquals((0 until 60).toList(), ClipWall.rows(a).flatMap { it.toList() })
    }

    @Test
    fun aPartnerFarAwayIsNotPulled() {
        val l = listOf(up("a")) + (0 until 20).map { wide("$it") } + up("b")
        assertEquals("a", ClipWall.arrange(l).first().id)
        assertEquals("b", ClipWall.arrange(l).last().id)
    }

    @Test
    fun looksGoBetweenRowsAfterWhatHeHasSeen() {
        val feed = (0 until 12).map { up("u$it") }
        val looks = listOf("g1", "g2", "g3").map { wide(it) } + up("u3")
        val m = ClipWall.mixIn(feed, looks, from = 3)
        assertEquals(ids(feed.take(3)), ids(m.take(3)))
        // rows of three stay whole
        assertEquals("u0 u1 u2 u3 u4 u5 u6 u7 u8 g1 u9 u10 u11 g2 g3", ids(m))
        assertEquals(m.size, m.map { it.id }.toSet().size)
        assertEquals(feed, ClipWall.mixIn(feed, feed, 0))
    }
}
