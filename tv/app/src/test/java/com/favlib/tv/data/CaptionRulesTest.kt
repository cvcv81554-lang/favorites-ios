package com.favlib.tv.data

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class CaptionRulesTest {
    @Test fun trackGrows() {
        var t = CaptionTrack("k", 100.0)
        assertEquals(10.0 to 100.0, t.gap(10.0))
        t = t.plus(listOf(CaptionCue(12.0, 14.0, "b"), CaptionCue(10.0, 11.0, "a")), 10.0, 30.0)
        assertEquals("a", t.line(10.5)); assertEquals(0.0 to 10.0, t.gap(0.0)); assertEquals(30.0, t.gap(12.0)!!.first, 0.0)
        t = t.plus(emptyList(), 30.0, 98.5)
        assertNull(t.gap(12.0)); assertEquals(listOf(listOf(10.0, 98.5)), t.heard)
    }

    @Test fun answerIsRead() {
        assertEquals(mapOf(0 to "أهلًا", 1 to "روح | الحين", 2 to "نعم"), CaptionRules.read("<think>1|لا</think>\nSure:\n1|أهلًا\n2. روح | الحين\n٣) نعم\n4|no\n9|زايد", 4))
        assertTrue(CaptionRules.user(listOf("Hi\nthere", "Go"), listOf("Before")).endsWith("Translate these 2 lines:\n1|Hi there\n2|Go\n"))
    }

    @Test fun longLineIsSpread() {
        val s = CaptionRules.spread(listOf(CaptionCue(0.0, 10.0, List(20) { "كلمة" }.joinToString(" ")), CaptionCue(12.0, 12.5, "نعم")))
        assertEquals(3, s.size); assertEquals(5.0, s[1].s, 0.6); assertEquals(13.5, s[2].e, 0.001)
    }

    @Test fun whatTheModelMakesUpIsOut() {
        val o = Json.parseToJsonElement("""{"transcription_info":{"language":"cs"},"segments":[{"start":0.5,"end":2,"text":" Dobrý večer."},{"start":3,"end":4,"text":"Oh, ah."},{"start":5,"end":6,"text":"Thanks for watching!"},{"start":7,"end":8,"text":"x","no_speech_prob":0.95}]}""") as JsonObject
        val h = CaptionCloud.heard(o, 100.0, 128.0)
        assertEquals("cs", h.language); assertEquals(listOf(CaptionCue(100.5, 102.0, "Dobrý večer.")), h.lines)
    }

    @Test fun soundIsCutWhereItIsQuiet() {
        val c = SoundCutter(seconds = 28, first = 12)
        // 48 kHz stereo, 40 s, loud but for one second from 10
        val sec = ByteBuffer.allocate(48_000 * 4).order(ByteOrder.LITTLE_ENDIAN)
        val out = ArrayList<SoundPart>()
        for (i in 0 until 40) {
            sec.clear()
            repeat(48_000) { k -> val v = (if (i == 10) 0 else if (k / 50 % 2 == 0) 8000 else -8000).toShort(); sec.putShort(v); sec.putShort(v) }
            sec.flip()
            c.add(sec, 100.0 + i, 48_000, 2)
            while (c.ready) c.take()?.let(out::add) ?: break
        }
        c.take(all = true)?.let(out::add)
        assertEquals(100.0, out[0].from, 0.0)
        assertTrue("cut at ${out[0].to}", out[0].to in 110.0..111.0)
        assertEquals(140.0, out.last().to, 0.01)
        for (i in 1 until out.size) assertEquals(out[i - 1].to, out[i].from, 1e-9)
        assertEquals(44 + out[0].samples.size * 2, out[0].wav().size)
        assertTrue(!out[0].silent && SoundPart(0.0, 1.0, ShortArray(16_000)).silent)
    }
}
