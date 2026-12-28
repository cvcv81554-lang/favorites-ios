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

    private fun voice(hz: Int, sec: Double) = ShortArray((sec * 16_000).toInt()) { i -> val t = i / 16_000.0; ((1..8).sumOf { k -> kotlin.math.sin(2 * Math.PI * hz * k * t) / k } * 4000).toInt().toShort() }

    @Test fun whoSpeaks() {
        assertEquals('M', VoicePitch.who(VoicePitch.hz(voice(115, 1.0), 0, 16_000)))
        assertEquals('W', VoicePitch.who(VoicePitch.hz(voice(215, 1.0), 0, 16_000)))
        assertEquals(0, VoicePitch.hz(ShortArray(16_000), 0, 16_000))
        assertEquals('M', VoicePitch.who(VoicePitch.hz(sound, 97_000, 120_000)))   // the robot voice
        // a sentence with a man in its first second and a woman in the next is two
        val both = voice(115, 1.0) + voice(215, 1.0)
        val w = (0 until 8).map { CaptionCue(it * 0.25, it * 0.25 + 0.25, "w$it") }
        val parts = CaptionRules.byVoice(w) { a, b -> VoicePitch.hz(both, (a * 16_000).toInt(), (b * 16_000).toInt()) }
        assertEquals(listOf(4, 4), parts.map { it.size })
    }

    @Test fun twoPeopleOnePicture() {
        val two = CaptionRules.shown(listOf(CaptionLine(1.0, 1.8, "Ready?", "جاهزة؟", f = 110), CaptionLine(2.0, 2.6, "Yes", "إيوه", f = 210), CaptionLine(9.0, 10.0, "?", "", 1), CaptionLine(12.0, 12.5, "x", "ا".repeat(60), f = 210)))
        assertEquals(listOf("- جاهزة؟\n- إيوه", "ا".repeat(60)), two.map { it.t })
        assertTrue("long enough to read", two[1].e - two[1].s >= 3.9)
    }

    @Test fun whatIsSentAndRead() {
        assertEquals("About this film (background only, to understand the scene; it may be partly wrong):\nshe meets she\nSee now\n\n",
            CaptionRules.story("Ana Vale meets Mia", "See https://x.y/z now", listOf("Ana Vale", "Mia", "Ana")))
        assertEquals(mapOf(0 to "", 1 to "تعالي"), CaptionRules.read("1|-\n2|(W) تعالي|max 20", 2, hide = true))
        assertTrue(CaptionRules.read("1|-", 1).isEmpty())
        val long = CaptionLine(0.0, 1.0, "Hey", "ا".repeat(50), f = 200)
        assertTrue(CaptionRules.review(listOf(long, CaptionLine(1.2, 2.0, "Go", "روح")), emptyList(), emptyList()).startsWith("Lines, as number|original|draft:\n1|(W) Hey|" + "ا".repeat(50) + "|max 20\n"))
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
