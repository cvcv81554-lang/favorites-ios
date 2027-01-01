package com.favlib.tv.sites

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.DemoWall
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.sync.Alerts
import com.favlib.tv.watch.Browse
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.BrowseFilter
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

/** Tags, channels, rescue, «مثل هذا», «لمحات», follows. FavCore `SitesV3Tests` has the same cases. */
class SitesV3Test {
    private val day = 24 * 3600_000L
    private fun def(id: String) = Sites.builtin.first { it.id == id }
    private fun hit(title: String, dur: Int = 1800, site: String = "redtube", names: List<String> = emptyList(), page: String = "https://x.example/$site/${title.hashCode()}/$dur",
                    thumb: String = "", q: Int = 0, tags: List<String> = emptyList(), clip: String = "", weak: List<String> = emptyList()) =
        SiteHit(def(site), title, page, thumb, dur, names, q = q, tags = tags, clip = clip, weak = weak)
    private val none: (String) -> Long? = { null }

    // ── demo mode asks nobody ──
    @Test fun demoAsksNobody() = kotlinx.coroutines.runBlocking {
        val real = Sites.builtin.map { it.base + "/" } + UserSites.READY.map { "https://$it/" } + listOf("https://cdn.example/a.mp4", "https://stashdb.org/graphql", "https://127.0.0.1.example/")
        for (u in real) { assertFalse(u, DemoWall.allows(u, true)); assertTrue(u, DemoWall.allows(u, false)) }
        for (u in listOf("http://127.0.0.1:8000/demo.mp4", "https://picsum.photos/seed/a/1/1", "https://fastly.picsum.photos/id/1", "file:/a", "about:blank")) assertTrue(u, DemoWall.allows(u, true))
        DemoLaunch.active = true
        try {
            // the clients themselves: the shared one, the sites' and the player's
            for (c in listOf(com.favlib.tv.watch.AddonClient.http, Sites.http, SiteMedia("https://cdn.example/a.mp4", emptyMap()).client())) {
                val e = runCatching { c.newCall(okhttp3.Request.Builder().url("https://cdn.example/a.mp4").build()).execute() }.exceptionOrNull()
                assertEquals("demo: no network", e?.message)
            }
            assertEquals("demo: no network", runCatching { Sites.fetchRaw("https://tube.example/") }.exceptionOrNull()?.message)
            for (d in Sites.builtin) for (h in Sites.searchForTest(d, "Blue Room") + Sites.performerPage(d, "Blue Room") + Sites.channel(d, "https://tube.example/channels/blue-room").first) {
                assertTrue(h.page.startsWith("https://demo.invalid/")); assertTrue((h.stills + h.thumb + h.clip).all { it.isEmpty() || DemoWall.allows(it, true) })
            }
            assertTrue(Sites.searchForTest(def("redtube"), "Blue Room").isNotEmpty())
        } finally { DemoLaunch.active = false }
    }

    // ── tags ──
    @Test fun tagsFromTitleAndSite() {
        assertEquals(setOf("massage", "blonde"), SiteTags.of("Oil massage for a blonde").toSet())
        assertEquals(setOf("bigtits", "outdoor"), SiteTags.of("", listOf("Big Tits", "Outdoors", "HD", "1080p")).toSet())
        // a name is not a word about the video, and a vague word only counts as the site's tag
        assertEquals(emptyList<String>(), SiteTags.of("Ginger Blond at home", names = listOf("Ginger Blond")))
        assertEquals(emptyList<String>(), SiteTags.of("The plot is thick in public opinion"))
        assertEquals(listOf("outdoor"), SiteTags.of("", listOf("public")))
        assertEquals("تدليك", SiteTags.title("massage"))
        assertEquals("nothing to do with age or family is offered", 0, SiteTags.ALL.count { t -> Regex("(?i)teen|young|school|step|mom|sister").containsMatchIn(t.query) })
        assertEquals(SiteTags.ALL.size, SiteTags.ALL.map { it.id }.toSet().size)
    }

