package com.favlib.tv.clips

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipDeadTest {
    private val day = 24L * 60 * 60 * 1000

    @Test
    fun deadClipsExpireAfterThreeDays() {
        val now = 10 * day
        val raw = setOf("${now - day}|a", "${now - 4 * day}|old", "junk", "${now}|")
        assertEquals(setOf("a"), ClipPrefs.liveDead(raw, now))
    }

    @Test
    fun addDeadRestampsAndCaps() {
        val now = 10 * day
        var raw: Set<String> = setOf("${now - day}|a")
        raw = ClipPrefs.addDead(raw, "a", now)
        assertEquals(setOf("$now|a"), raw)
        for (i in 0 until ClipPrefs.MAX_DEAD + 20) raw = ClipPrefs.addDead(raw, "c$i", now + i)
        assertEquals(ClipPrefs.MAX_DEAD, raw.size)
        assertTrue(ClipPrefs.liveDead(raw, now + 400).contains("c${ClipPrefs.MAX_DEAD + 19}"))
    }
}
