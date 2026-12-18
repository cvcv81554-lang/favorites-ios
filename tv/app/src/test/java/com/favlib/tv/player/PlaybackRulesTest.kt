package com.favlib.tv.player

import androidx.media3.common.MimeTypes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackRulesTest {
    private val mb = 1024L * 1024L

    @Test
    fun bufferFollowsTheHeap() {
        // a 2 GB TV: 192 MB heap → 48 MB, never the old fixed 96 MB
        assertEquals((48 * mb).toInt(), bufferTargetBytes(192 * mb))
        assertEquals((64 * mb).toInt(), bufferTargetBytes(256 * mb))
        assertEquals((96 * mb).toInt(), bufferTargetBytes(512 * mb))
        assertEquals((32 * mb).toInt(), bufferTargetBytes(96 * mb))
        assertEquals((64 * mb).toInt(), bufferTargetBytes(Long.MAX_VALUE))
    }

    @Test
    fun mimeFromUrlOrType() {
        assertEquals(MimeTypes.APPLICATION_M3U8, streamMime("https://h/x/master.m3u8?token=1"))
        assertEquals(MimeTypes.APPLICATION_M3U8, streamMime("https://h/hls/playlist", "application/vnd.apple.mpegurl"))
        assertEquals(MimeTypes.APPLICATION_MPD, streamMime("https://h/v/manifest.mpd#t"))
        assertNull(streamMime("https://h/v/file.mkv", "video/x-matroska"))
    }

    @Test
    fun probeVerdicts() {
        assertEquals(ProbeVerdict.Ok("https://h/a.mkv", null), probeVerdict(206, "https://h/a.mkv", "video/x-matroska", 3_000_000_000L))
        assertEquals(ProbeVerdict.NotReady, probeVerdict(206, "https://h/a.mp4", "video/mp4", 12_000_000L))
        assertEquals(ProbeVerdict.NotReady, probeVerdict(200, "https://h/caching.mp4", "video/mp4", 0L))
        assertEquals(ProbeVerdict.Http(410), probeVerdict(410, "https://h/a.mkv", null, 0L))
        assertEquals(ProbeVerdict.Http(415), probeVerdict(200, "https://h/a", "text/html", 5_000L))
        // servers that refuse a range request still play
        assertEquals(ProbeVerdict.Unknown, probeVerdict(416, "https://h/a.mkv", null, 0L))
        assertEquals(ProbeVerdict.Unknown, probeVerdict(405, "https://h/a.mkv", null, 0L))
        // a playlist is small and has no «.m3u8» here: OK with its type
        assertEquals(ProbeVerdict.Ok("https://h/hls", MimeTypes.APPLICATION_M3U8), probeVerdict(200, "https://h/hls", "application/x-mpegurl", 900L))
    }

    @Test
    fun expiredCodes() {
        assertTrue(isExpiredHttp(403))
        assertTrue(isExpiredHttp(410))
        assertFalse(isExpiredHttp(500))
        assertFalse(isExpiredHttp(0))
    }
}
