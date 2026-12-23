package com.favlib.tv.sites

import com.favlib.tv.data.DataJson
import kotlinx.serialization.json.jsonObject
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class SiteDataTest {
    @get:Rule val tmp = TemporaryFolder()
    private val site = Sites.builtin.first()
    private fun hit(page: String, title: String = "Title $page") = SiteHit(site, title, page, durSec = 1800)
    private fun m(ts: Long, on: Boolean = true) = SiteMark(on, ts)
    private val DAY = 24 * 3600_000L

    @Before fun fresh() = SiteMarks.reset(tmp.newFolder())
    @After fun clean() = SiteMarks.reset(null)

    // ── merge ──

    @Test fun largerStampWinsAndTiesStayOn() {
        val a = SiteData(seen = mapOf("x" to m(5), "y" to m(5, false), "z" to m(9)))
        val b = SiteData(seen = mapOf("x" to m(6, false), "y" to m(5), "z" to m(8, false), "n" to m(1), "" to m(99)))
        val r = SiteMerge.merge(a, b)
        assertEquals(mapOf("x" to m(6, false), "y" to m(5), "z" to m(9), "n" to m(1)), r.seen)
        assertEquals("both sides end up the same", r.seen, SiteMerge.merge(b.copy(seen = b.seen - ""), a).seen)
    }

    @Test fun capsKeepTheNewest() {
        val many = (1..SiteMerge.SAVED + 40).associate { "p$it" to SavedMark(ts = it.toLong()) }
        val r = SiteMerge.merge(SiteData(), SiteData(saved = many))
        assertEquals(SiteMerge.SAVED, r.saved.size)
        assertFalse("p40" in r.saved); assertTrue("p41" in r.saved)
        assertEquals(listOf(500, 6000, 2000, 2000, 2000, 1000), listOf(SiteMerge.SAVED, SiteMerge.SEEN, SiteMerge.HIDDEN, SiteMerge.NOT_HER, SiteMerge.IGNORED, SiteMerge.PLAYED))
        // equal stamps: the same ones survive on both sides
        val tie = (1..5).associate { "k$it" to m(1) }
        assertEquals(SiteMerge.cap(tie, 3).keys, SiteMerge.cap(tie.entries.reversed().associate { it.key to it.value }, 3).keys)
    }

    @Test fun playedByPageAndDay() {
        fun p(page: String, watched: Int, at: Long) = SitePlayed(page, page, site.id, watched, 1800, emptyList(), at)
        val r = SiteMerge.played(listOf(p("a", 100, 10 * DAY), p("b", 50, 10 * DAY)), listOf(p("a", 300, 10 * DAY + 5), p("a", 20, 11 * DAY)))
        assertEquals(listOf("b" to 50, "a" to 300, "a" to 20), r.map { it.page to it.watched })
        assertEquals(1, SiteMerge.played(r, r, 1).size)
    }

    // ── the file before v3 ──

    @Test fun oldFileIsTakenOver() {
        val dir = tmp.newFolder()
        File(dir, "site_marks.json").writeText("""{"saved":[{"site":"eporner","title":"New","page":"s2","thumb":"t","dur":900,"q":720,"who":["p"],"at":200},{"site":"eporner","title":"Old","page":"s1","at":100}],
            "seen":["a","b"],"hidden":["h"],"notHer":["p|n"],"wrong":{"p":["Not her at all"]},"hiddenTitles":["Boring one"],
            "played":[{"page":"a","title":"A","site":"eporner","watched":700,"dur":1800,"who":["p"],"at":5000}]}""")
        SiteMarks.reset(dir)
        val s = SiteMarks.state.value
        assertEquals(listOf("s2", "s1"), s.saved.map { it.page })
        assertEquals(setOf("a", "b"), s.seen); assertEquals(setOf("h"), s.hidden); assertEquals(setOf("p|n"), s.notHer)
        assertEquals(listOf("Not her at all"), s.wrong["p"]); assertEquals(listOf("Boring one"), s.hiddenTitles)
        assertEquals(700, s.played.single().watched)
        SiteMarks.flush()
        assertTrue(File(dir, "site_data.json").isFile); assertTrue("the old file stays", File(dir, "site_marks.json").isFile)
        SiteMarks.setSeen(hit("a"), false); SiteMarks.flush()
        SiteMarks.reset(dir)
        assertEquals("read back from the new file", setOf("b"), SiteMarks.state.value.seen)
        // anything the phone knows is newer than an entry without a time
        SiteMarks.exchange(SiteData(hidden = mapOf("h" to m(1_000, false))), false, 1)
        assertTrue(SiteMarks.state.value.hidden.isEmpty())
    }

    // ── what the screens call ──

    @Test fun marksAreTurnedOffNotDeleted() {
        val h = hit("a").copy(others = listOf(hit("b")))
        SiteMarks.toggleSaved(h, listOf("p")); assertTrue(SiteMarks.isSaved("a"))
        SiteMarks.hide(h)
        assertFalse(SiteMarks.isSaved("a"))
        assertEquals(setOf("a", "b"), SiteMarks.state.value.hidden)
        assertEquals("one title for the copies", listOf("Title a"), SiteMarks.state.value.hiddenTitles)
        SiteMarks.notHer(h, "p")
        assertEquals(listOf("Title a"), SiteMarks.state.value.wrong["p"])
        SiteMarks.showHidden()
        val s = SiteMarks.state.value
        assertTrue(s.hidden.isEmpty() && s.notHer.isEmpty() && s.wrong.isEmpty() && s.hiddenTitles.isEmpty())
        val sent = SiteMarks.exchange(SiteData(), false, 1).siteData!!
        assertEquals(false, sent.hidden["a"]?.on); assertEquals(false, sent.saved["a"]?.on)
    }

    @Test fun ignoredComesAndGoes() {
        SiteMarks.ignore("w:k", true, "Some work"); assertEquals(setOf("w:k"), SiteMarks.state.value.ignored)
        assertEquals("Some work", SiteMarks.ignoredTitle("w:k"))
        SiteMarks.ignore("w:k", false); assertTrue(SiteMarks.state.value.ignored.isEmpty())
    }

    @Test fun oneDaysPlaysAddUp() {
        SiteMarks.played(hit("a"), 3, 1800, emptyList()); assertTrue(SiteMarks.state.value.played.isEmpty())
        SiteMarks.played(hit("a"), 100, 1800, listOf("p")); SiteMarks.played(hit("a"), 200, 1800, emptyList())
        val p = SiteMarks.state.value.played
        if (p.size == 1) { assertEquals(300, p[0].watched); assertEquals(listOf("p"), p[0].who) } else assertEquals("midnight in between", 2, p.size)
    }

    // ── rounds ──

    @Test fun anOldPhoneGetsNothing() {
        SiteMarks.seen("a")
        val r = SiteMarks.exchange(null, false, 1)
        assertNull(r.siteData); assertNull(r.empty)
    }

    @Test fun everythingUntilConfirmedThenOnlyChanges() {
        SiteMarks.seen("a")
        assertEquals(setOf("a"), SiteMarks.exchange(SiteData(), false, 10).siteData!!.seen.keys)
        assertEquals("the reply may be lost: all again", setOf("a"), SiteMarks.exchange(SiteData(), false, 11).siteData!!.seen.keys)
        SiteMarks.confirmed(10)   // an older counter confirms nothing
        assertNotNull(SiteMarks.exchange(null, false, 12).siteData)
        SiteMarks.confirmed(12)
        assertNull(SiteMarks.exchange(null, false, 13).siteData)
        SiteMarks.seen("b")
        assertEquals(setOf("b"), SiteMarks.exchange(null, false, 14).siteData!!.seen.keys)
        SiteMarks.seen("c")                       // after the reply went out
        SiteMarks.confirmed(14)
        assertEquals(setOf("c"), SiteMarks.exchange(null, false, 15).siteData!!.seen.keys)
        SiteMarks.confirmed(15)
        assertEquals("a new phone wants all", setOf("a", "b", "c"), SiteMarks.exchange(null, true, 16).siteData!!.seen.keys)
    }

    @Test fun whatThePhoneSentIsNotSentBackUnlessOursIsNewer() {
        SiteMarks.seen("mine")
        SiteMarks.exchange(SiteData(), false, 1); SiteMarks.confirmed(1)
        val r = SiteMarks.exchange(SiteData(seen = mapOf("theirs" to m(5), "mine" to m(1, false))), false, 2)
        assertEquals(setOf("mine"), r.siteData!!.seen.keys)
        assertEquals(true, r.siteData!!.seen["mine"]!!.on)
        assertEquals(setOf("mine", "theirs"), SiteMarks.state.value.seen)
    }

    @Test fun anEmptyTvSaysSo() {
        val r = SiteMarks.exchange(SiteData(seen = mapOf("a" to m(5))), false, 1)
        assertEquals(true, r.empty); assertEquals(setOf("a"), SiteMarks.state.value.seen)
        assertNull(SiteMarks.exchange(SiteData(), false, 2).empty)
    }

    @Test fun wireShape() {
        val o = DataJson.json.encodeToJsonElement(SiteData.serializer(), SiteData(
            saved = mapOf("p" to SavedMark(true, 7, "eporner", "T", "th", 1800, 1080, listOf("pid"))), seen = mapOf("p" to m(3)),
            hidden = mapOf("p" to SiteMark(true, 3, "T")), played = listOf(SitePlayed("p", "T", "eporner", 600, 1800, listOf("pid"), 9)))).jsonObject
        assertEquals("""{"on":true,"ts":7,"site":"eporner","title":"T","thumb":"th","dur":1800,"q":1080,"who":["pid"]}""", o["saved"]!!.jsonObject["p"].toString())
        assertEquals("""{"on":true,"ts":3}""", o["seen"]!!.jsonObject["p"].toString())
        assertEquals("""{"on":true,"ts":3,"title":"T"}""", o["hidden"]!!.jsonObject["p"].toString())
        assertEquals("""[{"page":"p","title":"T","site":"eporner","watched":600,"dur":1800,"who":["pid"],"at":9}]""", o["played"].toString())
        val back = DataJson.json.decodeFromString(SiteData.serializer(), """{"seen":{"a":{"on":false,"ts":4,"new":1}},"later":{}}""")
        assertEquals(m(4, false), back.seen["a"])
    }
}
