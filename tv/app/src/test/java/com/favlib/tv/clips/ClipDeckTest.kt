package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.time.LocalDate

class ClipDeckTest {
    private val today = LocalDate.of(2026, 12, 25)   // a Friday
    private val people = listOf(
        Performer(id = "a", name = "Alina Vale", fav = true, birth = "1995-01-01"), Performer(id = "b", name = "Mira Stone", rating = 4.0, birth = "1994-01-01"),
        Performer(id = "low", name = "Nora Hill", birth = "1994-01-01"), Performer(id = "young", name = "X", fav = true, birth = "2010-01-01"),
    )
    private fun clip(id: String, who: String, date: String = "2026-12-24", title: String = "", w: Int = 720, h: Int = 1280) =
        Clip(id = id, url = "https://m.example/$id.mp4", thumb = "https://i.example/${id.first()}.jpg", src = "x", who = listOf(who), date = date, title = title, dur = 20.0, w = w, h = h)
    private fun input(phone: List<Clip>, marks: Map<String, ClipMark> = emptyMap(), works: List<Work> = emptyList(), tab: Int = ClipTab.ALL, focus: ClipFocus? = null, ignored: Set<String> = emptySet()) =
        FeedInput(people, works, phone, marks, tab, today = today, focus = focus, ignored = ignored, pics = { 0x0F0F33CC55AAF00FL.rotateLeft(it.substringAfterLast('/').first().code) })
    private fun ids(l: List<Clip>?) = l?.map { it.id }

    @Test
    fun theSameClipOfTwoAccountsIsShownOnceAndMarkedOnce() {
        val phone = listOf(clip("k1", "a", w = 360, h = 640), clip("k2", "a"), clip("m1", "b"))
        val feed = ClipFeed.build(input(phone))
        assertEquals(setOf("k2", "m1"), ids(feed)!!.toSet())
        assertEquals(mapOf("k2" to listOf("k1")), ClipFeed.copies(input(phone)).mapValues { ids(it.value) })
        // the copy he saw counts for the one that is shown: it comes after what is new
        assertEquals(listOf("m1", "k2"), ids(ClipFeed.build(input(phone, mapOf("k1" to ClipMark(seen = 5, updated = 5))))))
        // what he saved stays under its own name
        assertEquals(listOf("k1"), ids(ClipFeed.build(input(phone, mapOf("k1" to ClipMark(save = true, updated = 5)), tab = ClipTab.SAVED))))
    }

    @Test
    fun sessionAndTurnedAwayPerformers() {
        val phone = listOf(clip("k", "a"), clip("m", "b"), clip("p", "low", title = "a day outdoors #massage"))
        assertEquals(listOf("m"), ids(ClipFeed.build(input(phone, focus = ClipFocus("pf", "b", "")))))
        assertEquals(listOf("p"), ids(ClipFeed.build(input(phone, focus = ClipFocus("tg", "massage", "")))))
        assertEquals(setOf("k", "p"), ids(ClipFeed.build(input(phone, ignored = setOf("b"))))!!.toSet())
        assertEquals("he asked for her himself", listOf("m"), ids(ClipFeed.build(input(phone, focus = ClipFocus("pf", "b", ""), ignored = setOf("b")))))
        assertEquals(emptyList<String>(), ids(ClipFeed.build(input(listOf(clip("y", "a", title = "only 16 years old"))))))
    }

    @Test
    fun digestIsForHisPerformersOnItsDays() {
        val phone = listOf(clip("c", "a"), clip("e", "a"), clip("g", "b"), clip("i", "low"), clip("q", "young"), clip("s", "b", date = "2026-12-01"), clip("t", "b", date = "2026-12-25"))
        val d = ClipDeck.digest(input(phone), today.atTime(9, 0))
        assertEquals("2026-12-25", d?.week)
        assertEquals(setOf("c", "e", "g", "t"), ids(d?.clips)?.toSet())
        assertEquals(80, d?.seconds)
        assertNull(ClipDeck.digest(input(phone), today.minusDays(1).atTime(20, 0)))
        assertNull(ClipDeck.digest(input(phone, listOf("c", "e").associateWith { ClipMark(seen = 9, updated = 9) }), today.atTime(20, 0)))
    }

    @Test
    fun savedGroupsHaveNames() {
        val phone = listOf(clip("c", "a"), clip("e", "b"), clip("g", "a"))
        val marks = phone.mapIndexed { i, c -> c.id to ClipMark(save = true, updated = 10L - i) }.toMap()
        assertEquals(listOf("Alina Vale" to listOf("c", "g"), "Mira Stone" to listOf("e")), ClipDeck.saved(input(phone, marks), ClipGroups.By.WHO).map { it.title to ids(it.clips) })
        assertEquals(listOf("بدون الوسم"), ClipDeck.saved(input(phone, marks), ClipGroups.By.TAG).map { it.title })
    }

    @Test
    fun workPageShelf() {
        val w = Work(key = "w", t = "Golden Garden Party", d = "2026-12-10", who = listOf("a"), tr = "https://t.example/w.mp4")
        val near = Work(key = "n", t = "Late Night Library", d = "2026-12-20", who = listOf("a"), tr = "https://t.example/n.mp4", p = "https://i.example/n.jpg")
        val far = near.copy(key = "f", d = "2025-01-01", tr = "https://t.example/f.mp4", p = "https://i.example/f.jpg")
        val l = ClipDeck.around(w, input(listOf(clip("c", "a"), clip("e", "b"), clip("g", "a", date = "2025-02-02", title = "Golden Garden Party soon")), works = listOf(w, near, far)))
        assertEquals("its own trailer plays on the page already", listOf("g", "tr:n", "c"), ids(l))
    }
}
