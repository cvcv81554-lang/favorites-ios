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

class ManualSiteSearchTest {
    private val adult = Performer(id = "mira", name = "Mira Delacroix", birth = "1995-01-01")
    private val unknown = Performer(id = "kid", name = "Lumi Vantar", birth = "")
    private val lib = listOf(adult, unknown)
    private val m = PerformerMatcher(lib)

    @Test
    fun queryText() {
        assertEquals("beach day 4k", manualSiteText("  beach   day\t4k "))
        assertEquals("", manualSiteText("   "))
        assertEquals(100, manualSiteText("a".repeat(300)).length)
    }

    @Test
    fun gateOnlyForNotConfirmedAdults() {
        org.junit.Assert.assertTrue(manualSiteAllowed("beach day", lib, matcher = m))
        org.junit.Assert.assertTrue(manualSiteAllowed("Mira Delacroix beach", lib, matcher = m))
        org.junit.Assert.assertFalse(manualSiteAllowed("Lumi Vantar beach", lib, matcher = m))
    }

    @Test
    fun resultsKeptWithOrWithoutNames() {
        assertEquals(emptyList<String>(), manualHitPerformers("Beach day", emptyList(), lib, m))
        assertEquals(emptyList<String>(), manualHitPerformers("Beach day", listOf("Someone Else"), lib, m))
        assertEquals(listOf("mira"), manualHitPerformers("Beach day", listOf("Mira Delacroix"), lib, m))
        assertEquals(listOf("mira"), manualHitPerformers("Mira Delacroix at the beach", emptyList(), lib, m))
        // a result naming a performer without a confirmed adult birth date is left out
        assertNull(manualHitPerformers("Lumi Vantar at the beach", emptyList(), lib, m))
        // … also when the cast names only an adult and the title names her
        assertNull(manualHitPerformers("Mira Delacroix and Lumi Vantar", listOf("Mira Delacroix"), lib, m))
    }

    @Test
    fun pagesAppendWithoutRepeats() {
        val (a, more1) = appendPage(listOf("1", "2"), listOf("2", "3")) { it }
        assertEquals(listOf("1", "2", "3"), a)
        org.junit.Assert.assertTrue(more1)
        val (b, more2) = appendPage(a, listOf("1", "3")) { it }
        assertEquals(a, b)
        org.junit.Assert.assertFalse(more2)
    }
}
