package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.sites.HitRules.Claim
import org.junit.Assert.*
import org.junit.Test

class HitRulesTest {
    private fun def(id: String) = Sites.builtin.first { it.id == id }
    private fun hit(title: String, dur: Int = 1800, site: String = "redtube", names: List<String> = emptyList(), weak: List<String> = emptyList(),
                    credited: Boolean = false, page: String = "https://x/$site/${title.hashCode()}/$dur", thumb: String = "", q: Int = 0) =
        SiteHit(def(site), title, page, thumb, dur, names, q = q, weak = weak, credited = credited)
    private val her = HitRules.Her(listOf("Alina Vale", "Alina Valentine"), listOf("Amber Rose", "Alinka"))

    @Test fun onlyRealCreditIsProof() {
        assertEquals(Claim.YES, HitRules.claim(her, hit("Alina Vale - Golden Hour")))
        assertEquals(Claim.YES, HitRules.claim(her, hit("Golden Hour", names = listOf("Alina Valentine"))))
        // a tag, her page's suggestions, a name others use: only maybe
        assertEquals(Claim.CHECK, HitRules.claim(her, hit("Golden Hour", weak = listOf("Alina Vale"))))
        assertEquals(Claim.CHECK, HitRules.claim(her, hit("Golden Hour", credited = true)))
        assertEquals(Claim.CHECK, HitRules.claim(her, hit("Amber Rose at home")))
        assertEquals(Claim.NO, HitRules.claim(her, hit("Alina Lopez at home")))
        assertEquals(Claim.NO, HitRules.claim(her, hit("Alina Vale lookalike gets a massage")))
    }

    @Test fun gamingVideosAndOneWordNames() {
        assertEquals(Claim.NO, HitRules.claim(her, hit("Halloween Minecraft let's play three with Alina Vale")))
        assertFalse(HitRules.offTopic("Let's play doctor with Alina Vale"))
        val one = HitRules.Her(listOf("Alinka"))
        assertEquals(Claim.CHECK, HitRules.claim(one, hit("Alinka at the beach")))
        assertEquals(Claim.YES, HitRules.claim(one, hit("At the beach", names = listOf("Alinka"))))
        assertEquals("let's play", Sites.unescape("let&amp;rsquo;s play"))
        assertEquals("Alina Vale - Golden Hour", HitRules.display("[4K] Alina Vale - Golden Hour (1080p) #hot - Pornhub"))
        assertTrue(HitRules.mix("Alina Vale - POV VR"))
        assertEquals("[4K] A", HitRules.display("[4K] A"))
    }

    @Test fun theVideoPageDecides() {
        val h = hit("Amber Rose at home")
        assertEquals(Claim.YES, HitRules.settle(her, h, SiteFact(cast = listOf("Alina Vale", "John D"))))
        assertEquals(Claim.CHECK, HitRules.settle(her, h, SiteFact(cast = listOf("Amber Rose"))))
        assertEquals(Claim.CHECK, HitRules.settle(her, h, SiteFact()))
        assertEquals(Claim.NO, HitRules.settle(her, h, SiteFact(cast = listOf("Someone Else"))))
    }

    @Test fun castComesFromTheVideoNotTheSuggestions() {
        val html = """<nav><a href="/models/top-girl/">Top Girl</a></nav><h1>Golden Hour</h1>
            <div>Models: <a href="https://x.com/models/alina-vale/"><span>Alina Vale</span></a> <a href="/pornstars/mia-day">Mia Day</a></div>
            <div class="related-videos"><a href="/models/other-woman/">Other Woman</a></div>"""
        assertEquals(listOf("Alina Vale", "Mia Day"), HitRules.cast(html))
        assertEquals(listOf("Alina Vale"), HitRules.cast("""{"@type":"VideoObject","actor":[{"@type":"Person","name":"Alina Vale"}]}<h1>x</h1>"""))
        assertTrue(HitRules.cast("<h1>x</h1><a href=\"/models/all/\">All</a>").isEmpty())
    }

    @Test fun qualityAndLength() {
        assertEquals(720, HitRules.cardQuality("<span class=\"q\">HD</span>"))
        assertEquals(1080, HitRules.cardQuality("<i>1080p</i>"))
        assertEquals(2160, HitRules.cardQuality("<b> 4K </b>"))
        assertEquals(0, HitRules.cardQuality("<b>Some title in hd here</b>"))
        assertEquals(1805, HitRules.pageSeconds("""<meta property="video:duration" content="1805">"""))
        assertEquals(1805, HitRules.pageSeconds("""{"duration":"PT0H30M5S"}"""))
        assertEquals(2089, HitRules.pageSeconds("""var flashvars = { x: 'true', duration: '2089', y: 1 }"""))
        assertEquals(1689, Match.durationIn("<!-- <div class=\"duration\">28m:09s</div> -->"))
        assertEquals(1390, Match.durationIn("<div>HD 23:10</div>"))
        assertTrue(HitRules.full(1200, 0)); assertFalse(HitRules.full(600, 0)); assertFalse(HitRules.full(0, 0))
        assertFalse(HitRules.full(1200, 2400)); assertTrue(HitRules.full(1900, 2400))
    }

