package com.favlib.tv.sites

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.*
import org.junit.Test

class TasteTest {
    private val site = Sites.builtin.first()
    private fun hit(t: String, dur: Int = 1800, page: String = t) = SiteHit(site, t, page, durSec = dur)
    private fun play(t: String, watched: Int, dur: Int = 1800) = SitePlayed(t, t, site.id, watched, dur)

    @Test fun likesWhatHeWatchesAndNotWhatHeCloses() {
        val m = SiteMarks.State(played = List(4) { play("Alina Vale massage number $it", 1500) } + List(4) { play("Alina Vale wrestling number $it", 20) })
        val t = Taste.of(LibrarySnapshot(performers = listOf(Performer("p", "Alina Vale", rating = 4.0))), m)
        val a = t.of(hit("Oil massage with Alina Vale"), listOf("p")); val b = t.of(hit("Wrestling with Alina Vale"), listOf("p"))
        assertTrue(a.first > b.first)
        assertEquals("massage", a.second)
        assertTrue(a.first <= 1.0 && b.first >= -1.0)
    }
    @Test fun ratingsCount() {
        val lib = LibrarySnapshot(performers = listOf(Performer("a", "Aa Bb", rating = 5.0, fav = true), Performer("b", "Cc Dd", rating = 1.0)),
            works = List(4) { Work("w$it", t = "x", s = "Lumen", tg = listOf("Outdoor"), r = 5) })
        val t = Taste.of(lib, SiteMarks.State())
        assertTrue(t.of(hit("One"), listOf("a")).first > t.of(hit("One"), listOf("b")).first)
        assertTrue(t.of(hit("Outdoor fun"), listOf("a")).first > t.of(hit("Indoor fun"), listOf("a")).first)
    }
    @Test fun nothingKnownChangesNothing() = assertEquals(0.0, Taste.of(LibrarySnapshot(), SiteMarks.State()).of(hit("Any"), emptyList()).first, 0.001)

    @Test fun correctionsAreLearned() {
        val own = setOf("alina", "vale")
        val wrong = listOf("Alina Vale cooking stream highlights", "Alina Vale cooking pasta live")
        assertTrue(Taste.rejected("Alina Vale cooking again", wrong, emptyList(), own))
        assertFalse(Taste.rejected("Alina Vale at the beach", wrong, emptyList(), own))
        assertFalse(Taste.rejected("Alina Vale cooking again", wrong, listOf("Alina Vale cooking naked"), own))
        assertEquals(setOf("amber rose"), AliasGuard.misleading(com.favlib.tv.data.Performer("p", "Alina Vale", "Amber Rose, Alina V"), listOf("Amber Rose at home", "Best of Amber Rose")))
    }
}
