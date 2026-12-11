package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipMarksTest {
    @Test
    fun largerUpdatedWins() {
        val local = mapOf(
            "a" to ClipMark(like = true, updated = 100),
            "b" to ClipMark(save = true, updated = 300),
            "c" to ClipMark(seen = 5, updated = 50),
        )
        val remote = mapOf(
            "a" to ClipMark(like = false, updated = 200),   // newer unlike wins
            "b" to ClipMark(save = false, updated = 250),   // older: ignored
            "d" to ClipMark(like = true, updated = 10),     // new id: added
        )
        val m = ClipMarks.merge(local, remote)
        assertEquals(ClipMark(like = false, updated = 200), m["a"])
        assertEquals(ClipMark(save = true, updated = 300), m["b"])
        assertEquals(ClipMark(seen = 5, updated = 50), m["c"])
        assertEquals(ClipMark(like = true, updated = 10), m["d"])
    }

    @Test
    fun tieKeepsLocal() {
        val local = mapOf("a" to ClipMark(like = true, updated = 100))
        val remote = mapOf("a" to ClipMark(save = true, updated = 100))
        assertEquals(local["a"], ClipMarks.merge(local, remote)["a"])
    }

    @Test
    fun bumpIsAlwaysNewer() {
        val old = ClipMark(like = true, updated = 5_000)
        val b = ClipMarks.bump(old, now = 1_000) { it.copy(save = true) }
        assertTrue(b.like && b.save)
        assertEquals(5_001L, b.updated)
        assertEquals(2_000L, ClipMarks.bump(null, now = 2_000) { it.copy(like = true) }.updated)
    }

    @Test
    fun pruneKeepsLikesAndSaves() {
        val m = HashMap<String, ClipMark>()
        for (i in 0 until 10) m["s$i"] = ClipMark(seen = i.toLong(), updated = i.toLong())
        m["liked"] = ClipMark(like = true, updated = 0)
        m["saved"] = ClipMark(save = true, updated = 0)
        val p = ClipMarks.prune(m, max = 5)
        assertEquals(5, p.size)
        assertTrue("liked" in p && "saved" in p)
        assertTrue("s9" in p && "s8" in p && "s7" in p)
    }

    @Test
    fun sanitizeKeepsHttpsUniqueAndCapped() {
        val clips = (0 until 450).map { Clip(id = "c$it", url = "https://x.example.com/$it.mp4") } +
            Clip(id = "c1", url = "https://dup.example.com/1.mp4")
        val bad = listOf(Clip(id = "h", url = "http://x/y.mp4"), Clip(id = "", url = "https://x/z.mp4"))
        val out = ClipStore.sanitize(bad + clips)
        assertEquals(ClipStore.MAX_CLIPS, out.size)
        assertEquals("c0", out.first().id)
    }
}
