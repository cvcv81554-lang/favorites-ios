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
        val selected = setOf("nuvid", "archive")
        assertEquals(selected, Sites.selection(selected + "gone", setOf("archive")))
        assertTrue(Sites.selection(emptySet(), emptySet()).isEmpty())
        assertEquals(Sites.all.size, Sites.all.distinctBy { it.id }.size)
    }

    @Test fun publicCatalogsRejectInvalidIdsAndDuplicateRows() {
        val dm = Sites.parseExtra(site("dailymotion"), """{"list":[{"id":"abc","title":"Interview","duration":65},{"id":"abc","title":"Other"},{"id":"../bad","title":"Skip"}]}""").single()
        assertEquals(65, dm.durSec)
        assertEquals("https://www.dailymotion.com/video/abc", dm.page)
        val ia = Sites.parseExtra(site("archive"), """{"response":{"docs":[{"identifier":"demo_01","title":"Interview"}]}}""").single()
        assertEquals("https://archive.org/details/demo_01", ia.page)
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
