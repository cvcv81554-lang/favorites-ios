package com.favlib.tv.watch

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.Work
import com.favlib.tv.sites.SavedMark
import com.favlib.tv.sites.SiteData
import com.favlib.tv.sites.SiteFact
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMark
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteMerge
import com.favlib.tv.sites.SiteUpgrade
import com.favlib.tv.sites.SiteWorkRules
import com.favlib.tv.sites.Sites
import org.junit.Assert.*
import org.junit.Test

/** The same cases as FavCore WatchPlusTests.swift. */
class WatchPlusTest {
    private val day = 86_400_000L
    private val t = 1000 * day

    // ── «على قد وقتك» ──
    private fun piece(id: String, min: Int, score: Double = 0.5, ready: Boolean = true, who: List<String> = emptyList()) = SessionPlan.Item(id, min, score, ready, who)

    @Test fun sessionEndsNearTheTime() {
        val l = listOf(piece("a", 31), piece("b", 22), piece("c", 19), piece("d", 12), piece("e", 45))
        fun sum(m: Int) = SessionPlan.build(l, m).sumOf { id -> l.first { it.id == id }.minutes }
        assertEquals(62, sum(60)); assertEquals(listOf("b"), SessionPlan.build(l, 20))
        for (m in SessionPlan.CHOICES) assertTrue("$m: ${sum(m)}", sum(m) in m * 3 / 4..m + m / 10)
    }
    @Test fun readyFirstThenTaste() {
        assertEquals(listOf("near"), SessionPlan.build(listOf(piece("far", 20, 1.0, false), piece("near", 20, 0.1)), 20))
        assertEquals(listOf("b"), SessionPlan.build(listOf(piece("a", 20, 0.2), piece("b", 20, 0.9)), 20))
        assertEquals(listOf("b", "a"), SessionPlan.build(listOf(piece("a", 20, 0.2), piece("b", 20, 0.9)), 40))
    }
    @Test fun anotherSessionAndLimits() {
        val l = listOf(piece("a", 20, 0.9), piece("b", 20, 0.5))
        assertEquals(listOf("b"), SessionPlan.build(l, 20, setOf("a"))); assertEquals("nothing else", listOf("a"), SessionPlan.build(l, 20, setOf("a", "b")))
        assertTrue(SessionPlan.build(listOf(piece("long", 120)), 40).isEmpty()); assertTrue(SessionPlan.build(emptyList(), 40).isEmpty())
        assertEquals("two of one performer", 2, SessionPlan.build((0..5).map { piece("h$it", 10, who = listOf("p")) }, 60).size)
        assertTrue(SessionPlan.build((0..39).map { piece("s$it", 5) }, 90).size <= SessionPlan.MOST)
        assertEquals(listOf("a"), SessionPlan.build(listOf(piece("a", 20), piece("a", 20)), 40))
    }

    // ── questions ──
    @Test fun oneQuestionAVisitThreeADay() {
        var b = AskBudget().take(t, 1)!!
        assertNull(b.take(t + 10, 1))
        b = b.take(t + 20, 2)!!; b = b.take(t + 30, 3)!!
        assertNull("three a day", b.take(t + 40, 4)); assertNotNull(b.take(t + day + 25, 5))
    }
    @Test fun quickExit() {
        assertTrue(QuickExit.left(40.0, 35.0, 1800.0)); assertFalse(QuickExit.left(130.0, 35.0, 1800.0)); assertFalse(QuickExit.left(40.0, 300.0, 1800.0))
        assertFalse("didn't play", QuickExit.left(2.0, 1.0, 1800.0)); assertFalse("a clip", QuickExit.left(40.0, 5.0, 90.0))
        var q = QuickExit()
        assertTrue(q.may("a")); q = q.ask("a", 5); assertFalse(q.may("a")); assertTrue(q.may("b")); assertFalse(q.may(""))
        repeat(4) { q = q.dismissed() }
        assertEquals(0, q.answered().ignored)
        q = q.dismissed(); assertTrue(q.off); assertFalse(q.may("b"))
        for (i in 0 until 600) q = q.ask("k$i", 100L + i)
        assertEquals(QuickExit.KEEP, q.asked.size); assertFalse("a" in q.asked)
        assertEquals(q, DataJson.json.decodeFromString(QuickExit.serializer(), DataJson.json.encodeToString(QuickExit.serializer(), q)))
    }

