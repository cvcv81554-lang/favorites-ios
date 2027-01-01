package com.favlib.tv.ui

import com.favlib.tv.sites.HealthRules
import com.favlib.tv.sites.SiteLog
import com.favlib.tv.sites.StoryFrame
import com.favlib.tv.ui.components.FaceRules
import com.favlib.tv.ui.sites.StillRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FaceTest {
    @Test fun theFaceIsInTheMiddleAndLarge() {
        // a small face high on a tall picture
        val c = FaceRules.cut(listOf(0.5, 0.2, 0.12, 0.667))!!
        assertTrue("${c.zoom}", c.zoom > 2.5f)
        // where the middle of the face lands: laid by the bias, then zoomed and moved
        val ph = 1 / 0.667
        val top = (c.biasY + 1) / 2 * (ph - 1)
        val y = (0.2 * ph - top) * c.zoom + c.moveY
        assertEquals(0.48, y, 0.05)
        assertEquals(0.5, 0.5 * c.zoom + c.moveX, 0.01)
        // the picture still covers the frame
        assertTrue(c.moveX <= 0 && c.moveY <= 0 && c.moveX >= 1 - c.zoom && c.moveY >= 1 - c.zoom)
        assertEquals("a large face is not enlarged", 1f, FaceRules.cut(listOf(0.5, 0.4, 0.6, 0.667))!!.zoom)
        assertNull(FaceRules.cut(emptyList())); assertNull(FaceRules.cut(listOf(0.5, 0.5, 0.0, 1.0)))
    }

    @Test fun twelveStillsAlongTheVideo() {
        val l = StillRules.pick((0 until 200).map { StoryFrame(it * 10.0, "u$it") }, 2000)
        assertEquals(12, l.size)
        assertTrue(l.first().from >= 60 && l.last().from <= 1940 && l.zipWithNext().all { (a, b) -> b.from > a.from })
        assertTrue(StillRules.pick(listOf(StoryFrame(0.0, "a")), 100).isEmpty())
    }

    @Test fun aSiteThatRefusesIsStoppedSooner() {
        val h = 3600_000L
        val l = SiteLog(asks = 7, fails = 7, dry = 7, dryAt = 1, why = "403", whyAt = 13 * h, lastAt = 13 * h)
        assertNotNull(HealthRules.useless(l, false, 13 * h + 1))
        assertNull(HealthRules.useless(l.copy(why = "404"), false, 13 * h + 1))
        assertNull(HealthRules.useless(l.copy(dryAt = 10 * h), false, 13 * h + 1))
    }
}
