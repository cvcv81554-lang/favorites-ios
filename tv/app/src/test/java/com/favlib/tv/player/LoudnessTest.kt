package com.favlib.tv.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin

class LoudnessTest {
    private val rate = 48_000
    /** Stereo tone at [db] (RMS under full scale), [sec] long. */
    private fun tone(db: Double, sec: Double, hz: Double = 1000.0): ShortArray {
        val amp = 10.0.pow(db / 20) * Math.sqrt(2.0) * 32768
        val n = (sec * rate).toInt()
        return ShortArray(n * 2) { i -> (sin(2 * PI * hz * (i / 2) / rate) * amp).coerceIn(-32768.0, 32767.0).toInt().toShort() }
    }
    private fun run(l: Leveler, s: ShortArray, piece: Int = 4096): ShortArray {
        var i = 0
        while (i < s.size) { val n = minOf(piece, s.size - i); val b = s.copyOfRange(i, i + n); l.process(b, n); b.copyInto(s, i); i += n }
        return s
    }
    private fun end(s: ShortArray) = Leveler.rms(s, s.size - rate / 2, s.size)

    @Test fun quietAndLoudVideosEndAtTheSameLevel() {
        for (db in listOf(-30.0, -26.0, -12.0, -9.0)) {
            val l = Leveler().apply { even = true; begin(null) }
            assertEquals("$db", Leveler.LEVEL.toDouble(), end(run(l, tone(db, 12.0))), 1.2)
        }
        // no further than the limit of what is added
        val l = Leveler().apply { even = true; begin(null) }
        assertEquals(-45.0 + Leveler.MOST, end(run(l, tone(-45.0, 12.0))), 1.2)
    }

    @Test fun aKnownVideoIsRightFromTheFirstMoment() {
        val l = Leveler().apply { even = true; begin(-28f) }
        val s = run(l, tone(-28.0, 1.0))
        assertEquals(-20.0, Leveler.rms(s, rate / 10, rate / 2), 1.0)
    }

    @Test fun offMeansUntouched() {
        val a = tone(-14.0, 1.0)
        val l = Leveler().apply { begin(-14f) }
        assertTrue(a.contentEquals(run(l, a.copyOf())))
        // sound of six channels keeps its mix
        val six = Leveler().apply { even = true; format(6, rate); begin(-14f) }
        val b = tone(-14.0, 3.0)
        assertTrue(b.contentEquals(run(six, b.copyOf(), 6 * 512)))
    }

    @Test fun silenceAndQuietTalkDontCountAsAQuietVideo() {
        val m = LoudnessMeter()
        repeat(300) { m.block(1e-7) }                       // −70 dB: silence
        assertNull(m.level())
        repeat(100) { m.block(10.0.pow(-1.6)) }              // −16
        repeat(100) { m.block(10.0.pow(-4.0)) }              // −40
        assertEquals(-16f, m.level()!!, 0.7f)
    }

    @Test fun nothingGoesOverTheTop() {
        val l = Leveler().apply { even = true; night = true; begin(-32f) }
        val s = tone(-32.0, 1.0) + tone(-3.5, 1.0) + tone(-32.0, 1.0) + tone(-3.5, 1.0)
        run(l, s)
        // after the first moment of a loud part the limiter holds it
        val from = rate * 2 + 200
        val top = (from until rate * 2 * 2).maxOf { abs(s[it].toInt()) }
        assertTrue("$top", top <= 29_600)
    }

    @Test fun nightSoundLiftsWhispersAndHoldsShouts() {
        val l = Leveler().apply { night = true; begin(null) }
        val s = run(l, tone(-42.0, 2.0) + tone(-10.0, 2.0))
        val whisper = Leveler.rms(s, rate * 2, rate * 4); val shout = end(s)
        assertEquals(-33.0, whisper, 1.0)
        assertTrue("$shout", shout < -16)
        assertTrue(shout - whisper < 32 - 10)
    }

    @Test fun theLevelIsRememberedForTheVideoAndItsSite() {
        var b = LevelBook()
        assertNull(b.start("p1", "site:a"))
        b = b.learn("p1", "site:a", -15f, 1)
        assertEquals(-15f, b.start("p1", "site:a")!!, 0f)
        assertNull("one video says nothing about a site", b.start("p2", "site:a"))
        b = b.learn("p2", "site:a", -17f, 2)
        assertEquals(-16f, b.start("p3", "site:a")!!, 0.01f)
        val again = b.learn("p1", "site:a", -13f, 3)
        assertEquals("the same video again", b.groups, again.groups); assertEquals(-14f, again.start("p1", "")!!, 0f)
        var c = LevelBook(); for (i in 1..700) c = c.learn("p$i", "", -20f, i.toLong())
        assertEquals(500, c.items.size); assertTrue(c.groups.isEmpty()); assertTrue("p700" in c.items)
    }

    @Test fun softStartRises() {
        assertEquals(2_500, SoftStart.length(-1)); assertEquals(600, SoftStart.length(1_000)); assertEquals(2_500, SoftStart.length(60_000))
        assertTrue(SoftStart.curve(0, 2_500) < 0.1f); assertEquals(1f, SoftStart.curve(2_500, 2_500), 0f)
        assertTrue(SoftStart.curve(1_000, 2_500) < SoftStart.curve(1_500, 2_500))
    }
}