    // ── «كمّلها لي» ──
    @Test fun stale() {
        fun s(k: String, days: Long, pos: Double = 300.0, done: Boolean = false) = StaleRules.Item(k, pos, 1800.0, done, t - days * day)
        assertEquals(listOf("b", "a"), StaleRules.stale(listOf(s("new", 20), s("a", 22), s("b", 90), s("done", 90, done = true), s("off", 90, 0.0), s("end", 90, 1790.0)), t))
        assertTrue(StaleRules.due(0, t)); assertFalse(StaleRules.due(t - 6 * day, t)); assertTrue(StaleRules.due(t - 7 * day, t))
    }

    // ── a better copy ──
    private fun hit(title: String, sec: Int, site: String = "xvideos", q: Int = 1080, names: List<String> = emptyList(), page: String = "https://$site.example/${title.hashCode()}-$sec-$q") =
        SiteHit(Sites.byId(site)!!, title, page, durSec = sec, names = names, q = q)

    @Test fun whenToLook() {
        fun next(pages: List<String>, m: Map<String, UpgradeMark>) = UpgradeRules.next(pages, m, t)
        assertEquals("b", next(listOf("a", "b"), mapOf("a" to UpgradeMark(t - 3 * day, 1)))); assertNull(next(listOf("a"), mapOf("a" to UpgradeMark(t - 6 * day, 1))))
        assertEquals("a", next(listOf("a"), mapOf("a" to UpgradeMark(t - 7 * day, 1)))); assertNull(next(listOf("a"), mapOf("a" to UpgradeMark(t - 50 * day, 9))))
        assertNull("two a day", next(listOf("a"), mapOf("x" to UpgradeMark(t, 1), "y" to UpgradeMark(t, 1))))
        assertTrue(UpgradeRules.low(720)); assertFalse(UpgradeRules.low(1080)); assertFalse("not known", UpgradeRules.low(0))
    }
    @Test fun onlyTheSameVideo() {
        val have = hit("Alina Vale - Golden Hour by the Sea", 1805, "redtube", 480)
        fun hers(h: SiteHit) = (h.title + h.names).contains("Alina Vale", true)
        fun find(vararg l: SiteHit, work: Work? = null) = UpgradeRules.better(have, l.toList(), work?.let { it to listOf("Alina Vale") }, ::hers).firstOrNull()?.page
        val good = hit("Golden Hour by the sea, Alina Vale", 1803); val best = hit("Alina Vale Golden Hour by the Sea", 1806, "xnxx", 2160)
        assertEquals(good.page, find(good)); assertEquals(best.page, find(good, best))
        assertNull("not 1080", find(hit("Alina Vale - Golden Hour by the Sea", 1805, q = 720))); assertNull("another length", find(hit("Alina Vale - Golden Hour by the Sea", 1820)))
        assertNull("another part", find(hit("Alina Vale - Golden Hour by the Sea 2", 1805))); assertNull(find(hit("Alina Vale - Blue Room", 1805)))
        assertNull("not her", find(hit("Golden Hour by the Sea", 1805, names = listOf("Mona Reed")))); assertNull(find(hit("Alina Vale Golden Hour by the Sea compilation", 1805)))
        assertEquals(good.page, find(good, work = Work("w", "Golden Hour by the Sea", du = 30))); assertNull("not the whole work", find(good, work = Work("w", "Golden Hour by the Sea", du = 50)))
        assertTrue(UpgradeRules.better(have, listOf(good), hers = { true }, dead = { true }).isEmpty())
        // a round length: two words are not enough
        assertTrue(UpgradeRules.better(hit("Golden Hour", 1800, "redtube", 480), listOf(hit("Golden Hour", 1800)), hers = { true }).isEmpty())
        assertEquals(1, UpgradeRules.better(hit("Alina Vale Golden Hour", 1800, "redtube", 480), listOf(hit("Alina Vale Golden Hour", 1801)), hers = { true }).size)
    }
    @Test fun thePageItselfMustSayIt() {
        val have = hit("Golden Hour", 1805, q = 480)
        fun ok(f: SiteFact) = UpgradeRules.proven(have, f) { "Alina Vale" in it }
        assertTrue(ok(SiteFact(1080, 1804))); assertTrue(ok(SiteFact(1080, 0, listOf("Alina Vale"))))
        for (f in listOf(SiteFact(0, 1804), SiteFact(720, 1804), SiteFact(1080, 1700), SiteFact(1080, 1804, listOf("Mona Reed")), SiteFact(1080, -1))) assertFalse(f.toString(), ok(f))
    }

