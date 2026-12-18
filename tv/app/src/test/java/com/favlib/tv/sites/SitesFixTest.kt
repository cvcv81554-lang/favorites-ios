package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.net.SocketTimeoutException

/**
 * Embed → video page mapping, KVS (PornHat) search forms and links, and the failure screen's wording.
 * HTML samples are written by hand after the public page formats (no downloaded content).
 */
class SitesFixTest {
    private fun def(id: String) = Sites.all.first { it.id == id }

    // ── embeds (the search APIs hand them out) ──

    @Test fun redtubeEmbedMapsToItsVideoPage() {       // the format yt-dlp's RedTube extractor reads
        assertEquals("https://www.redtube.com/123456", Extract.watchPage("https://embed.redtube.com/?id=123456"))
        assertEquals("https://www.redtube.com/123456", Extract.watchPage("https://embed.redtube.com/?bgcolor=000000&id=123456&autoplay=1"))
        assertEquals("https://www.redtube.com/77", Extract.watchPage("https://www.redtube.com/embed/77"))
        // not a numeric id: left alone
        assertEquals("https://embed.redtube.com/?id=abc", Extract.watchPage("https://embed.redtube.com/?id=abc"))
    }

    @Test fun otherApiEmbedsMap() {
        assertEquals("https://www.pornhub.com/view_video.php?viewkey=ph5f1a2b", Extract.watchPage("https://www.pornhub.com/embed/ph5f1a2b"))
        assertEquals("https://www.pornhub.org/view_video.php?viewkey=abc123", Extract.watchPage("https://www.pornhub.org/embed/abc123"))
        assertEquals("https://www.eporner.com/video-AbC12xY/", Extract.watchPage("https://www.eporner.com/embed/AbC12xY/"))
        assertEquals("https://www.youporn.com/watch/16012345/", Extract.watchPage("https://www.youporn.com/embed/16012345/some-title"))
        assertEquals("https://spankbang.com/abc12/video/", Extract.watchPage("https://spankbang.com/abc12/embed/"))
        // pages that already are the video's page stay as they are
        for (p in listOf("https://www.xvideos.com/video.abc/title", "https://www.pornhat.com/video/golden-hour/",
                "https://www.redtube.com/123456", "https://www.eporner.com/video-AbC12xY/title/")) assertEquals(p, Extract.watchPage(p))
    }

    @Test fun captureTriesTheFullPageForRedtubeFirst() {
        val rt = "https://embed.redtube.com/?id=123456"
        assertEquals(listOf("https://www.redtube.com/123456", rt), Extract.capturePages(rt))
        val ep = "https://www.eporner.com/embed/AbC12xY/"
        assertEquals(listOf(ep, "https://www.eporner.com/video-AbC12xY/"), Extract.capturePages(ep))
        assertEquals(listOf("https://www.xnxx.com/video-abc/x"), Extract.capturePages("https://www.xnxx.com/video-abc/x"))
    }

    @Test fun mediaApiHlsEntriesAreFetchedAsJson() {   // RedTube: "hls" → /media/hls?s=… answers a JSON list (as yt-dlp does)
        val html = """playervars: {"mediaDefinitions":[{"format":"hls","videoUrl":"https:\/\/www.redtube.com\/media\/hls?s=eyJ","quality":"","remote":false},
            {"format":"mp4","videoUrl":"https:\/\/www.redtube.com\/media\/mp4?s=eyJ","quality":"","remote":true}]}"""
        val (direct, remote) = Extract.phEntries(Extract.mediaDefinitions(html)!!)
        assertTrue(direct.isEmpty())
        assertEquals(listOf("https://www.redtube.com/media/hls?s=eyJ", "https://www.redtube.com/media/mp4?s=eyJ"), remote)
        // what the API answers: real links
        val list = """[{"format":"hls","videoUrl":"https://cdn/720/master.m3u8?t=1","quality":"720"},{"format":"mp4","videoUrl":"https://cdn/480.mp4","quality":"480"}]"""
        val more = Extract.phEntries(Sites.json(list) as kotlinx.serialization.json.JsonArray).first
        assertEquals("https://cdn/720/master.m3u8?t=1", Extract.pick(more)?.url)
    }

    @Test fun pageTextAndTitleForTheAgeWall() {
        val html = """<html><head><title>Redtube</title><script>var a = "verify";</script></head>
            <body><h1>Access</h1><p>Your elected officials are requiring us to verify your age before allowing you access.</p></body></html>"""
        assertEquals("Redtube", Extract.pageTitle(html))
        val text = Extract.pageText(html)
        assertFalse(text.contains("var a"))
        assertEquals(CaptureFail.AGE_WALL, Capture.classifyPage(Extract.pageTitle(html), text))
    }

