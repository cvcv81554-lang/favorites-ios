package com.favlib.tv.ui.games

import com.favlib.tv.data.Performer
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate
import kotlin.random.Random

class GameRulesTest {
    private val today = LocalDate.of(2026, 12, 23)
    private fun p(i: Int, birth: String = "1998-01-01") = Performer("p$i", "Name $i", photos = listOf("https://e.com/$i.jpg"), birth = birth, country = if (i % 2 == 0) "CZ" else "US")
    private val pool = List(12) { p(it) }

    @Test fun onlyConfirmedAdultsPlay() {
        val l = GameRules.players(listOf(p(1), p(2, "2015-01-01"), p(3, ""), p(4).copy(photos = emptyList()), p(1)), today)
        assertEquals(listOf("p1"), l.map { it.id })
    }

    @Test fun aQuestionHasFourDifferentNamesAndTheAnswer() {
        repeat(50) { n ->
            val q = GameRules.question(pool, listOf("p1"), Random(n))!!
            assertEquals(4, q.names.map { it.name }.toSet().size); assertTrue(q.who in q.names); assertNotEquals("p1", q.who.id)
            assertEquals((0 until GameRules.TILES).toList(), q.order.sorted())
        }
        assertNull(GameRules.question(pool.take(3), emptyList(), Random(1)))
        assertNull("four with the same name", GameRules.question(pool.map { it.copy(name = "Same") }, emptyList(), Random(1)))
    }

    @Test fun soonerIsWorthMore() {
        assertTrue(GameRules.points(1) > GameRules.points(8)); assertEquals(1, GameRules.points(GameRules.STEPS)); assertEquals(GameRules.TILES, GameRules.open(GameRules.STEPS))
        var s = GameRules.answered(GameStats(), true, 1); s = GameRules.answered(s, true, 5)
        assertEquals(2, s.streak); s = GameRules.answered(s, false, 1); assertEquals(0, s.streak); assertEquals(2, s.best); assertEquals(3, s.asked)
    }

    @Test fun duels() {
        repeat(50) { n -> val (a, b) = GameRules.pair(pool, GameStats(), setOf("p1", "p2"), Random(n))!!; assertNotEquals(a.id, b.id); assertNotEquals(setOf("p1", "p2"), setOf(a.id, b.id)) }
        assertNotNull("only two: the same pair again", GameRules.pair(pool.take(2), GameStats(), setOf("p0", "p1"), Random(1))); assertNull(GameRules.pair(pool.take(1), GameStats(), emptySet(), Random(1)))
        var s = GameStats(); repeat(3) { s = GameRules.won(s, "p1", "p2") }
        assertEquals(listOf("p1", "p2"), GameRules.table(s)); assertEquals(3, s.duels)
        assertEquals(2 * GameRules.START, s.elo.values.sum(), 0.01)
        assertTrue(GameRules.table(GameRules.won(GameStats(), "p1", "p2")).isEmpty())
    }
}
