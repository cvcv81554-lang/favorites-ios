package com.favlib.tv.data

import com.favlib.tv.sites.SiteData
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMerge
import com.favlib.tv.sites.SiteWorkRules
import com.favlib.tv.sites.Sites
import com.favlib.tv.sync.HelloResponse
import com.favlib.tv.ui.WorkGrouping
import com.favlib.tv.ui.WorkShelf
import com.favlib.tv.ui.WorkSort
import com.favlib.tv.ui.sortWorks
import com.favlib.tv.ui.workSections
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.TimeZone

/** «شفته من زمان» and the `fx` marks: the same cases as the phone's OldWatchTests.swift. */
class OldWatchTest {
    private val day = 86_400_000L
    private val t0 = 1_780_000_000_000L   // 28 May 2026
    private val utc = TimeZone.getTimeZone("UTC")

    // ── values and edits ────────────────────────────────────────────────────────

    @Test fun values() {
        assertEquals("old", OldWatch.clean("old")); assertEquals("2019", OldWatch.clean("2019"))
        for (bad in listOf("", "new", "19", "0019", "3019", "2019-01-01", " 2019")) assertEquals(bad, "", OldWatch.clean(bad))
        assertEquals("2019", OldWatch.better("old", "2019")); assertEquals("2019", OldWatch.better("2021", "2019")); assertEquals("old", OldWatch.better("", "old"))
        assertEquals("شفته من زمان", OldWatch.label("old")); assertEquals("شفته 2019", OldWatch.label("2019"))
        assertEquals(listOf(2026, 2025, 2024), OldWatch.choices(2026, 3))
    }

    private fun apply(w: Work, vararg e: Edit) = EditLogic.applyAll(LibrarySnapshot(works = listOf(w)), e.toList(), utc).works[0]

    @Test fun editToOldAndBack() {
        val w = Work("k", q = true)
        val old = apply(w, EditLogic.workOld("k", "2019", t0))
        assertTrue(old.isOldWatch); assertEquals("", old.wd); assertFalse(old.q)
        val again = apply(old, EditLogic.workSeen("k", true, t0 + day))   // really watched: it has a day, and stays «seen before» too
        assertEquals("2026-05-29", again.wd); assertFalse(again.isOldWatch); assertEquals("2019", again.wo)
        assertTrue(apply(again, EditLogic.workOld("k", "old", t0 + 2 * day)).isOldWatch)
        val off = apply(old, EditLogic.workSeen("k", false, t0 + day))
        assertFalse(off.seen); assertEquals("", off.wo)
        assertEquals(w, apply(w, EditLogic.workOld("k", "someday", t0)))
    }

    @Test fun whichHistoryEntriesClose() {
        assertTrue(OldWatch.closes(300.0, 1800.0, false)); assertTrue(OldWatch.closes(0.0, 0.0, true))
        assertEquals(false, OldWatch.closes(0.0, 1800.0, true)); assertEquals(false, OldWatch.closes(0.0, 1800.0, false))
    }

    /** An older phone reads `seen` as «today»: an old watch never carries it, and a later answer takes the place of an earlier one. */
    @Test fun editForAnOlderPhone() {
        val e = EditLogic.workOld("k", "old", t0)
        assertEquals(mapOf("wo" to JsonPrimitive("old")), e.set)
        val rate = EditLogic.workRating("k", 4, t0)
        var l = EditLogic.coalesce(EditLogic.coalesce(emptyList(), e), rate)
        l = EditLogic.coalesce(l, EditLogic.workSeen("k", true, t0 + 1))
        assertEquals(listOf(setOf("r"), setOf("seen")), l.map { it.set.keys })
        l = EditLogic.coalesce(l, EditLogic.workOld("k", "2020", t0 + 2))
        assertEquals(listOf(setOf("r"), setOf("wo")), l.map { it.set.keys })
        assertEquals(2, EditLogic.coalesce(l, EditLogic.workSeen("other", true, t0 + 3)).count { it.key == "k" })
    }

