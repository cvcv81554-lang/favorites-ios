package com.favlib.tv.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TouchThrottleTest {

    @Test
    fun atMostOncePer20sPerItem() {
        val t = TouchThrottle(20_000)
        assertTrue(t.shouldTouch("a", 1_000))
        assertFalse(t.shouldTouch("a", 11_000))
        assertTrue(t.shouldTouch("b", 11_000))      // other item: own window
        assertFalse(t.shouldTouch("a", 20_999))
        assertTrue(t.shouldTouch("a", 21_000))
    }

    @Test
    fun resetTouchesAtOnce() {
        val t = TouchThrottle(20_000)
        assertTrue(t.shouldTouch("a", 1_000))
        t.reset("a")
        assertTrue(t.shouldTouch("a", 2_000))
    }

    @Test
    fun clockGoingBackDoesNotBlock() {
        val t = TouchThrottle(20_000)
        assertTrue(t.shouldTouch("a", 50_000))
        assertTrue(t.shouldTouch("a", 10_000))
    }

    @Test
    fun onlyAPlayingSameItemCountsAsWhilePlaying() {
        val item = WatchItem(key = "k")
        assertTrue(TouchThrottle.isWhilePlaying(NowPlaying(item = item, playing = true), "k"))
        assertFalse(TouchThrottle.isWhilePlaying(NowPlaying(item = item, playing = false), "k"))
        assertFalse(TouchThrottle.isWhilePlaying(NowPlaying(item = item, playing = true), "other"))
        assertFalse(TouchThrottle.isWhilePlaying(null, "k"))
    }
}
