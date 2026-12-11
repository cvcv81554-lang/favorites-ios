package com.favlib.tv.sync

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WatchFix
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.WatchQueue
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

class MergeTest {

    private fun prog(key: String, updated: Double, pos: Double = 0.0) =
        WatchProgress(item = WatchItem(key = key), pos = pos, updated = updated)

    @Test
    fun historyUnionLargerUpdatedWins() {
        val local = mapOf(
            "a" to prog("a", 100.0, pos = 1.0),
            "b" to prog("b", 300.0, pos = 1.0),
        )
        val remote = listOf(
            prog("b", 200.0, pos = 2.0),   // older: TV keeps its own
            prog("a", 150.0, pos = 2.0),   // newer: phone wins
            prog("c", 50.0, pos = 2.0),    // only on phone: added
        )
        val m = Merge.history(local, remote)
        assertEquals(setOf("a", "b", "c"), m.keys)
        assertEquals(2.0, m.getValue("a").pos, 0.0)
        assertEquals(1.0, m.getValue("b").pos, 0.0)
        assertEquals(2.0, m.getValue("c").pos, 0.0)
    }

    @Test
    fun historyKeepsOwnStreamLinkWhenPhoneSendsNone() {
        val local = mapOf("a" to prog("a", 100.0).copy(streamURL = "https://tv.example/a.mkv", headers = mapOf("Referer" to "x")))
        val m = Merge.history(local, listOf(prog("a", 200.0, pos = 5.0)))
        assertEquals(5.0, m.getValue("a").pos, 0.0)
        assertEquals("https://tv.example/a.mkv", m.getValue("a").streamURL)
        assertEquals(mapOf("Referer" to "x"), m.getValue("a").headers)
    }

    @Test
    fun historyTieKeepsLocal() {
        val local = mapOf("a" to prog("a", 100.0, pos = 1.0))
        val m = Merge.history(local, listOf(prog("a", 100.0, pos = 9.0)))
        assertEquals(1.0, m.getValue("a").pos, 0.0)
    }

    @Test
    fun historyCapKeepsNewest() {
        val h = (1..260).associate { "k$it" to prog("k$it", it.toDouble()) }
        val capped = Merge.capHistory(h)
        assertEquals(Merge.HISTORY_MAX, capped.size)
        assertEquals((11..260).map { "k$it" }.toSet(), capped.keys)
        val small = mapOf("a" to prog("a", 1.0))
        assertSame(small, Merge.capHistory(small))
        assertEquals(setOf("k260", "k259"), Merge.capHistory(h, max = 2).keys)
    }

    @Test
    fun queueWholeListFromNewerSide() {
        val local = WatchQueue(updated = 10, items = listOf(WatchItem("x")))
        val newer = WatchQueue(updated = 20, items = listOf(WatchItem("y"), WatchItem("y"), WatchItem("z")))
        assertEquals(listOf("y", "z"), Merge.queue(local, newer).items.map { it.key })
        val older = WatchQueue(updated = 5, items = listOf(WatchItem("q")))
        assertSame(local, Merge.queue(local, older))
        assertSame(local, Merge.queue(local, null))
    }

    @Test
    fun fixesUnionLargerUpdatedWins() {
        val local = mapOf(
            "m1" to WatchFix(add = listOf("p1"), updated = 10),
            "m2" to WatchFix(hidden = true, updated = 30),
        )
        val remote = mapOf(
            "m1" to WatchFix(add = listOf("p2"), updated = 20),
            "m2" to WatchFix(hidden = false, updated = 25),
            "m3" to WatchFix(work = "wk", updated = 1),
        )
        val m = Merge.fixes(local, remote)
        assertEquals(listOf("p2"), m.getValue("m1").add)
        assertEquals(true, m.getValue("m2").hidden)
        assertEquals("wk", m.getValue("m3").work)
    }

    @Test
    fun photoOrderCoversThenPostersThenOthers() {
        val snap = LibrarySnapshot(
            performers = listOf(
                Performer(id = "1", photos = listOf("file:c1.jpg", "file:o1.jpg", "https://x/y.jpg")),
                Performer(id = "2", photos = listOf("https://x/cover.jpg", "file:o2.jpg")),
                Performer(id = "3", photos = listOf("file:c3.jpg", "file:c1.jpg")),
            ),
            works = listOf(
                Work(key = "w1", p = "file:p1.jpg"),
                Work(key = "w2", p = "https://poster"),
                Work(key = "w3", p = "file:c3.jpg"),
                Work(key = "w4", p = ""),
            ),
        )
        assertEquals(
            listOf("file:c1.jpg", "file:c3.jpg", "file:p1.jpg", "file:o1.jpg", "file:o2.jpg"),
            Merge.photoRefsInOrder(snap),
        )
    }
}
