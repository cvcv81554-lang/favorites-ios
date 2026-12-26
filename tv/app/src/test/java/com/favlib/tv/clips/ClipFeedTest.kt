package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

class ClipFeedTest {
    private val today = LocalDate.of(2026, 12, 11)

    private val performers = listOf(
        Performer(id = "fav", name = "Fav", fav = true, rating = 5.0, birth = "1995-03-03"),
        Performer(id = "mid", name = "Mid", rating = 4.0, birth = "1994-01-01"),
        Performer(id = "low", name = "Low", rating = 0.0, birth = "1993-01-01"),
        Performer(id = "teen", name = "Teen", birth = "2010-05-05"),
        Performer(id = "late", name = "Late", birth = "2000-06-01"),
        Performer(id = "jp", name = "JP", country = "JP", birth = "1990-01-01"),
    )

    private fun work(key: String, who: String, tr: String = "https://cdn.example.com/$key.mp4", d: String = "2020-01-01", r: Int = 0) =
        Work(key = key, t = key, who = listOf(who), tr = tr, d = d, r = r, p = "https://img.example.com/$key.jpg")

    private fun clip(id: String, who: String, src: String = "x", url: String = "https://media.example.com/$id.mp4", date: String = "") =
        Clip(id = id, url = url, src = src, who = listOf(who), date = date)

    private fun build(
        works: List<Work> = emptyList(),
        phone: List<Clip> = emptyList(),
        marks: Map<String, ClipMark> = emptyMap(),
        tab: Int = ClipTab.ALL,
        failed: Set<String> = emptySet(),
    ) = ClipFeed.build(FeedInput(performers, works, phone, marks, tab, failed, seed = 7L, today = today))

    @Test
    fun trailersAreBuiltFromWorksWithHttpsTr() {
        val t = ClipFeed.trailers(listOf(work("w1", "fav"), work("w2", "fav", tr = ""), work("w3", "fav", tr = "http://x/y.mp4")))
        assertEquals(listOf("tr:w1"), t.map { it.id })
        val c = t[0]
        assertEquals("trailer", c.src)
        assertEquals("w1", c.workKey)
        assertEquals("https://img.example.com/w1.jpg", c.thumb)
        assertEquals(listOf("fav"), c.who)
        assertEquals("2020-01-01", c.date)
    }

    @Test
    fun favouritePerformerRanksFirst() {
        val feed = build(works = listOf(work("a", "low"), work("b", "mid"), work("c", "fav")))
        assertEquals("tr:c", feed.first().id)
        assertEquals("tr:a", feed.last().id)
    }

    @Test
    fun likedPerformersGainAffinity() {
        val phone = (1..3).map { clip("liked$it", "low") }
        val marks = phone.associate { it.id to ClipMark(like = true, seen = 1, updated = 5) }
        val feed = build(works = listOf(work("a", "low"), work("b", "mid")), phone = phone, marks = marks)
        // "low" has no rating, but three liked clips of hers lift her trailer above "mid" (rating 4).
        assertEquals("tr:a", feed.first().id)
    }

    @Test
    fun unseenComeBeforeSeen() {
        val marks = mapOf("tr:c" to ClipMark(seen = 1000, updated = 1000))
        val feed = build(works = listOf(work("a", "low"), work("c", "fav")), marks = marks)
        assertEquals(listOf("tr:a", "tr:c"), feed.map { it.id })
    }

    @Test
    fun unreadableBirthBlocksLikeTheLibraryGate() {
        assertTrue(ClipFeed.isMinorOn(Performer(id = "x", name = "X", birth = "unknown"), today))
        assertTrue(ClipFeed.isMinorOn(Performer(id = "y", name = "Y", birth = "1990-13-40"), today))
        assertTrue(ClipFeed.isMinorOn(Performer(id = "z", name = "Z", birth = ""), today))
        assertFalse(ClipFeed.isMinorOn(Performer(id = "w", name = "W", birth = "1990"), today))
    }

    @Test
    fun minorsAreHiddenTodayAndAtTheClipDate() {
        assertTrue(ClipFeed.isMinorOn(performers[3], today))
        val feed = build(
            works = listOf(work("teen", "teen"), work("old", "late", d = "2017-01-01"), work("ok", "late", d = "2019-01-01")),
        )
        // "late" was 16 on 2017-01-01 and 18 on 2019-01-01.
        assertEquals(listOf("tr:ok"), feed.map { it.id })
    }

    @Test
    fun partialBirthDatesAreReadStrictly() {
        // Born "2008": counted as 2008-12-31, so still 17 on 2026-12-11.
        assertEquals(17, ClipFeed.ageOn("2008", today))
        assertEquals(LocalDate.of(2008, 2, 29), ClipFeed.birthDate("2008-02"))
        assertEquals(null, ClipFeed.ageOn("", today))
    }

    @Test
    fun japaneseFailedAndInsecureClipsAreHidden() {
        val phone = listOf(
            clip("jp-host", "fav", url = "https://video.example.jp/a.mp4"),
            clip("jp-perf", "jp"),
            clip("jav", "fav", url = "https://cdn.jav-site.com/a.mp4"),
            clip("http", "fav", url = "http://media.example.com/a.mp4"),
            clip("broken", "fav"),
            clip("good", "fav"),
        )
        val feed = build(phone = phone, failed = setOf("broken"))
        assertEquals(listOf("good"), feed.map { it.id })
    }

