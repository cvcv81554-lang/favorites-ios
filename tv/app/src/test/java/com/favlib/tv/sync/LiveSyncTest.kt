package com.favlib.tv.sync

import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.DataJson
import com.favlib.tv.data.WatchPrefs
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveSyncTest {

    // ---- clip marks ----

    @Test
    fun clipMarksLargerUpdatedWins() {
        val local = mapOf(
            "a" to ClipMark(like = true, updated = 100),
            "b" to ClipMark(save = true, updated = 300),
        )
        val remote = mapOf(
            "a" to ClipMark(like = false, updated = 200),   // newer: phone wins (unlike)
            "b" to ClipMark(save = false, updated = 250),   // older: TV keeps its save
            "c" to ClipMark(seen = 5, updated = 10),        // only on phone: added
            "" to ClipMark(like = true, updated = 999),     // no id: ignored
        )
        val m = Merge.clipMarks(local, remote)
        assertEquals(setOf("a", "b", "c"), m.keys)
        assertFalse(m.getValue("a").like)
        assertTrue(m.getValue("b").save)
        assertEquals(5L, m.getValue("c").seen)
    }

    @Test
    fun onlyNewerOrMissingMarksGoBack() {
        val sent = mapOf(
            "same" to ClipMark(like = true, updated = 10),
            "older" to ClipMark(like = true, updated = 10),
            "newerOnPhone" to ClipMark(save = true, updated = 50),
        )
        val tv = mapOf(
            "older" to ClipMark(like = false, updated = 20),
            "tvOnly" to ClipMark(seen = 7, updated = 5),
        )
        val merged = Merge.clipMarks(tv, sent)
        val back = com.favlib.tv.clips.ClipMarks.newerThan(merged, sent)
        assertEquals(setOf("older", "tvOnly"), back.keys)
        assertFalse(back.getValue("older").like)
    }

    @Test
    fun marksCapMatchesThePhone() {
        assertEquals(1500, com.favlib.tv.clips.ClipMarks.MAX)
    }

    @Test
    fun changeCounterStartsAtProcessTime() {
        // a restarted TV never lands on a `since` the phone kept from the previous process
        assertTrue(com.favlib.tv.data.RemoteBus.changed.value > 1_600_000_000_000L)
        val before = com.favlib.tv.data.RemoteBus.changed.value
        com.favlib.tv.data.RemoteBus.touch()
        assertTrue(com.favlib.tv.data.RemoteBus.changed.value > before)
    }

    @Test
    fun clipMarksTieKeepsLocal() {
        val m = Merge.clipMarks(mapOf("a" to ClipMark(like = true, updated = 5)), mapOf("a" to ClipMark(like = false, updated = 5)))
        assertTrue(m.getValue("a").like)
    }

    // ---- prefs / add-on stamps ----

    @Test
    fun v1PhoneAlwaysWins() {
        assertTrue(Merge.phoneWins(phoneStamp = 0, tvStamp = 1_765_000_000_000))
        assertFalse(Merge.tvNewer(phoneStamp = 0, tvStamp = 1_765_000_000_000))
    }

    @Test
    fun largerStampWins() {
        assertTrue(Merge.phoneWins(phoneStamp = 200, tvStamp = 100))
        assertFalse(Merge.tvNewer(phoneStamp = 200, tvStamp = 100))
        assertFalse(Merge.phoneWins(phoneStamp = 100, tvStamp = 200))
        assertTrue(Merge.tvNewer(phoneStamp = 100, tvStamp = 200))
        // tie: nobody sends anything
        assertFalse(Merge.phoneWins(phoneStamp = 100, tvStamp = 100))
        assertFalse(Merge.tvNewer(phoneStamp = 100, tvStamp = 100))
    }

    // ---- wait ----

    @Test
    fun pendingWhenCounterMovedOrRestarted() {
        assertFalse(LiveWait.pending(since = 7, change = 7))
        assertTrue(LiveWait.pending(since = 7, change = 8))
        assertTrue(LiveWait.pending(since = 7, change = 0))   // TV restarted: counter began again
    }

    @Test
    fun awaitReturnsAtOnceWhenPending() {
        val c = MutableStateFlow(5L)
        val t0 = System.nanoTime()
        assertEquals(5L, LiveWait.await(c, since = 3, timeoutMs = 5_000))
        assertTrue((System.nanoTime() - t0) / 1_000_000 < 1_000)
    }

    @Test
    fun awaitTimesOutWithoutChange() {
        val c = MutableStateFlow(5L)
        assertEquals(5L, LiveWait.await(c, since = 5, timeoutMs = 50))
    }

    @Test
    fun awaitWakesOnTouch() {
        val c = MutableStateFlow(5L)
        val bump = Thread {
            Thread.sleep(50)
            c.value = 6L
        }
        bump.start()
        val t0 = System.nanoTime()
        assertEquals(6L, LiveWait.await(c, since = 5, timeoutMs = 10_000))
        assertTrue((System.nanoTime() - t0) / 1_000_000 < 5_000)
        bump.join()
    }

    @Test
    fun waitGateCapsConcurrentWaits() {
        val g = WaitGate(2)
        assertTrue(g.tryEnter())
        assertTrue(g.tryEnter())
        assertFalse(g.tryEnter())
        g.exit()
        assertTrue(g.tryEnter())
        g.exit(); g.exit(); g.exit()   // extra exit never goes below 0
        assertEquals(0, g.count)
    }

    // ---- wire ----

    @Test
    fun v1StateRequestDecodesWithV2Defaults() {
        val r = DataJson.json.decodeFromString(StateRequest.serializer(), """{"history":[],"appliedEdits":[]}""")
        assertNull(r.clipMarks)
        assertEquals(0L, r.prefsUpdated)
        assertEquals(0L, r.addonsUpdated)
    }

    @Test
    fun stateResponseLeavesOutAbsentV2Fields() {
        val s = DataJson.json.encodeToString(StateResponse.serializer(), StateResponse(change = 3))
        val o = DataJson.json.parseToJsonElement(s).jsonObject
        assertFalse("prefs" in o)
        assertFalse("addons" in o)
        assertFalse("nowPlaying" in o)
        assertFalse("clipMarks" in o)
        assertTrue("change" in o)
        val with = DataJson.json.encodeToString(StateResponse.serializer(), StateResponse(prefs = WatchPrefs(maxres = 1080), prefsUpdated = 9))
        assertTrue("prefs" in DataJson.json.parseToJsonElement(with).jsonObject)
    }

    @Test
    fun helloAlwaysCarriesClipsRev() {
        val s = DataJson.json.encodeToString(HelloResponse.serializer(), HelloResponse(tvId = "t", name = "n", tvVersion = "1"))
        assertTrue("clipsRev" in DataJson.json.parseToJsonElement(s).jsonObject)
    }
}
