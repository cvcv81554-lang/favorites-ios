package com.favlib.tv.sites

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.Work
import com.favlib.tv.ui.WorkBrowser
import com.favlib.tv.ui.WorkFilter
import com.favlib.tv.ui.WorkShelf
import com.favlib.tv.ui.WorkSource
import org.junit.Assert.*
import org.junit.Test
import java.util.TimeZone

/** The same cases as FavCore SiteWorksTests.swift. */
class SiteWorksTest {
    private val day = 86_400_000L
    private val t0 = 1_780_000_000_000L   // 28 May 2026
    private val utc = TimeZone.getTimeZone("UTC")
    private val r = SiteWorkRules
    private val alina = Performer("a", "Alina Vale", birth = "1996-03-04")

    private fun hit(n: String, title: String, sec: Int = 1800, site: String = "eporner", others: List<SiteHit> = emptyList()) =
        SiteHit(Sites.byId(site)!!, title, "https://$site.com/$n", "https://img.$site.com/$n.jpg", sec, others = others)
    private fun build(d: SiteData, people: List<Performer> = listOf(alina), works: List<Work> = emptyList(), plays: Map<String, List<Long>> = emptyMap(), tz: TimeZone = utc) =
        r.build(d, plays, LibrarySnapshot(performers = people, works = works), tz = tz)
    private fun watched(h: SiteHit, who: List<String>, at: Long) = r.setWatched(r.setWork(SiteData(), h, who, at, null, at), h.page, true, at, at)

    @Test fun watchedIsAWork() {
        val w = build(watched(hit("1", "Alina Vale Rooftop Evening [1080p]", 1810), listOf("a"), t0)).works.single()
        assertEquals("site:https://eporner.com/1", w.key); assertEquals("Alina Vale Rooftop Evening", w.t); assertEquals(30, w.du)
        assertTrue(w.seen); assertEquals("2026-05-28", w.wd); assertEquals(listOf("a"), w.who); assertTrue(w.fromSite); assertEquals("", w.date)
        assertFalse("never on the wire", "watched" in DataJson.json.encodeToString(Work.serializer(), w) || "\"page\"" in DataJson.json.encodeToString(Work.serializer(), w))
    }

    @Test fun dayInHisZone() {
        val d = watched(hit("1", "Alina Vale Rooftop Evening"), listOf("a"), t0 / day * day + 22 * 3_600_000L)
        assertEquals("2026-05-29", build(d, tz = TimeZone.getTimeZone("Asia/Riyadh")).works.single().wd)
        assertEquals("2026-05-28", build(d).works.single().wd)
    }

    @Test fun unseenLeavesAndTheRatingWaits() {
        val h = hit("1", "Alina Vale Rooftop Evening")
        var d = r.rate(watched(h, listOf("a"), t0), h.page, 4.5, t0 + 1)
        d = r.setWatched(d, h.page, false, 0, t0 + 2)
        assertTrue(build(d).works.isEmpty()); assertEquals(4.5, r.stars(h.page, d), 0.0)
        val again = build(d, plays = mapOf("site:" + h.page to listOf(t0 + day))).works.single()
        assertEquals(4.5, again.stars, 0.0); assertEquals("2026-05-29", again.wd)
    }

    @Test fun ratingWithoutWatching() {
        val h = hit("1", "Alina Vale Rooftop Evening")
        val l = build(r.rate(r.setWork(SiteData(), h, listOf("a"), 0, null, t0), h.page, 3.5, t0)).works
        assertEquals(3.5, l.single().stars, 0.0); assertFalse(l.single().seen)
        val b = WorkBrowser(l, "2026-06-01", mapOf("a" to alina))
        assertEquals(1, b.counts[WorkShelf.TOP]); assertEquals(0, b.counts[WorkShelf.SEEN]); assertEquals(1, b.counts[WorkShelf.UNSEEN])
    }

    @Test fun copiesAreOneWork() {
        val copy = hit("9", "Rooftop Evening Alina", site = "redtube")
        var d = watched(hit("1", "Alina Vale Rooftop Evening", others = listOf(copy)), listOf("a"), t0)
        d = r.setWork(d, copy, listOf("a"), t0 + day, null, t0 + day)
        assertEquals(1, d.works.size)
        d = r.setWork(d, hit("7", "Alina Vale - Rooftop Evening full", 1801, "xvideos"), listOf("a"), t0 + 2 * day, null, t0 + 2 * day)
        d = r.rate(d, "https://xvideos.com/7", 5.0, t0 + 2 * day)
        val w = build(d).works.single()
        assertEquals(3, w.pages.size); assertEquals(5.0, w.stars, 0.0); assertEquals("2026-05-30", w.wd)
        assertEquals(2, build(r.setWork(d, hit("8", "Alina Vale Garden Lunch", 1800), listOf("a"), t0, null, t0)).works.size)
    }