    private fun save(d: SiteData, h: SiteHit, who: List<String>, ts: Long) = d.copy(saved = d.saved + (h.page to SavedMark(true, ts, h.site.id, h.title, h.thumb, h.durSec, h.q, who)))
    private fun kept(d: SiteData) = SiteMerge.kept(d.saved).map { it.key }

    @Test fun upgradeKeepsPlaceStarsAndComesBack() {
        val old = hit("Garden", 1800, "redtube", 480, page = "a"); val new = hit("Garden HD", 1801, page = "b")
        val peer = save(SiteWorkRules.rate(save(SiteData(), old, listOf("p"), 10), "a", 4.5, 20), hit("Other", 900, page = "z"), emptyList(), 30)
        assertNull(SiteMerge.upgraded(peer, "a"))
        val d = SiteMerge.upgrade(peer, old, listOf("p"), new, 1080, 100)
        assertEquals("his place in the list", listOf("z", "b"), kept(d)); assertEquals(4.5, SiteWorkRules.stars("b", d), 0.0)
        assertEquals(listOf("a"), d.works["b"]?.also); assertEquals(listOf("p"), d.works["b"]?.who); assertEquals(SiteUpgrade("b", "a", 1080, 101), SiteMerge.upgraded(d, "b"))
        assertEquals(1080, SiteMarks.view(SiteMarks.Store(d)).upgraded["b"]?.q)
        // the other device learns it from the sync
        val o = SiteMerge.merge(peer, SiteMerge.give(d, null, SiteMerge.changed(peer, d)))
        assertEquals(SiteMerge.upgraded(d, "b"), SiteMerge.upgraded(o, "b")); assertEquals(4.5, SiteWorkRules.stars("b", o), 0.0)
        val back = SiteMerge.undoUpgrade(o, "b", 200)
        for (x in listOf(back, SiteMerge.merge(d, SiteMerge.give(back, null, SiteMerge.changed(o, back))))) {
            assertEquals(setOf("a", "z"), kept(x).toSet()); assertEquals(4.5, SiteWorkRules.stars("a", x), 0.0)
            assertEquals(true, x.works["a"]?.on); assertEquals(false, x.works["b"]?.on); assertEquals("Garden", x.works["a"]?.title)
            assertNull(SiteMerge.upgraded(x, "b")); assertTrue("never again", SiteMerge.keepsOld(x, "a"))
        }
        assertEquals(back, SiteMerge.undoUpgrade(back, "b", 300))
        assertEquals(d, DataJson.json.decodeFromString(SiteData.serializer(), DataJson.json.encodeToString(SiteData.serializer(), d)))
    }
    @Test fun upgradeOfAVideoOnlyInTheHistory() {
        val d = SiteMerge.upgrade(SiteData(), hit("Garden", 1800, "redtube", 480, page = "a"), listOf("p"), hit("Garden", 1800, page = "b"), 1080, 100)
        assertTrue(d.saved.isEmpty()); assertNull("not «شفته»", d.seen["b"]); assertEquals("a", SiteMerge.upgraded(d, "b")?.was)
        assertTrue(SiteMerge.keepsOld(SiteMerge.undoUpgrade(d, "b", 200), "a"))
    }
    @Test fun upgradeWhenTheRecordIsOnAnotherPage() {
        val a = hit("Garden", 1800, "redtube", 480, page = "a")
        val c = hit("Garden", 1800, "xnxx", 0, page = "c").copy(others = listOf(a))
        val s = save(SiteWorkRules.setWork(SiteData(), c, listOf("p"), 50, null, 50), a, listOf("p"), 60)
        val d = SiteMerge.upgrade(s, a, listOf("p"), hit("Garden", 1800, page = "b"), 1080, 100)
        assertEquals("a", SiteMerge.upgraded(d, "b")?.was); assertEquals(50L, d.works["b"]?.at)
        val x = SiteMerge.undoUpgrade(d, "b", 200)
        assertEquals(50L, x.works["a"]?.at); assertEquals(listOf("a"), kept(x))
    }
    @Test fun refusedTitlesTeachTheTaste() {
        val d = SiteData(ignored = mapOf("w:site:x" to SiteMark(true, 5, "Garden party"), "p:1" to SiteMark(true, 6, "Alina Vale"), "w:y" to SiteMark(false, 7, "Old")))
        assertEquals(listOf("Garden party"), SiteMarks.view(SiteMarks.Store(d)).refused)
    }