    @Test fun orderAndSections() {
        val l = sortWorks(listOf(Work("a", "Old", seen = true, wo = "old"), Work("b", "Y18", seen = true, wo = "2018"), Work("c", "Y21", seen = true, wo = "2021"), Work("d", "New", seen = true, wd = "2026-05-27")),
            WorkSort.RECENTLY_SEEN, WorkShelf.SEEN)
        assertEquals(listOf("New", "Y21", "Y18", "Old"), l.map { it.t })
        assertEquals(listOf("هالشهر", "من زمان"), workSections(l, WorkGrouping.MONTH, true, "2026-05-28").map { it.title })
    }

    // ── site videos ─────────────────────────────────────────────────────────────

    private val page = "https://eporner.com/1"
    private val hit = SiteHit(Sites.byId("eporner")!!, "Alina Vale Golden Hour by the Sea", page, "", 1800)
    private val lib = LibrarySnapshot(performers = listOf(Performer("a", "Alina Vale", birth = "1996-03-04")))
    private fun work(d: SiteData, plays: Map<String, List<Long>> = emptyMap()) = SiteWorkRules.build(d, plays, lib, tz = utc).works.firstOrNull()

    @Test fun siteVideoSeenLongAgo() {
        var d = SiteWorkRules.rate(SiteWorkRules.setWork(SiteData(), hit, listOf("a"), 0, null, t0), page, 4.0, t0)
        d = SiteWorkRules.setOld(d, page, "2019", t0)
        assertEquals(1L, d.seen[page]?.ts)   // an older app: seen, nobody knows when
        var w = work(d)!!
        assertTrue(w.isOldWatch); assertEquals("2019", w.wo); assertEquals(4.0, w.rated, 0.0)
        w = work(d, mapOf("site:$page" to listOf(t0 + day)))!!
        assertEquals("2026-05-29", w.wd); assertEquals("2019", w.wo)
        assertNull(work(SiteWorkRules.setWatched(d, page, false, 0, t0 + 5)))
    }

    @Test fun siteDayToOldAndBack() {
        var d = SiteWorkRules.setWatched(SiteWorkRules.setWork(SiteData(), hit, listOf("a"), t0, null, t0), page, true, t0, t0)
        assertEquals("2026-05-28", work(d)!!.wd)
        d = SiteWorkRules.setOld(d, page, "old", t0 + 30)
        assertTrue(work(d)!!.isOldWatch)
        d = SiteWorkRules.setWatched(d, page, true, t0 + day, t0 + day)
        assertEquals("2026-05-29", work(d)!!.wd)
    }

    @Test fun olderDeviceDropsTheField() {
        val d = SiteWorkRules.setOld(SiteWorkRules.setWork(SiteData(), hit, listOf("a"), 0, null, t0), page, "old", t0)
        val back = d.copy(works = d.works.mapValues { it.value.copy(wo = "", woAt = 0, ts = t0 + 50, title = "New title") })
        val m = SiteMerge.merge(d, back).works[page]!!
        assertEquals("old", m.wo); assertEquals("New title", m.title)
        assertEquals(d, DataJson.json.decodeFromString(SiteData.serializer(), DataJson.json.encodeToString(SiteData.serializer(), d)))
    }

    /** The other side has the newer record, and «من زمان» is newer in the older one: both sides have it. */
    @Test fun oldReachesTheSideWithTheNewerRecord() {
        val first = SiteWorkRules.setWork(SiteData(), hit, listOf("a"), 0, null, t0)
        val a = SiteWorkRules.setOld(first, page, "2019", t0 + 10)
        val b = first.copy(works = first.works.mapValues { it.value.copy(ts = t0 + 50, title = "New title") })
        val x = SiteMerge.merge(a, b).works[page]!!
        val y = SiteMerge.merge(b, a).works[page]!!
        assertEquals("2019", y.wo); assertEquals("New title", y.title); assertEquals(x, y)
    }

    // ── fx ──────────────────────────────────────────────────────────────────────

    private fun fx(vararg p: Pair<String, Long>, now: Long = t0) = p.fold(emptyMap<String, Map<String, Long>>()) { m, (k, t) -> FxRules.add(m, k, t, emptyList(), maxOf(now, t)) }