    // ── PornHat (KVS) search ──

    @Test fun pornhatTriesEveryKnownSearchForm() {
        val d = def("pornhat")
        val forms = Sites.searchForms(d, 1, working = null)
        assertEquals("https://www.pornhat.com/search/{qd}/", forms.first())
        assertTrue(forms.any { it.contains("/search/?q={q}") })
        assertTrue(forms.any { it.contains("from_videos") })
        // the form that worked goes first next time
        val w = d.alt[0]
        assertEquals(w, Sites.searchForms(d, 1, working = w).first())
        assertEquals(forms.size, Sites.searchForms(d, 1, working = w).size)
        // page 2 only where the form has pages
        assertTrue(Sites.searchForms(d, 2, working = null).isEmpty())
        assertEquals("https://www.pornhat.com/search/mia-lane/", Sites.fill(d.search, "Mia Lane", 1))
        assertEquals("https://www.pornhat.com/search/?q=Mia+Lane", Sites.fill(d.alt[0], "Mia Lane", 1))
    }

    @Test fun kvsLinksInEveryLayout() {
        val d = def("pornhat")
        val html = """
            <div class="thumb"><a href="/video/golden-hour-sunset/" title="Golden Hour Sunset"><img data-original="https://cdn.pornhat.com/t/1.jpg"></a><span>12:30</span></div>
            <div class="thumb"><a href="/videos/123456/blue-room/" title="Blue Room"><img src="https://cdn.pornhat.com/t/2.jpg"></a><span>8:05</span></div>
            <div class="thumb"><a href="https://www.pornhat.com/v/late-night-drive/" title="Late Night Drive"></a></div>
            <a href="/videos/most-popular/">Most popular</a>
            <a href="/videos/latest/">Latest</a>
            <a href="https://ads.example.net/video/buy-this-now/" title="An ad's video">ad</a>
            <a href="/categories/blonde-hair/">Blonde</a>"""
        val hits = Sites.parseHtml(d, html, "https://www.pornhat.com/search/x/")
        assertEquals(listOf(
            "https://www.pornhat.com/video/golden-hour-sunset/",
            "https://www.pornhat.com/videos/123456/blue-room/",
            "https://www.pornhat.com/v/late-night-drive/",
        ), hits.map { it.page })
        assertEquals("Golden Hour Sunset", hits[0].title)
        assertEquals(750, hits[0].durSec)
        assertEquals("https://cdn.pornhat.com/t/2.jpg", hits[1].thumb)
    }

    @Test fun mirrorRedirectsKeepTheSitesLinks() {
        val d = def("pornhat")
        assertFalse(Sites.noteMirror(d, "https://www.pornhat.com/search/x/"))       // its own domain
        assertFalse(Sites.noteMirror(d, "https://blocked.example.sa/"))              // a filter page
        assertFalse(Sites.noteMirror(d, "https://www.othertube.com/search/x/"))     // not the site's brand
        assertTrue(Sites.noteMirror(d, "https://www.pornhat.one/search/x/"))
        assertEquals("pornhat", Sites.byHost("www.pornhat.one")?.id)
        val html = """<a href="/video/golden-hour-sunset/" title="Golden Hour Sunset"></a>
            <a href="https://www.pornhat.one/videos/99/blue-room/" title="Blue Room"></a>"""
        val hits = Sites.parseHtml(d, html, "https://www.pornhat.one/search/x/")
        assertEquals(listOf("https://www.pornhat.one/video/golden-hour-sunset/", "https://www.pornhat.one/videos/99/blue-room/"), hits.map { it.page })
    }

    @Test fun otherSitesStillParseWithAPageUrl() {
        val html = """<div><a href="/abc12/video/golden-hour-sunset" title="Golden Hour Sunset"></a></div>"""
        assertEquals("https://spankbang.com/abc12/video/golden-hour-sunset",
            Sites.parseHtml(def("spankbang"), html, "https://spankbang.com/s/golden/?o=all").single().page)
    }

    // ── why (chips, diag) ──

    @Test fun shortReasons() {
        assertEquals("404", Sites.shortWhy(IOException("HTTP 404")))
        assertEquals("403", Sites.shortWhy(SiteBlocked("HTTP 403")))
        assertEquals("تحقق", Sites.shortWhy(SiteBlocked("challenge")))
        assertEquals("مهلة", Sites.shortWhy(SocketTimeoutException("x")))
        assertEquals("DNS", Sites.shortWhy(java.net.UnknownHostException("x")))
        assertEquals("تعذّر · 404", Sites.stateLabel(SiteResult(SiteState.ERROR, why = "404")))
        assertEquals("تعذّر", Sites.stateLabel(SiteResult(SiteState.ERROR)))
        assertEquals("12", Sites.stateLabel(SiteResult(SiteState.OK, 12, why = "x")))
        assertEquals("رد بخطأ 404", Sites.searchReason(SiteState.ERROR, "404"))
    }