    @Test fun tagsOfAPage() {
        val menu = (1..20).joinToString("") { """<a href="/categories/menu-$it/">Menu $it</a>""" }
        val page = """<html><head><title>Garden House Story</title><meta name="keywords" content="free porn, anal, lesbian"></head><body>$menu<h1>Garden House Story</h1>
            <a href="/tags/massage/">massage</a> <a href="/categories/outdoor/"><b>Outdoor</b></a><div class="related-videos"><a href="/tags/anal/">anal</a></div>"""
        assertEquals(listOf("massage", "Outdoor"), SiteTags.read(page))
        assertEquals(listOf("Blonde", "Office", "Story"), SiteTags.read("""<h1>x</h1><script type="application/ld+json">{"keywords":"Blonde,Office,Story"}</script><a href="/tags/anal/">anal</a>"""))
        assertEquals(listOf("office", "blonde"), SiteTags.read("""<meta name="keywords" content="office, blonde"><h1>x</h1>"""))
        assertEquals("a site's general keywords say nothing", emptyList<String>(), SiteTags.read("""<meta name="keywords" content="free porn videos, anal"><h1>x</h1>"""))
        // no <h1>: the title written again in the body is where the video starts
        assertEquals(listOf("massage", "pov"), SiteTags.read("""<title>Blue Room Afternoon with friends</title><body><a href="/tags/anal/">anal</a><div>Blue Room Afternoon with friends</div><a href="/tags/massage/">massage</a><a href="/tags/pov/">pov</a>"""))
    }

    @Test fun tagFilter() {
        fun e(id: String, vararg t: String) = BrowseEntry(id, id, siteTags = t.toList())
        val l = listOf(e("1", "blonde", "massage"), e("2", "blonde"), e("3", "massage", "group"), e("4"))
        fun ids(f: BrowseFilter) = Browse.apply(l, f, LocalDate.of(2026, 12, 23)).map { it.id }.toSet()
        assertEquals(setOf("1"), ids(BrowseFilter(siteTags = listOf("blonde", "massage"))))
        assertEquals(setOf("1", "2", "4"), ids(BrowseFilter(noTags = listOf("group"))))
        assertEquals(setOf("1"), ids(BrowseFilter(siteTags = listOf("massage"), noTags = listOf("group"))))
        assertEquals(1, BrowseFilter(siteTags = listOf("massage"), noTags = listOf("group")).activeCount)
        assertEquals("تدليك، بدون جماعي", Browse.tagLine(BrowseFilter(siteTags = listOf("massage"), noTags = listOf("group"))))
        assertEquals(listOf("blonde" to 2, "massage" to 2, "group" to 1, "office" to 0), SiteTags.counts(l.map { it.siteTags }, listOf("office")).let { c -> c.sortedWith(compareBy({ -it.second }, { it.first })) })
        // views saved before the tags existed still load
        assertEquals(BrowseFilter(quality = 720), Browse.decodeViews("""[{"name":"v","tab":"sites","filter":{"quality":720}}]""").single().filter)
    }

