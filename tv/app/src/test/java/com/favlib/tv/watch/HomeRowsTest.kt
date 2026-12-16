package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

class HomeRowsTest {

    private val today = LocalDate.of(2026, 12, 11)

    private val performers = listOf(
        Performer(id = "ava", name = "Ava Stone", fav = true, rating = 5.0, birth = "1995-01-01"),
        Performer(birth = "1990-01-01", id = "bea", name = "Bea Moon", fav = true, rating = 4.5),
        Performer(birth = "1990-01-01", id = "cora", name = "Cora Lake", rating = 4.0),
        Performer(id = "kid", name = "Too Young", fav = true, birth = "2015-01-01"),
        Performer(birth = "1990-01-01", id = "dee", name = "Dee Plain", rating = 2.0),
    )

    private fun w(key: String, date: String, vararg who: String, s: String = "", seen: Boolean = false, r: Int = 0, tg: List<String> = emptyList(), q: Boolean = false) =
        Work(key = key, t = "T $key", s = s, d = date, who = who.toList(), seen = seen, r = r, tg = tg, q = q)

    private fun plan(works: List<Work>, history: Map<String, WatchProgress> = emptyMap(), studios: List<String> = emptyList(), visit: Int = 0) =
        HomeRows.plan(HomeInput(LibrarySnapshot(performers = performers, works = works, studios = studios), history, today, visit))

    private fun row(rows: List<HomeRowSpec>, id: String) = rows.filterIsInstance<HomeRowSpec.Works>().firstOrNull { it.id == id }

    @Test
    fun newForFavouritesIsRecentUnseenAndSkipsMinors() {
        val works = listOf(
            w("n1", "2026-12-01", "ava"),
            w("n2", "2026-11-20", "bea"),
            w("n3", "2026-10-30", "ava", "cora"),
            w("old", "2026-01-01", "ava"),
            w("seen", "2026-12-02", "ava", seen = true),
            w("future", "2027-01-05", "ava"),
            w("minor", "2026-12-03", "kid"),
            w("notfav", "2026-12-04", "dee"),
        )
        val r = row(plan(works), "newFavs")
        assertNotNull(r)
        assertEquals(listOf("n1", "n2", "n3"), r!!.works.map { it.key })
    }

    @Test
    fun rowsWithFewerThanThreeAreSkipped() {
        val works = listOf(w("n1", "2026-12-01", "ava"), w("n2", "2026-11-20", "bea"))
        assertNull(row(plan(works), "newFavs"))
    }

    @Test
    fun becauseYouWatchedSharesPerformersOrStudio() {
        val works = listOf(
            w("src", "2026-05-01", "cora", s = "Studio X", tg = listOf("outdoor")),
            w("a", "2026-04-01", "cora"),
            w("b", "2026-03-01", "dee", s = "studio x"),
            w("c", "2026-02-01", "dee", tg = listOf("outdoor")),
            w("d", "2026-01-01", "dee", s = "Studio X", tg = listOf("outdoor")),
            w("e", "2025-12-01", "dee"),
        )
        val done = WatchProgress(item = WatchItem(key = "w:src", title = "T src", workKey = "src"), pos = 1000.0, len = 1000.0, updated = 5.0, done = true)
        val r = row(plan(works, mapOf("w:src" to done)), "because")
        assertNotNull(r)
        val keys = r!!.works.map { it.key }
        assertFalse("src" in keys)
        assertFalse("e" in keys)
        assertFalse("c" in keys)   // one shared tag alone is not enough
        // a: shared performer (3), d: studio + tag (3, older), b: studio (2)
        assertEquals(listOf("a", "d", "b"), keys)
    }

    @Test
    fun followedStudioGetsARowAndDuosAreRanked() {
        val works = listOf(
            w("s1", "2026-09-01", "dee", s = "Blue"),
            w("s2", "2026-08-01", "dee", s = "Blue"),
            w("s3", "2026-07-01", "dee", s = "blue"),
            w("d1", "2026-06-01", "ava", "bea"),
            w("d2", "2026-05-01", "ava", "bea"),
            w("d3", "2026-04-01", "ava", "bea"),
            w("e1", "2026-06-01", "ava", "cora"),
            w("e2", "2026-05-01", "ava", "cora"),
            w("f1", "2026-06-01", "bea", "cora"),
            w("f2", "2026-05-01", "bea", "cora"),
            w("k1", "2026-06-01", "ava", "kid"),
            w("k2", "2026-05-01", "ava", "kid"),
        )
        val rows = plan(works, studios = listOf("Blue"))
        val studio = rows.filterIsInstance<HomeRowSpec.Works>().firstOrNull { it.id == "s:blue" }
        assertNotNull(studio)
        assertEquals(3, studio!!.works.size)
        val duos = rows.filterIsInstance<HomeRowSpec.Duos>().single().duos
        assertEquals(Pair("ava", "bea"), Pair(duos.first().a, duos.first().b))
        assertTrue(duos.none { it.a == "kid" || it.b == "kid" })
    }

    @Test
    fun performerRowsRotateAndCategoryFilterWorks() {
        val many = (1..10).map { Performer(birth = "1990-01-01", id = "p$it", name = "P $it", fav = true, rating = 5.0 - it * 0.1) }
        val lib = LibrarySnapshot(performers = many)
        val v0 = HomeRows.plan(HomeInput(lib, emptyMap(), today, 0)).filterIsInstance<HomeRowSpec.PerformerRow>()
        val v1 = HomeRows.plan(HomeInput(lib, emptyMap(), today, 1)).filterIsInstance<HomeRowSpec.PerformerRow>()
        val shown0 = v0.filter { it.id.startsWith("p:") }.map { it.performerId }
        val shown1 = v1.filter { it.id.startsWith("p:") }.map { it.performerId }
        assertEquals(HomeRows.PERFORMER_ROWS, shown0.size)
        assertTrue(shown0 != shown1)
        val all = HomeRows.plan(HomeInput(lib, emptyMap(), today, 0))
        val visible = HomeRows.visible(all, null)
        assertTrue(visible.size <= HomeRows.MAX_ROWS)
        assertTrue(visible.none { it.id.startsWith("pm:") })
        val perfOnly = HomeRows.visible(all, HomeCat.Performers)
        assertTrue(perfOnly.all { HomeCat.Performers in it.cats })
        assertEquals(listOf("queue"), HomeRows.visible(all, HomeCat.Watchlist, hidden = setOf("continue")).map { it.id })
    }

    @Test
    fun rotateWraps() {
        assertEquals(listOf(4, 0, 1), HomeRows.rotate(listOf(0, 1, 2, 3, 4), 3, 3))
        assertEquals(listOf(0, 1), HomeRows.rotate(listOf(0, 1), 5, 3))
    }
}
