package com.favlib.tv.watch

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

class BrowseTest {
    private val today = LocalDate.of(2026, 12, 18)

    private fun e(
        id: String, date: String = "", dur: Int = 0, q: Int = 0, who: List<String> = emptyList(), studio: String = "",
        tags: List<String> = emptyList(), r: Double = 0.0, seen: Boolean = false, cached: Boolean = false,
        src: Set<BrowseSrc> = setOf(BrowseSrc.LIBRARY), match: Double = 0.0,
    ) = BrowseEntry(id = id, title = "T $id", date = date, durSec = dur * 60, quality = q, performerIds = who, studio = studio,
        tags = tags, rating = r, seen = seen, cached = cached, sources = src, match = match)

    private val all = listOf(
        e("a", "2026-12-15", 25, 2160, listOf("ava"), "Blacked", listOf("Romance"), 5.0, cached = true, src = setOf(BrowseSrc.ADDON, BrowseSrc.RD), match = 0.2),
        e("b", "2026-11-30", 45, 1080, listOf("ava", "bea"), "Vixen", r = 3.0, src = setOf(BrowseSrc.ADDON), match = 0.9),
        e("c", "2025-06-01", 70, 720, listOf("bea"), "blacked", listOf("romance"), seen = true, src = setOf(BrowseSrc.SITE), match = 0.5),
        e("d", "", 0, 0, listOf("cora")),
    )

    private fun ids(f: BrowseFilter) = Browse.apply(all, f, today).map { it.id }

    @Test fun defaultIsNewestFirstUndatedLast() = assertEquals(listOf("a", "b", "c", "d"), ids(BrowseFilter()))

    @Test fun sourceFilters() {
        assertEquals(listOf("a"), ids(BrowseFilter(source = "rd")))
        assertEquals(listOf("a", "b"), ids(BrowseFilter(source = "addons")))
        assertEquals(listOf("c"), ids(BrowseFilter(source = "sites")))
    }

    @Test fun qualityIsAMinimumAndUnknownFails() {
        assertEquals(listOf("a", "b"), ids(BrowseFilter(quality = 1080)))
        assertEquals(listOf("a"), ids(BrowseFilter(quality = 2160)))
    }

    @Test fun durationAndDateRanges() {
        assertEquals(listOf("a"), ids(BrowseFilter(dur = "mid")))
        assertEquals(listOf("c"), ids(BrowseFilter(dur = "xl")))
        assertEquals(listOf("a"), ids(BrowseFilter(date = "week")))
        assertEquals(listOf("a", "b"), ids(BrowseFilter(date = "month")))
        assertEquals(listOf("a", "b"), ids(BrowseFilter(date = "year")))
        assertEquals(listOf("c"), ids(BrowseFilter(date = "older")))
    }

    @Test fun performersAnyOrAll() {
        assertEquals(listOf("a", "b", "c"), ids(BrowseFilter(performers = listOf("ava", "bea"))))
        assertEquals(listOf("b"), ids(BrowseFilter(performers = listOf("ava", "bea"), allPerformers = true)))
    }

    @Test fun studioAndTagsIgnoreCase() {
        assertEquals(listOf("a", "c"), ids(BrowseFilter(studio = "BLACKED")))
        assertEquals(listOf("a", "c"), ids(BrowseFilter(tags = listOf("Romance"))))
    }

    @Test fun unseenAndCached() {
        assertEquals(listOf("a", "b", "d"), ids(BrowseFilter(unseen = true)))
        assertEquals(listOf("a"), ids(BrowseFilter(cached = true)))
    }

    @Test fun sorts() {
        assertEquals(listOf("a", "b", "c", "d"), ids(BrowseFilter(sort = "rating")))
        assertEquals(listOf("c", "b", "a", "d"), ids(BrowseFilter(sort = "length")))
        assertEquals(listOf("b", "c", "a", "d"), ids(BrowseFilter(sort = "match")))
    }

    @Test fun capLimitsTheList() = assertEquals(2, Browse.apply(all, BrowseFilter(), today, cap = 2).size)

