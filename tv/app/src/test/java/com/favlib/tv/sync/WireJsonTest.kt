package com.favlib.tv.sync

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.Edit
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.PairInfo
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WireJsonTest {

    private val json = DataJson.json

    @Test
    fun decodesLibraryBodyWithUnknownFields() {
        val body = """
        {
          "rev": 1765400000000, "generatedAt": 1765400000001, "schema": "future-field",
          "performers": [ {
            "id": "p1", "name": "Name", "aliases": "a, b", "rating": 4.5, "fav": true,
            "photos": ["file:abc.jpg", "https://x/y.jpg"], "birth": "1999-04-02", "country": "CZ",
            "tags": ["t"], "lists": ["l1"], "notes": "", "height": 165, "added": 1700000000000,
            "views": 12, "stashId": "s", "pdbId": "d", "status": "active", "statusLabel": "نشطة",
            "socials": {"x": "y"}
          }, { "id": "p2" } ],
          "works": [ {
            "key": "k1", "t": "title", "s": "studio", "d": "2026-11-26", "y": "2026", "p": "file:p.jpg",
            "u": "https://scene", "ds": "desc", "du": 1860, "r": 4, "seen": true, "wd": "2026-12-01",
            "q": false, "upc": false, "fav": false, "tg": ["tag"], "who": ["p1"], "extra": [1, 2]
          } ],
          "studios": ["S"], "lists": [ { "id": "l1", "name": "قائمة", "color": "red" } ]
        }
        """.trimIndent()
        val s = json.decodeFromString(LibrarySnapshot.serializer(), body)
        assertEquals(1765400000000L, s.rev)
        assertEquals(2, s.performers.size)
        assertEquals(165.0, s.performers[0].height!!, 0.0)
        assertEquals("file:abc.jpg", s.performers[0].cover)
        assertNull(s.performers[1].height)
        assertEquals("unknown", s.performers[1].status)
        assertEquals(listOf("p1"), s.works[0].who)
        assertEquals(1860, s.works[0].du)
        assertEquals("قائمة", s.lists[0].name)
    }

    @Test
    fun decodesStateBodyWithUnknownFields() {
        val body = """
        {
          "addons": [ { "url": "https://a/manifest.json", "on": true, "name": "ignored" } ],
          "rdKey": "", "watchPrefs": { "maxres": 1080, "maxgb": 5, "cached": false, "autonext": true, "lang": "ar" },
          "history": [ {
            "item": { "key": "i1", "title": "T", "date": "2026-01-01", "poster": "", "performerIds": ["p1"],
                      "metas": [ { "id": "m1", "type": "movie", "name": "N", "cast": ["a"], "imdb": "tt1" } ],
                      "workKey": null, "studio": "S" },
            "pos": 12.5, "len": 1800, "updated": 1765400000.25, "done": false,
            "streamURL": "", "headers": {}, "subtitle": "x"
          } ],
          "queue": { "updated": 1765400000000, "items": [ { "key": "i2", "workKey": "w2" } ] },
          "fixes": { "m1": { "add": ["p1"], "exclude": [], "work": "w1", "hidden": false, "updated": 5 } },
          "appliedEdits": ["e1", "e2"],
          "futureField": { "a": 1 }
        }
        """.trimIndent()
        val r = json.decodeFromString(StateRequest.serializer(), body)
        assertEquals(1, r.addons!!.size)
        assertEquals("", r.rdKey)
        assertEquals(1080, r.watchPrefs!!.maxres)
        assertFalse(r.watchPrefs!!.cached)
        assertNull(r.history[0].item.workKey)
        assertEquals(1765400000.25, r.history[0].updated, 0.0)
        assertEquals("m1", r.history[0].item.metas[0].id)
        assertEquals("w2", r.queue!!.items[0].workKey)
        assertEquals("w1", r.fixes.getValue("m1").work)
        assertEquals(listOf("e1", "e2"), r.appliedEdits)
    }

    @Test
    fun minimalStateBodyLeavesPhoneFieldsUnset() {
        val r = json.decodeFromString(StateRequest.serializer(), "{}")
        assertNull(r.addons)
        assertNull(r.rdKey)
        assertNull(r.watchPrefs)
        assertNull(r.queue)
        assertTrue(r.history.isEmpty())
    }

    @Test
    fun stateResponseEncodesEditsPerSpec() {
        val edit = Edit(
            id = "e1", ts = 1765400000000, kind = "work", key = "k1",
            set = mapOf("seen" to JsonPrimitive(true)),
        )
        val text = json.encodeToString(StateResponse.serializer(), StateResponse(edits = listOf(edit)))
        val obj = json.parseToJsonElement(text).jsonObject
        val e = obj.getValue("edits").jsonArray[0].jsonObject
        assertEquals("e1", e.getValue("id").jsonPrimitive.content)
        assertEquals("1765400000000", e.getValue("ts").jsonPrimitive.content)
        assertEquals("true", e.getValue("set").jsonObject.getValue("seen").jsonPrimitive.content)
        assertTrue(obj.containsKey("history"))
        assertTrue(obj.containsKey("queue"))
        assertTrue(obj.containsKey("fixes"))
    }

    @Test
    fun pairPayloadHasAppAndVersion() {
        val p = PairInfo(id = "0123456789abcdef", n = "المفضلة TV", h = "192.168.1.20", p = 38551, k = "AAAA")
        val obj = json.parseToJsonElement(Qr.payload(p)).jsonObject
        assertEquals("favtv", obj.getValue("app").jsonPrimitive.content)
        assertEquals("1", obj.getValue("v").jsonPrimitive.content)
        assertEquals("38551", obj.getValue("p").jsonPrimitive.content)
    }
}
