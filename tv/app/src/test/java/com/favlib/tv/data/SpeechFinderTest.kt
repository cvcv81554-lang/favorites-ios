package com.favlib.tv.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** speech.pcm: 6 s of a tone, a robot voice in English (6.0–11.3), 5 s of noise, the same in Czech (16.3–19.1), silence. speech.txt: what the original network says of each frame. */
class SpeechFinderTest {
    private val sound: ShortArray = javaClass.getResourceAsStream("/speech.pcm")!!.use { it.readBytes() }.let { b -> ShortArray(b.size / 2).also { ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(it) } }
    private val weights = File("src/main/assets/speech.bin").readBytes()

    @Test fun sameAsTheOriginal() {
        val want = javaClass.getResourceAsStream("/speech.txt")!!.bufferedReader().readLines().filter { it.isNotBlank() }.map { it.trim().toFloat() }
        val f = SpeechFinder(weights)
        val x = FloatArray(sound.size) { sound[it] / 32768f }
        for (i in want.indices) assertEquals("frame $i", want[i], f.frame(x, i * 512), 0.002f)
    }

    @Test fun onlySpeechIsSentAndTimesComeBack() {
        val part = SoundPart(100.0, 100.0 + sound.size / 16_000.0, sound)
        val spans = SpeechFinder(weights).spans(part)
        assertTrue("$spans", spans.isNotEmpty() && spans.all { it.first > 5 * 16_000 })
        val p = SpeechPack()
        p.add(part, spans)
        assertTrue("${p.seconds} of ${p.covers}", p.seconds < 11 && p.covers > 19)
        assertEquals(100.0 + spans[0].first / 16_000.0, p.real(0.0), 0.01)
        assertEquals(100.0 + spans.last().last / 16_000.0, p.real(p.seconds, closing = true), 0.01)
        var last = 0.0
        for (i in 0..100) { val t = p.real(p.seconds * i / 100); assertTrue(t >= last); last = t }
    }

    @Test fun linesFromSentences() {
        var t = CaptionTrack("k", 100.0).plusLines(listOf(CaptionLine(10.0, 12.0, "Hi", "أهلًا"), CaptionLine(13.0, 14.0, "Go", "روح")), 0.0, 40.0)
        assertEquals("أهلًا", t.line(11.0)); assertEquals(40.0, t.gap(0.0)!!.first, 0.0)
        t = t.with(mapOf(13.0 to t.src[1].copy(a = "يلا روحي", c = 2)))
        assertEquals("يلا روحي", t.line(13.5)); assertEquals(2, t.cues.size); assertTrue(!t.whole && t.plusLines(emptyList(), 40.0, 100.0).whole)
        val words = listOf(CaptionCue(0.0, 0.4, " Good"), CaptionCue(0.4, 1.0, " evening."), CaptionCue(3.0, 3.2, " Do"), CaptionCue(3.2, 3.4, " you"), CaptionCue(9.0, 9.2, " Oh."))
        assertEquals(listOf("Good evening.", "Do you"), CaptionRules.sentences(words).map { it.t })
        assertTrue(CaptionRules.review(t.src, emptyList(), emptyList()).contains("2|Go|يلا روحي"))
    }
}
