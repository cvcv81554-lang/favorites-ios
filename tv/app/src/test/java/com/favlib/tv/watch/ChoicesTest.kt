package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.SmartList
import com.favlib.tv.data.Work
import com.favlib.tv.diag.PerfRules
import com.favlib.tv.ui.LibIndex
import com.favlib.tv.ui.WorkBrowser
import com.favlib.tv.ui.WorkFilter
import com.favlib.tv.ui.saver.SaverRules
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

/** «صفوفي»، «لا تقترح لي»، «عمرها وقت التصوير»، الأداء، شاشة التوقف. */
class ChoicesTest {
    private val today = LocalDate.of(2026, 12, 23)
    private val a = Performer("a", "Alina Vale", birth = "1998-06-15", fav = true, photos = listOf("https://x/1", "https://x/2"))
    private val b = Performer("b", "Mira Storm", birth = "1990-01-01", photos = listOf("https://x/3"))
    private val kid = Performer("k", "Too Young", birth = "2012-01-01", fav = true, photos = listOf("https://x/4"))
    private fun w(key: String, d: String, who: List<String> = listOf("a"), seen: Boolean = false, s: String = "Lumen", tg: List<String> = emptyList()) = Work(key, t = "Title $key", s = s, d = d, who = who, seen = seen, tg = tg)
    private val lib = LibrarySnapshot(performers = listOf(a, b, kid), works = listOf(
        w("1", "2026-01-01", seen = true), w("2", "2025-01-01"), w("3", "2026-05-05", listOf("b"), tg = listOf("Outdoor")), w("4", "2026-06-06", listOf("a", "k")), w("5", "2027-01-01")),
        smart = listOf(SmartList("s", "My list", "works", listOf("3", "1"), 2), SmartList("t", "My people", "performers", listOf("b", "k", "a"), 3)))
    private fun fill(r: MyRow, off: Set<String> = emptySet(), views: List<SavedView> = emptyList()) = MyRows.fill(listOf(r), lib, views, off, today).single()

    @Test fun rowsShowWhatHePinned() {
        assertEquals("unseen first, nothing with a minor, nothing unreleased", listOf("2", "1"), fill(MyRow("performer", "a")).works.map { it.key })
        assertEquals("Alina Vale", fill(MyRow("performer", "a", "old name")).title)
        assertEquals(listOf("3"), fill(MyRow("tag", "outdoor")).works.map { it.key })
        assertEquals(3, fill(MyRow("studio", "LUMEN")).works.size)
        assertEquals("his order", listOf("3", "1"), fill(MyRow("smart", "s")).works.map { it.key })
        assertEquals(listOf("b", "a"), fill(MyRow("smart", "t")).people.map { it.id })
        assertEquals(listOf("2"), fill(MyRow("view", "V"), views = listOf(SavedView("V", "performers", BrowseFilter(performers = listOf("a"), unseen = true)))).works.map { it.key })
        assertTrue(fill(MyRow("view", "deleted")).isEmpty)
    }

    @Test fun rowsMoveAndSurviveJunk() {
        val l = listOf(MyRow("tag", "1"), MyRow("tag", "2"), MyRow("tag", "3"))
        assertEquals(listOf("2", "1", "3"), MyRows.moved(l, "tag:1", 1).map { it.ref })
        assertEquals(l, MyRows.moved(l, "tag:1", -1)); assertEquals(l, MyRows.moved(l, "nope", 1))
        assertEquals(listOf("a"), MyRows.decode("""[{"kind":"tag","ref":"a","x":1},{"kind":"weird","ref":"b"},{"kind":"tag","ref":""},{"kind":"tag","ref":"a"}]""").map { it.ref })
        assertTrue(MyRows.decode("nonsense").isEmpty())
    }

    @Test fun ignored() {
        assertEquals(listOf("1"), fill(MyRow("performer", "a"), off = setOf("w:2")).works.map { it.key })
        assertTrue(Ignored.work(w("x", "", listOf("a")), setOf("p:a"))); assertFalse("she is not alone in it", Ignored.work(w("x", "", listOf("a", "b")), setOf("p:a")))
        assertEquals("w:k", Ignored.key(BrowseEntry("w:k", "t", workKey = "k"))); assertEquals("w:lib", Ignored.key(BrowseEntry("site:u", "t", link = "lib")))
        assertEquals("w:item", Ignored.key(BrowseEntry("item", "t", itemKey = "item")))
        assertEquals("his list is not a suggestion", 2, fill(MyRow("smart", "s"), off = setOf("w:3")).works.size)
    }

