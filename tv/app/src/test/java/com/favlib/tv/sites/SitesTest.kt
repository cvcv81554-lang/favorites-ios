package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SitesTest {
    private fun def(id: String) = Sites.all.first { it.id == id }

    @Test fun clockParsesAllForms() {
        assertEquals(754, Match.clock("12:34"))
        assertEquals(3723, Match.clock("1:02:03"))
        assertEquals(90, Match.clock("90"))
        assertEquals(0, Match.clock("abc"))
    }

    @Test fun scorePrefersTitleNamesAndDuration() {
        val q = SiteQuery("Golden Hour Sunset", listOf("Alina Vale"), "Lumen", 1800)
        val good = SiteHit(def("eporner"), "Alina Vale - Golden Hour Sunset (Lumen)", "https://x/1", durSec = 1810)
        val weak = SiteHit(def("eporner"), "Random clip", "https://x/2", durSec = 300)
        assertTrue(Match.score(q, good) > 0.8)
        assertTrue(Match.score(q, weak) < 0.1)
        assertEquals("تطابق قوي", Match.label(Match.score(q, good)))
    }

    @Test fun japaneseIsExcluded() {
        assertTrue(Match.isExcluded("JAV something"))
        assertTrue(Match.isExcluded("タイトル"))
        assertFalse(Match.isExcluded("Golden Hour"))
    }

    @Test fun epornerApiParses() {
        val body = """{"videos":[{"id":"abc123","title":"Golden Hour","url":"https://www.eporner.com/video-abc123/golden-hour/",
            "embed":"https://www.eporner.com/embed/abc123/","length_sec":1805,"default_thumb":{"src":"https://static.eporner.com/t.jpg"}}]}"""
        val hits = Sites.parseEporner(def("eporner"), body)
        assertEquals(1, hits.size)
        assertEquals("https://www.eporner.com/embed/abc123/", hits[0].page)
        assertEquals(1805, hits[0].durSec)
    }

    @Test fun pornhubApiParsesWithPerformers() {
        val body = """{"videos":[{"video_id":"ph5f1","title":"Golden Hour","duration":"30:05","default_thumb":"https://ci.phncdn.com/t.jpg",
            "pornstars":[{"pornstar_name":"Alina Vale"}]}]}"""
        val hits = Sites.parsePornhub(def("pornhub"), body)
        assertEquals("https://www.pornhub.com/embed/ph5f1", hits[0].page)
        assertEquals(1805, hits[0].durSec)
        assertEquals(listOf("Alina Vale"), hits[0].names)
    }

    @Test fun htmlLinksAreFoundWithTitleThumbAndDuration() {
        val html = """<div class="video-item"><a href="/abc12/video/golden-hour-sunset" title="Golden Hour Sunset">
            <img data-src="https://tbi.sb-cd.com/t/abc12.jpg"></a><span class="l">30:05</span></div>
            <div><a href="/abc12/video/golden-hour-sunset">dup</a></div>"""
        val hits = Sites.parseHtml(def("spankbang"), html)
        assertEquals(1, hits.size)
        assertEquals("https://spankbang.com/abc12/video/golden-hour-sunset", hits[0].page)
        assertEquals("Golden Hour Sunset", hits[0].title)
        assertEquals("https://tbi.sb-cd.com/t/abc12.jpg", hits[0].thumb)
        assertEquals(1805, hits[0].durSec)
    }

    @Test fun browseUrlFillsQuery() {
        assertEquals("https://www.porntrex.com/search/golden-hour/", def("porntrex").browseUrl("Golden Hour"))
    }

    @Test fun variantsTryCastTitleThenTitleThenCast() {
        val q = SiteQuery("Golden Hour Sunset [4K] (2024)", listOf("Alina Vale", "Mia Stone"))
        assertEquals(listOf("Alina Vale Golden Hour Sunset", "Golden Hour Sunset", "Alina Vale Mia Stone"), q.variants())
        assertEquals(listOf("Alina Vale"), SiteQuery("", listOf("Alina Vale")).variants())
        assertTrue(SiteQuery("", listOf("Alina Vale")).performerOnly)
    }

    @Test fun durationFormsAreRead() {
        assertEquals(1805, Match.durationIn("<span>30:05</span>"))
        assertEquals(720, Match.durationIn("<span class=\"duration\">12 min</span>"))
        assertEquals(1512, Match.durationIn("<span class=\"meta\">25m 12s</span>"))
        assertEquals(3720, Match.durationIn("<b>1h 2m</b>"))
        assertEquals(38, Match.durationIn("<i>38 sec</i>"))
    }

    @Test fun htmlBlocksDoNotLeakIntoNeighbours() {
        val html = """<div class="thumb-block"><a href="/video.aaa111/first_video"><img data-src="https://img/1.jpg"></a>
            <p class="title"><a href="/video.aaa111/first_video" title="First Video Title">First</a><span class="duration">12 min</span></p></div>
            <div class="thumb-block"><a href="/video.bbb222/second_video"><img data-src="https://img/2.jpg"></a>
            <p class="title"><a href="/video.bbb222/second_video" title="Second Video Title">Second</a></p></div>"""
        val hits = Sites.parseHtml(def("xvideos"), html)
        assertEquals(2, hits.size)
        assertEquals("First Video Title", hits[0].title)
        assertEquals(720, hits[0].durSec)
        assertEquals("Second Video Title", hits[1].title)
        assertEquals("https://img/2.jpg", hits[1].thumb)
        assertEquals(0, hits[1].durSec)
    }

    @Test fun xhamsterInitialsParse() {
        val body = """window.initials={"videoThumbProps":[{"id":1,"title":"Golden Hour \u0026 More","duration":1805,"pageURL":"https:\/\/xhamster.com\/videos\/golden-hour-xhAbC12","thumbURL":"https:\/\/thumb\/1.jpg"},
            {"id":2,"title":"Other","duration":300,"pageURL":"https:\/\/xhamster.com\/videos\/other-xhZz99","thumbURL":"https:\/\/thumb\/2.jpg"}]};"""
        val hits = Sites.parseXhamster(def("xhamster"), body)
        assertEquals(2, hits.size)
        assertEquals("Golden Hour & More", hits[0].title)
        assertEquals(1805, hits[0].durSec)
        assertEquals("https://thumb/2.jpg", hits[1].thumb)
    }

    @Test fun epornerKeywordsAreOnlyAHint() {
        val body = """{"videos":[{"id":"a1","title":"Golden Hour","keywords":"Alina Vale, blonde, hd porn","length_sec":60,"default_thumb":{"src":"https://t"}}]}"""
        assertEquals(listOf("Alina Vale", "hd porn"), Sites.parseEporner(def("eporner"), body)[0].weak)
    }

    @Test fun performerOnlyScoresByName() {
        val q = SiteQuery("", listOf("Alina Vale"))
        assertTrue(Match.score(q, SiteHit(def("pornhub"), "Hot evening", "https://x/1", names = listOf("Alina Vale"))) > 0.9)
        assertTrue(Match.score(q, SiteHit(def("pornhub"), "Hot evening", "https://x/2")) < 0.1)
    }

    @Test fun compilationsLoseToTheScene() {
        val q = SiteQuery("Golden Hour", listOf("Alina Vale"))
        val scene = SiteHit(def("eporner"), "Alina Vale Golden Hour", "https://x/1")
        val comp = SiteHit(def("eporner"), "Alina Vale Golden Hour compilation", "https://x/2")
        assertTrue(Match.score(q, scene) > Match.score(q, comp))
    }

    @Test fun rankAlternatesSitesWithinABand() {
        val a = SiteHit(def("eporner"), "a", "https://x/a", score = 0.9)
        val b = SiteHit(def("eporner"), "b", "https://x/b", score = 0.9)
        val c = SiteHit(def("pornhub"), "c", "https://x/c", score = 0.9)
        assertEquals(listOf("eporner", "pornhub", "eporner"), Match.rank(listOf(a, b, c)).map { it.site.id })
    }

    // ── direct links ──

    @Test fun epornerHashIsBase36Blocks() {
        assertEquals("bd4yv1275p7zbd4yv1275p7z", Extract.epornerHash("0123456789abcdef0123456789abcdef"))
        assertEquals(null, Extract.epornerHash("xyz"))
        val html = """EP.video.player.hash = '0123456789abcdef0123456789abcdef'; EP.video.player.vid = 'AbC123xYz';"""
        assertEquals("AbC123xYz" to "0123456789abcdef0123456789abcdef", Extract.epornerParams(html))
        val xhr = """{"available":true,"sources":{"mp4":{"720p HD":{"src":"https://cdn/720.mp4"},"1080p(60fps)":{"src":"https://cdn/1080.mp4"},"2160p":{"src":"https://cdn/4k.mp4"}},"hls":{"auto":{"src":"https://cdn/m.m3u8"}}}}"""
        assertEquals("https://cdn/1080.mp4", Extract.pick(Extract.parseEpornerXhr(xhr))?.url)
    }

    @Test fun pornhubMediaDefinitionsSplitDirectAndRemote() {
        val html = """var flashvars_1 = {"x":1,"mediaDefinitions":[{"format":"hls","videoUrl":"https:\/\/cdn\/720\/master.m3u8?a=1","quality":"720"},
            {"format":"mp4","videoUrl":"https:\/\/www.pornhub.com\/video\/get_media?s=abc","quality":[],"remote":true}],"y":"]"};"""
        val defs = Extract.mediaDefinitions(html)!!
        val (direct, remote) = Extract.phEntries(defs)
        assertEquals(listOf("https://cdn/720/master.m3u8?a=1"), direct.map { it.url })
        assertEquals(720, direct[0].quality)
        assertEquals(listOf("https://www.pornhub.com/video/get_media?s=abc"), remote)
        val list = """[{"format":"mp4","videoUrl":"https://cdn/480.mp4","quality":"480"},{"format":"mp4","videoUrl":"https://cdn/1080.mp4","quality":"1080"}]"""
        val more = Extract.phEntries(Sites.json(list) as kotlinx.serialization.json.JsonArray).first
        assertEquals("https://cdn/1080.mp4", Extract.pick(direct + more)?.url)
    }

    @Test fun xvideosPrefersHlsMaster() {
        val html = """html5player.setVideoUrlLow('https://cdn/low.mp4'); html5player.setVideoUrlHigh('https://cdn/high.mp4');
            html5player.setVideoHLS('https://cdn/hls.m3u8');"""
        assertEquals("https://cdn/hls.m3u8", Extract.pick(Extract.xvideos(html))?.url)
    }

    @Test fun spankbangStreamData() {
        val html = """var stream_data = {'240p': ['https://sb/240.mp4'], '720p': ['https://sb/720.mp4'], '1080p': [], 'm3u8': ['https://sb/m.m3u8']};"""
        val c = Extract.spankbang(html)
        assertEquals(3, c.size)
        assertEquals("https://sb/720.mp4", Extract.pick(c)?.url)
    }

    @Test fun xhamsterSources() {
        val html = """window.initials={"xplayerSettings":{"sources":{"hls":{"h264":{"url":"https:\/\/xh\/master.m3u8"}},"standard":{"h264":[{"label":"480p","quality":"480p","url":"https:\/\/xh\/480.mp4"},{"label":"720p","quality":"720p","url":"https:\/\/xh\/720.mp4"}]}}}};"""
        val c = Extract.xhamster(html)
        assertEquals(3, c.size)
        assertEquals("https://xh/720.mp4", Extract.pick(c)?.url)
    }

    @Test fun kvsPlainAndObfuscatedLinks() {
        val html = """var flashvars = { video_id: '1', license_code: '${'$'}537128317418536', video_url: 'https://www.porntrex.com/get_file/1/0123456789abcdef0123456789abcdef/1000/1/1_480p.mp4/', video_url_text: '480p',
            video_alt_url: 'https://www.porntrex.com/get_file/1/0123456789abcdef0123456789abcdef/1000/1/1_720p.mp4/', video_alt_url_text: '720p' };"""
        val c = Extract.kvs(html)
        assertEquals(2, c.size)
        assertTrue(Extract.pick(c)!!.url.endsWith("_720p.mp4/"))
        val plain = "https://h/get_file/1/0123456789abcdef0123456789abcdef/1/1.mp4/"
        assertEquals(plain, Extract.kvsRealUrl(plain, "${'$'}537128317418536"))
        val real = Extract.kvsRealUrl("function/0/$plain", "${'$'}537128317418536")!!
        val hash = real.split('/')[5]
        assertEquals(32, hash.length)
        assertEquals("0123456789abcdef0123456789abcdef".toList().sorted(), hash.toList().sorted())
        assertEquals(null, Extract.kvsRealUrl("function/0/$plain", "12"))
    }

    @Test fun genericSourcesAndSniffing() {
        val html = """<video><source src="//cdn.x/v_1080.mp4" type="video/mp4" size="1080"><source src="https://cdn.x/v_480.mp4" size="480"></video>"""
        assertEquals("//cdn.x/v_1080.mp4", Extract.pick(Extract.generic(html))?.url)
        assertEquals(null, Extract.sniffed("https://cdn.x/preview/clip.mp4"))
        assertTrue(Extract.sniffed("https://cdn.x/hls/master.m3u8?t=1")!!.hls)
        assertEquals(null, Extract.sniffed("https://cdn.x/app.js"))
    }

    @Test fun performerPageMustReallyBeHers() {
        val url = "https://www.porntrex.com/models/mia-malkova/"
        assertTrue(Sites.isHerPage(url, "<html><head><title>Mia Malkova Porn Videos</title></head>", "Mia Malkova"))
        assertTrue(Sites.isHerPage(url, "<title>Models</title><h1 class=\"t\"><span>Mia</span> <span>Malkova</span></h1>", "Mia Malkova"))
        // redirected to search / home
        assertFalse(Sites.isHerPage("https://www.porntrex.com/search/", "<title>Mia Malkova</title>", "Mia Malkova"))
        // a look-alike page, or no name on it
        assertFalse(Sites.isHerPage(url, "<title>Mia Malkovich videos</title>", "Mia Malkova"))
        assertFalse(Sites.isHerPage(url, "<title>Popular videos</title>", "Mia Malkova"))
        // one-word names are never credited from a page
        assertFalse(Sites.isHerPage("https://x.com/models/jessa/", "<title>Jessa</title>", "Jessa"))
    }

    @Test fun stepsOnlyAskPagesThatExist() {
        assertEquals(listOf(1, 2, 3, 4), Sites.steps(def("eporner")))
        assertEquals(listOf(0, 1), Sites.steps(def("hqporner")))
        assertEquals(listOf(1), Sites.steps(def("xvideos")))
        assertEquals(1, Sites.pages(def("spankbang")))
    }
}