    @Test fun aLibraryWorkIsNotShownTwice() {
        val h = hit("1", "Alina Vale Golden Hour by the Sea", 1790)
        val d = r.setWork(watched(h, listOf("a"), t0), h, listOf("a"), 0, "is:x1", t0 + 1)
        val lib = listOf(Work("is:x1", "Golden Hour by the Sea", who = listOf("a")))
        assertEquals(1, build(d).works.size)
        val b = build(d, works = lib)
        assertTrue(b.works.isEmpty()); assertEquals(mapOf("is:x1" to listOf(h.page)), b.linked)
    }

    @Test fun onlyASureMatchWritesOnTheLibrary() {
        val w = Work("is:x1", "Golden Hour by the Sea", s = "Studio North", du = 30, who = listOf("a"))
        fun sure(title: String, sec: Int, x: Work = w) = HitRules.certain(hit("1", title, sec), x, listOf("Alina Vale"))
        assertTrue(sure("Alina Vale Golden Hour by the Sea", 1830))
        assertFalse(sure("Alina Vale Golden Hour by the Sea 2", 1830))
        assertFalse(sure("Best of Golden Hour by the Sea compilation", 1830))
        assertFalse(sure("Alina Vale Golden Hour by the Sea", 1400))
        assertTrue(sure("Studio North - Alina Vale Golden Hour by the Sea", 1400))
        assertFalse(sure("Alina Vale Golden Hour by the Sea", 1830, w.copy(du = 0)))
    }

    @Test fun harvestStopsWhenFull() {
        var d = SiteData(works = (0 until SiteMerge.WORKS - 1).associate { "https://a.com/$it" to WorkMark(true, t0, "t") },
            played = (0 until 3).map { SitePlayed("https://b.com/$it", "Clip $it", "eporner", 900, 1000, at = t0 + it) })
        val h = r.harvest(d, emptyMap(), emptyList())
        assertEquals(setOf("https://b.com/2"), h.works.keys)
        d = SiteMerge.merge(d, h)
        assertTrue(r.harvest(d, emptyMap(), emptyList()).works.isEmpty())
    }

    @Test fun gate() {
        val lib = listOf(alina, Performer("m", "Mona Reed", birth = "2015-01-01"), Performer("u", "Nora Quill"))
        fun shown(title: String, who: List<String>, people: List<Performer> = lib) = build(watched(hit("1", title), who, t0), people).works.isNotEmpty()
        assertTrue(shown("Alina Vale Rooftop Evening", listOf("a")))
        assertFalse(shown("Alina Vale and Nora Quill Rooftop", listOf("a")))
        assertTrue(shown("Rooftop Evening", emptyList())); assertFalse(shown("Young Rooftop Evening", emptyList()))
        assertFalse(shown("17 yo Alina Vale Rooftop", listOf("a")))
        assertFalse("nobody the TV knows as an adult", shown("Rooftop Evening", listOf("z"), listOf(alina)))
    }

    @Test fun addedLaterNotHersAndHidden() {
        val h = hit("1", "Alina Vale Rooftop Evening")
        val d = watched(h, emptyList(), t0)
        assertEquals(emptyList<String>(), build(d, emptyList()).works.single().who)
        assertEquals(listOf("a"), build(d).works.single().who)
        assertEquals(emptyList<String>(), build(d.copy(notHer = mapOf("a|" + h.page to SiteMark(true, t0)))).works.single().who)
        assertTrue(build(d.copy(hidden = mapOf(h.page to SiteMark(true, t0)))).works.isEmpty())
    }

    @Test fun rescueKeepsEverything() {
        val h = hit("1", "Alina Vale Rooftop Evening"); val new = hit("5", "Alina Vale Rooftop Evening", site = "redtube")
        val d = SiteMerge.replace(r.rate(watched(h, listOf("a"), t0), h.page, 4.0, t0), h.page, new.page, SavedMark(true, 0, "redtube", new.title, new.thumb, 1800), t0 + 5 * day)
        val w = build(d).works.single()
        assertEquals(new.page, w.page); assertEquals(4.0, w.stars, 0.0); assertEquals("2026-05-28", w.wd); assertTrue(h.page in w.pages)
    }

