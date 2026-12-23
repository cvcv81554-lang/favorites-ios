package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.TasteItem
import com.favlib.tv.data.TasteSummary
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.PicHash
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.Taste
import org.junit.Assert.*
import org.junit.Test

class FoldTest {
    private fun lib(key: String, t: String, d: String, sec: Int = 1800, who: List<String> = listOf("a"), s: String = "Lumen") =
        BrowseEntry("w:$key", t, date = d, exactDate = d, durSec = sec, performerIds = who, studio = s, workKey = key, sources = setOf(BrowseSrc.LIBRARY))
    private fun addon(key: String, t: String, d: String, sec: Int = 0, who: List<String> = listOf("a"), s: String = "") =
        BrowseEntry(key, t, date = d, exactDate = d, durSec = sec, performerIds = who, studio = s, itemKey = key, cached = true, sources = setOf(BrowseSrc.ADDON))
    private fun ids(vararg e: BrowseEntry) = Fold.apply(e.toList()).map { it.id }

    @Test fun theSameWorkFromTwoSources() {
        val r = Fold.apply(listOf(lib("1", "Golden Hour", "2026-05-01"), addon("x", "The Golden Hour", "2026-05-02")))
        assertEquals(1, r.size); assertEquals("w:1", r[0].id); assertEquals("x", r[0].itemKey); assertTrue(r[0].cached); assertEquals(2, r[0].sources.size)
        assertEquals("a longer title, same day and studio", listOf("w:1"), ids(lib("1", "Golden Hour Massage", "2026-05-01"), addon("x", "Golden Hour Massage with Alina", "2026-05-01", s = "Lumen")))
    }

    @Test fun partsAndOtherScenesStay() {
        assertEquals(2, ids(lib("1", "Golden Hour Part 1", "2026-05-01"), addon("x", "Golden Hour Part 2", "2026-05-01")).size)
        assertEquals(2, ids(lib("1", "Golden Hour Massage", "2026-05-01"), addon("x", "Golden Hour Massage II", "2026-05-01", s = "Lumen")).size)
        assertEquals(2, ids(lib("1", "Golden Hour Massage", "2026-05-01"), addon("x", "Golden Hour Massage BTS", "2026-05-01", s = "Lumen")).size)
        assertEquals("another month", 2, ids(lib("1", "Golden Hour", "2026-05-01"), addon("x", "Golden Hour", "2026-07-01")).size)
        assertEquals("another length", 2, ids(lib("1", "Golden Hour", "2026-05-01"), addon("x", "Golden Hour", "2026-05-01", sec = 600)).size)
        assertEquals("another woman", 2, ids(lib("1", "Golden Hour", "2026-05-01"), addon("x", "Golden Hour", "2026-05-01", who = listOf("b"))).size)
        assertEquals("nothing but the title", 2, ids(lib("1", "Golden Hour", ""), addon("x", "Golden Hour", "")).size)
    }

    @Test fun twoLibraryEntriesOnlyWhenPlainDoubles() {
        assertEquals(1, ids(lib("1", "Golden Hour", "2026-05-01"), lib("2", "Golden Hour", "2026-05-01")).size)
        assertEquals(2, ids(lib("1", "Golden Hour", "2026-05-01"), lib("2", "Golden Hour", "2026-05-01", s = "Velvet")).size)
        assertEquals(2, ids(lib("1", "Golden Hour", "2026-05-01"), lib("2", "Golden Hour", "2026-05-01", who = listOf("a", "b"))).size)
    }

    // ── covers of site results ──

    private val sites = Sites.builtin.take(2)
    private fun hit(site: Int, t: String, sec: Int, thumb: String, names: List<String> = emptyList()) = SiteHit(sites[site], t, "https://p/$site/$t", "https://t/$thumb", sec, names)
    private val pics = mapOf("https://t/a" to 0x0F0F_3C3C_5555_AAAAL, "https://t/a2" to 0x0F0F_3C3C_5555_AAABL, "https://t/b" to 0x7123_4567_1234_5678L)
    private fun groups(vararg h: SiteHit) = HitRules.groups(h.toList(), pics::get).size

    @Test fun aCoverJoinsWhatTheTitlesDoNot() {
        assertEquals(1, groups(hit(0, "Sunset story", 1811, "a"), hit(1, "Alina at the pool", 1812, "a2")))
        assertEquals("other picture", 2, groups(hit(0, "Sunset story", 1811, "a"), hit(1, "Alina at the pool", 1812, "b")))
        assertEquals("no picture known", 2, groups(hit(0, "Sunset story", 1811, "a"), hit(1, "Alina at the pool", 1812, "zz")))
        assertEquals("another part", 2, groups(hit(0, "Sunset story 1", 1811, "a"), hit(1, "Alina at the pool 2", 1812, "a2")))
        assertEquals("another length", 2, groups(hit(0, "Sunset story", 1811, "a"), hit(1, "Alina at the pool", 2400, "a2")))
        assertEquals("another cast", 2, groups(hit(0, "Sunset story", 1811, "a", listOf("Alina Vale")), hit(1, "At the pool", 1812, "a2", listOf("Mira Storm"))))
    }

    @Test fun onlyDoubtfulCoversAreRead() {
        val l = listOf(hit(0, "Sunset story", 1811, "a"), hit(1, "Alina at the pool", 1812, "b"), hit(0, "Alone", 3000, "c"), hit(1, "Sunset story", 1811, "d"))
        assertEquals(setOf("https://t/a", "https://t/b"), HitRules.doubtful(l).toSet())
    }

    @Test fun hashOfAPicture() {
        val grad = IntArray(72) { (it % 9) * ((it / 9) % 3 + 1) * 7 % 50 }
        val h = PicHash.of(grad)
        assertEquals("brighter all over is the same picture", h, PicHash.of(IntArray(72) { grad[it] + 40 }))
        assertEquals("a flat picture says nothing", 0L, PicHash.of(IntArray(72) { 80 }))
        assertEquals(1, PicHash.distance(0b1010, 0b1011))
    }

    // ── one taste ──

    @Test fun thePhonesTasteCounts() {
        fun taste(ok: Boolean) = Taste.of(LibrarySnapshot(taste = TasteSummary(likes = listOf(TasteItem("#Massage", 80), TasteItem("استوديو Velvet Films", 60)), dislikes = listOf(TasteItem("#Wrestling", -70)), sufficient = ok)), SiteMarks.State())
        fun of(t: Taste, s: String) = t.of(SiteHit(sites[0], s, s, durSec = 1800), emptyList()).first
        val t = taste(true)
        assertTrue(of(t, "Oil massage") > of(t, "Something else")); assertTrue(of(t, "Velvet evening") > of(t, "Something else")); assertTrue(of(t, "Wrestling night") < of(t, "Something else"))
        assertEquals("not enough ratings on the phone", 0.0, of(taste(false), "Oil massage"), 0.0001)
    }
}
