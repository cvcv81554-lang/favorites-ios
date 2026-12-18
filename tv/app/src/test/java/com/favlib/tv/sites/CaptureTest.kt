package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CaptureTest {
    private fun def(id: String) = Sites.all.first { it.id == id }

    @Test fun kindsAndNonMedia() {
        assertEquals(CapKind.HLS, Capture.kindOf("https://cdn.x.com/hls/abc/master.m3u8?t=1"))
        assertEquals(CapKind.DASH, Capture.kindOf("https://cdn.x.com/v/manifest.mpd"))
        assertEquals(CapKind.FILE, Capture.kindOf("https://cdn.x.com/v/720p.mp4?e=1"))
        assertEquals(CapKind.FILE, Capture.kindOf("https://x.com/get_file/1/abc/123/123.mp4/"))
        assertEquals(CapKind.FILE, Capture.kindOf("https://cdn.x.com/stream/abc", range = true))
        assertNull(Capture.kindOf("https://cdn.x.com/hls/seg-1.ts"))
        assertNull(Capture.kindOf("https://cdn.x.com/app.js", range = true))
        assertNull(Capture.kindOf("https://cdn.x.com/page"))
    }

    @Test fun adsAndPreviewsAreDropped() {
        assertNull(Capture.candidate("https://ads.exoclick.com/v/clip.mp4", CapSrc.NET))
        assertNull(Capture.candidate("https://cdn.x.com/videopreview/abc.mp4", CapSrc.NET))
        assertNull(Capture.candidate("https://cdn.x.com/thumbs/abc.mp4", CapSrc.NET))
        assertNotNull(Capture.candidate("https://cdn.x.com/videos/abc_1080p.mp4", CapSrc.NET))
    }

    @Test fun heights() {
        assertEquals(720, Capture.height("https://c/abc/720p.mp4"))
        assertEquals(1080, Capture.height("https://c/abc_1080.mp4"))
        assertEquals(480, Capture.height("https://c/480/index.m3u8"))
        assertEquals(1080, Capture.height("https://c/v.mp4", label = "1080p"))
        assertEquals(0, Capture.height("https://c/videos/123456/clip.mp4"))
    }

    @Test fun rankPrefersPlayingFullVideoAndCaps1080() {
        val ad = Capture.candidate("https://cdn.x.com/a/clip.mp4", CapSrc.VIDEO, 1)!!.copy(dur = 15.0)
        val main = Capture.candidate("https://cdn.x.com/v/index.m3u8", CapSrc.NET, 2)!!
        val k4 = Capture.candidate("https://cdn.x.com/v/2160p.mp4", CapSrc.CONFIG, 3)!!
        val hd = Capture.candidate("https://cdn.x.com/v/1080p.mp4", CapSrc.CONFIG, 4)!!
        val r = Capture.rank(listOf(ad, main, k4, hd))
        assertEquals(hd.url, r.first().url)
        assertEquals(ad.url, r.last().url)
        val playing = main.copy(src = CapSrc.VIDEO, dur = 1800.0)
        assertEquals(main.url, Capture.rank(listOf(ad, playing, hd)).first().url)
    }

    @Test fun masterBeforeVariants() {
        val master = Capture.candidate("https://cdn.x.com/v/master.m3u8", CapSrc.NET, 1)!!
        val variant = Capture.candidate("https://cdn.x.com/v/chunk.m3u8", CapSrc.NET, 2)!!
        assertEquals(master.url, Capture.rank(listOf(variant, master)).first().url)
    }

    @Test fun readyRules() {
        val hls = Capture.candidate("https://cdn.x.com/v/master.m3u8", CapSrc.NET, 1)!!
        assertFalse(Capture.ready(listOf(hls), 500, 3_000))
        assertTrue(Capture.ready(listOf(hls), Capture.SETTLE_MS, 5_000))
        val unknown = Capture.candidate("https://cdn.x.com/stream/abc", CapSrc.NET, 1, range = true)!!
        assertFalse(Capture.ready(listOf(unknown), 4_000, 5_000))
        assertTrue(Capture.ready(listOf(unknown), 4_000, 9_500))
    }

    @Test fun pageClassification() {
        assertEquals(CaptureFail.CHALLENGE, Capture.classifyPage("Just a moment...", ""))
        assertEquals(CaptureFail.BLOCKED, Capture.classifyPage("", "عذراً، الموقع المطلوب غير متاح"))
        assertNull(Capture.classifyPage("Golden Hour - Video", "Related videos"))
    }

    @Test fun cookiesMergeLaterWins() {
        assertEquals("a=1; b=3; c=4", Capture.mergeCookies("a=1; b=2", null, "b=3; c=4"))
    }

    @Test fun browsePagesAreNotCaptured() {
        assertTrue(Capture.isBrowsePage(def("xvideos").browseUrl("golden hour")))
        assertTrue(Capture.isBrowsePage(def("eporner").browseUrl("golden hour")))
        assertFalse(Capture.isBrowsePage("https://www.eporner.com/embed/abc123/"))
        assertFalse(Capture.isBrowsePage("https://www.xvideos.com/video.abc/golden_hour"))
    }

    @Test fun alternativesSameWorkOtherSitesFirst() {
        val a = SiteHit(def("eporner"), "Golden Hour", "https://e/1", durSec = 1800, score = 0.9)
        val b = SiteHit(def("eporner"), "Golden Hour", "https://e/2", durSec = 1790, score = 0.85)
        val c = SiteHit(def("xvideos"), "Golden Hour", "https://x/1", durSec = 1810, score = 0.8)
        val d = SiteHit(def("xnxx"), "Other", "https://n/1", durSec = 300, score = 0.8)
        val e = SiteHit(def("spankbang"), "Weak", "https://s/1", durSec = 1800, score = 0.2)
        val alt = Capture.alternatives(a, listOf(a, b, c, d, e))
        assertEquals(listOf("https://x/1", "https://e/2"), alt.map { it.page })
    }

    // ── why nothing was captured (the owner's «requests=0» case) ──

    @Test fun pageThatNeverArrivedIsBlockedNotNoVideo() {
        // old behaviour: no error callback, zero requests → «ما لقيت فيديو»; now: the network dropped it
        assertEquals(CaptureFail.BLOCKED, Capture.verdict(CapSignals(committed = false, requests = 0)))
        assertEquals(CaptureFail.BLOCKED, Capture.verdict(CapSignals(ssl = true)))
        assertEquals(CaptureFail.BLOCKED, Capture.verdict(CapSignals(committed = true, probe = NetFail.DNS)))
        assertEquals(CaptureFail.NO_VIDEO, Capture.verdict(CapSignals(committed = true, requests = 80)))
        assertEquals(CaptureFail.CHALLENGE, Capture.verdict(CapSignals(committed = true, requests = 2, httpCode = 503)))
        assertEquals(CaptureFail.AGE_WALL, Capture.verdict(CapSignals(committed = true, requests = 40, pageFail = CaptureFail.AGE_WALL)))
        assertEquals(CaptureFail.CHALLENGE, Capture.verdict(CapSignals(committed = true, requests = 1, probe = NetFail.CHALLENGE)))
    }

    @Test fun mainFrameErrorsThatMeanTheNetwork() {
        assertEquals(CaptureFail.BLOCKED, Capture.mainError(-6, "ERR_CONNECTION_RESET"))        // ERROR_CONNECT
        assertEquals(CaptureFail.BLOCKED, Capture.mainError(-2, "ERR_NAME_NOT_RESOLVED"))
        assertEquals(CaptureFail.BLOCKED, Capture.mainError(-1, "ERR_EMPTY_RESPONSE"))          // ERROR_UNKNOWN used to be «no video»
        assertEquals(CaptureFail.BLOCKED, Capture.mainError(-1, "net::ERR_HTTP2_PROTOCOL_ERROR"))
        assertEquals(CaptureFail.NO_VIDEO, Capture.mainError(-10, "ERR_UNKNOWN_URL_SCHEME"))
        assertEquals(CaptureFail.BLOCKED, Capture.verdict(CapSignals(mainErr = -1, mainErrDesc = "ERR_CONNECTION_CLOSED", committed = true)))
    }

    @Test fun fetchExceptionsTellTheRoute() {
        assertEquals(NetFail.DNS, Capture.netFail(java.net.UnknownHostException("x")))
        assertEquals(NetFail.CONNECT, Capture.netFail(java.net.ConnectException("refused")))
        assertEquals(NetFail.TLS, Capture.netFail(javax.net.ssl.SSLPeerUnverifiedException("Hostname not verified")))
        assertEquals(NetFail.TIMEOUT, Capture.netFail(java.net.SocketTimeoutException("timeout")))
        assertEquals(NetFail.RESET, Capture.netFail(java.net.SocketException("Connection reset")))
        assertEquals(NetFail.CHALLENGE, Capture.netFail(SiteBlocked("challenge")))
        assertEquals(NetFail.HTTP_BLOCK, Capture.netFail(SiteBlocked("HTTP 403")))
        assertEquals(NetFail.OTHER, Capture.netFail(java.io.IOException("HTTP 404")))
        assertTrue(NetFail.DNS.unreachable && NetFail.TLS.unreachable && NetFail.OFF_SITE.unreachable)
        assertFalse(NetFail.TIMEOUT.unreachable || NetFail.CHALLENGE.unreachable || NetFail.HTTP_BLOCK.unreachable)
    }

    @Test fun ageWallsAndMessages() {
        assertEquals(CaptureFail.AGE_WALL, Capture.classifyPage("Age verification", "To continue, verify your age with a government-issued ID"))
        // the ordinary «I am 18» gate is not a wall
        assertNull(Capture.classifyPage("XNXX", "This website contains adult material. I am 18 or older - Enter"))
        assertTrue(Capture.message(CaptureFail.BLOCKED, vpnOn = false).contains("VPN التطبيق"))
        assertTrue(Capture.message(CaptureFail.BLOCKED, vpnOn = true).contains("سيرفر"))
    }
}