    @Test fun fxAddRemoveAndGap() {
        var m: FxMap = emptyMap()
        assertFalse(FxRules.used(m))
        m = fx("k" to t0, "k" to t0 + 60_000, "k" to t0 + day, "k" to FxRules.UNDATED, "k" to FxRules.UNDATED)
        assertEquals(listOf(1L, t0, t0 + day), FxRules.times(m, listOf("k"))); assertTrue(FxRules.used(m))
        m = FxRules.remove(m, listOf("k"), t0, t0 + 2 * day)
        assertEquals(listOf(1L, t0 + day), FxRules.times(m, listOf("k")))
        m = FxRules.remove(FxRules.remove(m, listOf("k"), 1, t0 + 2 * day), listOf("k"), t0 + day, t0 + 2 * day)
        assertFalse(FxRules.used(m))
    }

    @Test fun fxUnionBothWays() {
        val a = fx("k" to t0)
        val b = fx("k" to t0 + 30_000, "k" to t0 + day)
        val x = FxRules.merge(a, b)
        var y = FxRules.merge(b, a)
        assertEquals(x, y); assertEquals(listOf(t0, t0 + day), FxRules.times(x, listOf("k")))   // the same watch on both devices is one
        y = FxRules.remove(y, listOf("k"), t0, t0 + 2 * day)
        assertEquals(y, FxRules.merge(x, y)); assertEquals(y, FxRules.merge(y, x)); assertEquals(listOf(t0 + day), FxRules.times(y, listOf("k")))
        assertTrue(FxRules.give(y, y).isEmpty()); assertEquals(setOf("k"), FxRules.give(y, x).keys)
    }

    @Test fun fxWhen() {
        assertEquals(t0, FxRules.whenFor("", emptyList(), t0))
        assertEquals(1L, FxRules.whenFor("old", emptyList(), t0)); assertEquals(2019L, FxRules.whenFor("2019", emptyList(), t0))
        assertEquals(t0, FxRules.whenFor("old", listOf(1), t0))
        assertEquals(listOf(2019L), FxRules.times(FxRules.move(fx("k" to t0), listOf("k"), t0, 2019, t0 + 1), listOf("k")))
    }

    @Test fun fxCountsAWorkOnce() {
        val a = Work("is:s1", "A", "Northlight", seen = true, wo = "old", r = 5, tg = listOf("Beach"), who = listOf("a", "b"))
        val b = Work("k2", "B", "Northlight", seen = true, wd = "2026-05-01", tg = listOf("Beach"), who = listOf("a"))
        val m = fx("is:s1" to 1L, "site:$page" to t0, "k2" to t0 - 40 * day, "gone" to t0)
        val rows = FxRules.rows(listOf(a, b), m) { if (it == "is:s1") listOf(page) else emptyList() }
        val s = FxRules.stats(rows, 2, t0, utc)
        assertEquals(listOf(1L, t0), rows.first { it.w.t == "A" }.times)
        assertEquals(3, s.total); assertEquals(2, s.works); assertEquals(1, s.month); assertEquals(1.0, s.share, 0.0)
        assertEquals(listOf("a" to 3, "b" to 2), s.performers); assertEquals(3, s.tags[0].second); assertEquals(3, s.studios[0].second)
        for (o in FxRules.Sort.entries) assertEquals(o.name, listOf("A", "B"), FxRules.sorted(rows, o).map { it.w.t })
    }

    /** Off (the default): nothing is asked for, taken or given. */
    @Test fun fxIsOffUntilHeTurnsItOn() {
        Fx.put(fx("k" to t0), false)
        try {
            assertFalse("fx" in HelloResponse.features(Fx.on.value)); assertNull(Fx.exchange(fx("z" to t0)))
            assertFalse("z" in Fx.all.value)
            Fx.put(fx("k" to t0), true)
            assertTrue("fx" in HelloResponse.features(Fx.on.value))
            assertEquals(setOf("k"), Fx.exchange(emptyMap())?.keys); assertNull(Fx.exchange(null)); assertNull(Fx.exchange(fx("k" to t0)))
        } finally { Fx.put(emptyMap(), false) }
    }
}