    @Test fun duplicatesFoldButPartsAndDifferentVideosStay() {
        fun n(vararg l: SiteHit) = HitRules.groups(l.toList()).size
        assertEquals(1, n(hit("Alina Vale Golden Hour Sunset", 1800), hit("Golden Hour Sunset with Alina Vale HD", 1803, "xozilla")))
        assertEquals(1, n(hit("Golden hour", 1800), hit("ALINA - golden hour [1080p]", 1801)))   // same site, reuploaded
        assertEquals(1, n(hit("A", 1800, thumb = "https://t/1"), hit("B", 1790, "xozilla", thumb = "https://t/1")))
        assertEquals(2, n(hit("Golden Hour part 1", 1800), hit("Golden Hour part 2", 1801)))
        assertEquals(2, n(hit("Golden Hour Sunset", 1800), hit("Golden Hour Sunset", 400, "xozilla")))
        assertEquals(2, n(hit("Rainy morning coffee", 1800), hit("Evening pool party", 1801)))
        assertEquals(2, n(hit("BRAZZERS firefighter pole slide", 930), hit("BRAZZERS housewives plan party", 930, "xozilla")))
        assertEquals(1, n(hit("Garden visit with guest", 2394), hit("Guest", 2394, "xozilla")))
        assertTrue(HitRules.mix("Best of 2025 compilation")); assertFalse(HitRules.mix("Golden Hour"))
        assertEquals(2, n(hit("Golden Hour Sunset", 0), hit("Golden Hour Sunset", 0, "xozilla")))
    }

    @Test fun herNameAloneDoesNotMakeTwoVideosTheSame() {
        val l = listOf("morning coffee", "pool party", "yoga class", "late shift", "road trip", "rainy day", "first date")
            .mapIndexed { i, t -> hit("Alina Vale $t", 1500 + i) }
        assertEquals(7, HitRules.groups(l).size)
    }

    @Test fun libraryWorkIsRecognisedOnlyWithEvidence() {
        val works = HitRules.Works(listOf(Work("a", t = "Golden Hour Sunset Drive", s = "Lumen", du = 30), Work("b", t = "First Time", s = "Lumen", du = 40),
            Work("c", t = "Alina", s = "Lumen", du = 40)), listOf("Alina Vale"))
        assertEquals("a", works.find(hit("Alina Vale - golden hour sunset drive", 0))?.key)
        assertNull(works.find(hit("Alina Vale first time on camera", 900)))
        assertEquals("b", works.find(hit("Lumen - Alina Vale - First Time", 900))?.key)
        assertEquals("b", works.find(hit("Alina Vale first time", 2410))?.key)
        assertNull(works.find(hit("Alina Vale golden hour sunset drive compilation", 9000)))
    }

    @Test fun everyNameIsSearchedAndSharedOnesNeedProof() {
        val p = Performer("p1", "Alina Vale", "Alina V, Amber Rose, =Alinka, Mia, Vale Queen, Solo", stashId = "me")
        val lib = listOf(p, Performer("p2", "Other Star", "Vale Queen"))
        val h = AliasGuard.split(p, lib, setOf("amber rose"))
        assertEquals("Alina Vale", h.firm.first())
        assertTrue("Alinka" in h.firm)
        assertTrue(h.loose.containsAll(listOf("Amber Rose", "Vale Queen", "Solo")))
        assertEquals(listOf("Alina Vale", "Alinka"), AliasGuard.split(p, lib, null).firm)   // nobody to ask: only the page can prove an alias
        assertFalse("Mia" in h.all)   // a three-letter first name alone finds everybody
        val raw = """{"data":{"n0":[{"id":"me","name":"Alina Vale","aliases":["Amber Rose"],"scene_count":90},{"id":"x","name":"Amber Rose","aliases":[],"scene_count":40}],
            "n1":[{"id":"y","name":"Zed","aliases":["Alina V"],"scene_count":1}]}}"""
        assertEquals(setOf("amber rose"), AliasGuard.parse(raw, listOf("Amber Rose", "Alina V"), "me"))
    }