    @Test fun mergeCombinesTheSameWork() {
        val lib = e("w:1", "2026-01-01", 30, who = listOf("ava")).copy(workKey = "1", tags = listOf("x"))
        val addon = e("w:1", "", 0, 1080, listOf("bea"), cached = true, src = setOf(BrowseSrc.ADDON)).copy(itemKey = "w:1")
        val m = Browse.merge(listOf(listOf(lib), listOf(addon, e("z"))))
        assertEquals(2, m.size)
        val x = m.first()
        assertEquals("2026-01-01", x.date)
        assertEquals(1080, x.quality)
        assertEquals(listOf("ava", "bea"), x.performerIds)
        assertEquals(setOf(BrowseSrc.LIBRARY, BrowseSrc.ADDON), x.sources)
        assertTrue(x.cached)
        assertEquals("1", x.workKey)
        assertEquals("w:1", x.itemKey)
    }

    @Test fun facetsAndDuos() {
        assertEquals(Facet("Blacked", 2), Browse.studios(all).first())
        assertEquals(Facet("Romance", 2), Browse.tags(all).first())
        val d = Browse.duos(all + e("e", who = listOf("bea", "ava")), allowed = setOf("ava", "bea", "cora"))
        assertEquals(listOf(("ava" to "bea") to 2), d)
        assertTrue(Browse.duos(all, allowed = setOf("ava")).isEmpty())
    }

    @Test fun activeCountIgnoresSort() {
        assertEquals(0, BrowseFilter(sort = "rating").activeCount)
        assertEquals(3, BrowseFilter(quality = 720, unseen = true, performers = listOf("ava")).activeCount)
    }

    @Test fun savedViewsRoundTripAndReplaceByName() {
        val v1 = SavedView("4K جديد", "foryou", BrowseFilter(quality = 2160, sort = "newest"))
        val list = Browse.saveView(Browse.saveView(emptyList(), v1), SavedView("ثنائيات", "duos"))
        val again = Browse.saveView(list, v1.copy(name = " 4k جديد ", filter = BrowseFilter(unseen = true)))
        assertEquals(listOf("4k جديد", "ثنائيات"), again.map { it.name })
        assertEquals(again, Browse.decodeViews(Browse.encodeViews(again)))
        assertEquals(emptyList<SavedView>(), Browse.decodeViews("not json"))
        // an older saved view without new fields still loads
        assertEquals(BrowseFilter(quality = 720), Browse.decodeViews("""[{"name":"x","tab":"foryou","filter":{"quality":720,"future":1}}]""").first().filter)
    }

    @Test fun pickPrefersWorkingLinkThenStrongSite() {
        assertEquals(Browse.Pick.ADDON, Browse.pick(true, 0.9))
        assertEquals(Browse.Pick.SITE, Browse.pick(false, 0.7))
        assertEquals(Browse.Pick.CHOOSE, Browse.pick(false, 0.4))
        assertEquals(Browse.Pick.CHOOSE, Browse.pick(false, null))
    }

    @Test fun autoNameAndDefaults() {
        assertEquals("لك", Browse.autoName(BrowseTab.ForYou, BrowseFilter()))
        assertEquals("ممثلاتي · 4K · ما شفته", Browse.autoName(BrowseTab.Performers, BrowseFilter(quality = 2160, unseen = true)))
        assertEquals("match", Browse.defaultFilter(BrowseTab.ForYou).sort)
        assertEquals("newest", Browse.defaultFilter(BrowseTab.Studios).sort)
        assertEquals(BrowseTab.Duos, BrowseTab.of("duos"))
        assertEquals(BrowseTab.ForYou, BrowseTab.of("nope"))
        val m = mapOf("duos" to BrowseFilter(performers = listOf("a", "b"), allPerformers = true))
        assertEquals(m, Browse.decodeFilters(Browse.encodeFilters(m)))
    }

    @Test fun siteLabelNamesEveryPerformer() {
        assertEquals("Eporner · Ana, Mia", Browse.siteLabel("Eporner", listOf("Ana", "Mia")))
        assertEquals("XNXX · Ana", Browse.siteLabel("XNXX", listOf("Ana", " Ana ", "")))
        assertEquals("موقع", Browse.siteLabel("", emptyList()))
    }
}
