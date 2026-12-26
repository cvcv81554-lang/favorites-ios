package com.favlib.tv.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/** The same cases as the phone's TakesTests.swift. */
class TakesTest {
    private val day = 86_400_000L
    private val t0 = 1_780_000_000_000L   // 28 May 2026
    private val today = LocalDate.of(2026, 5, 28)
    private val r = TakeRules
    private fun rows(vararg w: Work) = w.map { TakeRules.Row(it, listOf(it.key)) }
    private fun k(s: String) = listOf(s)

    @Test fun fieldsMergeAlone() {
        val a = r.set(emptyMap(), k("k"), r.REDO, "1", t0)
        val b = r.set(r.set(emptyMap(), k("k"), r.HEAT, "4.5", t0 + 1), k("k"), r.REDO, "0", t0 + 5)
        val x = r.merge(a, b)
        assertEquals(x, r.merge(b, a)); assertEquals(false, r.redo(x, k("k"))); assertEquals(4.5, r.heat(x, k("k")), 0.0); assertNull(r.redo(x, k("z")))
        assertEquals(x, r.read(r.json(x)))
        assertEquals(0.0, r.heat(r.open(x), k("k")), 0.0); assertEquals(false, r.redo(r.open(x), k("k")))
        assertEquals(0.0, r.heat(r.set(x, k("k"), r.HEAT, "", t0), k("k")), 0.0)   // a clock that is behind
        assertTrue(r.give(x, x).isEmpty()); assertEquals(setOf(r.HEAT, r.REDO), r.give(x, a).getValue("k").keys)
    }

    @Test fun likesAndHistory() {
        var m = r.toggleLike(r.toggleLike(emptyMap(), k("k"), "her", t0), k("k"), "#Beach", t0)
        assertEquals(listOf("her", "#Beach"), r.likes(m, k("k")))
        m = r.toggleLike(r.toggleLike(m, k("k"), "her", t0), k("k"), "#Beach", t0)
        assertTrue(r.likes(m, k("k")).isEmpty())
        var h = r.rated(emptyMap(), k("k"), 4.0, 3.0, t0)
        h = r.rated(r.rated(h, k("k"), 4.5, 4.0, t0 + 60_000), k("k"), 2.0, 4.5, t0 + day)
        assertEquals(listOf(1L to 3.0, t0 + 60_000 to 4.5, t0 + day to 2.0), r.history(h, k("k")))
    }

    @Test fun spotAndMinutesFollowTheMark() {
        var m = r.set(r.set(emptyMap(), k("k"), r.spot(t0), "1390|site:https://a.com/1", t0), k("k"), r.minutes(t0), "23", t0)
        assertEquals(1390 to "site:https://a.com/1", r.spotOf(m, k("k"), t0))
        m = r.move(m, k("k"), t0, 2019, t0 + 1)
        assertNull(r.spotOf(m, k("k"), t0)); assertEquals(1390, r.spotOf(m, k("k"), 2019)?.first); assertEquals("23", r.get(m, k("k"), r.minutes(2019)))
        assertTrue(r.open(m).isEmpty())
    }

    @Test fun redoWaits() {
        val l = rows(Work("A", seen = true), Work("B", seen = true), Work("C", seen = true), Work("D", seen = true))
        var m: TakeMap = emptyMap()
        for (x in listOf("A", "B", "C")) m = r.set(m, k(x), r.REDO, "1", t0)
        m = r.set(m, k("D"), r.REDO, "0", t0)
        assertEquals(listOf("C", "B"), r.redoNow(l, m, { mapOf("A" to t0 - 10 * day, "B" to t0 - 50 * day)[it.key] ?: 0L }, t0).map { it.key })
    }

    @Test fun bonusIsSmall() {
        val l = rows(Work("A", s = "North", tg = listOf("Beach"), who = listOf("a", "b")), Work("B", tg = listOf("Beach"), who = listOf("a")))
        var m = r.set(emptyMap(), k("A"), r.HER, "b", t0)
        for ((key, x) in listOf("A" to "her", "A" to "photo", "B" to "her", "B" to "#Beach")) m = r.toggleLike(m, k(key), x, t0)
        val o = r.bonus(l, m)
        assertEquals(0.1, o["pf:b"]!!, 1e-9); assertEquals(0.1, o["pf:a"]!!, 1e-9); assertEquals(0.1, o["tg:beach"]!!, 1e-9); assertEquals(0.05, o["st:north"]!!, 1e-9)
    }

    @Test fun doubtOnceAWeek() {
        val l = rows(Work("Loved", r = 5, seen = true, wd = "2025-01-02"), Work("Fine", r = 3, seen = true, wd = "2025-01-02"), Work("Fresh", r = 5, seen = true, wd = "2026-05-20"), Work("Bad", r = 1, seen = true, wo = "old"))
        var m: TakeMap = emptyMap()
        assertEquals("Bad", r.doubt(l, m, t0, today)?.w?.key)
        m = r.set(r.set(m, k("Bad"), r.KEEP, "1", t0), r.ASKED, r.KEEP, "1", t0)
        assertNull(r.doubt(l, m, t0 + 6 * day, today))
        assertEquals("Loved", r.doubt(l, m, t0 + 8 * day, today)?.w?.key)
        assertNull(r.doubt(l, r.rated(m, k("Loved"), 5.0, 5.0, t0 + 8 * day), t0 + 9 * day, today))
    }

    @Test fun unratedKeepsThePlace() {
        val l = rows(Work("A", seen = true, wd = "2026-05-01"), Work("B", seen = true, wo = "old"), Work("C", seen = true, wd = "2026-04-01"), Work("D", seen = true, wd = "2026-05-02", r = 4))
        assertEquals(listOf("A", "C", "B"), r.unrated(l, emptyMap()).map { it.w.key })
        assertEquals(listOf("C", "B", "A"), r.unrated(l, r.set(emptyMap(), k("A"), r.SKIP, "1", t0)).map { it.w.key })
    }

    @Test fun strongest() {
        val ws = List(4) { Work("a$it", seen = true, who = listOf("a")) } + List(6) { Work("b$it", seen = true, who = listOf("b")) } + Work("c", seen = true, who = listOf("c"))
        val rows = listOf("a0", "a1", "a2", "b0", "c").map { x -> FxRow(ws.first { it.key == x }, listOf(t0)) }
        val s = Strong.of(ws, rows)
        assertEquals(listOf("a"), s.map { it.id }); assertEquals(3, s[0].hits); assertEquals(4, s[0].seen); assertTrue(s[0].lift > 0.1)
        assertTrue(r.bonus(emptyList(), emptyMap(), s).getValue("pf:a") <= 0.4)
        assertTrue(Strong.of(ws.take(3), rows).isEmpty())
    }

    /** The private fields neither come nor go while the mark is off here. */
    @Test fun privateFieldsNeedTheSwitch() {
        val both = r.set(r.set(emptyMap(), k("k"), r.REDO, "1", t0), k("k"), r.HEAT, "5", t0)
        try {
            Fx.put(emptyMap(), false); Takes.put(emptyMap())
            Takes.exchange(r.json(both))
            assertEquals(setOf(r.REDO), Takes.all.value["k"]?.keys)
            Takes.put(both)
            assertNull(r.read(Takes.exchange(r.json(emptyMap())))["k"]?.get(r.HEAT))
            Fx.put(emptyMap(), true)
            assertEquals("5", r.read(Takes.exchange(r.json(emptyMap())))["k"]?.get(r.HEAT)?.v)
        } finally { Fx.put(emptyMap(), false); Takes.put(emptyMap()) }
    }
}
