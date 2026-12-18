package com.favlib.tv.watch

import com.favlib.tv.data.Performer
import org.junit.Assert.assertEquals
import org.junit.Test

/** [PerformerMatcher.matchSite]: which library performers a site video really has. */
class SiteMatchTest {
    private val lib = listOf(
        Performer(id = "mia", name = "Mia Malkova"),
        Performer(id = "lily", name = "Lily Larimar", aliases = "=Lily"),
        Performer(id = "ana", name = "Ana Foxxx"),
        Performer(id = "jessa", name = "Jessa Rhodes", aliases = "Jessa Rhode, Rhodes"),
        Performer(id = "kenna", name = "Kenna James"),
    )
    private val m = PerformerMatcher(lib, strictAliases = true)
    private val none = emptyList<String>()

    @Test fun allLibraryPerformersInTitle() {
        assertEquals(listOf("mia", "ana"), m.matchSite("Mia Malkova and Ana Foxxx share the couch", none))
        assertEquals(listOf("kenna", "mia"), m.matchSite("Kenna James, Mia Malkova - Pool Day", none))
    }

    @Test fun sitePerformerListCounts() {
        assertEquals(listOf("ana"), m.matchSite("Hot afternoon", listOf("Ana Foxxx", "Someone Else")))
        // cast and title together: both names, no duplicates
        assertEquals(listOf("ana", "mia"), m.matchSite("Mia Malkova in the sun", listOf("Ana Foxxx", "Mia Malkova")))
    }

    @Test fun firstNameOnlyIsNotHer() {
        assertEquals(none, m.matchSite("Mia gets wild", none))
        assertEquals(none, m.matchSite("Ana and her friend", none))
    }

    @Test fun wholeWordsOnly() {
        assertEquals(none, m.matchSite("Amiamalkova show", none))
        assertEquals(none, m.matchSite("Mia Malkovaa tribute", none))
    }

    @Test fun shortNameInsideSomeoneElsesName() {
        // «Lily» (forced alias) is not «Lily Rader»: capitalised title, lowercase title, and the site's cast list
        assertEquals(none, m.matchSite("Lily Rader Gets Wild", none))
        assertEquals(none, m.matchSite("lily rader gets wild", none))
        assertEquals(none, m.matchSite("Lily in the pool", listOf("Lily Rader")))
        // but a forced one-word alias on its own is her
        assertEquals(listOf("lily"), m.matchSite("Lily gets wild", none))
        assertEquals(listOf("lily"), m.matchSite("Lily Larimar solo", none))
    }

    @Test fun oneWordAliasesOnlyWhenForced() {
        assertEquals(none, m.matchSite("Rhodes takes it", none))
        // the general matcher (add-ons) still accepts it
        assertEquals(listOf("jessa"), PerformerMatcher(lib).match("Rhodes takes it"))
        // two-word aliases are fine
        assertEquals(listOf("jessa"), m.matchSite("Jessa Rhode at home", none))
    }

    @Test fun longerLibraryNameWins() {
        val lib2 = lib + Performer(id = "lilyr", name = "Lily Rader")
        val m2 = PerformerMatcher(lib2, strictAliases = true)
        assertEquals(listOf("lilyr"), m2.matchSite("Lily Rader Gets Wild", none))
        assertEquals(listOf("lilyr", "lily"), m2.matchSite("Lily Rader and Lily Larimar", none))
    }
}
