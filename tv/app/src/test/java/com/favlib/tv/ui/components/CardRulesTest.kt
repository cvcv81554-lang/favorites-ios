package com.favlib.tv.ui.components

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate

class CardRulesTest {
    @Test fun durationIsRoundedAndNeverZero() {
        assertEquals("", Fmt.duration(0))
        assertEquals("1 د", Fmt.duration(20))
        assertEquals("31 د", Fmt.duration(31 * 60))
        assertEquals("1 س", Fmt.duration(3600))
        assertEquals("1 س 5 د", Fmt.duration(3900))
    }

    @Test fun cardDateDropsOnlyTheCurrentYear() {
        val now = LocalDate.of(2026, 12, 22)
        assertEquals("21 ديسمبر", Fmt.shortDate("2026-12-21", now))
        assertEquals("3 يناير 2027", Fmt.shortDate("2027-01-03", now))
        assertEquals("2026", Fmt.shortDate("2026", now))
    }

    /** A 1000 px list keeps 80 px before and 120 px after the focused item. */
    @Test fun listMovesOnlyForAnItemThatIsNotFullyVisible() {
        val d = { offset: Float, size: Float -> CalmScroll.calculateScrollDistance(offset, size, 1000f) }
        assertEquals(0f, d(80f, 200f), 0.01f)
        assertEquals(0f, d(680f, 200f), 0.01f)
        assertEquals(20f, d(700f, 200f), 0.01f)
        assertEquals(-130f, d(-50f, 200f), 0.01f)
        assertEquals(20f, d(100f, 900f), 0.01f)   // taller than the room: its start
    }
}
