package com.favlib.tv.data

import com.favlib.tv.sync.Merge
import org.junit.Assert.assertEquals
import org.junit.Test

class HistoryCapTest {
    @Test
    fun parseKeepsKnownOptions() {
        assertEquals(250, HistoryCap.parse(null))
        assertEquals(250, HistoryCap.parse(123))
        assertEquals(250, HistoryCap.parse(-1))
        assertEquals(1000, HistoryCap.parse(1000))
        assertEquals(HistoryCap.UNLIMITED, HistoryCap.parse(0))
        assertEquals(listOf(250, 500, 1000, 2000, 0), HistoryCap.OPTIONS)
    }

    @Test
    fun limitAndLabel() {
        assertEquals(Int.MAX_VALUE, HistoryCap.limit(HistoryCap.UNLIMITED))
        assertEquals(500, HistoryCap.limit(500))
        assertEquals(250, HistoryCap.limit(77))
        assertEquals("بدون حد", HistoryCap.label(0))
        assertEquals("2000", HistoryCap.label(2000))
    }

    @Test
    fun capKeepsNewest() {
        val h = (1..600).associate { i -> "k$i" to WatchProgress(item = WatchItem(key = "k$i"), updated = i.toDouble()) }
        assertEquals(250, Merge.capHistory(h, HistoryCap.limit(250)).size)
        assertEquals(500, Merge.capHistory(h, HistoryCap.limit(500)).size)
        assertEquals(600, Merge.capHistory(h, HistoryCap.limit(HistoryCap.UNLIMITED)).size)
        assertEquals(true, Merge.capHistory(h, 250).containsKey("k600"))
        assertEquals(false, Merge.capHistory(h, 250).containsKey("k1"))
    }
}
