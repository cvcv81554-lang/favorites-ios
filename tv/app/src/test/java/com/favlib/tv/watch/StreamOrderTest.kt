package com.favlib.tv.watch

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamOrderTest {

    private val hash = "0123456789abcdef0123456789abcdef01234567"

    private fun stream(name: String, url: String = "", infoHash: String = "", external: String = "") = AddonStream(
        addon = "https://addon.example/manifest.json",
        name = name,
        title = "",
        url = url,
        infoHash = infoHash,
        externalUrl = external,
        notWebReady = false,
        headers = emptyMap(),
        filename = "",
        size = 0L,
    )

    private val direct = stream("1080p", url = "https://cdn.example/v.mp4")
    private val torrent = stream("2160p", infoHash = hash)
    private val junk = stream("720p")

    @Test
    fun torrentOnlyStreamSurvivesWhenRealDebridIsOn() {
        val out = rankStreams(listOf(torrent, direct, junk), rd = true)
        assertEquals(listOf(direct, torrent), out)
    }

    @Test
    fun torrentOnlyStreamIsDroppedWithoutRealDebrid() {
        val out = rankStreams(listOf(torrent, direct, junk), rd = false)
        assertEquals(listOf(direct), out)
    }

    @Test
    fun smartOrderKeepsTorrentOnlyStreamsWithRealDebrid() {
        val out = smartOrder(listOf(torrent, direct), rd = true)
        assertTrue(torrent in out)
        assertEquals(direct, out.first())
        assertFalse(torrent in smartOrder(listOf(torrent, direct), rd = false))
    }

    @Test
    fun hashInsideUrlCounts() {
        val inUrl = stream("1080p", url = "magnet:?xt=urn:btih:$hash")
        assertEquals(hash, inUrl.hash)
        assertEquals(listOf(inUrl), rankStreams(listOf(inUrl), rd = true))
    }
}