    // ── channels ──
    private val own = { h: String -> Sites.baseDomain(h) == "tube.example" }
    @Test fun channelOfAPage() {
        val html = """<h1>Garden House</h1><a class="user" href="/members/123/">some uploader</a><a href="https://www.tube.example/channels/blue-room/?x=1"><span>Blue Room</span></a>
            <a href="/channels/">Channels</a><a href="https://other.example/channels/ads/">Ads</a><div id="related"><a href="/channels/not-this/">Not this</a></div>"""
        assertEquals(SiteChannel("https://www.tube.example/channels/blue-room", "Blue Room"), Channels.read(html, "https://www.tube.example/video/9/garden/", own))
        assertEquals("Garden House", Channels.read("""<h1>x</h1><a href="/studio/garden-house/"><img></a>""", "https://tube.example/v/1", own)!!.title)
        assertNull(Channels.read("""<h1>x</h1><a href="/video/12/x/">x</a>""", "https://tube.example/v/1", own))
    }
    @Test fun pastedAddresses() {
        assertEquals("https://tube.example/channels/blue-room", Channels.clean("tube.example/channels/blue-room/videos/?page=2", own))
        assertEquals("https://tube.example/channels/blue-room", Channels.clean(" http://tube.example/channels/blue-room/ ", own))
        for (bad in listOf("https://tube.example/", "https://tube.example/video/12/x/", "https://else.example/channels/a", "https://tube.example/channels/all", "https://tube.example/channels/blue/about/", "", "blue room"))
            assertNull(bad, Channels.clean(bad, own))
        assertEquals("redtube", Follows.parse("https://www.redtube.com/channels/blue-room")!!.first.id)
        assertNull(Follows.parse("https://unknown.example/channels/blue-room"))
    }
    @Test fun channelPagesOfApiSitesUseTheApisAddress() {
        val html = """<a href="/video-AbC123/garden-house/" title="Garden house in the sun">x</a> 25:10"""
        assertEquals("https://www.eporner.com/embed/AbC123/", Sites.parsePage(def("eporner"), html, "https://www.eporner.com/profile/x/").single().page)
        assertEquals("https://www.pornhub.com/embed/ph12ab", Sites.embed("https://www.pornhub.com/view_video.php?viewkey=ph12ab"))
        assertEquals("https://embed.redtube.com/?id=123456", Sites.embed("https://www.redtube.com/123456"))
        assertEquals("https://tube.example/video/1/", Sites.embed("https://tube.example/video/1/"))
    }

    // ── the adult rule for strangers ──
    @Test fun strangers() {
        val lib = listOf(Performer("a", "Alina Vale", birth = "1998-01-01"), Performer("m", "Mona Reed", birth = "2015-01-01"), Performer("u", "Nora Quill"))
        val g = SiteGate(lib, LocalDate.of(2026, 12, 23))
        assertEquals(listOf("a"), g.who(hit("Alina Vale in the garden")))
        assertEquals(emptyList<String>(), g.who(hit("Somebody in the garden")))
        assertNull(g.who(hit("Mona Reed in the garden"))); assertNull(g.who(hit("In the garden", names = listOf("Nora Quill"))))
        assertNull("nobody known and a hint of youth", g.who(hit("Teen in the garden"))); assertNull(g.who(hit("In the garden", weak = listOf("18 years old"))))
        assertNotNull(g.who(hit("Alina Vale and her younger days")))
        assertNull(g.who(hit("Alina Vale 17 yo")))
        assertTrue(g.adult("a")); assertFalse(g.adult("u")); assertFalse(g.adult("nobody"))
    }

