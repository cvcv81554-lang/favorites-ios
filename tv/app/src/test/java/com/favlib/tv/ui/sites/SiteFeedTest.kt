package com.favlib.tv.ui.sites

import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.Sites
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SiteFeedTest {
    private fun def(id: String) = Sites.all.first { it.id == id }
    private fun hit(title: String, names: List<String> = emptyList(), site: String = "eporner", dur: Int = 0) =
        SiteHit(def(site), title, "https://x/" + title.hashCode() + site, durSec = dur, names = names)

    @Test fun evenAShortAliasListGetsSpaceOnTheFirstScreen() {
        val rows = listOf("a1", "a2", "a3", "b1", "c1", "c2")
        assertEquals(listOf("a1", "b1", "c1", "a2", "c2", "a3"), rotateQueries(rows) { it.take(1) })
    }

    @Test fun sharedAliasAndUnknownAgeAreNotSearched() {
        val p = com.favlib.tv.data.Performer("first", "Example Artist", "Another Example, Other Artist", birth = "1990-01-01")
        val other = com.favlib.tv.data.Performer("second", "Other Artist")
        assertEquals(listOf("Example Artist", "Another Example"), safeSiteNames(p.name, p.aliases, listOf(p, other)))
        assertTrue(safeSiteNames(other.name, "", listOf(p, other)).isEmpty())
    }

    @Test fun aliasesPastFiveAreIncludedOnce() {
        val names = siteNames("Example Artist", "First Artist، Second Artist; Third Artist|Fourth Artist, Fifth Artist, Sixth Artist, sixth artist")
        assertEquals(7, names.size)
        assertEquals("Sixth Artist", names.last())
    }

    @Test fun searchNamesSkipLoneNicknames() {
        assertEquals(listOf("Lily Larimar", "Lily", "Larimar Lily"), siteNames("Lily Larimar", "Lil, =Lily, Lily L, Larimar Lily"))
        assertEquals(listOf("Mia Malkova"), siteNames("Mia Malkova", "Mia, mia malkova"))
    }

    @Test fun onlyHerWorksAreKept() {
        val her = SiteFeed.herMatcher("Mia Malkova", "Mia M, =Malko")
        assertTrue(SiteFeed.isHers(her, hit("Mia Malkova at the beach")))
        assertTrue(SiteFeed.isHers(her, hit("Beach day", names = listOf("Mia Malkova"))))
        assertTrue(SiteFeed.isHers(her, hit("Malko rides")))
        assertFalse(SiteFeed.isHers(her, hit("Mia gets wild")))
        assertFalse(SiteFeed.isHers(her, hit("Mia Khalifa and friends")))
        assertFalse(SiteFeed.isHers(her, hit("Some other girl", names = listOf("Mia Malkovich"))))
    }

    @Test fun orderPutsFullVideosFirstAndSitesTakeTurns() {
        val a1 = hit("a1", site = "eporner", dur = 100)
        val a2 = hit("a2", site = "eporner", dur = 1100)
        val b1 = hit("b1", site = "pornhub", dur = 1200)
        val wide = SiteFeed.order(listOf(a1, a2, b1), wide = true, limit = 10)
        assertEquals(listOf(a2, b1, a1), wide)
        assertEquals(2, SiteFeed.order(listOf(a1, a2, b1), wide = false, limit = 2).size)
    }
}
