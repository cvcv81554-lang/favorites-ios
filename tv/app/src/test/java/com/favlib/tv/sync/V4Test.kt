package com.favlib.tv.sync

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.Moment
import com.favlib.tv.data.MomentItem
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.data.WatchItem
import com.favlib.tv.player.PlayPrefs
import com.favlib.tv.watch.WatchLocalPrefs
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test

/** tv/SYNC.md v4. */
class V4Test {
    @Test fun lockIsAllowedAnyTime() {
        val c = RemoteCommand("lock")
        for (locked in listOf(true, false)) for (front in listOf(true, false)) assertNull(RemoteRules.refuse(c, front, locked))
        assertEquals("locked", RemoteRules.refuse(RemoteCommand("key", key = "ok"), foreground = true, locked = true))
    }

    @Test fun aSiteVideoNeedsARealPageAndConfirmedAdults() {
        val births = mapOf("a" to "1998-01-01", "m" to "2015-01-01", "u" to "")
        fun ok(r: RemotePlay) = RemoteRules.site(r) { births[it] }
        val r = DataJson.json.decodeFromString(RemotePlay.serializer(), """{"kind":"site","page":"https://example.com/v/1","title":"T","thumb":"","site":"x","who":["a"],"startAt":12.5}""")
        assertEquals(12.5, r.startAt, 0.0); assertTrue(ok(r)); assertTrue(ok(r.copy(who = emptyList())))
        assertFalse(ok(r.copy(who = listOf("a", "m")))); assertFalse(ok(r.copy(who = listOf("u")))); assertFalse("not in the library", ok(r.copy(who = listOf("z"))))
        for (p in listOf("", "http://example.com/v", "https://localhost/v", "javascript:1", "https://", "file:///x", "https://a b/")) assertFalse(p, ok(r.copy(page = p)))
        assertEquals("", DataJson.json.decodeFromString(RemotePlay.serializer(), """{"kind":"item"}""").page)
    }

    @Test fun momentsAndPlaysAreLeftOutForAnOlderPhone() {
        val o = DataJson.json.encodeToJsonElement(StateResponse.serializer(), StateResponse(change = 3)).jsonObject
        assertFalse("moments" in o); assertFalse("plays" in o)
        assertNull(DataJson.json.decodeFromString(StateRequest.serializer(), "{}").moments)
        // a wrong shape doesn't fail the round
        assertNotNull(DataJson.json.decodeFromString(StateRequest.serializer(), """{"moments":[1],"plays":"x"}""").moments)
        val full = StateResponse(moments = mapOf("site:https://e.com/1" to MomentItem(WatchItem("site:https://e.com/1", "T"), mapOf("75" to Moment(true, 9, "L")))), plays = mapOf("w" to listOf(5L)))
        val s = DataJson.json.encodeToString(StateResponse.serializer(), full)
        assertTrue(s, "\"75\":{\"on\":true,\"ts\":9,\"t\":\"L\"}" in s); assertTrue("\"plays\":{\"w\":[5]}" in s)
        assertEquals(full, DataJson.json.decodeFromString(StateResponse.serializer(), s))
    }

    @Test fun theNewSettingsAreInTheCopy() {
        val m = mapOf("play_even" to false, "play_soft" to true, "home_time" to false, "auto_update" to true, "play_zoom" to """{"*":0}""")
        assertEquals(m, WatchLocalPrefs.decode(WatchLocalPrefs.encode(m)))
        assertTrue(PlayPrefs.even && PlayPrefs.soft)
    }
}