    @Test fun logsNeverCarryQueryStrings() {
        assertEquals("www.pornhat.com/search", Sites.hostPath("https://www.pornhat.com/search/?q=Mia+Lane&from_videos=1"))
        assertEquals("www.redtube.com/123", Sites.hostPath("https://www.redtube.com/123?token=abc#t=1"))
    }

    @Test fun rateGateOncePerWindow() {
        val g = RateGate(10 * 60_000L)
        assertTrue(g.allow("pornhat", 0))
        assertFalse(g.allow("pornhat", 60_000))
        assertTrue(g.allow("redtube", 60_000))
        assertTrue(g.allow("pornhat", 10 * 60_000L + 1))
    }

    // ── the failure screen ──

    @Test fun reasonAndAdviceAreSeparateLines() {
        assertEquals("ما لقيت فيديو في الصفحة", Capture.reason(CaptureFail.NO_VIDEO))
        assertEquals("الموقع محجوب على شبكتك", Capture.reason(CaptureFail.BLOCKED, vpnOn = false))
        assertTrue(Capture.advice(CaptureFail.BLOCKED, vpnOn = false, hasConf = false).contains("من الجوال"))
        assertEquals(Capture.reason(CaptureFail.AGE_WALL) + " — " + Capture.advice(CaptureFail.AGE_WALL), Capture.message(CaptureFail.AGE_WALL))
        assertEquals("RedTube: ما لقيت فيديو في الصفحة", Capture.failTitle("RedTube", CaptureFail.NO_VIDEO))
    }

    @Test fun atMostThreeButtonsWithTheFittingActionFirst() {
        val blocked = Capture.failLayout(CaptureFail.BLOCKED, vpnOn = false, vpnBusy = false, canConnect = true, hasOther = true)
        assertEquals(listOf(FailAction.CONNECT_VPN, FailAction.RETRY), blocked.main)
        assertEquals(listOf(FailAction.OTHER_SITE, FailAction.VPN_SETTINGS, FailAction.OPEN_PAGE, FailAction.BACK), blocked.more)
        val noVideo = Capture.failLayout(CaptureFail.NO_VIDEO, vpnOn = true, vpnBusy = false, canConnect = true, hasOther = true)
        assertEquals(listOf(FailAction.OTHER_SITE, FailAction.RETRY), noVideo.main)
        assertEquals(listOf(FailAction.OPEN_PAGE, FailAction.VPN_SETTINGS, FailAction.BACK), noVideo.more)
        assertEquals(listOf(FailAction.OPEN_PAGE, FailAction.RETRY), Capture.failLayout(CaptureFail.CHALLENGE, false, false, false, false).main)
        // nothing fits better: «جرّب مرة ثانية» is first; the VPN already on: no «شغّل VPN»
        val on = Capture.failLayout(CaptureFail.BLOCKED, vpnOn = true, vpnBusy = false, canConnect = true, hasOther = false)
        assertEquals(listOf(FailAction.RETRY), on.main)
        assertFalse(FailAction.CONNECT_VPN in on.more)
        for (l in listOf(blocked, noVideo, on)) assertTrue(l.main.size <= 2 && l.main.none { it in l.more })
    }

    @Test fun diagWrapsIntoShortLines() {
        val diag = "host=embed.redtube.com · vpn=on · net=none(0)/2.1s · loaded=true · commit=true · err=0 · http=0 · requests=9 · " +
            "candidates=0 · 20s · page=embed.redtube.com · title=Redtube"
        val lines = Capture.diagLines(diag, width = 48)
        assertTrue(lines.size in 2..4)
        assertTrue(lines.all { it.length <= 48 })
        assertEquals(diag.split(" · ").map { it.trim() }, lines.flatMap { it.split("  ") })
        // long parts never get cut, and the line count stays bounded
        val long = (1..30).joinToString(" · ") { "k$it=value$it" }
        assertEquals(3, Capture.diagLines(long, width = 30, maxLines = 3).size)
    }

    @Test fun theFetchedPageExplainsASilentCapture() {
        assertEquals(CaptureFail.AGE_WALL, Capture.verdict(CapSignals(committed = true, requests = 9, probePage = CaptureFail.AGE_WALL)))
        assertEquals(CaptureFail.NO_VIDEO, Capture.verdict(CapSignals(committed = true, requests = 9)))
        // the WebView's own reading wins
        assertEquals(CaptureFail.CHALLENGE, Capture.verdict(CapSignals(committed = true, requests = 9, pageFail = CaptureFail.CHALLENGE,
            probePage = CaptureFail.AGE_WALL)))
    }
}
