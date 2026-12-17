package com.favlib.tv.data

import org.junit.Assert.assertEquals
import org.junit.Test

class ReviewCountsTest {

    @Test
    fun countsPerformersPerGroup() {
        val ps = listOf(
            Performer("a", flags = listOf("foreignPhoto", "sharedPhoto", "careerSource")),
            Performer("b", flags = listOf("autoAdded")),
            Performer("c", flags = listOf("wrongRecord")),
            Performer("d"),
            Performer("e", flags = listOf("someFutureFlag")),
        )
        val c = ReviewCounts.of(ps)
        assertEquals(2, c.photos)
        assertEquals(1, c.identity)
        assertEquals(1, c.career)
        assertEquals(4, c.total)
    }

    @Test
    fun decodesNewOptionalFieldsAndOldPayloads() {
        val json = DataJson.json
        val p = json.decodeFromString(Performer.serializer(), """{"id":"a","careerSrc":"معتزلة حسب StashDB (2019)","flags":["faceMismatch"]}""")
        assertEquals("معتزلة حسب StashDB (2019)", p.careerSrc)
        assertEquals(listOf("faceMismatch"), p.flags)
        val old = json.decodeFromString(Performer.serializer(), """{"id":"b","status":"active"}""")
        assertEquals("", old.careerSrc)
        assertEquals(emptyList<String>(), old.flags)
    }
}
