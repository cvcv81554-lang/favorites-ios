package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.ui.sites.PickTone
import com.favlib.tv.ui.sites.SiteFeed
import com.favlib.tv.ui.sites.pickStatus
import com.favlib.tv.ui.sites.siteNames
import com.favlib.tv.watch.PerformerMatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dec 2026: all her names, more sites, the site picker, 404 = nothing, walls, the loose link reader. Hand-written HTML. */
class SitesNamesTest {
    private fun def(id: String) = Sites.all.first { it.id == id }

    // ── all her names ────────────────────────────────────────────────────────────

    @Test fun siteNamesPutForcedFirstSkipNicknamesAndCap() {
        val n = siteNames("Ana Vale", "Ana, Anna V, Ana Valentine, =Vee, Ana Vale, Anita Vale, Ana Valerie, Anya Valle, Ana Vales")
        assertEquals("Ana Vale", n.first())
        assertEquals("Vee", n[1])                                    // forced «=» one-word alias comes right after her name
        assertFalse(n.contains("Ana"))                               // lone nickname, not forced
        assertEquals(1, n.count { it.equals("Ana Vale", ignoreCase = true) })
        assertEquals(SITE_MAX_NAMES, n.size)                          // capped
        assertEquals(listOf("Ana Vale", "Vee", "Ana Valentine"), siteNames("Ana Vale", "Ana Valentine, =Vee", max = 3))
    }

    @Test fun performerOnlyQuerySearchesEveryName() {
        val q = SiteQuery("", listOf("Ana Vale"), aliases = listOf("Ana Valentine", "=Vee", "ana  vale"))
        assertEquals(listOf("Ana Vale", "Ana Valentine", "Vee"), q.variants())
        // two performers: the pair, no aliases
        assertEquals(listOf("Ana Vale Mia Stone"), SiteQuery("", listOf("Ana Vale", "Mia Stone"), aliases = listOf("X Y")).variants())
        // a work keeps its three forms
        assertEquals(3, SiteQuery("Golden Hour Sunset", listOf("Ana Vale"), aliases = listOf("Ana Valentine")).variants().size)
    }

    @Test fun aliasHitScoresLikeHerName() {
        val q = SiteQuery("", listOf("Ana Vale"), aliases = listOf("Ana Valentine"))
        val underAlias = SiteHit(def("xvideos"), "Ana Valentine poolside", "https://www.xvideos.com/video.abc/x")
        val stranger = SiteHit(def("xvideos"), "Mia Stone poolside", "https://www.xvideos.com/video.abd/y")
        assertEquals(1.0, Match.score(q, underAlias), 0.001)
        assertTrue(Match.score(q, stranger) < 0.1)
    }

    @Test fun hitUnderAliasStaysHers() {
        val her = SiteFeed.herMatcher("Ana Vale", "Ana Valentine, Ana")
        assertTrue(SiteFeed.isHers(her, SiteHit(def("xnxx"), "Ana Valentine by the pool", "https://www.xnxx.com/video-1/x")))
        assertTrue(SiteFeed.isHers(her, SiteHit(def("xnxx"), "Pool day", "https://www.xnxx.com/video-2/x", names = listOf("Ana Valentine"))))
        assertFalse(SiteFeed.isHers(her, SiteHit(def("xnxx"), "Ana gets wet", "https://www.xnxx.com/video-3/x")))   // lone nickname
        // the library matcher (cards) credits her too, under her own id
        val lib = PerformerMatcher(listOf(Performer("p1", "Ana Vale", aliases = "Ana Valentine"), Performer("p2", "Mia Stone")), strictAliases = true)
        assertEquals(listOf("p1"), lib.matchSite("Ana Valentine by the pool", emptyList()))
    }

    // ── catalog, enabled sites ───────────────────────────────────────────────────

