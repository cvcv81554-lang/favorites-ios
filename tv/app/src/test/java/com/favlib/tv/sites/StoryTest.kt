package com.favlib.tv.sites

import org.junit.Assert.*
import org.junit.Test

class StoryTest {
    @Test fun kvsTimeline() {
        val l = Story.kvs("""var flashvars = { timeline_screens_url: 'https://x.com/contents/videos_screenshots/1/2/timelines/t/{time}.jpg', timeline_screens_interval: '10', timeline_screens_count: '30', };""")
        assertEquals(30, l.size)
        assertEquals("https://x.com/contents/videos_screenshots/1/2/timelines/t/3.jpg", Story.at(l, 25.0)?.url)
        assertEquals(30, Story.at(l, 9999.0)?.url?.substringAfterLast('/')?.substringBefore('.')?.toInt())
    }
    @Test fun sheets() {
        val l = Story.ph("""{"thumbs":{"samplingFrequency":9,"type":"normal","cdnType":"cloudflare","urlPattern":"https:\/\/c.com\/a\/(m=x)(mh=y)S{3}.jpg","thumbHeight":"90","thumbWidth":"160"}}""")
        assertEquals(100, l.size)
        val f = Story.at(l, 9.0 * 26 + 1)!!   // sheet 1, second cell
        assertEquals("https://c.com/a/(m=x)(mh=y)S1.jpg", f.url); assertEquals(160, f.x); assertEquals(0, f.y)
    }
    @Test fun webVtt() {
        val l = Story.vtt("WEBVTT\n\n00:00.000 --> 00:10.000\nsheet.jpg#xywh=0,0,160,90\n\n1:00:10.000 --> 1:00:20.000\nsheet.jpg#xywh=160,0,160,90\n", "https://c.com/v/thumbs.vtt?x=1")
        assertEquals(StoryFrame(3610.0, "https://c.com/v/sheet.jpg", 160, 0, 160, 90), l[1])
        assertEquals("https://c.com/v/thumbs.vtt", Story.vttUrl("""tracks:[{file:"https:\/\/c.com\/v\/thumbs.vtt",kind:"thumbnails"}]""", "https://c.com/"))
    }
    @Test fun looks() {
        val d = Sites.builtin.first()
        assertEquals("https://x.com/get_file/1/2_preview.mp4/", Peek.clip("""<a data-preview-custom="https://x.com/get_file/1/2_preview.mp4/" href="/v">"""))
        assertEquals("", Peek.clip("""<img data-video-id="//x.com/1.jpg">"""))
        assertEquals("https://t.com/1/320x180/3.jpg", Peek.stills(SiteHit(d, "a", "b", "https://t.com/1/320x180/7.jpg"))[2])
        assertEquals(8, Peek.stills(SiteHit(d, "a", "b", "https://static.eporner.com/thumbs/static4/1/12/123/1234/9_240.jpg")).size)
    }
}