    // ── rescue ──
    @Test fun goneOnlyAfterTwoDays() {
        val t = 1_000 * day
        val (a, s1) = RescueRules.seen(null, RescueRules.Look.GONE, t)
        assertFalse(s1); assertFalse(RescueRules.due(a, t + 3600_000)); assertTrue(RescueRules.due(a, t + day))
        assertFalse("the same day again", RescueRules.seen(a, RescueRules.Look.GONE, t + 3600_000).second)
        assertTrue(RescueRules.seen(a, RescueRules.Look.GONE, t + day).second)
        assertEquals("open again: forgotten", RescueMark(t + day), RescueRules.seen(a, RescueRules.Look.ALIVE, t + day).first)
        assertFalse("a dead network proves nothing", RescueRules.seen(a, RescueRules.Look.UNKNOWN, t + day).second)
        val (u, _) = RescueRules.seen(a, RescueRules.Look.UNKNOWN, t + day)
        assertFalse("no answer: not asked again the same day", RescueRules.due(u, t + day + 60_000)); assertTrue(RescueRules.due(u, t + 2 * day))
        assertTrue("still gone the next time", RescueRules.seen(u, RescueRules.Look.GONE, t + 2 * day).second)
        assertFalse(RescueRules.due(RescueMark(t), t + 5 * day)); assertTrue(RescueRules.due(RescueMark(t), t + 13 * day))
    }
    @Test fun aFewADayAndTheDoubtfulFirst() {
        val t = 1_000 * day
        assertEquals("b", RescueRules.next(listOf("a", "b", "c"), mapOf("b" to RescueMark(t - day, dead = t - day), "c" to RescueMark(t - 20 * day)), t))
        assertEquals("a", RescueRules.next(listOf("a", "c"), mapOf("c" to RescueMark(t - 20 * day)), t))
        assertNull(RescueRules.next(listOf("a"), (1..RescueRules.PER_DAY).associate { "$it" to RescueMark(t) }, t))
    }
    @Test fun removedPages() {
        val p = "https://tube.example/video/12/garden/"
        assertTrue(RescueRules.removed(p, p, "<title>Video not found</title>"))
        assertTrue(RescueRules.removed(p, p, "<h1>Garden</h1><p>This video has been removed at the request of its owner.</p>"))
        assertTrue("sent to the home page", RescueRules.removed(p, "https://www.tube.example/", "<title>Tube</title>"))
        assertFalse(RescueRules.removed(p, p, "<p>This video is not available in your country</p>"))
        assertFalse(RescueRules.removed(p, p, "<title>Garden house</title><p>25 minutes in the garden</p>"))
        assertFalse(RescueRules.removed(p, p, "<script>var t='This video has been removed'</script><p>Garden</p>"))
    }
    @Test fun onlyASureCopy() {
        val lost = hit("Alina Vale - Golden Hour by the Sea", 1805)
        val her = HitRules.Her(listOf("Alina Vale"))
        fun find(vararg l: SiteHit, pics: (String) -> Long? = none) = RescueRules.replacement(lost, l.toList(), { her.firm(it.title, it.names) }, pics)
        val good = hit("Golden Hour by the sea, Alina Vale", 1803, "xvideos", q = 720)
        val better = hit("Alina Vale Golden Hour Sea", 1806, "xnxx", q = 1080)
        assertEquals(better.page, find(good, better)!!.page)
        assertNull("another length", find(hit("Alina Vale - Golden Hour by the Sea", 1300, "xvideos")))
        assertNull("another woman", find(hit("Golden Hour by the Sea", 1805, "xvideos", names = listOf("Mona Reed"))))
        assertNull("another title", find(hit("Alina Vale - Blue Room", 1805, "xvideos")))
        assertNull("part 2", find(hit("Alina Vale - Golden Hour by the Sea 2", 1805, "xvideos")))
        assertNull("the page itself", find(lost))
    }
    @Test fun theNewCopyKeepsItsPlace() {
        val d = SiteData(saved = mapOf("a" to SavedMark(true, 10, "redtube", "A", who = listOf("p")), "b" to SavedMark(true, 20, "redtube", "B")), seen = mapOf("a" to SiteMark(true, 5)))
        val r = SiteMerge.replace(d, "a", "a2", SavedMark(true, 0, "xvideos", "A"), 100)
        assertEquals(SavedMark(false, 100, "redtube", "A", who = listOf("p")), r.saved["a"])
        assertEquals(SavedMark(true, 10, "xvideos", "A", who = listOf("p"), was = "a"), r.saved["a2"])
        assertEquals(listOf("b", "a2"), SiteMerge.kept(r.saved).map { it.key }); assertTrue(r.seen["a2"]!!.on)
        // both devices replaced it, each by another copy: one card, the same on both
        val both = SiteMerge.merge(r, SiteMerge.replace(d, "a", "a9", SavedMark(true, 0, "xnxx", "A"), 90))
        assertEquals(listOf("b", "a2"), SiteMerge.kept(both.saved).map { it.key })
        assertEquals("already replaced by the other device", null, SiteMerge.replace(both, "a", "a7", SavedMark(), 200).saved["a7"])
    }