    @Test fun catalogIdsUniqueAndNoJapaneseSites() {
        assertEquals(Sites.all.size, Sites.all.map { it.id }.toSet().size)
        assertTrue(Sites.all.none { s -> listOf("jav", "japan", "tokyo").any { s.id.contains(it) || s.base.contains(it) } })
        assertTrue(Sites.all.count { it.defaultOff } >= 8)
        for (s in Sites.all.filter { it.kind == SiteKind.HTML }) {
            Regex(s.link)                                         // every pattern compiles
            if (s.path.isNotEmpty()) Regex(s.path)
        }
    }

    @Test fun newSitesStartOffButOwnerChoicesStay() {
        val old = Sites.all.filterNot { it.defaultOff }.map { it.id }.toSet()
        val fresh = Sites.all.filter { it.defaultOff }.map { it.id }.toSet()
        // fresh install / no choice yet: the old catalog on, the new sites off
        assertEquals(old, Sites.startEnabled(null, null))
        // an owner who turned HQporner off before the update: still off, new ones off
        assertEquals(old - "hqporner", Sites.startEnabled(setOf("hqporner"), null))
        // after he turned Tube8 on (known = whole catalog, off = everything else he left off)
        val known = Sites.all.map { it.id }.toSet()
        assertEquals(old + "tube8", Sites.startEnabled(fresh - "tube8", known))
    }

    @Test fun pickerStatusWords() {
        assertEquals(PickTone.NONE, pickStatus(null).tone)
        assertEquals("يشتغل · آخر بحث لقى 12", pickStatus(SiteResult(SiteState.OK, 12)).text)
        assertEquals("محجوب · 403", pickStatus(SiteResult(SiteState.BLOCKED, why = "403")).text)
        assertEquals(PickTone.WARN, pickStatus(SiteResult(SiteState.TIMEOUT)).tone)
        assertEquals("تعذّر · 404", pickStatus(SiteResult(SiteState.ERROR, why = "404")).text)
    }

    // ── owner's diag: 404 = nothing, walls ───────────────────────────────────────

    @Test fun notFoundPageOfTheSiteIsEmpty() {
        assertTrue(def("xvideos").notFoundEmpty && def("xnxx").notFoundEmpty)
        assertTrue(Sites.isOwnPage(def("xnxx"), "<html><title>XNXX.COM</title>" + "x".repeat(4000) + "No video match</html>"))
        assertFalse(Sites.isOwnPage(def("xnxx"), "<html>404 Not Found nginx</html>"))
    }

    @Test fun searchSentToHomeIsAWall() {
        assertEquals("redirect", Sites.wall("https://www.youporn.com/search/?query=ana+vale", "https://www.youporn.com/", "<html>home</html>"))
        assertNull(Sites.wall("https://www.xvideos.com/?k=ana+vale", "https://www.xvideos.com/?k=ana+vale", "<html>No video</html>"))
        assertEquals("region", Sites.wall("https://xhamster.com/search/ana", "https://xhamster.com/search/ana",
            "<html><h1>This site is not available in your country</h1></html>"))
        assertNull(Sites.wall("https://xhamster.com/search/ana", "https://xhamster.com/search/ana", "<html>No results for ana</html>"))
        assertEquals("تحويل", Sites.shortWhy(SiteBlocked("redirect")))
    }

    // ── parsers ──────────────────────────────────────────────────────────────────

    @Test fun tnaflixLinksWithCapitals() {
        val html = """<div class="thumb"><a class="thumb-chrome" href="/porn-stars/Ana-Vale-Poolside-Fun/video553878">
            <img data-src="https://img.tnaflix.com/a/1.jpg" alt="Ana Vale Poolside Fun"></a><div class="duration">12:34</div></div>
            <div class="thumb"><a href="https://www.tnaflix.com/amateur-porn/bunzHD-Ms.Donk/video358632" title="Second clip here">x</a></div>"""
        val hits = Sites.parseHtml(def("tnaflix"), html)
        assertEquals(2, hits.size)
        assertEquals("https://www.tnaflix.com/porn-stars/Ana-Vale-Poolside-Fun/video553878", hits[0].page)
        assertEquals("Ana Vale Poolside Fun", hits[0].title)
        assertEquals(754, hits[0].durSec)
        assertEquals("Second clip here", hits[1].title)
    }

