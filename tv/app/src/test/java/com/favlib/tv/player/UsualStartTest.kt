package com.favlib.tv.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The same cases as FavCore UsualStartTests.swift. */
class UsualStartTest {
    @Test fun learnsAfterFourSimilar() {
        assertNull(UsualRules.place(listOf(60, 62, 58)))
        assertEquals(62, UsualRules.place(listOf(60, 62, 58, 65)))
        assertEquals(62, UsualRules.place(listOf(0, 60, 62, 58, 65, 0)))
        assertNull(UsualRules.place(listOf(10, 60, 120, 200)))
        assertNull(UsualRules.place(listOf(60, 62, 58, 65, 0, 0, 0)))
    }

    @Test fun studioBeforeSiteAndShortVideos() {
        var m = emptyMap<String, List<Int>>()
        repeat(4) { m = UsualRules.note(UsualRules.note(m, listOf("s:a"), 40), listOf("t:b"), 90) }
        assertEquals(90, UsualRules.start(m, listOf("t:b", "s:a"), 1800.0))
        assertEquals(40, UsualRules.start(m, listOf("t:none", "s:a"), 1800.0))
        assertNull(UsualRules.start(m, listOf("s:a"), 300.0))
        assertEquals(UsualRules.studio("Blue Room"), UsualRules.studio("blue room"))
        assertNull(UsualRules.studio(" "))
    }

    private fun run(w: StartWatch, vararg parts: Pair<Double, Int>): Int? {
        for ((from, n) in parts) for (i in 1..n) w.tick(from + i)?.let { return it }
        return null
    }

    @Test fun watchFindsWhereHeSettles() {
        assertEquals(0, run(StartWatch(0.0, false), 0.0 to 25))
        assertEquals(75, run(StartWatch(0.0, false), 0.0 to 5, 40.0 to 3, 74.0 to 25))
        assertNull(run(StartWatch(75.0, true), 75.0 to 60))
        assertEquals(0, run(StartWatch(75.0, true), 75.0 to 4, 0.0 to 25))
        assertEquals(0, run(StartWatch(0.0, false), 0.0 to 3, 1500.0 to 25))
        assertNull(run(StartWatch(0.0, false), 0.0 to 10))
    }
}
