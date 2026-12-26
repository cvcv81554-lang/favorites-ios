package com.favlib.tv.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as FavCore PlayLineTests.swift. */
class PlayLineTest {
    private fun it(k: String, work: String? = null) = WatchItem(k, "T $k", workKey = work)
    private fun keys(m: Map<String, LineEntry>) = PlayLine.rows(m).map { it.item.key }
    private fun Map<String, LineEntry>.add(k: String, now: Long, first: Boolean = false, work: String? = null) = PlayLine.add(this, it(k, work), first, now)!!
    private fun line(vararg ks: String): Map<String, LineEntry> = ks.foldIndexed(emptyMap()) { i, m, k -> m.add(k, i + 1L) }

    @Test fun addNextGoesFirst() {
        var l = line("a", "b").add("c", 10, first = true)
        assertEquals(listOf("c", "a", "b"), keys(l))
        l = l.add("b", 11, first = true)
        assertEquals(listOf("b", "c", "a"), keys(l))
        val items = PlayLine.rows(l).map { it.item }
        assertEquals("c", PlayLine.next(items, "b")?.key)
        assertEquals("b", PlayLine.next(items, "zz")?.key)
        assertEquals("a", PlayLine.next(items, "b") { it.key != "c" }?.key)
    }

    @Test fun moveChangesOneEntry() {
        var l = PlayLine.move(line("a", "b", "c"), "c", 1, 20)
        assertEquals(listOf("a", "c", "b"), keys(l))
        assertEquals(1L, l.getValue("a").ts)
        l = PlayLine.move(l, "a", 9, 21)
        assertEquals(listOf("c", "b", "a"), keys(l))
        for (i in 0 until 60) l = PlayLine.move(l, if (i % 2 == 0) "a" else "b", 1, 30L + i)
        assertEquals("c", keys(l).first())
        assertEquals(3, keys(l).toSet().size)
    }

    @Test fun sameWorkOnce() =
        assertEquals(listOf("addon"), keys(emptyMap<String, LineEntry>().add("work:w", 1, work = "w").add("addon", 2, work = "w")))

    @Test fun bothSidesEditTogether() {
        val base = line("a", "b", "c")
        val phone = PlayLine.move(base, "c", 0, 50)
        val tv = PlayLine.remove(base, "a", 51).add("d", 52)
        val p = PlayLine.merge(phone, tv)
        val t = PlayLine.merge(tv, phone)
        assertEquals(listOf("c", "b", "d"), keys(p))
        assertEquals(keys(p), keys(t))
        assertEquals(p, PlayLine.merge(p, t))
        assertTrue(PlayLine.give(t, t).isEmpty())
        assertEquals(setOf("c"), PlayLine.give(t, tv).keys)
    }

    @Test fun removedStaysRemoved() {
        val old = line("a")
        val l = PlayLine.merge(PlayLine.remove(old, "a", 0), old)
        assertEquals(emptyList<String>(), keys(l))
        assertNull(l.getValue("a").i)
    }

    @Test fun fillReplacesTheOldSessionAndKeepsHis() {
        var l = PlayLine.fill(line("mine"), listOf(it("x"), it("y"), it("x")), "جلسة", 10)
        assertEquals(listOf("x", "y", "mine"), keys(l))
        assertEquals("جلسة", PlayLine.rows(l).first().from)
        l = PlayLine.fill(l, listOf(it("z")), "ثانية", 11)
        assertEquals(listOf("z", "mine"), keys(l))
        assertEquals(emptyList<String>(), keys(PlayLine.clear(l, 12)))
    }

    @Test fun capsAndTonight() {
        val l = (0 until 100).fold(emptyMap<String, LineEntry>()) { m, i -> m.add("k$i", i + 1L) }
        assertNull(PlayLine.add(l, it("more"), false, 500))
        assertEquals(10, PlayLine.rows(l, since = 91).size)
    }

    @Test fun badEntriesAreSkipped() = assertEquals(setOf("b"),
        PlayLine.merge(emptyMap(), mapOf("" to LineEntry(i = it("")), "a" to LineEntry(ts = 5), "b" to LineEntry(on = false, ts = 5))).keys)
}
