package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.ui.sites.safeSiteNames
import com.favlib.tv.ui.sites.siteNamesKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SitesReviewTest {
    private fun site(id: String) = Sites.all.single { it.id == id }

    @Test fun xvideosAndXnxxNoResultsIsTheirOwn404Page() {
        assertTrue(site("xvideos").notFoundEmpty && site("xnxx").notFoundEmpty)
        assertFalse(site("pornhat").notFoundEmpty)
        val own = "<html><title>XNXX.COM - No video match</title>" + "x".repeat(4000) + "</html>"
        assertTrue(Sites.isOwnPage(site("xnxx"), own))
        assertFalse(Sites.isOwnPage(site("xnxx"), "<html>404 Not Found nginx</html>"))
        assertFalse(Sites.isOwnPage(site("xvideos"), own))
    }

    @Test fun searchSentHomeOrWalledIsNotAnEmptyResult() {
        assertEquals("redirect", Sites.wall("https://www.youporn.com/search/?query=a+b", "https://www.youporn.com/", "<html></html>"))
        assertNull(Sites.wall("https://www.xvideos.com/?k=a+b", "https://www.xvideos.com/?k=a+b", "<html>nothing</html>"))
        assertNull(Sites.wall("https://www.x.com/search/a/", "https://www.x.com/search/a/", "<html>No videos found</html>"))
        assertEquals("region", Sites.wall("https://www.x.com/search/a/", "https://www.x.com/search/a/", "<p>This site is not available in your country</p>"))
        assertEquals("age wall", Sites.wall("https://www.x.com/s/a", "https://www.x.com/s/a", "<p>Please verify your age to continue</p>"))
        assertEquals("تحويل", Sites.shortWhy(SiteBlocked("redirect")))
        assertEquals("منطقة", Sites.shortWhy(SiteBlocked("region")))
    }

    @Test fun moreSitesAreOptionalAndReadOnlyTheirOwnLinks() {
        val more = listOf("tube8", "pornerbros", "fux", "empflix", "analdin", "xozilla")
        assertTrue(Sites.optional.containsAll(more))
        assertTrue(Sites.basic.intersect(Sites.optional).isEmpty())
        assertTrue(Sites.selection(null, emptySet()).none { it in more })
        val paths = mapOf("tube8" to "/porn-video/123456/", "pornerbros" to "/videos/demo-scene_12345", "fux" to "/video/123/demo-scene",
            "empflix" to "/amateur/Demo-Scene/video12345", "analdin" to "/videos/1234/demo-scene/", "xozilla" to "/videos/1234/demo-scene/")
        for ((id, path) in paths) {
            val html = """<a href="$path" title="Example Artist Demo">x</a><a href="https://ads.example/videos/999/other/">ad</a>"""
            val h = Sites.parseHtml(site(id), html).single()
            assertEquals(site(id).base + path, h.page)
        }
    }

    @Test fun duplicateLibraryNameIsSearchedOnlyWhenEveryEntryIsAnAdult() {
        val a = Performer("a", "Example Artist", "Second Name", birth = "1990-01-01")
        val dupAdult = Performer("b", "Example Artist", "Other Name", birth = "1991-01-01")
        val dupUnknown = Performer("c", "Example Artist")
        assertEquals(listOf("Example Artist", "Second Name"), safeSiteNames(a.name, a.aliases, listOf(a, dupAdult)))
        assertTrue(safeSiteNames(a.name, a.aliases, listOf(a, dupUnknown)).isEmpty())
    }

    @Test fun namesKeyIgnoresRatingsButNotAliases() {
        val p = Performer("a", "Example Artist", "Second Name", birth = "1990-01-01")
        val k = siteNamesKey(listOf(p))
        assertEquals(k, siteNamesKey(listOf(p.copy(rating = 4.5, fav = true))))
        assertNotEquals(k, siteNamesKey(listOf(p.copy(aliases = "Second Name, Third Name"))))
        assertNotEquals(k, siteNamesKey(listOf(p.copy(birth = ""))))
    }
}
