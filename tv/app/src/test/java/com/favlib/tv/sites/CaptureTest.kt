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
}
