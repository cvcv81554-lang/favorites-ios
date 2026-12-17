package com.favlib.tv.ui

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as the phone's WorksBrowseTests. Today = Wednesday 10 June 2026. */
class WorksBrowseTest {
    private val today = "2026-06-10"
    private val byId = mapOf(
        "fav" to Performer(id = "fav", name = "Anna Fav", fav = true),
        "other" to Performer(id = "other", name = "Bella Other", aliases = "B. O."),
    )
    private val works = listOf(
        Work(key = "1", t = "Beach Day", s = "Studio X", d = "2026-06-08", du = 30, tg = listOf("Outdoor"), who = listOf("fav")),
        Work(key = "2", t = "Night Out", s = "Studio Y", d = "2026-06-01", du = 50, seen = true, wd = "2026-06-02", r = 5, who = listOf("fav")),
        Work(key = "3", t = "Coming Soon", s = "Studio X", d = "2026-06-15", du = 20, who = listOf("fav")),
        Work(key = "4", t = "Studio Tour", s = "studio x", d = "2026-05-20", du = 40, tg = listOf("outdoor", "Tour"), seen = true, wd = "2026-05-21", who = listOf("other")),
        Work(key = "5", t = "Old One", y = "2019", q = true, fav = true, who = listOf("other")),
    )
    private val b = WorkBrowser(works, today, byId)
    private fun titles(f: WorkFilter) = b.run(f).items.map { it.t }

    @Test fun shelvesAndCounts() {
        assertEquals(listOf("Beach Day", "Night Out", "Studio Tour", "Old One"), titles(WorkFilter()))
        assertEquals(listOf("Coming Soon"), titles(WorkFilter(shelf = WorkShelf.UPCOMING)))
        assertEquals(listOf("Beach Day", "Old One"), titles(WorkFilter(shelf = WorkShelf.UNSEEN)))
        assertEquals(listOf("Beach Day"), titles(WorkFilter(shelf = WorkShelf.FROM_FAVS)))
        assertEquals(listOf("Studio Tour"), titles(WorkFilter(shelf = WorkShelf.TO_RATE)))
        assertEquals(listOf("Old One"), titles(WorkFilter(shelf = WorkShelf.QUEUE)))
        assertEquals(4, b.counts[WorkShelf.LATEST])
        assertEquals(2, b.counts[WorkShelf.SEEN])
        assertEquals(WorkShelf.QUEUE, WorkShelf.fromTab(1))
    }

    @Test fun searchFacetsAndLength() {
        assertEquals(listOf("Studio Tour"), titles(WorkFilter(query = "bella tour")))
        assertEquals(2, b.run(WorkFilter(query = "b. o.")).items.size)
        assertEquals(listOf("Beach Day", "Studio Tour"), titles(WorkFilter(studio = "STUDIO X")))
        assertEquals(listOf("Beach Day", "Studio Tour"), titles(WorkFilter(tag = "outdoor")))
        assertEquals(2, b.run(WorkFilter(performerId = "fav")).items.size)
        assertEquals(listOf("Night Out"), titles(WorkFilter(length = WorkLength.LONG)))
        assertEquals(3, b.studios.first().count)
        assertEquals(3, b.performers.first { it.id == "fav" }.count)
        assertEquals("Anna Fav", b.cast(works[0]))
    }

    @Test fun sortAndSections() {
        assertEquals(listOf("Beach Day", "Studio Tour", "Night Out", "Old One"), titles(WorkFilter(sort = WorkSort.SHORTEST)))
        assertEquals("Old One", titles(WorkFilter(sort = WorkSort.OLDEST)).first())
        assertEquals(listOf("Night Out", "Studio Tour"), titles(WorkFilter(shelf = WorkShelf.SEEN)))
        val w = b.run(WorkFilter(grouping = WorkGrouping.WEEK)).sections
        assertEquals(listOf("هالأسبوع", "الأسبوع الماضي"), w.take(2).map { it.title })
        assertEquals("بدون تاريخ", w.last().title)
        assertEquals(listOf("هالشهر", "الشهر الماضي", "2019"), b.run(WorkFilter(grouping = WorkGrouping.MONTH)).sections.map { it.title })
        assertEquals("الأسبوع الجاي", b.run(WorkFilter(shelf = WorkShelf.UPCOMING, grouping = WorkGrouping.WEEK)).sections.first().title)
        assertEquals(1, b.run(WorkFilter(sort = WorkSort.MY_RATING, grouping = WorkGrouping.WEEK)).sections.size)
        assertEquals(2, clipSections(w, 2).sumOf { it.items.size })
    }

    @Test fun datesCountdownAndMinutes() {
        assertEquals("26 نوفمبر 2026", workDateLabel("2026-11-26"))
        assertEquals("2019", workDateLabel("2019"))
        assertEquals(5, daysUntilDate("2026-06-15", today))
        assertNull(daysUntilDate("2026", today))
        assertEquals("ينزل بكرة", countdownLabel(1))
        assertEquals("بعد 5 أيام", countdownLabel(5))
        assertEquals(31, Work(key = "x", du = 1860).minutes)
        assertEquals(30, Work(key = "y", du = 30).minutes)
    }

    @Test fun similarAndStudio() {
        val sim = similarWorks(works[0], works, today)
        assertEquals("Night Out", sim.first().t)
        assertFalse(sim.any { it.t == "Coming Soon" || it.key == "1" })
        assertTrue(studioWorks(works[0], works).all { it.s.lowercase() == "studio x" && it.key != "1" })
    }
}
