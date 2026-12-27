package com.favlib.tv.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same numbers as FavCore CaptionsTests.swift. */
class CaptionsTest {
    private val t = CaptionTrack("k", 100.0, listOf(CaptionCue(10.0, 11.0, "a"), CaptionCue(12.0, 14.0, "b")), listOf(listOf(10.0, 30.0)))

    @Test fun lines() {
        assertEquals("a", t.line(10.5)); assertNull(t.line(11.5)); assertEquals("b", t.line(12.0)); assertNull(t.line(5.0)); assertNull(t.line(15.0))
        assertNull(CaptionTrack().line(1.0))
        assertTrue(t.fits("k", 102.0)); assertFalse(t.fits("k", 110.0))
        assertTrue(t.heardAt(20.0)); assertFalse(t.heardAt(40.0))
    }
    @Test fun onlyWhatWasAsked() {
        Captions.close()
        Captions.want = CaptionWant("k", "https://x.invalid/v", null, 100.0)
        assertEquals("k", Captions.receive(CaptionsRequest("other", 100.0, t.cues, t.heard)).want?.key)
        assertNull(Captions.track)
        Captions.receive(CaptionsRequest("k", 100.0, t.cues, t.heard))
        assertEquals("a", Captions.track?.line(10.5))
        Captions.receive(CaptionsRequest("k", 100.0))   // one that starts over takes nothing away
        assertEquals("a", Captions.track?.line(10.5))
        assertNull(Captions.receive(CaptionsRequest("k", 100.0, t.cues, t.heard, done = true)).want)
        Captions.close()
    }
}
