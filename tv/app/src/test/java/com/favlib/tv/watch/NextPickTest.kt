package com.favlib.tv.watch

import com.favlib.tv.data.WatchItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NextPickTest {

    private fun item(key: String, vararg who: String, work: String? = null) =
        WatchItem(key = key, title = key, performerIds = who.toList(), workKey = work)

    @Test
    fun nextInQueueAfterTheCurrentOne() {
        val a = item("a", "p1")
        val b = item("b", "p2")
        val c = item("c", "p3")
        assertEquals("c", chooseNext(b, listOf(a, b, c), emptyList()) { false }?.key)
        // wraps round, skipping seen
        assertEquals("b", chooseNext(c, listOf(a, b, c), emptyList()) { it.key == "a" }?.key)
    }

    @Test
    fun firstQueuedWhenTheCurrentIsNotQueued() {
        val cur = item("x", "p1")
        val q = listOf(item("q1", "p9"), item("q2", "p9"))
        assertEquals("q1", chooseNext(cur, q, emptyList()) { false }?.key)
    }

    @Test
    fun samePerformerUnseenWhenQueueIsEmpty() {
        val cur = item("x", "p1", "p2", work = "w1")
        val pool = listOf(
            item("x", "p1"),
            item("dup", "p1", work = "w1"),     // same library work
            item("seen", "p1"),
            item("other", "p7"),
            item("good", "p2"),
            item("best", "p1"),
        )
        val seen = setOf("seen")
        // her first performer first, then the next one
        assertEquals("best", chooseNext(cur, emptyList(), pool) { it.key in seen }?.key)
        assertEquals("good", chooseNext(cur, emptyList(), pool.filter { it.key != "best" }) { it.key in seen }?.key)
    }

    @Test
    fun nothingLeft() {
        val cur = item("x", "p1")
        assertNull(chooseNext(cur, listOf(cur), listOf(cur, item("o", "p5"))) { false })
    }
}
