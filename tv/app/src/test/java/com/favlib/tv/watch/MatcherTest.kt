package com.favlib.tv.watch

import com.favlib.tv.data.Performer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MatcherTest {

    private val matcher = PerformerMatcher(
        listOf(
            Performer(id = "mira", name = "Mira Delacroix"),
            Performer(id = "nova", name = "Nova Kestrel"),
            Performer(id = "novaVane", name = "Nova Kestrel Vane"),
            // single common word as the primary name: only an exact cast entry may link it
            Performer(id = "summer", name = "Summer"),
            // a common-word alias is never used
            Performer(id = "tess", name = "Tessaly Quorn", aliases = "Angel"),
        ),
    )

    @Test
    fun wholeWordsOnly() {
        assertEquals(listOf("mira"), matcher.match("Mira Delacroix - Sunset Story"))
        assertEquals(listOf("mira"), matcher.match("Studio.24.11.26.Mira.Delacroix.XXX.1080p"))
        assertEquals(emptyList<String>(), matcher.match("Amiradelacroix Show"))
        assertEquals(emptyList<String>(), matcher.match("Mira Delacroixe in Paris"))
    }

    @Test
    fun commonWordSingleNamesAreRejected() {
        assertEquals(emptyList<String>(), matcher.match("Summer Vacation Part 2"))
        assertEquals(emptyList<String>(), matcher.match("Angel In The Garden"))
        // the weak primary name still links when the cast lists it exactly
        assertEquals(listOf("summer"), matcher.match("Summer Vacation Part 2", listOf("Summer")))
        assertTrue(!PerformerMatcher.acceptable(listOf("summer"), primary = true))
        assertTrue(!PerformerMatcher.acceptable(listOf("angel"), primary = false))
    }

    @Test
    fun longestMatchWins() {
        assertEquals(listOf("novaVane"), matcher.match("Nova Kestrel Vane in Scene 3"))
        assertEquals(listOf("nova"), matcher.match("Nova Kestrel in Scene 3"))
        // two different performers in one title keep their order
        assertEquals(listOf("mira", "nova"), matcher.match("Mira Delacroix and Nova Kestrel"))
    }

    @Test
    fun shorterNameInsideLongerCastNameIsNotHer() {
        assertTrue(matcher.match("Nova Kestrel - Night", listOf("Other Person")).isEmpty())
        assertEquals(listOf("novaVane"), matcher.match("Nova Kestrel - Night", listOf("Nova Kestrel Vane")))
    }
}
