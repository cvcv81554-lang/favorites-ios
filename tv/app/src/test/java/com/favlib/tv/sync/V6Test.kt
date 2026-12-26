package com.favlib.tv.sync

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.LineEntry
import com.favlib.tv.data.PlayLine
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.data.WatchItem
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** tv/SYNC.md v6: `playQueue`, `tonight`, `playClip`. */
class V6Test {
    private val json = DataJson.json
    private val line = MapSerializer(String.serializer(), LineEntry.serializer())

    @Test fun helloSaysSo() = assertTrue(HelloResponse.FEATURES.containsAll(listOf("queue", "playClip")))

    @Test fun thePhonesShapeIsRead() {
        val m = json.decodeFromString(line, """{"site:https://a.example.com/1":{"on":true,"ts":7,"pos":1.5,"i":{"key":"site:https://a.example.com/1","title":"T","performerIds":["p"],"metas":[]}},"b":{"on":false,"ts":9,"pos":0.0}}""")
        assertEquals("T", PlayLine.rows(m).single().item.title)
        assertNull(m.getValue("b").i)
        // what was taken out travels without its item
        assertFalse("\"i\"" in json.encodeToString(line, PlayLine.remove(PlayLine.merge(emptyMap(), m), "site:https://a.example.com/1", 20)))
    }

    @Test fun olderPeersAreFine() {
        assertNull(json.decodeFromString(StateRequest.serializer(), "{}").playQueue)
        assertFalse("playQueue" in json.encodeToString(StateResponse.serializer(), StateResponse()))
        assertEquals(emptyList<Any>(), json.decodeFromString(RemotePlay.serializer(), """{"kind":"clip"}""").line)
        assertEquals(2, json.decodeFromString(RemotePlay.serializer(), """{"kind":"clip","line":[{"id":"a","url":"https://x/a.mp4"},{"id":"b","url":"https://x/b.mp4"}]}""").line.size)
    }

    @Test fun theOldWatchListKeepsItsName() {
        val r = json.decodeFromString(StateRequest.serializer(), """{"queue":{"updated":5,"items":[{"key":"i"}]},"playQueue":{}}""")
        assertEquals(listOf(WatchItem("i")), r.queue?.items)
    }
}
