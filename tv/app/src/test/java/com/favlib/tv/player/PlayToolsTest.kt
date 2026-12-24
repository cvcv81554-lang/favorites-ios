package com.favlib.tv.player

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class PlayToolsTest {
    private val today = LocalDate.of(2026, 12, 23)

    @Test fun aPartIsMarkedWithTwoPressesAndRepeats() {
        val a = PartLoop().press(60_000)
        assertTrue(a.waiting); assertNull(a.back(70_000))
        assertEquals("too close", a, a.press(61_000))
        val b = a.press(90_000)
        assertTrue(b.on); assertEquals(60_000L, b.back(90_100)); assertNull(b.back(75_000)); assertNull("he jumped on", b.back(120_000))
        assertEquals("marked backwards", PartLoop(30_000, 60_000), a.press(30_000))
        assertEquals(PartLoop(), b.press(65_000))
        assertEquals(99_400L, PartLoop(60_000, 100_000).within(100_000).to)
    }

    @Test fun zoomIsRememberedBySite() {
        var m = Zoom.put(emptyMap(), Zoom.site("www.Example.com"), 120)
        assertEquals(120, Zoom.of(m, "site:example.com")); assertEquals(Zoom.FIT, Zoom.of(m, "site:other.com"))
        m = Zoom.put(m, Zoom.ALL, Zoom.FILL)
        assertEquals(Zoom.FILL, Zoom.of(m, "site:other.com")); assertEquals(120, Zoom.of(m, "site:example.com"))
        // back to whole on one site, although everything else fills
        m = Zoom.put(m, "site:example.com", Zoom.FIT)
        assertEquals(Zoom.FIT, Zoom.of(m, "site:example.com"))
        assertEquals(m, Zoom.read(Zoom.text(m)))
        assertEquals(mapOf("a" to 110), Zoom.read("""{"a":110,"b":7,"c":999,"":110}""")); assertTrue(Zoom.read("nonsense").isEmpty())
        assertEquals("", Zoom.studio(" ")); assertEquals("st:blue room", Zoom.studio("Blue-Room"))
    }

    private fun frame(top: Int, side: Int, light: Int = 120) = IntArray(BlackBars.W * BlackBars.H) { i ->
        val x = i % BlackBars.W; val y = i / BlackBars.W
        if (y < top || y >= BlackBars.H - top || x < side || x >= BlackBars.W - side) 16 else light
    }

    @Test fun burntInEdgesAreFound() {
        assertNull("a dark scene says nothing", BlackBars.of(frame(0, 0, 18)))
        val all = List(3) { BlackBars.of(frame(9, 16))!! }
        assertNull("two frames are not enough", BlackBars.common(all.take(2)))
        // edges all around: bigger until the picture touches the screen
        assertEquals(125, BlackBars.zoom(BlackBars.common(all)!!, 16f / 9f))
        // a wide film: above and below only, a little of the sides goes
        assertEquals(125, BlackBars.zoom(BlackBars.of(frame(9, 0))!!, 16f / 9f))
        // an upright video inside a wide one would lose too much
        assertEquals(0, BlackBars.zoom(BlackBars.of(frame(0, 50))!!, 16f / 9f))
        assertEquals(0, BlackBars.zoom(BlackBars.of(frame(0, 0))!!, 16f / 9f))
        // one frame without them: they belong to the scene
        assertEquals(0, BlackBars.zoom(BlackBars.common(all + BlackBars.of(frame(0, 0))!!)!!, 16f / 9f))
    }

    @Test fun pauseScreenShowsOnlyConfirmedAdults() {
        val lib = LibrarySnapshot(
            performers = listOf(Performer("a", "Alina Vale", birth = "1998-01-01"), Performer("b", "Mira Storm", birth = "1999-01-01"), Performer("m", "Too Young", birth = "2015-01-01"), Performer("u", "No Date")),
            works = listOf(Work("1", d = "2026-01-01", who = listOf("a"), seen = true), Work("2", d = "2026-02-01", who = listOf("a")), Work("3", d = "2027-02-01", who = listOf("a")),
                Work("4", d = "2026-03-01", who = listOf("a", "m")), Work("5", d = "2026-03-01", who = listOf("b"), r = 5), Work("6", d = "2025-03-01", who = listOf("a"), r = 5), Work("now", who = listOf("a", "b"))),
        )
        assertEquals(listOf("a"), PauseRules.people(listOf("a", "m", "u", "x", "a"), lib, today).map { it.id })
        // turn about, unseen first, not the one that plays, nothing to come, nobody unconfirmed
        assertEquals(listOf("6", "5", "2", "1"), PauseRules.works(listOf("a", "b", "m"), "now", lib, today).map { it.key })
        assertEquals(2, PauseRules.works(listOf("a", "b"), "now", lib, today, max = 2).size)
    }
}