    @Test fun performerPagesAreFound() {
        val own = { h: String -> h.endsWith("site.com") }
        assertEquals("https://site.com/pornstars/{slug}/", SiteFinder.performerPath("<a href=\"https://site.com/pornstars/alina-vale/\">", "Alina Vale", "https://site.com", own))
        assertEquals("https://site.com/en/models/{slug}.html", SiteFinder.performerPath("<a href='/en/models/alina-vale.html'>", "Alina Vale", "https://site.com", own))
        assertNull(SiteFinder.performerPath("<a href=\"https://ads.net/models/alina-vale/\">", "Alina Vale", "https://site.com", own))
        assertNull(SiteFinder.performerPath("<a href=\"/models/alina-valery/\">", "Alina Vale", "https://site.com", own))
    }

    @Test fun newIsWhatTheStudioReleasedLately() {
        val today = java.time.LocalDate.of(2027, 1, 1)
        val works = listOf(Work("n", t = "Blue Garden", d = "2026-12-20", du = 30, who = listOf("p")), Work("o", t = "Old Garden", d = "2019-05-01", du = 30, who = listOf("p")),
            Work("y", t = "Year Only", y = "2026", du = 30, who = listOf("p")), Work("s", t = "Seen Garden", d = "2026-12-22", du = 30, seen = true, who = listOf("p"))).associateBy { it.key }
        val a = hit("Alina Vale one"); val b = hit("Alina Vale two"); val poor = hit("Alina Vale poor", q = 480)
        val new = hit("Alina Vale Blue Garden").copy(work = "n"); val twin = hit("Alina Vale - Blue Garden full").copy(work = "n")
        val old = hit("Alina Vale Old Garden").copy(work = "o"); val year = hit("Alina Vale Year Only").copy(work = "y"); val seen = hit("Alina Vale Seen Garden").copy(work = "s")
        fun step(s: SiteNews.State, l: List<SiteHit>, now: Long) = SiteNews.step(s, "p", l, now, works = works, today = today)
        val day1 = step(SiteNews.State(), listOf(a, poor), 1_000)
        assertEquals(listOf(a.page), day1.items.map { it.hit.page }); assertFalse(day1.items.single().fresh)
        val day2 = step(day1, listOf(a, old, year, seen, new, b), 2_000)
        assertEquals("an old work uploaded today is not new", listOf(new.page), day2.items.filter { it.fresh }.map { it.hit.page })
        assertEquals("2026-12-20", day2.items.first().orig)
        assertTrue("nothing is lost: it is in the other row", day2.items.any { it.hit.page == old.page && !it.fresh })
        assertEquals("once for a work, whatever site has it next", 1, step(day2, listOf(twin, a, old), 3_000).items.count { it.fresh })
        // known before its work was: the library learned of it a day later
        val late = step(step(SiteNews.State(), listOf(new.copy(work = null), a), 1_000), listOf(new, a), 2_000)
        assertEquals(listOf(new.page), late.items.filter { it.fresh }.map { it.hit.page })
    }
    @Test fun picturesSayWhichWorkItIs() {
        val today = java.time.LocalDate.of(2027, 1, 1)
        val a = hit("Alina Vale hot video"); val s = SiteNews.step(SiteNews.State(), "p", listOf(a), 1_000, today = today)
        val n = SiteNews.named(s, a.page, "id1", "Blue Garden", "2026-12-20", a.durSec, null, 2_000, today).items.single()
        assertTrue(n.fresh); assertEquals("Blue Garden", n.hit.title); assertEquals("stash:id1", n.work)
        assertFalse(SiteNews.named(s, a.page, "id1", "Blue Garden", "2018-12-20", a.durSec, null, 2_000, today).items.single().fresh)
        assertFalse("a part of it", SiteNews.named(s, a.page, "id1", "Blue Garden", "2026-12-20", a.durSec * 3, null, 2_000, today).items.single().fresh)
    }
    @Test fun aChangedSiteKeepsItsNameAndGetsItsNewSearch() {
        val d = Sites.builtin.first { it.id == "4tube" }
        val r = UserSite("4tube.com", "4tube", "https://www.4tube.com", "https://www.4tube.com/find/{qd}", "href=\"(/v/[0-9]+)\"", test = SiteTest.SEARCH)
        val x = Sites.fixed(d, r)
        assertEquals("4tube", x.id); assertEquals(r.search, x.search); assertTrue(d.search in x.alt)
        assertEquals(d, Sites.fixed(d, null)); assertEquals(d, Sites.fixed(d, r.copy(test = SiteTest.PAGE)))
        assertTrue(HealthRules.changed(SiteLog(asks = 8))); assertFalse(HealthRules.changed(SiteLog(asks = 9, hits = 3, dead = 6)))
        assertTrue(UserSites.READY.none { SiteFinder.refused(it, "") }); assertEquals(UserSites.READY.size, UserSites.READY.toSet().size)
    }
}
