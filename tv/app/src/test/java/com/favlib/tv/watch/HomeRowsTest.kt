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

    private fun secs(date: String) = LocalDate.parse(date).atTime(12, 0).atZone(java.time.ZoneId.systemDefault()).toEpochSecond().toDouble()

    @Test
    fun againIsLikedAndNotWatchedLately() {
        val works = listOf(
            w("a", "2020-01-01", "ava", seen = true, r = 5).copy(wd = "2026-03-01"),
            w("b", "2020-01-02", "bea", seen = true, r = 4),
            w("c", "2020-01-03", "cora", seen = true, r = 4).copy(wd = "2025-01-01"),
            w("recent", "2020-01-04", "ava", seen = true, r = 5).copy(wd = "2026-12-01"),
            w("meh", "2020-01-05", "ava", seen = true, r = 2),
            w("kid", "2020-01-06", "kid", seen = true, r = 5),
        )
        val r = row(plan(works), "again")!!
        assertEquals(setOf("a", "b", "c"), r.works.map { it.key }.toSet())
        assertTrue(r.why.getValue("a").contains("قبل 9 شهور"))
        assertEquals("قيّمته 4 من 5", r.why.getValue("b"))
    }

    @Test
    fun forgottenIsLeftHalfWayOrFromFavouritesNotWatchedForLong() {
        val works = listOf(
            w("half", "2024-01-01", "dee"), w("new half", "2024-01-01", "dee"),
            w("old", "2020-01-01", "ava", seen = true).copy(wd = "2026-05-01"),
            w("a1", "2024-01-02", "ava"), w("a2", "2024-01-03", "ava"),
            w("b0", "2020-01-01", "bea", seen = true).copy(wd = "2026-12-05"), w("b1", "2024-01-03", "bea"),
        )
        fun left(k: String, date: String) = WatchProgress(WatchItem("w:$k", workKey = k), pos = 600.0, len = 1800.0, updated = secs(date))
        val r = row(plan(works, mapOf("1" to left("half", "2026-10-01"), "2" to left("new half", "2026-12-08"))), "forgotten")!!
        assertEquals(listOf("half", "a2", "a1"), r.works.map { it.key })
        assertTrue(r.why.getValue("half").startsWith("وقفت عند الدقيقة 10"))
        assertTrue(r.why.getValue("a1").contains("Ava Stone"))
    }

    @Test
    fun eveningIsStableForTheDayWithDifferentPerformers() {
        val works = (0 until 40).map { Work("k$it", t = "T$it", du = 40, who = listOf("p${it % 8}")) }
        val e = HomeRows.evening(works, today)
        assertEquals(e, HomeRows.evening(works, today))
        assertEquals(e.size, e.flatMap { it.who }.toSet().size)
        assertEquals(3, e.size)   // a fourth 40-minute work would pass 150 minutes
        assertTrue((1L..5L).any { HomeRows.evening(works, today.plusDays(it)) != e })
        assertTrue(HomeRows.evening(works.take(2), today).isEmpty())
        assertEquals("قبل شهرين", HomeRows.ago(today.minusDays(65), today))
        assertEquals("2 س 10 د", HomeRows.hours(130))
    }

    @Test
    fun suggestionsSayWhy() {
        val r = row(plan((1..6).map { w("s$it", "2024-01-0$it", "ava", s = "Blue") }, studios = listOf("Blue")), "suggested")!!
        assertTrue(r.why.values.all { it.contains("Ava Stone") && it.contains("Blue") })
    }
}
