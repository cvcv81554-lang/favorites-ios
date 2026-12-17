package com.favlib.tv.watch

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Watch coverage: add-on protocol, tolerant title matching, strict performer attribution, debrid files. */
class WatchCoverageTest {
    private fun obj(s: String): JsonObject = Json.parseToJsonElement(s).jsonObject

    @Test
    fun manifestCatalogExtras() {
        val m = AddonManifest.parse(
            obj(
                """{"id":"x","name":"X","types":["movie","Porn"],"resources":["catalog",{"name":"stream","types":["Porn"],"idPrefixes":["px:"]}],
                "catalogs":[
                 {"type":"Porn","id":"new","extra":[{"name":"skip"},{"name":"search"}]},
                 {"type":"Porn","id":"bygenre","extra":[{"name":"genre","options":["A"],"isRequired":true}]},
                 {"type":"movie","id":"find","extra":[{"name":"search","isRequired":true}]},
                 {"type":"movie","id":"old","extraSupported":["search","skip"],"extraRequired":["search"]}
                ]}""",
            ),
        )!!
        assertEquals(listOf(true, false, false, false), m.catalogs.map { it.browsable })
        assertEquals(listOf(true, false, true, true), m.catalogs.map { it.searchUsable })
        assertTrue(m.supports("stream", "Porn", "px:1"))
        assertFalse(m.supports("stream", "movie", "px:1"))
        assertEquals(
            "https://a.b/catalog/Porn/new/search=A%2BB%20%26%20C%2FD&skip=100.json",
            addonCatalogURL("https://a.b", m.catalogs[0], search = "A+B & C/D", skip = 100),
        )
    }

    @Test
    fun metaDefaultTypeLinksCastAndStreamFields() {
        val j = Json.parseToJsonElement("""{"id":"px:9","name":"Hot","links":[{"name":"Eva Elfie","category":"Cast","url":"x"},{"name":"Drama","category":"Genres","url":"y"}]}""")
        val m = AddonMeta.parse(j, "Porn")!!
        assertEquals("Porn", m.type)
        assertEquals(listOf("Eva Elfie"), m.cast)
        assertEquals("movie", AddonMeta.parse(j)!!.type)
        val s = AddonStream.parse(
            Json.parseToJsonElement("""{"name":"RD","infoHash":"ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD","fileIdx":3,"headers":{"Referer":"https://r"},"behaviorHints":{"proxyHeaders":{"request":{"User-Agent":"UA"}}}}"""),
            "a",
        )!!
        assertEquals(3, s.fileIdx)
        assertEquals("https://r", s.headers["Referer"])
        assertEquals("UA", s.headers["User-Agent"])
    }

    @Test
    fun base32MagnetsAndFilePick() {
        val hex = "0123456789abcdef0123456789abcdef01234567"
        assertEquals(hex, base32ToHex("AERUKZ4JVPG66AJDIVTYTK6N54ASGRLH"))
        assertEquals(hex, torrentHash("", "magnet:?xt=urn:btih:AERUKZ4JVPG66AJDIVTYTK6N54ASGRLH&dn=x"))
        val files = listOf(DebridFile(1, "/Pack/a.mp4", 9_000), DebridFile(2, "/Pack/b.mp4", 1_000), DebridFile(3, "/Pack/c.nfo", 10))
        assertEquals(2, pickVideoFile(files, fileIdx = 1)?.id)
        assertEquals(1, pickVideoFile(files)?.id)
        assertEquals(1, pickVideoFile(files, fileIdx = 2)?.id)
        assertEquals(1, pickVideoFile(files, hint = "a.mp4", fileIdx = 1)?.id)
        assertEquals("h#2", rdJobKey("h", 2))
        assertEquals("h", rdJobKey("h", null))
    }

