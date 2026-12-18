package com.favlib.tv.watch

import com.favlib.tv.data.Performer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SiteSearchTest {
    private val mira = Performer(id = "mira", name = "Mira Delacroix", birth = "1995-01-01")
    private val nova = Performer(id = "nova", name = "Nova Kestrel", birth = "1996-02-02")
    private val anna = Performer(id = "anna", name = "Anna", birth = "1994-03-03")
    private val lib = listOf(mira, nova, anna)

    @Test
    fun namedByWholeWordsOnly() {
        assertEquals(listOf("mira"), performersNamedIn("mira delacroix", lib).map { it.id })
        assertEquals(listOf("mira", "nova"), performersNamedIn("Mira Delacroix and Nova Kestrel beach", lib).map { it.id })
        // a substring of another word is not her
        assertEquals(emptyList<String>(), performersNamedIn("Annabelle Rose", lib).map { it.id })
        // a short name counts only when it is the whole text
        assertEquals(listOf("anna"), performersNamedIn("anna", lib).map { it.id })
        assertEquals(emptyList<String>(), performersNamedIn("anna in paris", lib).map { it.id })
    }

    @Test
    fun hitsCarryOnlyTheirPerformers() {
        val named = listOf(mira, nova)
        assertEquals(listOf("nova"), siteHitPerformers("Beach day", listOf("Nova Kestrel", "Someone Else"), named))
        assertEquals(listOf("mira"), siteHitPerformers("Mira Delacroix in the city", emptyList(), named))
        // the cast names other people only: not hers
        assertNull(siteHitPerformers("Beach day", listOf("Someone Else"), named))
        // nothing known: the site found it searching their names
        assertEquals(listOf("mira", "nova"), siteHitPerformers("Beach day", emptyList(), named))
    }
}
