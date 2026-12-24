package com.favlib.tv.sites

import org.junit.Assert.*
import org.junit.Test

class SiteSelectionTest {
    private fun site(id: String) = Sites.all.single { it.id == id }

    @Test fun preferencesKeepOldExclusionsAndExactSelections() {
        val old = Sites.selection(null, setOf("xvideos"))
        assertFalse("xvideos" in old)
        assertTrue("eporner" in old)
        assertTrue(old.intersect(Sites.optional).isEmpty())
        val selected = setOf("nuvid", "youjizz")
        assertEquals(selected, Sites.selection(selected + setOf("archive", "dailymotion", "goodporn"), setOf("youjizz")))
        assertTrue(Sites.selection(emptySet(), emptySet()).isEmpty())
        assertEquals(Sites.all.size, Sites.all.distinctBy { it.id }.size)
    }

    @Test fun replacementSitesStayOptInAndParseOnlyTheirOwnLinks() {
        assertTrue(Sites.optional.containsAll(setOf("youjizz", "nuvid", "goodporn", "pornhits")))
        assertTrue(Sites.selection(setOf("dailymotion", "archive"), emptySet()).isEmpty())
        for (id in listOf("goodporn", "pornhits")) {
            val d = site(id)
            assertEquals(d.base + "/search/example-artist/", d.browseUrl("example artist"))
            assertEquals(d.base + "/search/?q=example+artist", Sites.fill(d.alt.single(), "example artist", 1))
            val html = """<a href="/videos/345/studio-demo/">Demo</a>
                <a href="/videos/345/studio-demo/">Duplicate</a>
                <a href="https://foreign.example/videos/123/other-demo/">Ad</a>"""
            assertEquals(d.base + "/videos/345/studio-demo/", Sites.parseHtml(d, html).single().page)
        }
    }

    @Test fun publicSearchCards() {
        for ((id, path) in mapOf("youjizz" to "/videos/demo-123.html", "nuvid" to "/video/321/interview",
            "xhamster" to "/videos/interview", "youporn" to "/watch/345/interview/",
            "tnaflix" to "/category/example/video999", "pornhat" to "/videos/123/interview/")) {
            val html = """<a HREF = '$path?ref=demo' title="Example Artist">Link</a>"""
            val h = Sites.parseHtml(site(id), html).single()
            assertEquals(site(id).base + path, h.page)
            assertEquals("Example Artist", h.title)
        }
    }
}
