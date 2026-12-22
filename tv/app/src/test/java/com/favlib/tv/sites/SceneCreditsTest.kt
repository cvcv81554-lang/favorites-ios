package com.favlib.tv.sites

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SceneCreditsTest {
    private val id = "0a1b2c3d-1111-2222-3333-444455556666"

    @Test fun onlyStashScenes() {
        assertEquals(id, SceneCredits.sceneId("https://stashdb.org/scenes/$id"))
        assertNull(SceneCredits.sceneId("https://theporndb.net/scenes/$id"))
        assertNull(SceneCredits.sceneId("https://stashdb.org.evil.com/scenes/$id"))
    }

    @Test fun creditedNamePairsById() {
        val credits = SceneCredits.parse("""{"data":{"findScene":{"performers":[
            {"as":"Mila K","performer":{"id":"p1","name":"Demo Artist"}},
            {"as":null,"performer":{"id":"p2","name":"Other Artist"}},
            {"as":null,"performer":{"id":"p3","name":"Stash Name"}}]}}}""")
        val ids = mapOf("My Name" to "p1", "Third" to "p3")
        assertEquals(listOf("Mila K", "", "Stash Name", ""),
            SceneCredits.pair(listOf("My Name", "other artist", "Third", "Nobody"), credits) { ids[it].orEmpty() })
        assertTrue(SceneCredits.parse("""{"data":{"findScene":null}}""").isEmpty())
    }

    @Test fun creditedNameIsSearchedFirstAndScored() {
        val q = SiteQuery("Summer Garden Story", listOf("Demo Artist"))
        val c = q.copy(credits = listOf("Mila K"))
        assertEquals(listOf("Demo Artist Summer Garden Story", "Summer Garden Story", "Demo Artist"), q.variants())
        assertEquals("Mila K Summer Garden Story", c.variants().first())
        assertTrue(c.variants().containsAll(q.variants()))
        val hit = SiteHit(site = Sites.all.first(), title = "Mila K - Summer Garden Story", page = "https://x.test/1")
        assertTrue(Match.score(c, hit) > Match.score(q, hit))
    }
}
