package com.favlib.tv.data

import org.junit.Assert.*
import org.junit.Test

class MomentsTest {
    private val hour = 3600_000L
    private fun item(k: String, vararg m: Pair<String, Moment>, title: String = "T") = MomentItem(WatchItem(k, title), mapOf(*m))

    @Test fun theNewerStampWinsSecondBySecond() {
        val a = mapOf("k" to item("k", "10" to Moment(true, 5), "20" to Moment(true, 5)))
        val b = mapOf("k" to item("k", "10" to Moment(false, 6), "20" to Moment(false, 5), "30" to Moment(true, 1), "x" to Moment(true, 9), "-4" to Moment(true, 9)))
        val m = MomentRules.merge(a, b)
        assertEquals(m.mapValues { it.value.m }, MomentRules.merge(b, a).mapValues { it.value.m.filterKeys { k -> k.toIntOrNull()?.let { it >= 0 } == true } })
        assertEquals(listOf(20, 30), MomentRules.on(m["k"]))
        assertEquals(setOf("10", "20", "30"), m["k"]!!.m.keys)
        assertEquals(m, MomentRules.merge(m, m))
    }

    @Test fun onlyWhatThePhoneLacksGoesBack() {
        val ours = mapOf("k" to item("k", "10" to Moment(true, 5), "20" to Moment(true, 7)), "n" to item("n", "1" to Moment(true, 1)))
        val g = MomentRules.give(ours, mapOf("k" to item("k", "10" to Moment(true, 5), "20" to Moment(true, 6))))
        assertEquals(setOf("20"), g["k"]!!.m.keys); assertTrue("n" in g)
        assertTrue(MomentRules.give(ours, ours).isEmpty())
    }

    @Test fun capsKeepTheNewest() {
        val many = MomentRules.merge(emptyMap(), mapOf("k" to MomentItem(WatchItem("k"), (0 until 90).associate { "$it" to Moment(true, it.toLong()) })))
        assertEquals(MomentRules.PER_ITEM, many["k"]!!.m.size); assertTrue("89" in many["k"]!!.m); assertFalse("5" in many["k"]!!.m)
        val items = MomentRules.merge(emptyMap(), (0 until 450).associate { "k$it" to item("k$it", "1" to Moment(true, it.toLong())) })
        assertEquals(MomentRules.ITEMS, items.size); assertTrue("k449" in items)
    }

    @Test fun theListIsNewestFirstAndAdultsOnly() {
        val all = mapOf("a" to MomentItem(WatchItem("a", performerIds = listOf("ok")), mapOf("5" to Moment(true, 1), "9" to Moment(true, 3), "7" to Moment(false, 9))),
            "b" to MomentItem(WatchItem("b", performerIds = listOf("ok", "minor")), mapOf("5" to Moment(true, 8))))
        assertEquals(listOf(9, 5), MomentRules.list(all) { who -> who.all { it == "ok" } }.map { it.sec })
    }

    @Test fun aPlayIsRealWatching() {
        assertTrue(PlayRules.counts(1_080, 1_800, false)); assertFalse(PlayRules.counts(1_000, 1_800, false))
        assertFalse("jumped to the end", PlayRules.counts(20, 1_800, true)); assertTrue(PlayRules.counts(200, 1_800, true)); assertTrue(PlayRules.counts(60, 100, true))
        assertFalse(PlayRules.counts(50, 0, true))
    }

    @Test fun playsWithinSixHoursAreOne() {
        assertEquals(listOf(hour, 8 * hour), PlayRules.join(listOf(hour), listOf(3 * hour, 8 * hour, 0)))
        val a = mapOf("k" to listOf(10 * hour)); val b = mapOf("k" to listOf(hour, 11 * hour), "" to listOf(5L), "n" to listOf(7L))
        val m = PlayRules.merge(a, b)
        assertEquals(listOf(hour, 10 * hour), m["k"]); assertEquals(setOf("k", "n"), m.keys); assertEquals(m, PlayRules.merge(b, a)); assertEquals(m, PlayRules.merge(m, b))
        assertEquals(PlayRules.PER_KEY, PlayRules.join(List(80) { (it + 1) * 7 * hour }, emptyList()).size)
        assertEquals(setOf("n"), PlayRules.give(m, mapOf("k" to m["k"]!!)).keys)
    }
}
