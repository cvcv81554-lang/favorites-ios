package com.favlib.tv.discover

import com.favlib.tv.data.EditLogic
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Suggestion
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

class DiscoverLogicTest {
    private val today = LocalDate.of(2027, 1, 15)
    private fun s(id: String, birth: String, young: Boolean = false, name: String = "N$id", country: String = "") =
        Suggestion(id = id, name = name, birth = birth, young = young, country = country)

    @Test
    fun fullAgeNeedsCompleteDate() {
        assertEquals(20, DiscoverLogic.fullAge("2006-06-01", today))
        assertEquals(18, DiscoverLogic.fullAge("2009-01-15", today))
        assertNull(DiscoverLogic.fullAge("2006", today))
        assertNull(DiscoverLogic.fullAge("2006-05", today))
        assertNull(DiscoverLogic.fullAge("2006-02-30", today))
        assertNull(DiscoverLogic.fullAge("2030-01-01", today))
    }

    @Test
    fun youngShelfIsOnlyFullDate18To21AndNeverMinors() {
        val all = listOf(
            s("a", "2006-06-01", young = true),
            s("b", "2009-01-16", young = true),       // 17 today: hidden everywhere
            s("c", "2004-12-01", young = true),       // 22: not young, still a pick
            s("d", "2006", young = true),             // partial date: not young
            s("e", "", young = false),                // unknown: hidden everywhere
            s("f", "1995-03-03"),
        )
        val out = DiscoverLogic.split(all, today)
        assertEquals(listOf("a"), out.young.map { it.id })
        assertEquals(listOf("c", "d", "f"), out.picks.map { it.id })
    }

    @Test
    fun japaneseAndDismissedAreHidden() {
        val all = listOf(s("a", "1995-01-01", name = "さくら"), s("b", "1995-01-01", country = "JP"), s("c", "1995-01-01"), s("d", "1995-01-01"))
        val out = DiscoverLogic.split(all, today, dismissed = setOf("d"))
        assertEquals(listOf("c"), out.picks.map { it.id })
    }

    @Test
    fun suggestionEditHidesItLocally() {
        val snap = LibrarySnapshot(suggestions = listOf(s("x", "1995-01-01"), s("y", "1995-01-01")))
        val e = EditLogic.suggestion("x", "dismiss")
        assertEquals("suggestion", e.kind)
        val out = EditLogic.apply(snap, e)
        assertEquals(listOf("y"), out.suggestions.map { it.id })
        assertSame(out, EditLogic.apply(out, e))   // already gone: no change, nothing queued
        assertTrue(EditLogic.suggestion("z", "weird").set["act"].toString().contains("dismiss"))
    }

    @Test
    fun keysFromPhoneKeepWhenNotSent() {
        DiscoverKeys.fromPhone("abc", "")
        assertTrue(DiscoverKeys.has.value.stash)
        DiscoverKeys.fromPhone(null, null)
        assertTrue(DiscoverKeys.has.value.stash)
        DiscoverKeys.fromPhone("", null)
        assertTrue(!DiscoverKeys.has.value.any)
    }
}
