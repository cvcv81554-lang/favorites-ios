package com.favlib.tv.sites

import com.favlib.tv.data.*
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class SourceRankingTest {
    private val today = LocalDate.parse("2026-01-01")
    private val p = Performer("demo", "Example Artist", birth = "1990-01-01", stashId = "abcde123")
    private fun hit(id: String, title: String = "Example Artist at the beach", duration: Int = 700) =
        SiteHit(Sites.all.first { it.id == id },title,"https://$id.example/video/1",durSec = duration)

    @Test fun sameWorkRanksQualityAndKeepsBackup() {
        val a = hit("eporner")
        val b = hit("redtube",a.title+" 1080p",705)
        val group = SourceChoice.group(listOf(a,b,a)).single()
        assertEquals(b.page,group.page)
        assertEquals(a,group.others.single())
        SitePlay.note(listOf(group))
        assertEquals(a,SitePlay.alternatives(group.page).single())
        SitePlay.select(group,a)
        assertEquals(b,SitePlay.alternatives(a.page).single())
    }
    @Test fun noMergingSequelsShortVersionsOrUncertainCast() {
        val a = hit("eporner")
        val b = hit("redtube")
        for (variant in listOf(b.copy(title=b.title+" 2"), b.copy(durSec=0), b.copy(durSec=180))) {
            assertEquals(2,SourceChoice.group(listOf(a,variant)).size)
        }
        assertEquals(2,SourceChoice.group(listOf(a.copy(names=listOf("A")),b.copy(names=listOf("B")))).size)
        assertEquals(listOf(a), SourceChoice.group(listOf(a,b.copy(title=b.title+" teaser")), true))
        assertFalse(SourceChoice.longForm(a.copy(durSec=599)))
    }
    @Test fun rankUsesStartupReliabilityAndManualPriority() {
        val a = hit("eporner")
        val b = hit("redtube")
        val fast = SiteStats().add(true,1000,1080)
        val slow = SiteStats().add(true,9500,480).add(false,100,0)
        assertEquals(2,slow.attempts)
        assertEquals(9500L,slow.mean)
        assertEquals(b.page,SourceChoice.group(listOf(a,b),metrics=mapOf("redtube" to fast, "eporner" to slow)).single().page)
        assertEquals(b.page,SourceChoice.group(listOf(a,b),preferences=listOf("redtube")).single().page)
    }
    @Test fun newSourcesParseTheirOwnCards() {
        val paths = mapOf("porntube" to "/videos/demo_123", "drtuber" to "/video/555/demo", "sunporno" to "/videos/456",
            "pornflip" to "/AbC123xYz_9/demo-scene", "thumbzilla" to "/video/abc/demo", "pornotube" to "/en/video/321")
        for ((id,path) in paths) {
            assertTrue(id in Sites.optional)
            val site = Sites.all.single { it.id == id }
            assertTrue(site.browseUrl("Example Artist").startsWith(site.base))
            val html = """<a data-video-url="$path" title="Example Artist">test</a><a href="https://elsewhere.invalid$path">ad</a>"""
            assertEquals(site.base+path,Sites.parseHtml(site,html).single().page)
        }
    }
    @Test fun creatorSourcesAreExactAndNoTokensSurvive() {
        assertNull(CreatorCatalog.official("https://onlyfans.com.example.com/name"))
        assertNull(CreatorCatalog.official("https://example.org@onlyfans.com/name"))
        assertNull(CreatorCatalog.official("http://fansly.com/name"))
        assertEquals("https://fansly.com/demo",CreatorCatalog.official("https://fansly.com/demo?ref=discard#extra")?.second)
        assertEquals("https://www.adultempire.com/performer/123/demo", CreatorCatalog.profile(
            """<a href="/performer/123/demo">Example Artist</a>""",p.name))
        assertNull(CreatorCatalog.profile("""<a href="/performer/123/demo">Example Artist Plus</a>""",p.name))
    }
    @Test fun creatorLibraryRequiresTheRightPersonAndKnownAdultCast() {
        val work = Work("abc",t="Test",s="OnlyFans",who=listOf(p.id),d="2020-01-01")
        val lib = LibrarySnapshot(performers=listOf(p),works=listOf(work,work.copy(who=listOf("wrong")),
            work.copy(who=listOf(p.id,"unknown")), work.copy(d="2005-10-01"),work.copy(s="Other")))
        assertEquals("abc", CreatorCatalog.local(p,lib,emptyList(),today).single().work)
        assertTrue(CreatorCatalog.local(p.copy(birth=""),lib,emptyList(),today).isEmpty())
    }
    @Test fun databaseChecksIdentityDateAndOfficialHost() {
        val raw = """{"data":{"findPerformer":{"id":"abcde123","birth_date":"1990-01-01","urls":[{"url":"https://fansly.com/demo"}]},
        "queryScenes":{"scenes":[{"title":"Test","release_date":"2023-01-01","performers":[{"performer":{"id":"abcde123","birth_date":"1990-01-01"}}],
        "urls":[{"url":"https://onlyfans.com/123/demo"},{"url":"https://wrong.example/demo"}]}]}}}"""
        assertEquals(2,CreatorCatalog.parse(p,raw,today).size)
        assertEquals(1,CreatorCatalog.parse(p,raw.replace("2023-01-01","2006-01-01"),today).size)
        assertTrue(CreatorCatalog.parse(p.copy(stashId="wrong"),raw,today).isEmpty())
    }
}