    // ── follows ──
    @Test fun followsMergeAndTravel() {
        val a = SiteData(follows = mapOf("redtube|u" to FollowMark(true, 5, "Blue Room", "RedTube")))
        val b = SiteData(follows = mapOf("redtube|u" to FollowMark(false, 6, "Blue Room", "RedTube")))
        assertFalse(SiteMerge.merge(a, b).follows.getValue("redtube|u").on); assertFalse(a.isEmpty)
        assertEquals(setOf("follows:redtube|u"), SiteMerge.changed(SiteData(), a))
        assertEquals(a, SiteMerge.give(a, null, setOf("follows:redtube|u"))); assertTrue(SiteMerge.give(a, null, emptySet()).isEmpty)
        val text = DataJson.json.encodeToString(SiteData.serializer(), SiteData())
        assertFalse("an older phone sees what it always saw", "follows" in text)
        assertEquals(a, DataJson.json.decodeFromString(SiteData.serializer(), """{"follows":{"redtube|u":{"on":true,"ts":5,"title":"Blue Room","site":"RedTube","thumb":""}}}"""))
        assertFalse("was" in DataJson.json.encodeToString(SavedMark.serializer(), SavedMark()))
    }
    @Test fun newVideosOfAChannel() {
        val k = "redtube|https://tube.example/channels/blue"
        val who = { h: SiteHit -> if ("Mona" in h.title) null else emptyList<String>() }
        val s1 = SiteNews.channelStep(SiteNews.State(), k, (1..5).map { hit("Garden $it") }, 1_000, who = who)
        assertEquals("the first look only shows a few", 3, s1.items.size); assertTrue(s1.items.none { it.fresh })
        val sea = com.favlib.tv.data.Work("sea", t = "Sea", d = "2026-12-20"); val old = com.favlib.tv.data.Work("old", t = "Old sea", d = "2016-12-20")
        val s2 = SiteNews.channelStep(s1, k, listOf(hit("Sea"), hit("Old sea"), hit("Lake"), hit("Mona at home"), hit("Short", 120)) + (1..5).map { hit("Garden $it") }, 2_000,
            { h, _ -> listOf(sea, old).firstOrNull { it.t == h.title } }, LocalDate.of(2026, 12, 23), who)
        assertEquals(listOf("Sea"), s2.items.filter { it.fresh }.map { it.hit.title }); assertEquals(k, s2.items.first().from)
        assertTrue("nobody knows its date: in the row, no alert", s2.items.any { it.hit.title == "Lake" }); assertTrue("an old work isn't new", s2.items.none { it.hit.title == "Old sea" })
        val marks = SiteMarks.State(follows = listOf(Follow(k, "redtube", "https://tube.example/channels/blue", "Blue", "", 1)))
        val a = Alerts.of(s2, marks, LibrarySnapshot(), LocalDate.of(2026, 12, 23)).single()
        assertEquals("siteNew", a.kind); assertEquals("", a.pid)
        assertTrue("not followed any more", Alerts.of(s2, SiteMarks.State(), LibrarySnapshot(), LocalDate.of(2026, 12, 23)).isEmpty())
        assertTrue(SiteNews.forget(s2, emptySet()).let { it.items.isEmpty() && it.known.isEmpty() })
    }

