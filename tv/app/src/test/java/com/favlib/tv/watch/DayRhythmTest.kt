package com.favlib.tv.watch

import com.favlib.tv.watch.DayRhythm.Length
import com.favlib.tv.watch.DayRhythm.Part
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDateTime

class DayRhythmTest {
    // 2026-12-23 is a Wednesday
    private fun at(day: Int, hour: Int) = LocalDateTime.of(2026, 12, day, hour, 30)

    @Test fun theWeekendIsThursdayEveningToSaturdayEvening() {
        assertFalse(DayRhythm.free(at(23, 20))); assertFalse(DayRhythm.free(at(24, 12))); assertTrue(DayRhythm.free(at(24, 20)))
        assertTrue(DayRhythm.free(at(25, 2))); assertTrue(DayRhythm.free(at(25, 15))); assertTrue(DayRhythm.free(at(26, 13)))
        assertFalse(DayRhythm.free(at(26, 23))); assertFalse("the night after Wednesday", DayRhythm.free(at(24, 2))); assertFalse(DayRhythm.free(at(27, 10)))
    }

    @Test fun withoutAHistoryTheUsualRule() {
        assertEquals(Length.SHORT, DayRhythm.mood(emptyList(), at(23, 23)).length)
        assertEquals(Length.LONG, DayRhythm.mood(emptyList(), at(25, 20)).length)
        assertEquals(Length.ANY, DayRhythm.mood(emptyList(), at(23, 19)).length)
        assertFalse(DayRhythm.mood(emptyList(), at(23, 23)).learned)
    }

    @Test fun hisOwnHabitDecides() {
        val late = List(8) { DayRhythm.Play(at(1 + 7 * (it % 3), 23), 3_600) }   // Tuesdays, long ones
        val m = DayRhythm.mood(late, at(23, 23))
        assertEquals(DayRhythm.Mood(Part.LATE, false, Length.LONG, true), m)
        assertEquals("other hours aren't touched by it", Length.ANY, DayRhythm.mood(late, at(23, 19)).length)
        assertEquals("too few", Length.SHORT, DayRhythm.mood(late.take(4), at(23, 23)).length)
        assertEquals("long ago", Length.SHORT, DayRhythm.mood(late, at(23, 23).plusDays(200)).length)
    }

    @Test fun rowsMoveButNoneIsLost() {
        val usual = DayRhythm.order(null)
        assertFalse("time" in usual); assertEquals(listOf("continue", "mine", "fresh", "upcoming"), usual.take(4))
        for (p in Part.entries) for (free in listOf(true, false)) {
            val o = DayRhythm.order(DayRhythm.Mood(p, free, Length.ANY))
            assertEquals((usual + "time").toSet(), o.toSet()); assertEquals(o.size, o.toSet().size); assertEquals(listOf("continue", "mine"), o.take(2))
        }
    }

    @Test fun fittingWorksLeadInTheirOrder() {
        val m = DayRhythm.Mood(Part.LATE, false, Length.SHORT)
        assertEquals(listOf(20, 10, 50, 0), DayRhythm.lead(listOf(50, 20, 0, 10), m) { it })
        assertEquals(listOf(50, 20), DayRhythm.lead(listOf(50, 20), null) { it })
    }
}
