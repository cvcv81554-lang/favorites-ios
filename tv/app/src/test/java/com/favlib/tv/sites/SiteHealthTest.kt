package com.favlib.tv.sites

import org.junit.Assert.*
import org.junit.Test

class SiteHealthTest {
    private val hour = 3600_000L
    private fun empties(n: Int, every: Long, others: Boolean = true, from: SiteLog = SiteLog()): Pair<SiteLog, Long> {
        var l = from; var t = 1_000_000L
        repeat(n) { l = HealthRules.searched(l, SiteState.EMPTY, 0, 0, "", others, t); t += every }
        return l to t
    }

    @Test fun stoppedOnlyAfterManyTriesOverDays() {
        val (quick, t1) = empties(40, 60_000)
        assertNull("forty in one evening say nothing", HealthRules.useless(quick, true, t1))
        val (slow, t2) = empties(HealthRules.DRY, 3 * hour)
        assertNotNull(HealthRules.useless(slow, false, t2))
        assertNull(HealthRules.useless(slow.copy(keep = true), true, t2))
        val hit = HealthRules.searched(slow, SiteState.OK, 3, 1, "", true, t2)
        assertEquals(0, hit.dry); assertNull(HealthRules.useless(hit, true, t2))
    }

    @Test fun aDeadNetworkBlamesNobody() {
        val (l, t) = empties(60, 3 * hour, others = false)
        assertEquals(0, l.dry); assertNull(HealthRules.useless(l, true, t))
    }

    @Test fun neverPlays() {
        var l = SiteLog(asks = 10, hits = 9, results = 90); var t = 0L
        repeat(HealthRules.DEAD) { t += 6 * hour; l = HealthRules.played(l, false, 9_000, 0, t) }
        assertNotNull(HealthRules.useless(l, true, t)); assertNull("others don't play either", HealthRules.useless(l, false, t))
        assertEquals(SiteGrade.BAD, HealthRules.grade(l))
        val back = HealthRules.revive(l.copy(paused = t), t)
        assertEquals(HealthRules.DEAD - 2, back.dead); assertEquals(0L, back.paused)
        assertEquals(0, HealthRules.played(back, true, 3_000, 1080, t).dead)
    }

    @Test fun weekly() {
        val l = SiteLog(paused = 1_000)
        assertFalse(HealthRules.due(l, 6 * 24 * hour)); assertTrue(HealthRules.due(l, 8 * 24 * hour))
        assertFalse(HealthRules.due(l.copy(retried = 8 * 24 * hour), 9 * 24 * hour))
    }

    @Test fun gradesAndNumbers() {
        assertEquals(SiteGrade.NEW, HealthRules.grade(SiteLog(asks = 1, hits = 1)))
        assertEquals(SiteGrade.GOOD, HealthRules.grade(SiteLog(asks = 10, hits = 8, plays = 5)))
        assertEquals(SiteGrade.WEAK, HealthRules.grade(SiteLog(asks = 10, hits = 2)))
        assertEquals(SiteGrade.BAD, HealthRules.grade(SiteLog(asks = 9)))
        assertEquals(SiteGrade.PAUSED, HealthRules.grade(SiteLog(asks = 10, hits = 9, paused = 1)))
        val l = SiteLog(results = 40, whole = 10, plays = 2, ms = 7_000, heights = listOf(480, 1080, 720))
        assertEquals(720, HealthRules.height(l)); assertEquals(25, HealthRules.wholeShare(l)); assertEquals(3_500L, HealthRules.startMs(l))
    }

    @Test fun countersStayBounded() {
        var l = SiteLog(); repeat(5_000) { l = HealthRules.searched(l, SiteState.OK, 30, 10, "", true, it.toLong()); l = HealthRules.played(l, it % 3 != 0, 4_000, 720, it.toLong()) }
        assertTrue(l.asks < 200 && l.plays + l.broken < 100 && l.heights.size <= 9)
        assertEquals(33, HealthRules.wholeShare(l))
    }
}
