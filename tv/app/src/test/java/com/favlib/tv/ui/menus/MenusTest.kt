package com.favlib.tv.ui.menus

import com.favlib.tv.ui.WorkShelf
import com.favlib.tv.watch.BrowseTab
import com.favlib.tv.watch.WatchLocalPrefs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The order of docs/MENUS.md. A change here is a change of the contract with the phone. */
class MenusTest {
    @Test fun railAndTabs() {
        assertEquals(listOf("home", "watch", "library", "works", "discover", "clips", "news", "stats", "settings"), RAIL)
        assertEquals(listOf("لك", "كمّل", "من المواقع", "للمشاهدة", "ممثلاتي", "استديوهات", "ثنائيات"), BrowseTab.entries.map { it.title })
        // stored ids stay
        assertEquals(setOf("foryou", "continue", "performers", "studios", "duos", "sites", "watchlist"), BrowseTab.entries.map { it.id }.toSet())
        assertEquals(listOf("التالي", "على قد وقتك", "قناتك", "محفوظاتي", "لمحات", "لحظاتي", "القنوات", "صفوفي"), Place.entries.map { it.title })
        assertEquals(listOf("التشغيل", "الصوت والترجمة", "الصورة", "لحظاتي", "هذا العمل"), PanelPart.entries.map { it.title })
        assertTrue(WorkShelf.entries.count { !it.more } <= 7)
        // the ones behind «المزيد» are the last
        assertEquals(WorkShelf.entries.sortedBy { it.more }, WorkShelf.entries.toList())
    }

    @Test fun cardMenuKeepsOneOrder() {
        val site = cardMenu(CardFacts(site = true, performers = 2, suggested = true))
        assertEquals(listOf(
            listOf(CardAct.PLAY, CardAct.NEXT, CardAct.SOURCES), listOf(CardAct.QUEUE, CardAct.SEEN), listOf(CardAct.SIMILAR, CardAct.WHO, CardAct.CHANNEL, CardAct.WHAT),
            listOf(CardAct.NOT_SUGGEST, CardAct.NOT_HER, CardAct.HIDE),
        ), site)
        val work = cardMenu(CardFacts(work = true, rateable = true, performers = 1, studio = true, opensPage = true))
        assertEquals(listOf(
            listOf(CardAct.PLAY, CardAct.NEXT, CardAct.SOURCES), listOf(CardAct.QUEUE, CardAct.SEEN, CardAct.RATE), listOf(CardAct.SIMILAR, CardAct.WHO, CardAct.STUDIO),
        ), work)
        for (bits in 0 until 256) {
            fun b(i: Int) = bits shr i and 1 == 1
            val m = cardMenu(CardFacts(b(0), b(1), b(2), b(3), b(4), if (b(5)) 2 else 0, b(6), b(7), suggested = b(0)))
            assertEquals(m.flatten().sortedBy { it.ordinal }, m.flatten())
            assertTrue(m.all { it.size in 1..6 })
        }
    }

    @Test fun theOldCopyComesBackBeforeTheDangerousOnes() {
        assertEquals(listOf(listOf(CardAct.OLD_COPY), listOf(CardAct.HIDE)), cardMenu(CardFacts(site = true, upgraded = true)).takeLast(2))
        assertFalse(CardAct.OLD_COPY in cardMenu(CardFacts(site = true)).flatten())
    }

    @Test fun ratingLines() {
        assertEquals(listOf(RateRow.STARS, RateRow.WHEN, RateRow.FX, RateRow.REDO), RateRow.shown(RatePlace.SHEET, true, true))
        assertEquals(listOf(RateRow.STARS, RateRow.FX, RateRow.REDO), RateRow.shown(RatePlace.SHEET, true, true, seen = true))
        assertEquals(RateRow.entries.toList(), RateRow.shown(RatePlace.SHEET, true, true, seen = true, cast = 2, more = true))
        // the private lines are off here: not a word of them
        assertEquals(listOf(RateRow.STARS, RateRow.REDO, RateRow.LIKE), RateRow.shown(RatePlace.PLAYER, true, false, more = true))
        assertEquals(listOf(RateRow.STARS, RateRow.FX, RateRow.REDO), RateRow.shown(RatePlace.PLAYER, true, true))     // the player marked it as seen today
        assertEquals(emptyList<RateRow>(), RateRow.shown(RatePlace.PLAYER, false, true))
        assertEquals(listOf("her", "perf", "story", "photo", "#A", "#B", "#C", "#D"), LikeChoice.all(listOf("A", "B", "C", "D"), listOf("#D", "her")).map { it.first })
    }

    @Test fun aWorkThatIsNotOutYet() {
        val l = cardMenu(CardFacts(work = true, upcoming = true, performers = 1, rateable = true)).flatten()
        assertFalse(CardAct.PLAY in l || CardAct.NEXT in l || CardAct.SOURCES in l || CardAct.SEEN in l)
        assertEquals(CardAct.QUEUE, l.first())
        assertTrue(CardAct.SEEN in cardMenu(CardFacts(work = true, upcoming = true, seen = true)).flatten())
    }

    @Test fun performersMenu() {
        assertEquals(PersonAct.entries.toList(), personMenu(known = true, photos = true, suggested = true).flatten())
        assertEquals(listOf(PersonAct.OPEN, PersonAct.NOT_SUGGEST), personMenu(known = false, photos = true, suggested = true).flatten())
    }

    @Test fun everySettingHasOnePlace() {
        val all = SetCat.entries.flatMap { it.options }
        assertEquals("an option in two categories", all.size, all.toSet().size)
        assertEquals("an option in no category", SetOpt.entries.toSet(), all.toSet())
        assertTrue(SetCat.entries.all { it.options.size in 1..7 })
        val keys = all.flatMap { it.keys.toList() }
        assertEquals("a key in two options", keys.size, keys.toSet().size)
        val missing = WatchLocalPrefs.KEPT - keys.toSet() - FILTER_KEYS
        assertEquals("kept settings nobody can reach", emptySet<String>(), missing)
        assertTrue((FILTER_KEYS intersect keys.toSet()).isEmpty())
        assertEquals(SetCat.SITES, SetCat.of("sites"))
        assertEquals(null, SetCat.of(""))
    }

    @Test fun shortNames() {
        for (t in SetCat.entries.map { it.title } + SetOpt.entries.map { it.title }) {
            assertFalse(t, t.any { it in "()·—" })
            assertTrue(t, t.split(" ").size <= 4)
        }
    }
}
