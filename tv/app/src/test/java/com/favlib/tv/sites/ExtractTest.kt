package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Page samples written by hand from the sites' public page formats (no downloaded content).
 * "confirmed" = the format yt-dlp's extractors read too; "assumed" = inferred, needs a device check.
 */
class ExtractTest {
    @Test fun xnxxHtml5PlayerCalls() {   // confirmed (XVideos/XNXX family)
        val html = """
            <script>
            var html5player = new HTML5Player('html5video', '123');
            html5player.setVideoTitle('Golden Hour');
            html5player.setVideoUrlLow('https://cdn77-vid.xnxx-cdn.com/abc/mp4_sd.mp4?e=1');
            html5player.setVideoUrlHigh('https://cdn77-vid.xnxx-cdn.com/abc/mp4_hd.mp4?e=1');
            html5player.setVideoHLS('https://hls-cdn77.xnxx-cdn.com/abc/hls.m3u8?e=1');
            html5player.setThumbUrl('https://cdn77-pic.xnxx-cdn.com/thumb.jpg');
            </script>"""
        val c = Extract.xvideos(html)
        assertEquals(3, c.size)
        assertEquals("https://hls-cdn77.xnxx-cdn.com/abc/hls.m3u8?e=1", Extract.pick(c)?.url)
        assertTrue(Extract.pick(c)!!.hls)
    }

    @Test fun xvideosOldFlashvars() {      // assumed (old pages)
        val html = """<embed flashvars="id_video=1&flv_url=https%3A%2F%2Fcdn.xvideos-cdn.com%2Fv%2F1.mp4%3Fe%3D2&url_bigthumb=x">"""
        assertEquals("https://cdn.xvideos-cdn.com/v/1.mp4?e=2", Extract.pick(Extract.xvideos(html))?.url)
        assertTrue(Extract.xvideos("<html>nothing</html>").isEmpty())
    }

    @Test fun spankbangSingleQualityPlaylists() {   // confirmed keys + assumed m3u8_<q>
        val html = """var stream_data = {'240p': ['https://sb.cdn/240.mp4'], 'm3u8_720p': ['https://sb.cdn/720/index.m3u8'], 'main': [], 'm3u8': []};"""
        val c = Extract.spankbang(html)
        val hls = c.first { it.hls }
        assertEquals(720, hls.quality)
        assertEquals("https://sb.cdn/720/index.m3u8", Extract.pick(c)?.url)
    }

    @Test fun xhamsterNewerLayoutAndNoAv1() {      // assumed (layout changes often)
        val html = """<script>window.initials={"xplayerSettings":{"sources":{"hls":{"url":"https:\/\/video.xhcdn.com\/key\/master.m3u8"},
            "standard":{"av1":[{"quality":"1080p","url":"https:\/\/video.xhcdn.com\/v.av1.mp4"}]}}}};</script>"""
        val c = Extract.xhamster(html)
        assertTrue(c.none { it.url.contains("av1") })
        assertEquals("https://video.xhcdn.com/key/master.m3u8", Extract.pick(c)?.url)
    }

    @Test fun genericMetaVideoLdJsonAndEscapedSource() {
        val og = """<meta property="og:video:secure_url" content="https://cdn.t.com/v/720p/movie.mp4"><meta property="og:image" content="https://cdn.t.com/p.jpg">"""
        assertEquals("https://cdn.t.com/v/720p/movie.mp4", Extract.pick(Extract.generic(og))?.url)
        val ld = """<script type="application/ld+json">{"@type":"VideoObject","name":"x","contentUrl":"https:\/\/cdn.t.com\/v\/full_1080.mp4","thumbnailUrl":"https:\/\/cdn.t.com\/t.jpg"}</script>"""
        assertEquals("https://cdn.t.com/v/full_1080.mp4", Extract.pick(Extract.generic(ld))?.url)
        val item = """<meta itemprop="contentUrl" content="https://cdn.t.com/v/480.mp4">"""
        assertEquals("https://cdn.t.com/v/480.mp4", Extract.pick(Extract.generic(item))?.url)
        // a player page written by script (HQporner's player host, assumed)
        val js = """document.write("<video><source src=\"//s1.bigcdn.cc/pubs/abc/720.mp4\" title=\"720p\" type=\"video/mp4\"><source src=\"//s1.bigcdn.cc/pubs/abc/360.mp4\" title=\"360p\"></video>");"""
        val g = Extract.pick(Extract.generic(js))!!
        assertEquals("//s1.bigcdn.cc/pubs/abc/720.mp4", g.url)
        assertEquals(720, g.quality)
        val tag = """<video id="p" poster="https://cdn/p.jpg" src="https://cdn.t.com/v/play.m3u8?t=1"></video>"""
        assertTrue(Extract.pick(Extract.generic(tag))!!.hls)
        val jw = """jwplayer("p").setup({sources:[{file:"https://cdn.t.com/hls/master.m3u8",label:"auto"}]});"""
        assertEquals("https://cdn.t.com/hls/master.m3u8", Extract.pick(Extract.generic(jw))?.url)
    }

    @Test fun previewsAreNeverPicked() {
        val html = """<meta property="og:video" content="https://cdn.t.com/videopreview/abc.mp4">"""
        assertNull(Extract.pick(Extract.generic(html)))
    }

    @Test fun pornhubFlashvarsHlsList() {          // confirmed (mediaDefinitions inside flashvars_<id>)
        val html = """var flashvars_123 = {"mediaDefinitions":[
            {"group":1,"height":1080,"width":1920,"defaultQuality":true,"format":"hls","videoUrl":"https:\/\/ev-h.phncdn.com\/hls\/1080P_4000K.mp4\/master.m3u8?v=1","quality":"1080","segmentFormats":{"audio":"ts_aac","video":"mpeg2_ts"}},
            {"group":1,"height":720,"width":1280,"defaultQuality":false,"format":"hls","videoUrl":"https:\/\/ev-h.phncdn.com\/hls\/720P_4000K.mp4\/master.m3u8?v=1","quality":"720"},
            {"defaultQuality":false,"format":"mp4","videoUrl":"https:\/\/www.pornhub.com\/video\/get_media?s=abc","quality":[],"remote":true}],"isVertical":"false"};"""
        val (direct, remote) = Extract.phEntries(Extract.mediaDefinitions(html)!!)
        assertEquals(2, direct.size)
        assertEquals(listOf("https://www.pornhub.com/video/get_media?s=abc"), remote)
        assertEquals(1080, Extract.pick(direct)?.quality)
    }

    @Test fun hqpornerScriptWrittenPlayer() {       // assumed
        val html = """<div id="playerWrapper"></div><script>var u='/blocks/altplayer.php?i=//mydaddy.cc/video/a1b2c3d4/';</script>"""
        assertEquals("https://mydaddy.cc/video/a1b2c3d4/", Extract.playerIframe(html, "https://hqporner.com/hdporn/1-x.html"))
        val iframe = """<iframe width="560" src="//mydaddy.cc/video/zz9/" allowfullscreen></iframe>"""
        assertEquals("https://mydaddy.cc/video/zz9/", Extract.playerIframe(iframe, "https://hqporner.com/hdporn/1-x.html"))
    }
}