    // ── age then ──

    @Test fun ageNeedsBothExactDates() {
        assertEquals(20, AgeThen.at("1998-06-15", "2019-06-14")); assertEquals(21, AgeThen.at("1998-06-15", "2019-06-15"))
        for ((x, y) in listOf("1998" to "2019-06-15", "1998-06-15" to "2019", "" to "2019-06-15", "1998-06-15" to "1990-01-01", "1998-02-31" to "2019-06-15")) assertNull(AgeThen.at(x, y))
        assertTrue(AgeThen.values().all { it.min >= 18 })
    }

    @Test fun ageFilter() {
        val births = mapOf("a" to "1998-06-15", "b" to "1990-01-01", "u" to "")
        fun e(id: String, date: String, vararg who: String) = BrowseEntry(id, id, date = date, exactDate = date, performerIds = who.toList())
        val l = listOf(e("20", "2019-01-01", "a"), e("unknown", "2019-01-01", "u"), e("under", "2015-01-01", "a", "b"), e("both", "2019-01-01", "a", "b"), BrowseEntry("year", "y", date = "2019-01-01", performerIds = listOf("a")))
        fun run(age: AgeThen, only: List<String> = emptyList()) = Browse.apply(l, BrowseFilter(age = age.id, performers = only), today, births = births).map { it.id }.toSet()
        assertEquals(setOf("20", "both"), run(AgeThen.A18))
        assertEquals("nobody known to be under 18 then", setOf("both"), run(AgeThen.A25))
        assertEquals("only the chosen one counts", emptySet<String>(), run(AgeThen.A25, listOf("a")))
        assertEquals(5, run(AgeThen.ANY).size)
        assertEquals(1, BrowseFilter(age = "21").activeCount); assertEquals(0, BrowseFilter(age = "weird").activeCount)
    }

    @Test fun ageInWorks() {
        val x = LibIndex(lib.copy(performers = listOf(a, b)))
        val r = WorkBrowser(lib.works.filter { it.key != "4" }, today.toString(), x.byId).run(WorkFilter(age = AgeThen.A25))
        assertEquals(setOf("1", "2"), r.items.map { it.key }.toSet())
        assertTrue(WorkFilter(age = AgeThen.A25).hasFacets)
    }

    // ── performance ──

    @Test fun stepsDownWhenSlowAndUpWhenCalm() {
        val slow = PerfRules.Look(200, 80); val good = PerfRules.Look(200, 2); val min = 60_000L
        var s = PerfRules.next(PerfRules.State(), slow, 1); assertEquals("one bad look is not enough", 0, s.level)
        s = PerfRules.next(s, slow, 2); assertEquals(1, s.level)
        assertEquals("nobody is moving", s, PerfRules.next(s, PerfRules.Look(5, 5), 3))
        var t = 2L
        repeat(8) { t += min; s = PerfRules.next(s, good, t) }; assertEquals("not calm long enough", 1, s.level)
        repeat(4) { t += min; s = PerfRules.next(s, good, t) }; assertEquals(0, s.level)
        t += min; s = PerfRules.next(PerfRules.next(s, slow, t), slow, t)
        assertEquals(1, s.level); assertEquals("the step up did not hold: twice as long", 2 * PerfRules.CALM, s.calm)
        repeat(20) { s = PerfRules.pressure(s, t + it * 2 * min) }; assertEquals(3, s.level)
        val p = PerfRules.pressure(PerfRules.State(level = 1, at = 1_000), 2_000); assertEquals("once a minute", 1, p.level)
    }

    // ── screensaver ──

    @Test fun saverShowsOnlyAdultFavouritesInTurn() {
        val l = SaverRules.photos(lib.copy(performers = listOf(a, b.copy(fav = true), kid)), today, 1)
        assertEquals(3, l.size); assertEquals(setOf("Alina Vale", "Mira Storm"), l.take(2).map { it.name }.toSet())
        assertTrue(l.none { it.ref == "https://x/4" })
    }

    @Test fun saverStaysBehindThePin() {
        assertTrue(SaverRules.open(false, false, 0, 1)); assertFalse(SaverRules.open(true, false, 0, 1)); assertTrue(SaverRules.open(true, true, 0, 1))
        assertFalse("left long enough to lock", SaverRules.open(true, true, 1, 100_000)); assertTrue(SaverRules.open(true, true, 1, 30_000))
    }
}
