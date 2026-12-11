package com.favlib.tv.data

import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.TimeZone

class EditLogicTest {

    private val riyadh = TimeZone.getTimeZone("Asia/Riyadh")
    // 2025-12-10 22:30 UTC = 2025-12-11 01:30 in Riyadh
    private val ts = 1765405800000L

    private fun snap() = LibrarySnapshot(
        rev = 1,
        performers = listOf(Performer(id = "p1", rating = 3.0), Performer(id = "p2")),
        works = listOf(
            Work(key = "w1", q = true, who = listOf("p1")),
            Work(key = "w2", seen = true, wd = "2025-01-01", r = 3),
        ),
    )

    @Test
    fun seenTrueSetsDayAndClearsQueue() {
        val out = EditLogic.apply(snap(), EditLogic.workSeen("w1", true, ts), riyadh)
        val w = out.works.first { it.key == "w1" }
        assertTrue(w.seen)
        assertEquals("2025-12-11", w.wd)
        assertFalse(w.q)
    }

    @Test
    fun seenFalseClearsDay() {
        val out = EditLogic.apply(snap(), EditLogic.workSeen("w2", false, ts), riyadh)
        val w = out.works.first { it.key == "w2" }
        assertFalse(w.seen)
        assertEquals("", w.wd)
    }

    @Test
    fun ratingsAndFavourites() {
        var s = snap()
        s = EditLogic.apply(s, EditLogic.workRating("w2", 9, ts))
        s = EditLogic.apply(s, EditLogic.performerRating("p1", 4.26, ts))
        s = EditLogic.apply(s, EditLogic.performerFav("p2", true, ts))
        assertEquals(5, s.works.first { it.key == "w2" }.r)
        assertEquals(4.5, s.performers.first { it.id == "p1" }.rating, 0.0)
        assertTrue(s.performers.first { it.id == "p2" }.fav)
        assertEquals(0.0, EditLogic.roundRating(-1.0), 0.0)
    }

    @Test
    fun noOpReturnsSameInstance() {
        val s = snap()
        assertSame(s, EditLogic.apply(s, EditLogic.workQueued("w1", true, ts)))
        assertSame(s, EditLogic.apply(s, EditLogic.workQueued("missing", true, ts)))
        assertSame(s, EditLogic.apply(s, Edit("x", ts, "studio", "w1", mapOf("q" to JsonPrimitive(false)))))
    }

    @Test
    fun pendingEditsAreReappliedOnANewSnapshotInTsOrder() {
        val edits = listOf(
            EditLogic.performerFav("p1", true, ts + 2),
            EditLogic.workRating("w1", 2, ts + 1),
            EditLogic.workRating("w1", 4, ts + 3),
        )
        // The phone sends a fresh snapshot that does not contain the TV edits yet.
        val fresh = snap().copy(rev = 2, works = snap().works + Work(key = "w3"))
        val out = EditLogic.applyAll(fresh, edits, riyadh)
        assertEquals(2L, out.rev)
        assertEquals(4, out.works.first { it.key == "w1" }.r)
        assertTrue(out.performers.first { it.id == "p1" }.fav)
        assertEquals(3, out.works.size)
        // Re-applying is idempotent (the phone may already include them).
        assertEquals(out, EditLogic.applyAll(out, edits, riyadh))
    }

    @Test
    fun coalesceKeepsOnlyNewestOfSameField() {
        val a = EditLogic.workSeen("w1", true, ts)
        val b = EditLogic.workQueued("w1", true, ts + 1)
        val c = EditLogic.workSeen("w1", false, ts + 2)
        val d = EditLogic.workSeen("w2", true, ts + 3)
        var pending = emptyList<Edit>()
        for (e in listOf(a, b, c, d)) pending = EditLogic.coalesce(pending, e)
        assertEquals(listOf(b.id, c.id, d.id), pending.map { it.id })
    }

    @Test
    fun editJsonShape() {
        val e = EditLogic.performerRating("p1", 3.5, ts)
        val text = DataJson.json.encodeToString(Edit.serializer(), e)
        val back = DataJson.json.decodeFromString(Edit.serializer(), text)
        assertEquals(e, back)
        assertTrue(text.contains("\"kind\":\"performer\""))
        assertTrue(text.contains("\"set\":{\"rating\":3.5}"))
    }
}