    @Test fun harvestOnceWithTrueDates() {
        val a = hit("1", "Alina Vale Rooftop Evening"); val c = "https://eporner.com/3"
        var d = SiteData(saved = mapOf(a.page to SavedMark(true, t0 - day, "eporner", a.title, a.thumb, 1800, 0, listOf("a"))), seen = mapOf(a.page to SiteMark(true, t0)),
            played = listOf(SitePlayed("https://eporner.com/2", "Alina Vale Garden Lunch", "eporner", 1500, 1800, listOf("a"), t0 - 3 * day)))
        val plays = mapOf("site:$c" to listOf(t0 - 9 * day))
        fun past(p: String, t: String, pos: Double, done: Boolean) = WatchProgress(WatchItem("site:$p", t), pos, 1700.0, (t0 - 9 * day) / 1000.0, done)
        val history = listOf(past(c, "Alina Vale Late Train", 0.0, true), past("https://eporner.com/4", "Alina Vale Half Seen", 300.0, false))
        val h = r.harvest(d, plays, history)
        assertEquals(setOf(a.page, "https://eporner.com/2", c), h.works.keys)
        d = SiteMerge.merge(d, h)
        assertTrue(r.harvest(d, plays, history).works.isEmpty())
        assertEquals(listOf("2026-05-28", "2026-05-25", "2026-05-19"), build(d, plays = plays).works.map { it.wd })
        val off = SiteData(played = listOf(SitePlayed(a.page, a.title, "eporner", 1700, 1800, at = t0)), seen = mapOf(a.page to SiteMark(false, t0 + day)))
        assertTrue(r.harvest(off, emptyMap(), emptyList()).works.isEmpty())
    }

    @Test fun twoDevicesMeet() {
        val h = hit("1", "Alina Vale Rooftop Evening")
        val both = watched(h, listOf("a"), t0)
        val phone = r.rate(both, h.page, 4.0, t0 + 2)
        val tv = r.setWork(both, h, listOf("a"), t0 + day, null, t0 + day)
        val m = SiteMerge.merge(tv, phone)
        assertEquals(m, SiteMerge.merge(phone, tv)); assertEquals(t0 + day, m.works[h.page]!!.at); assertEquals(4.0, r.stars(h.page, m), 0.0)
        // only what the phone lacks goes back, and an older phone sees nothing new in the shape
        assertEquals(setOf(h.page), SiteMerge.give(m, phone, emptySet()).works.keys)
        assertFalse("works" in DataJson.json.encodeToString(SiteData.serializer(), SiteData()))
        // the phone's own notes on it are not known here and do no harm
        val wire = """{"works":{"p":{"on":true,"ts":5,"title":"T","at":4,"mine":{"note":"x"},"wkAt":9,"wk":"k"}},"rated":{"p":{"on":true,"ts":5,"r":4.5}}}"""
        val s = DataJson.json.decodeFromString(SiteData.serializer(), wire)
        assertEquals("k", s.works["p"]!!.wk); assertEquals(4.5, s.rated["p"]!!.r, 0.0)
    }

    @Test fun sourceFilter() {
        val l = listOf(Work("w1", "Golden Hour", d = "2026-01-01", who = listOf("a"))) + build(watched(hit("1", "Alina Vale Rooftop Evening"), listOf("a"), t0)).works
        val b = WorkBrowser(l, "2026-06-01", mapOf("a" to alina))
        assertEquals(2, b.run(WorkFilter()).items.size)
        assertEquals(listOf("w1"), b.run(WorkFilter(source = WorkSource.LIBRARY)).items.map { it.key })
        assertTrue(b.run(WorkFilter(source = WorkSource.SITES)).items.single().fromSite)
    }

    @Test fun thousandsAreQuick() {
        val people = (0 until 300).map { Performer("p$it", "Demo$it Surname$it", birth = "1996-03-04") }
        val works = (0 until 3000).associate { n -> "https://eporner.com/$n" to WorkMark(true, t0 + n, "Demo${n % 300} Surname${n % 300} clip about topic$n", "eporner", "", 900 + n, listOf("p${n % 300}"), at = t0 + n) }
        val start = System.nanoTime()
        assertEquals(3000, build(SiteData(works = works, seen = works.mapValues { SiteMark(true, t0) }), people).works.size)
        assertTrue((System.nanoTime() - start) / 1_000_000 < 20_000)
    }
}