    @Test fun looseReaderFindsSingleQuotedKvsLinks() {
        // a theme with single quotes the strict pattern can't read
        val html = """<div class='item'><a href='https://www.pornhat.com/video/ana-vale-by-the-pool/' title='Ana Vale by the pool'>
            <img class='thumb' data-original='https://cdn.pornhat.com/1.jpg'></a><span class='duration'>8:05</span></div>
            <div class='item'><a href='/video/second-one-here/'><img alt='Second one here' src='https://cdn.pornhat.com/2.jpg'></a></div>
            <a href='/videos/most-popular/'>Popular</a><a href='https://partner.example/video/ad-video/'>ad</a>"""
        val hits = Sites.parseHtml(def("pornhat"), html, "https://www.pornhat.com/search/ana-vale/")
        assertEquals(listOf("https://www.pornhat.com/video/ana-vale-by-the-pool/", "https://www.pornhat.com/video/second-one-here/"), hits.map { it.page })
        assertEquals("Ana Vale by the pool", hits[0].title)
        assertEquals(485, hits[0].durSec)
    }

    @Test fun newSiteParsers() {
        val yj = Sites.parseHtml(def("youjizz"), """<div class="video-thumb"><a class="frame" href="/videos/ana-vale-pool-2189178.html">
            <img data-original="//cdne-pics.youjizz.com/1.jpg"></a><div class="video-title"><a href="/videos/ana-vale-pool-2189178.html">Ana Vale pool day</a></div><span class="time">10:00</span></div>""")
        assertEquals("https://www.youjizz.com/videos/ana-vale-pool-2189178.html", yj.single().page)
        val pt = Sites.parseHtml(def("porntube"), """<a href="/videos/ana-vale-poolside_7089759" title="Ana Vale poolside"><img data-src="https://cdn.porntube.com/1.jpg"></a>""")
        assertEquals("https://www.porntube.com/videos/ana-vale-poolside_7089759", pt.single().page)
        val dt = Sites.parseHtml(def("drtuber"), """<a href="/video/1740434/ana-vale-golf" class="th"><img alt="Ana Vale golf day" src="https://pic.drtuber.com/1.jpg"></a>""")
        assertEquals("Ana Vale golf day", dt.single().title)
        val t8 = Sites.parseHtml(def("tube8"), """<a href="https://www.tube8.com/porn-video/229795/" title="Ana Vale music video">x</a><a href="/categories/teen/">c</a>""")
        assertEquals("https://www.tube8.com/porn-video/229795/", t8.single().page)
        val kv = Sites.parseHtml(def("analdin"), """<a href="https://www.analdin.com/videos/12345/ana-vale-scene/" title="Ana Vale scene"><img data-original="https://www.analdin.com/1.jpg"></a>""")
        assertEquals(1, kv.size)
    }

    @Test fun newSitesVideoPagesAreNotBrowsePages() {
        for (u in listOf("https://www.youjizz.com/videos/ana-vale-pool-2189178.html", "https://www.porntube.com/videos/a_1",
                "https://www.drtuber.com/video/1/a", "https://www.tube8.com/porn-video/229795/", "https://www.nuvid.com/video/6513023/a"))
            assertFalse(u, com.favlib.tv.sites.Capture.isBrowsePage(u))
        assertTrue(Capture.isBrowsePage(def("drtuber").browseUrl("ana vale")))
        assertEquals("drtuber", Sites.byHost("www.drtuber.com")?.id)
    }

    @Test fun excludedTitlesStayOutOfNewSites() {
        assertTrue(Match.isExcluded("Japanese wife ana"))
        assertTrue(Match.isExcluded("なつみ"))
    }
}
