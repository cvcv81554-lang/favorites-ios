package com.favlib.tv.sites

import org.junit.Assert.*
import org.junit.Test

class SiteFinderTest {
    @Test fun addresses() {
        assertEquals("example.com", SiteFinder.host(" https://www.Example.com/videos?x=1 "))
        assertEquals("tube.example.xxx", SiteFinder.host("tube.example.xxx"))
        for (bad in listOf("", "hello", "192.168.1.5", "http://localhost/a", "tv.local", "a b.com", "example.co.uk")) assertNull(bad, SiteFinder.host(bad))
        assertEquals(listOf("a.com", "b.org"), SiteFinder.hosts("a.com\nhttps://b.org/x, a.com ؟"))
    }

    @Test fun houseRules() {
        assertTrue(SiteFinder.refused("bestjav.com", ""))
        assertTrue(SiteFinder.refused("example.com", "Leaked videos"))
        assertTrue(SiteFinder.refused("some-torrent.org", ""))
        assertFalse(SiteFinder.refused("example.com", "Free HD videos"))
        for (h in UserSites.READY) { assertEquals(h, SiteFinder.host(h)); assertFalse(h, SiteFinder.refused(h, "")); assertNull(h, Sites.byHost(h)) }
        assertEquals(UserSites.READY.size, UserSites.READY.toSet().size)
    }

    @Test fun searchAddressFromTheForm() {
        val html = """<form action="/login"><input name="user" type="text"></form>
            <form method=get action='/search/'><input type="hidden" name="type" value="videos"><input type="search" name="q"></form>
            <script type="application/ld+json">{"target":"https:\/\/www.tube.test\/find?k={search_term_string}"}</script>"""
        val f = SiteFinder.forms(html, "https://www.tube.test")
        assertEquals(listOf("https://www.tube.test/search/?type=videos&q={q}", "https://www.tube.test/search/{qd}/", "https://www.tube.test/find?k={q}"), f)
        assertTrue(SiteFinder.forms("""<form action="https://ads.test/s"><input name="q"></form>""", "https://www.tube.test").isEmpty())
        assertEquals("https://tube.test/s?q={q}", SiteFinder.openSearchForm(
            """<Url type="text/html" template="https://tube.test/s?q={searchTerms}&amp;p={startPage?}"/>""", "https://tube.test"))
    }

    private fun page(card: (Int) -> String) = "<nav><a href='/categories/ana-lima/'>Ana Lima</a><a href='/models/ana-lima/'><img src=x>Ana Lima 1:00</a></nav>" +
        (1..12).joinToString("") { "<div>" + card(it) + "</div>" }

    private fun read(html: String, words: List<String> = listOf("ana", "lima")): List<SiteHit> {
        val link = SiteFinder.linkPattern(html, words) { it.removePrefix("www.") == "tube.test" } ?: return emptyList()
        return Sites.parseHtml(SiteDef("u.tube.test", "Tube", SiteKind.HTML, "https://tube.test/s/{qd}/", link = link, base = "https://tube.test", domains = listOf("tube.test")), html)
    }

    @Test fun resultLinksOfDifferentLayouts() {
        val a = read(page { """<a href="/video/${1000 + it}/ana-lima-scene-$it/"><img src="//c.test/$it.jpg" alt="Ana Lima scene $it"><b>12:3${it % 10}</b></a>""" })
        assertEquals(12, a.size)
        assertEquals("https://tube.test/video/1001/ana-lima-scene-1/", a.first().page)
        assertEquals(751, a.first().durSec)
        // a WordPress theme: the title alone after the domain, absolute links
        val b = read(page { """<a href="https://www.tube.test/ana-lima-in-the-garden-$it/" title="Ana Lima in the garden $it"><img data-src="/t/$it.jpg"></a>""" })
        assertEquals(12, b.size)
        // ids and .html
        val c = read(page { """<a href="/watch/ab${it}9xk7/ana-lima-part-$it.html"><img src="/$it.jpg"></a>""" })
        assertEquals(12, c.size)
    }

    @Test fun aPageThatIgnoresTheSearchIsNotASearch() {
        assertTrue(read(page { """<a href="/video/$it/some-other-title-$it/"><img src="/$it.jpg"> 10:00</a>""" }).isEmpty())
        assertTrue(read("<a href='/about-us/'>Ana Lima</a>").isEmpty())
    }

    @Test fun onlyAWorkingSiteIsSearched() {
        val s = UserSite("tube.test", "Tube", "https://tube.test", "https://tube.test/s/{q}", """href="(/v/[0-9]+)"""", domains = listOf("tube.test"))
        assertNull(s.def())
        assertEquals("u.tube.test", s.copy(test = SiteTest.SEARCH).def()?.id)
        assertNull(s.copy(test = SiteTest.WORKS, paused = true).def())
        assertEquals(SiteMediaKind.KVS, s.copy(test = SiteTest.WORKS, kvs = true).def()?.media)
    }
}