    // ── «مثل هذا» ──
    @Test fun alikeFirstAndNeverItself() {
        val h = hit("Alina Vale - Golden Hour massage", 1800, tags = listOf("massage", "romantic"))
        val s = SimilarSeed(h.title, h.page, listOf("a"), listOf("Alina Vale"), listOf("massage", "romantic"), hit = h)
        fun c(x: SiteHit, from: SimilarFrom, vararg who: String) = SimilarRules.Cand(x, who.toList(), from)
        val twin = c(hit("Golden hour massage - Alina Vale", 1801, "xvideos"), SimilarFrom.HERS, "a")
        val hers = c(hit("Alina Vale - Blue Room", 2000, tags = listOf("romantic")), SimilarFrom.HERS, "a")
        val plain = c(hit("Alina Vale - City", 1500), SimilarFrom.HERS, "a")
        val other = c(hit("Quiet massage", 1900, tags = listOf("massage", "romantic")), SimilarFrom.RELATED)
        val far = c(hit("Something else", 1700), SimilarFrom.RELATED)
        val mix = c(hit("Massage compilation", 4000, tags = listOf("massage")), SimilarFrom.SEARCH)
        val r = SimilarRules.rank(s, listOf(far, other, plain, twin, hers, mix, c(h, SimilarFrom.HERS, "a")), pics = none)
        assertEquals(listOf(hers, plain, other, far).map { it.hit.page }, r.map { it.hit.page })
        assertEquals("نفس الممثلة · رومانسي", r[0].why); assertEquals("نفس الممثلة", r[1].why); assertEquals("تدليك · رومانسي", r[2].why); assertEquals("الموقع يقترحه معه", r[3].why)
    }
    @Test fun whatIsAsked() {
        val q = SimilarRules.queries(SimilarSeed("Alina Vale - Golden Garden Party", names = listOf("Alina Vale"), tags = listOf("massage", "blonde"), studio = "Blue Room"))
        assertEquals(listOf("massage blonde", "golden garden party", "Blue Room"), q)
        assertTrue(SimilarRules.queries(SimilarSeed("Alina Vale", names = listOf("Alina Vale"))).isEmpty())
    }

    // ── «لمحات» ──
    @Test fun looksInTurn() {
        fun i(t: String, who: String, q: Int = 1080, dur: Int = 1800, clip: String = "https://x.example/c.mp4") = GlimpseRules.Item(hit(t, dur, q = q, clip = clip), listOf(who))
        val l = listOf(i("One", "a"), i("Two", "a"), i("Three", "b"), i("Short", "c", dur = 300), i("Poor", "c", q = 480), i("Blind", "c", clip = ""), i("Seen", "c"))
        val taste = mapOf("One" to 0.9, "Two" to 0.8, "Three" to 0.1)
        val shown = GlimpseRules.met(emptyList(), l.last().hit).toSet()
        assertEquals(listOf("One", "Three", "Two"), GlimpseRules.order(l, { taste[it.hit.title] ?: 0.0 }, shown).map { it.hit.title })
        assertEquals("not her again right away", "Three", GlimpseRules.order(l, { taste[it.hit.title] ?: 0.0 }, shown, listOf("a")).first().hit.title)
        assertEquals(3, GlimpseRules.met((1..10).toList(), hit("x"), 3).size)
    }

    // ── players that need another request ──
    @Test fun filesOfTwoMorePlayers() {
        val y = Extract.encodings("""<script>var dataEncodings = [{"quality":"360","filename":"\/\/cdn.example\/a-360.mp4?t=1","name":"360p"},{"quality":"720","filename":"\/\/cdn.example\/a-720.mp4","name":"720p"},{"quality":"Auto","filename":"\/\/cdn.example\/a.m3u8","name":"Auto"}];</script>""")
        assertEquals(listOf(360, 720, 0), y.map { it.quality }); assertTrue(y.last().hls); assertEquals("//cdn.example/a-720.mp4", y[1].url)
        assertEquals(listOf("https://cdn.example/k=1/a.mp4"), Extract.generic("""<x data="{&quot;hls&quot;:[0,&quot;https://cdn.example/media=hls/a.mp4&quot;],&quot;mp4&quot;:[1,[[0,&quot;https://cdn.example/k=1/a.mp4&quot;]]]}">""").map { it.url })
        assertEquals(listOf(360, 720), Extract.generic("""o.setAttribute('src', "https:\/\/cdn.example\/a_360p.mp4"); o.setAttribute('src', "https:\/\/cdn.example\/a.mp4");""").map { it.quality })
        val f = Extract.configFiles("""{"files":{"lq":"https:\/\/cdn.example\/a.mp4","hq":"https:\/\/cdn.example\/b.mp4","4k":""}}""")
        assertEquals(listOf(360, 720), f.map { it.quality }); assertTrue(Extract.configFiles("{}").isEmpty())
    }
}
