package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PictureHashTest {
    private val h = 90
    private fun sheet(change: (Int) -> Int = { it }): PictureHash.Sheet {
        val s = PictureHash.Sheet(h)
        for (i in 0 until PictureHash.FRAMES) s.put(i, IntArray(160 * h) { p ->
            val x = p % 160; val y = p / 160
            val r = (x * (i % 7 + 1) + i * 31) % 256; val g = (y * (i % 5 + 2) + i * 57) % 256; val b = ((x + y) * (i % 3 + 1)) % 256
            change(r) shl 16 or (change(g) shl 8) or change(b)
        })
        return s
    }

    @Test fun sameAsAnIndependentCalculation() {
        // worked out apart from this code (numpy, and Pillow's own bilinear reduction) for the same picture
        val d = PictureHash.distance(PictureHash.of(sheet()), GOLDEN.toULong(16).toLong())
        assertTrue("distance $d", d <= 1)
    }

    @Test fun survivesAnotherCopyOfTheSamePicture() {
        val a = PictureHash.of(sheet())
        val noise = java.util.Random(7)
        val worse = PictureHash.of(sheet { (it + noise.nextInt(17) - 8).coerceIn(0, 255) })
        val darker = PictureHash.of(sheet { it * 8 / 10 })
        assertTrue("noise ${PictureHash.distance(a, worse)}", PictureHash.distance(a, worse) <= 4)
        assertTrue("dark ${PictureHash.distance(a, darker)}", PictureHash.distance(a, darker) <= 4)
        val other = PictureHash.Sheet(h)
        for (i in 0 until 25) other.put(i, IntArray(160 * h) { p -> val v = (p % 160 * p / 160 / (i + 3)) % 256; v shl 16 or (v shl 8) or v })
        assertTrue("another video ${PictureHash.distance(a, PictureHash.of(other))}", PictureHash.distance(a, PictureHash.of(other)) > 14)
    }

    @Test fun emptyPictureHasNone() {
        assertTrue(PictureHash.Sheet(h).flat())
        assertFalse(sheet().flat())
    }

    @Test fun momentsAndSizes() {
        val t = PictureHash.times(1_000_000)
        assertEquals(25, t.size)
        assertEquals(50_000L, t.first())
        assertEquals(914_000L, t.last())
        assertEquals(90, PictureHash.frameHeight(1920, 1080))
        assertEquals(120, PictureHash.frameHeight(640, 480))
        assertEquals(284, PictureHash.frameHeight(720, 1280))
    }

    @Test fun writtenAsStashDbWritesIt() {
        assertEquals("1f", PictureHash.text(31))
        assertEquals(31L, PictureHash.read("000000000000001f"))
        assertEquals(-1L, PictureHash.read("ffffffffffffffff"))
        assertNull(PictureHash.read("xyz")); assertNull(PictureHash.read(""))
    }

    private fun person(id: String, birth: String = "1990-01-01", country: String = "US") = StashScene.Person(id, "Name $id", "", birth, country)
    private fun scene(id: String, hash: Long, sec: Int = 1800, title: String = "Test Scene", people: List<StashScene.Person> = listOf(person("a"))) =
        StashScene(id, title, "2020-05-01", sec, "Studio", people, listOf(StashScene.Print(hash, sec)))
    private fun flip(h: Long, n: Int): Long { var x = h; for (i in 0 until n) x = x xor (1L shl (i * 5)); return x }
    private val print = 0x5a3c96f00f69c3a5L

    @Test fun nearAndAsLongIsSure() {
        assertTrue(PictureMatch.best(print, 1800, listOf(scene("1", flip(print, 3), 1830)))!!.sure)
        assertTrue(PictureMatch.best(print, 1800, listOf(scene("1", flip(print, 7), 1805)))!!.sure)
        assertFalse("8 bits need the same length", PictureMatch.best(print, 1800, listOf(scene("1", flip(print, 7), 1850)))!!.sure)
        assertFalse("a cut version is not proof", PictureMatch.best(print, 900, listOf(scene("1", print, 1800)))!!.sure)
        assertNull(PictureMatch.best(print, 1800, listOf(scene("1", flip(print, 12)))))
        assertNull(PictureMatch.best(print, 1800, emptyList()))
    }

    @Test fun twoCandidatesProveNothing() {
        val l = listOf(scene("1", flip(print, 2)), scene("2", flip(print, 3), people = listOf(person("b"))))
        assertFalse(PictureMatch.best(print, 1800, l)!!.sure)
        assertTrue("the same cast twice is one answer", PictureMatch.best(print, 1800, listOf(l[0], l[1].copy(people = l[0].people)))!!.sure)
    }

    @Test fun adultsOnlyAndHouseRule() {
        assertNull(PictureMatch.best(print, 1800, listOf(scene("1", print, people = listOf(person("a", "2015-01-01"))))))
        assertNull("under 18 on the day of the scene", PictureMatch.best(print, 1800, listOf(scene("1", print, people = listOf(person("a", "2003-01-01"))))))
        assertNull(PictureMatch.best(print, 1800, listOf(scene("1", print, people = listOf(person("a", country = "JP"))))))
        val m = PictureMatch.best(print, 1800, listOf(scene("1", print, people = listOf(person("a"), person("b", "")))))!!
        assertEquals("unknown age is counted, not named", listOf("a"), m.named.map { it.id })
        assertEquals(1, m.unnamed)
    }

    @Test fun answersAreRead() {
        val body = """[{"id":"s1","title":"T","release_date":"2020-01-01","duration":1800,"studio":{"name":"St"},
            "fingerprints":[{"hash":"1f","algorithm":"PHASH","duration":1801},{"hash":"aa","algorithm":"OSHASH","duration":1801}],
            "performers":[{"as":"X","performer":{"id":"p","name":"N","birth_date":"1990-01-01","country":"US"}}]}]"""
        for (raw in listOf("""{"data":{"findScenesBySceneFingerprints":[$body]}}""", """{"data":{"findScenesByFullFingerprints":$body}}""", """{"data":{"queryScenes":{"scenes":$body}}}""")) {
            val s = Recognize.Stash.parse(raw)!!.single()
            assertEquals("s1", s.id); assertEquals(listOf(StashScene.Print(31, 1801)), s.prints); assertEquals("X", s.people.single().credited)
        }
        assertEquals(emptyList<StashScene>(), Recognize.Stash.parse("""{"data":{"findScenesBySceneFingerprints":[[]]}}"""))
        assertNull("an older server", Recognize.Stash.parse("""{"errors":[{"message":"no such field"}],"data":null}"""))
        assertNull(Recognize.Stash.parse("<html>"))
    }

    @Test fun playlists() {
        val master = "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=1920x1080\nhd/a.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=854x480\nsd/a.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=256x144\nxs/a.m3u8\n"
        assertEquals("https://cdn.example/v/sd/a.m3u8", HlsParts.variant(master, "https://cdn.example/v/master.m3u8?t=1"))
        val media = "#EXTM3U\n#EXTINF:10.0,\ns0.ts\n#EXTINF:10.0,\n/x/s1.ts\n#EXTINF:4.5,\nhttps://o.example/s2.ts\n#EXT-X-ENDLIST\n"
        assertNull(HlsParts.variant(media, "https://cdn.example/a.m3u8"))
        val p = HlsParts.read(media, "https://cdn.example/v/a.m3u8")
        assertNotNull(p)
        assertEquals(24.5, p!!.sec, 0.001)
        assertEquals("https://cdn.example/v/s0.ts", p.at(3.0).url)
        assertEquals("https://cdn.example/x/s1.ts", p.at(10.0).url)
        assertEquals("https://o.example/s2.ts", p.at(99.0).url)
        assertNull("live", HlsParts.read(media.replace("#EXT-X-ENDLIST", ""), "https://a/b"))
        assertNull("locked", HlsParts.read("#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n$media", "https://a/b"))
    }

    @Test fun smallCopyIsReadFirst() {
        fun c(q: Int, hls: Boolean = false) = MediaCand("https://a.example/$q.${if (hls) "m3u8" else "mp4"}", q, hls)
        assertEquals(480, Extract.pickSmall(listOf(c(1080), c(480), c(720)))?.quality)
        assertEquals("none known: the usual one", 1080, Extract.pickSmall(listOf(c(1080), c(0, true)))?.quality)
    }

    @Test fun linksFoundAheadAreUsedOnceAndGrowOld() {
        val s = AheadStore<String>(max = 2, ttlMs = 1_000)
        s.put("a", "1", 0); s.put("b", "2", 0); s.put("c", "3", 500)
        assertNull("the oldest goes", s.take("a", 500))
        assertTrue(s.has("b", 999))
        assertNull(s.take("b", 1_000))
        assertEquals("3", s.take("c", 1_000))
        assertNull(s.take("c", 1_000))
    }

    private companion object { const val GOLDEN = "c507031115ff0e7f" }
}
