package com.favlib.tv.watch

import org.junit.Assert.assertEquals
import org.junit.Test

class WatchDateTest {

    @Test
    fun releaseInfoWins() {
        assertEquals("2024-03-05", watchDate("Studio.24.11.26.Name", "2024-03-05T00:00:00.000Z"))
        assertEquals("2024-03-05", watchDate("Anything", " 2024-03-05 "))
    }

    @Test
    fun shortDateInFileName() {
        assertEquals("2024-11-26", watchDate("Studio.24.11.26.Mira.Delacroix.XXX.1080p", ""))
        assertEquals("2023-01-09", watchDate("Studio 23 01 09 Scene", ""))
    }

    @Test
    fun longDateInTitle() {
        assertEquals("2023-07-15", watchDate("Studio 2023-07-15 Scene", ""))
    }

    @Test
    fun invalidOrMissingDates() {
        // month 13 is not a date
        assertEquals("", watchDate("Studio.24.13.26.Name", ""))
        // a year shorter than 2005 is not believed
        assertEquals("", watchDate("Studio.03.11.26.Name", ""))
        // a bare year is not a release date
        assertEquals("", watchDate("Studio Scene", "2024"))
        assertEquals("", watchDate("", ""))
    }
}
