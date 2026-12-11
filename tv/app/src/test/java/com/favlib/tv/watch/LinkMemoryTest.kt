package com.favlib.tv.watch

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LinkMemoryTest {

    private fun stream(name: String, url: String, filename: String = "", addon: String = "https://a.example/manifest.json") = AddonStream(
        addon = addon,
        name = name,
        title = "",
        url = url,
        infoHash = "",
        externalUrl = "",
        notWebReady = false,
        headers = emptyMap(),
        filename = filename,
        size = 0L,
    )

    @Test
    fun releaseGroupFromFileNames() {
        assertEquals("grp", releaseGroup("Some.Movie.2024.1080p.WEB-DL.x264-GRP.mkv"))
        assertEquals("abc", releaseGroup("[ABC] Some Movie 1080p.mp4"))
        // «WEB-DL.mkv» is not a group
        assertEquals("", releaseGroup("Some.Movie.2024.1080p.WEB-DL.mkv"))
        assertEquals("", releaseGroup(""))
    }

    @Test
    fun workedLinkComesFirstAmongEquals() {
        val a = stream("1080p", "https://cdn.example/a.mp4", "A.1080p-ONE.mp4")
        val b = stream("1080p", "https://cdn.example/b.mp4", "B.1080p-TWO.mp4")
        val book = LinkBook()
        book.ok(LinkSig.of(b), 1_000)
        val order = smartOrder(listOf(a, b), rd = false, memory = { book.score(LinkSig.of(it)) })
        assertEquals(listOf(b.id, a.id), order.map { it.id })
        assertTrue(book.workedBefore(LinkSig.of(b)))
        assertFalse(book.workedBefore(LinkSig.of(a)))
    }

    @Test
    fun failedLinkDropsBelowLowerQuality() {
        val uhd = stream("2160p", "https://cdn.example/uhd.mp4")
        val fhd = stream("1080p", "https://cdn.example/fhd.mp4")
        val book = LinkBook()
        book.fail(LinkSig.of(uhd), 1_000)
        book.fail(LinkSig.of(uhd), 2_000)
        val order = smartOrder(listOf(uhd, fhd), rd = false, memory = { book.score(LinkSig.of(it)) })
        assertEquals(listOf(fhd.id, uhd.id), order.map { it.id })
        // without memory the 4K link leads
        assertEquals(uhd.id, smartOrder(listOf(uhd, fhd), rd = false).first().id)
    }

    @Test
    fun sameGroupOnSameAddonIsTrusted() {
        val old = stream("1080p", "https://cdn.example/old.mp4", "Old.Work.1080p-GOOD.mp4")
        val other = stream("1080p", "https://cdn.example/new.mp4", "New.Work.1080p-GOOD.mp4")
        val book = LinkBook()
        book.ok(LinkSig.of(old), 1_000)
        assertTrue(book.score(LinkSig.of(other)) >= 2)
        assertTrue(book.workedBefore(LinkSig.of(other)))
    }

    @Test
    fun aLaterFailureCancelsTheWorkedHint() {
        val s = stream("720p", "https://cdn.example/x.mp4")
        val book = LinkBook()
        book.ok(LinkSig.of(s), 1_000)
        book.fail(LinkSig.of(s), 2_000)
        assertFalse(book.workedBefore(LinkSig.of(s)))
    }

    @Test
    fun snapshotDropsOldEntriesAndKeepsNoUrls() {
        val s = stream("720p", "https://secret.example/token123/x.mp4", addon = "https://addon.example/KEY/manifest.json")
        val book = LinkBook()
        val day = 24L * 3600 * 1000
        book.ok(LinkSig.of(s), 1_000)
        val now = 200 * day
        assertTrue(book.snapshot(now).links.isEmpty())
        val fresh = LinkBook()
        fresh.ok(LinkSig.of(s), now)
        val data = fresh.snapshot(now)
        val text = data.toString()
        assertFalse(text.contains("secret.example"))
        assertFalse(text.contains("KEY"))
        assertEquals(1, data.links.size)
    }
}