    @Test
    fun foldedAndContextualPerformerMatch() {
        val m = PerformerMatcher(
            listOf(
                Performer(id = "z", name = "Zoë Doll"),
                Performer(id = "j", name = "Jessa"),
                Performer(id = "d", name = "D'Angelo Rae"),
            ),
        )
        assertEquals(listOf("z"), m.match("Zoe Doll - Morning"))
        assertEquals(listOf("d"), m.match("Studio - DAngelo Rae solo"))
        assertEquals(emptyList<String>(), m.match("Jessa Rhodes Pool Day"))
        assertEquals(emptyList<String>(), m.match("Studio.24.01.01.Jessa.Rhodes.XXX.1080p"))
        assertEquals(emptyList<String>(), m.match("Anna Jessa at home"))
        assertEquals(listOf("j"), m.match("Jessa - Pool Day"))
        assertEquals(listOf("j"), m.match("Studio.24.01.01.Jessa.XXX.1080p"))
        assertEquals(listOf("j"), m.match("lovely jessa today"))
        assertEquals(emptyList<String>(), m.match("Jessa - Pool Day", listOf("Jessa Rhodes")))
        assertEquals(listOf("j"), m.match("Pool Day", listOf("Jessa")))
    }

    @Test
    fun tolerantTitleMatching() {
        assertTrue(watchTitlesMatch("Slow Burn", "WowGirls - Slow Burn (2026)", "WowGirls"))
        assertTrue(watchTitlesMatch("Don't Stop Me", "Nikki Hareniks - Dont Stop Me", names = listOf("Nikki Hareniks")))
        assertTrue(watchTitlesMatch("Café Créme", "cafe creme"))
        assertTrue(watchTitlesMatch("Morning & Night", "Morning and Night [1080p]"))
        assertTrue(watchTitlesMatch("Slow Burn - Scene 3", "Slow Burn Scene 3"))
        assertFalse(watchTitlesMatch("Slow Burn - Scene 3", "Slow Burn Scene 2"))
        assertFalse(watchTitlesMatch("Slow Burn", "Slow Burn 2"))
        assertFalse(watchTitlesMatch("Hot", "Hot"))
        assertFalse(watchTitlesMatch("Slow Burn", "Slow Burner"))
        assertFalse(watchTitlesMatch("Burning", "Burning Desire Tonight"))
        assertEquals(4, watchSceneNumber("Big Day Pt.4"))
        assertNull(watchSceneNumber("Scene 4K"))
    }

    @Test
    fun libraryMatchAndTargetAttribution() {
        val works = listOf(
            Work(key = "w1", t = "Don't Stop Me", s = "WowGirls", d = "2026-11-20", who = listOf("a")),
            Work(key = "w2", t = "Big Day - Scene 2", s = "Other", d = "2026-10-01", who = listOf("a")),
        )
        assertEquals("w1", matchLibraryWork("WOWGIRLS - Dont Stop Me", "", listOf("a"), works)?.key)
        assertNull(matchLibraryWork("Big Day - Scene 3", "", listOf("a"), works))
        assertEquals(
            listOf("Slow Burn", "WowGirls Slow Burn", "Nikki Hareniks Slow Burn"),
            watchWorkQueries("Slow Burn", "WowGirls", listOf("Nikki Hareniks")),
        )
        assertEquals(listOf("Jia Lissa", "Jia Lisa"), watchPerformerQueries("Jia Lissa", "Kristina, Jia Lisa"))
        val d = dedupMetas(listOf(AddonMeta("1", name = "A"), AddonMeta("1", name = "A", cast = listOf("X Y")), AddonMeta("1", type = "Porn", name = "A")))
        assertEquals(2, d.size)
        assertEquals(listOf("X Y"), d[0].cast)
    }

    @Test
    fun codecRiskOnlyForMissingDecoders() {
        assertEquals(1, codecRisk("Movie 2160p AV1", hevc = true, av1 = false, dv = false))
        assertEquals(0, codecRisk("Movie 2160p AV1", hevc = true, av1 = true, dv = false))
        assertEquals(1, codecRisk("Movie.2160p.DV.HEVC", hevc = true, av1 = false, dv = false))
        assertEquals(0, codecRisk("Movie.2160p.DV.HDR10.HEVC", hevc = true, av1 = false, dv = false))
        assertEquals(1, codecRisk("x265 1080p", hevc = false, av1 = false, dv = false))
        assertEquals(0, codecRisk("1080p h264", hevc = false, av1 = false, dv = false))
    }
}