    @Test
    fun tabsFilter() {
        val works = listOf(work("a", "fav"), work("b", "mid"))
        val phone = listOf(clip("s1", "mid", src = "instagram"), clip("st", "fav", src = "stash"))
        val marks = mapOf(
            "tr:b" to ClipMark(save = true, updated = 10),
            "s1" to ClipMark(save = true, updated = 20),
        )
        assertEquals(setOf("tr:a", "st"), build(works, phone, marks, ClipTab.FAVS).map { it.id }.toSet())
        assertEquals(listOf("s1"), build(works, phone, marks, ClipTab.SOCIAL).map { it.id })
        assertEquals(listOf("s1", "tr:b"), build(works, phone, marks, ClipTab.SAVED).map { it.id })
        assertEquals(4, build(works, phone, marks, ClipTab.ALL).size)
    }

    @Test
    fun phoneClipWithSameUrlAsTrailerIsKeptOnce() {
        val w = work("a", "fav")
        val phone = listOf(Clip(id = "p1", url = w.tr, src = "stash", who = listOf("fav")))
        assertEquals(listOf("p1"), build(works = listOf(w), phone = phone).map { it.id })
    }

    @Test
    fun shuffleIsStableForASeed() {
        val works = (0 until 20).map { work("w$it", listOf("fav", "mid", "low")[it % 3]) }
        val a = ClipFeed.build(FeedInput(performers, works, emptyList(), emptyMap(), seed = 1L, today = today))
        val b = ClipFeed.build(FeedInput(performers, works, emptyList(), emptyMap(), seed = 1L, today = today))
        assertEquals(a.map { it.id }, b.map { it.id })
        assertEquals(20, a.size)
    }

    @Test
    fun diversifyAvoidsSamePerformerBackToBack() {
        val list = listOf(clip("1", "a"), clip("2", "a"), clip("3", "b"), clip("4", "c"))
        val out = ClipFeed.diversify(list)
        assertEquals(listOf("1", "3", "4", "2"), out.map { it.id })
    }

    @Test
    fun withStartMovesOrInsertsTheClip() {
        val feed = listOf(clip("1", "fav"), clip("2", "mid"), clip("3", "low"))
        assertEquals(listOf("3", "1", "2"), ClipFeed.withStart(feed, "3", null, performers, today).map { it.id })
        val extra = clip("x", "mid")
        assertEquals(listOf("x", "1", "2", "3"), ClipFeed.withStart(feed, "x", extra, performers, today).map { it.id })
        // the clips after it on the phone follow it, each through the gate
        assertEquals(listOf("x", "2", "z", "1", "3"), ClipFeed.withStart(feed, "x", extra, performers, today, line = listOf(clip("2", "mid"), clip("y", "teen"), clip("z", "fav"))).map { it.id })
        // A clip of a minor sent from the phone is not inserted.
        val bad = clip("y", "teen")
        assertEquals(listOf("1", "2", "3"), ClipFeed.withStart(feed, "y", bad, performers, today).map { it.id })
    }

    @Test
    fun theLineFromThePhoneFollowsTheClip() {
        val feed = listOf(clip("1", "fav"), clip("2", "mid"), clip("3", "low"))
        val line = listOf(clip("3", "low"), clip("teen", "teen"), clip("n", "fav"), clip("x", "mid"))
        assertEquals(listOf("x", "3", "n", "1", "2"), ClipFeed.withStart(feed, "x", clip("x", "mid"), performers, today, line).map { it.id })
    }

    @Test
    fun allowedChecksEveryPerformer() {
        val byId = performers.associateBy { it.id }
        assertFalse(ClipFeed.allowed(Clip(id = "g", url = "https://a.example.com/g.mp4", who = listOf("fav", "teen")), byId, today))
        assertFalse(ClipFeed.allowed(Clip(id = "empty", url = "https://a.example.com/e.mp4"), byId, today))
        assertFalse(ClipFeed.allowed(Clip(id = "u", url = "https://a.example.com/u.mp4", who = listOf("unknown")), byId, today))
    }

    @Test
    fun diversifyAlsoSpreadsOneAccount() {
        val list = listOf(
            Clip(id = "a1", url = "https://m.example.com/1.mp4", src = "x", who = listOf("fav"), handle = "acc"),
            Clip(id = "a2", url = "https://m.example.com/2.mp4", src = "x", who = listOf("mid"), handle = "@ACC"),
            Clip(id = "b1", url = "https://m.example.com/3.mp4", src = "x", who = listOf("low"), handle = "other"),
            Clip(id = "c1", url = "https://m.example.com/4.mp4", src = "x", who = listOf("late"), handle = "third"),
        )
        val out = ClipFeed.diversify(list)
        assertEquals("a1", out[0].id)
        // a2 is the same account as a1 (case and "@" ignored): not right after it
        assertTrue(out[1].id != "a2")
        assertEquals(4, out.size)
    }
}
