package com.favlib.tv.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlayComfortTest {
    private fun mode(id: Int, hz: Float, w: Int = 1920, h: Int = 1080) = ScreenMode(id, w, h, hz)
    private val now = mode(1, 60f)

    @Test fun ratesAreReadAsTheRealOnes() {
        assertEquals(23.976f, RateRules.real(23.98f), 0f)
        assertEquals(24f, RateRules.real(24.0f), 0f)
        assertEquals(29.97f, RateRules.real(29.96f), 0f)
        assertEquals(0f, RateRules.real(17.3f), 0f)
        assertEquals(0f, RateRules.real(-1f), 0f)
    }

    @Test fun framesAreMeasured() {
        val film = List(96) { (it * 1_000_000.0 / 23.976).toLong() }
        assertEquals(23.976f, RateRules.measure(film.shuffled()), 0f)
        // whole milliseconds, as many files keep them
        assertEquals(25f, RateRules.measure(List(96) { it * 40_000L }), 0f)
        assertEquals(29.97f, RateRules.measure(List(96) { Math.round(it * 1000 / 29.97) * 1000 }), 0f)
        assertEquals("a jump", 0f, RateRules.measure(film.take(40) + film.drop(40).map { it + 5_000_000 }), 0f)
        assertEquals("too few", 0f, RateRules.measure(film.take(5)), 0f)
    }

    @Test fun screenFollowsTheVideo() {
        val modes = listOf(now, mode(2, 50f), mode(3, 24f), mode(4, 23.976f), mode(5, 48f), mode(6, 24f, 3840, 2160))
        assertEquals(4, RateRules.pick(23.976f, modes, now)?.id)
        assertEquals("48 before 24: menus stay smooth", 5, RateRules.pick(24f, modes, now)?.id)
        assertEquals(2, RateRules.pick(25f, modes, now)?.id)
        assertNull("30 is even on 60", RateRules.pick(30f, modes, now))
        assertNull(RateRules.pick(29.97f, modes, now))
        assertNull("nothing fits: stay", RateRules.pick(24f, listOf(now, mode(2, 50f)), now))
        assertNull("another picture size is never chosen", RateRules.pick(24f, listOf(now, mode(6, 24f, 3840, 2160)), now))
        assertNull(RateRules.pick(0f, modes, now))
    }

    @Test fun lookIsKeptAndHarmlessWhenOff() {
        val m = Look().matrix()
        for (i in 0 until 20) assertEquals("cell $i", if (i % 6 == 0) 1f else 0f, m[i], 1e-5f)
        val l = Look(-2, 3, 5, 1)
        assertEquals(l, Look.read(l.text()))
        assertTrue(Look.read("junk").off && Look.read(null).off && Look.read("1,2").off)
        assertEquals(Look(5, -5, 0, 0), Look.read("99,-99,0,-3"))
    }

    @Test fun lookKeepsGreyGreyAndWarmsIt() {
        fun apply(m: FloatArray, v: Float) = (0..2).map { r -> (0..2).sumOf { (m[r * 5 + it] * v).toDouble() } + m[r * 5 + 4] }
        val grey = apply(Look(contrast = 4, color = 5).matrix(), 128f)
        for (v in grey) assertEquals(128.0, v, 0.6)
        val warm = apply(Look.EVENING.matrix(), 200f)
        assertTrue(warm[0] > warm[1] && warm[1] > warm[2])
    }

    @Test fun asksAfterThreeOnTheirOwn() {
        val r = StillRule(3, 7_200_000)
        val key = 1_000L
        r.next(100_000, key); r.next(200_000, key)
        assertFalse(r.due(201_000, key))
        r.next(300_000, key)
        assertTrue(r.due(301_000, key))
        assertFalse("any button is an answer", r.due(302_000, 301_500))
        r.next(400_000, 301_500)
        assertFalse("counted from the start", r.due(401_000, 301_500))
    }

    @Test fun choosingTheNextOneIsNotAlone() {
        val r = StillRule(2, 7_200_000)
        r.next(100_000, 0)
        r.next(200_000, 199_900)
        r.next(300_000, 199_900)
        assertFalse(r.due(300_500, 199_900))
        r.next(400_000, 199_900)
        assertTrue(r.due(400_500, 199_900))
    }

    @Test fun asksAfterTwoQuietHours() {
        val r = StillRule()
        assertFalse(r.due(7_199_000, 0))
        assertTrue(r.due(7_200_000, 0))
    }

    @Test fun startsALittleEarlier() {
        assertEquals(92.0, resumeAt(100.0), 0.0)
        assertEquals(0.0, resumeAt(3.0), 0.0)
        val p = PauseClock()
        assertEquals(0, p.playing(5))
        p.paused(1_000); p.paused(200_000)
        assertEquals("counted from the first pause", 8_000, p.playing(301_000))
        p.paused(400_000)
        assertEquals("a short pause goes on where it was", 0, p.playing(430_000))
    }
}
