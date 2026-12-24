package com.favlib.tv.player

import org.junit.Assert.*
import org.junit.Test

class ChannelTest {
    private val day = 24 * 3600_000L
    private val now = 100 * day
    private fun v(id: String, who: String, score: Double = 0.0, words: Set<String> = emptySet()) = ChannelVideo(id, id, id, listOf(who), score, words)
    private fun pick(pool: List<ChannelVideo>, log: Map<String, Long> = emptyMap(), recent: List<ChannelVideo> = emptyList(), turned: List<ChannelVideo> = emptyList(), chance: Double = 0.0) =
        ChannelRules.pick(pool, log, recent, turned, now) { chance }?.id

    @Test fun hisTasteFirst() = assertEquals("b", pick(listOf(v("a", "1", 0.1), v("b", "2", 0.6))))

    @Test fun anotherPerformerAfterEachVideo() {
        val a = v("a", "1", 0.9); val a2 = v("a2", "1", 0.8); val b = v("b", "2", 0.2)
        assertEquals("b", pick(listOf(a, a2, b), recent = listOf(a)))
        // her own channel: nobody else is there
        assertEquals("a2", pick(listOf(a, a2), recent = listOf(a)))
    }

    @Test fun nothingComesBackWithinDays() {
        val pool = listOf(v("a", "1", 0.9), v("b", "2"))
        assertEquals("b", pick(pool, log = mapOf("a" to now - 3 * day)))
        assertEquals("a", pick(pool, log = mapOf("a" to now - 11 * day)))
        // everything rests: the one resting longest, never one from today
        assertEquals("b", pick(pool, log = mapOf("a" to now - 2 * day, "b" to now - 5 * day)))
        assertNull(pick(pool, log = mapOf("a" to now - 1_000, "b" to now - 2_000)))
        assertNull(pick(emptyList()))
    }

    @Test fun turnedDownMovesAwayFromItsKind() {
        val no = v("x", "1", words = setOf("beach", "massage"))
        assertEquals("c", pick(listOf(v("a", "1", 0.4), v("b", "2", 0.3, setOf("beach", "massage")), v("c", "3", 0.1)), turned = listOf(no)))
    }
}