    // ── «أعمالها بالترتيب» ──
    private fun work(k: String, d: String = "", y: String = "", who: List<String> = listOf("p")) = Work(k, k, d = d, y = y, who = who)

    @Test fun lineWithMissingDates() {
        assertEquals("2020-05-01", Timeline.order("2020-05-01", "2020")); assertEquals("2020-05-99", Timeline.order("2020-05", "")); assertEquals("2020-99", Timeline.order("", "2020"))
        assertEquals("2020-99", Timeline.order("2020", "")); assertEquals("9999", Timeline.order("", ""))
        val l = Timeline.line(listOf(work("none"), work("c", "2021-02-01"), work("year", y = "2020"), work("a", "2020-05-01"), work("b", "2020-12-31"), work("month", "2020-05"),
            work("other", "2019-01-01", who = emptyList()), work("soon", "2027-01-01").copy(upc = true)), "p", "2026-05-28")
        assertEquals(listOf("a", "month", "b", "year", "c", "none"), l.map { it.key })
    }
    @Test fun thePlaceIsKept() {
        val l = listOf(work("a", "2020-01-01"), work("b", "2020-02-01"), work("c", "2020-03-01"), work("d", "2020-04-01"))
        var r = SeriesRules.start(emptyMap(), "p", null, 100)
        fun next(vararg played: Pair<String, Long>) = SeriesRules.next(l, r.getValue("p")) { played.toMap()[it.key] ?: 0L }
        assertEquals(0, next()); assertEquals("watched before he began", 0, next("a" to 50)); assertEquals(2, next("a" to 150, "b" to 160))
        assertEquals("a far one doesn't move the place", 0, next("d" to 150)); assertEquals(4, next("a" to 150, "b" to 150, "c" to 150, "d" to 150))
        r = SeriesRules.start(r, "p", l[1], 200); assertEquals(2, next())
        assertEquals("gone from the library: after its date", 1, SeriesRules.next(listOf(l[0], l[3]), r.getValue("p")) { 0 })
        // «من زمان» on the next one passes it, on a far one it doesn't
        fun passed(vararg m: String) = SeriesRules.passed(l, r.getValue("p"), m.toSet()) { 0L }?.key
        assertEquals("c", passed("c")); assertEquals("d", passed("c", "d")); assertEquals(null, passed("d")); assertEquals(null, passed())
        assertEquals(listOf("p"), SeriesRules.running(r).map { it.first }); r = SeriesRules.stop(r, "p", 150); assertTrue(SeriesRules.running(r).isEmpty()); assertEquals(201L, r["p"]?.ts)
    }
    @Test fun runsMergeTheSameBothWays() {
        val a = SeriesRules.stop(SeriesRules.start(emptyMap(), "p", work("a", "2020-01-01"), 100), "p", 150)
        val b = SeriesRules.start(SeriesRules.start(emptyMap(), "p", work("b", "2020-02-01"), 200), "q", null, 50)
        assertEquals(SeriesRules.merge(a, b), SeriesRules.merge(b, a)); assertEquals("b", SeriesRules.merge(a, b)["p"]?.k)
        assertEquals(1, SeriesRules.merge(emptyMap(), mapOf("" to SeriesRun(ts = 5), "x" to SeriesRun(), "y" to SeriesRun(ts = 3))).size)
    }
}
