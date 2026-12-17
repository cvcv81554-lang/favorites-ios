package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SitesTest {
    private fun def(id: String) = Sites.all.first { it.id == id }

    @Test fun newsRequiresUniqueAdultAlias() {
        val p = com.favlib.tv.data.Performer(id = "a", name = "Test Alpha", aliases = "Other Name،Test Beta", birth = "1990-02-01")
        val news = listOf(com.favlib.tv.ui.news.NewsItem("Test Beta wins award", "demo", 0L, "sample"))
        fun matches(vararg people: com.favlib.tv.data.Performer) =
            com.favlib.tv.ui.news.NewsRepo.matches(news, people.toList())
        assertEquals("a", matches(p)["demo"]?.single()?.id)
        assertTrue(matches(p, p.copy(id = "b")).isEmpty())
        assertTrue(matches(p.copy(birth = "")).isEmpty())
    }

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
}
