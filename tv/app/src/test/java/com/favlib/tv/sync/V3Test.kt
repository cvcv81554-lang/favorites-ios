package com.favlib.tv.sync

import com.favlib.tv.data.DataJson
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.NamedList
import com.favlib.tv.data.NowPlaying
import com.favlib.tv.data.Performer
import com.favlib.tv.data.SmartList
import com.favlib.tv.data.SmartLists
import com.favlib.tv.data.TvCovers
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.sites.KeptHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteNews
import com.favlib.tv.watch.WatchLocalPrefs
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

/** tv/SYNC.md v3: remote, alerts, tvBackup, smart, hello. */
class V3Test {
    private val today = LocalDate.of(2026, 12, 23)
    private val adult = Performer("a", "Alina Vale", birth = "1998-01-01")
    private val minor = Performer("m", "Too Young", birth = "2015-01-01")
    private val unknown = Performer("u", "No Date")

    @Test fun remoteRules() {
        val ok = RemoteCommand("key", key = "ok")
        assertNull(RemoteRules.refuse(ok, foreground = true, locked = false))
        assertEquals("locked", RemoteRules.refuse(RemoteCommand("nonsense"), foreground = true, locked = true))
        assertEquals("background", RemoteRules.refuse(ok, foreground = false, locked = false))
        fun bad(c: RemoteCommand) = assertEquals(c.toString(), "bad", RemoteRules.refuse(c, true, false))
        fun fine(c: RemoteCommand) = assertNull(c.toString(), RemoteRules.refuse(c, true, false))
        for (k in listOf("up", "down", "left", "right", "ok", "okLong", "back", "home", "menu", "playPause", "next", "rewind", "forward")) fine(RemoteCommand("key", key = k))
        bad(RemoteCommand("key", key = "power")); bad(RemoteCommand("text")); bad(RemoteCommand("text", text = "x".repeat(300))); bad(RemoteCommand("text", text = "a\nb"))
        fine(RemoteCommand("text", text = "ألينا")); fine(RemoteCommand("seek", to = 0.0)); bad(RemoteCommand("seek")); bad(RemoteCommand("seek", to = Double.NaN))
        fine(RemoteCommand("blackout", on = true)); fine(RemoteCommand("open", route = "watch")); bad(RemoteCommand("open", route = "settings"))
        assertEquals(RemoteCommand("seek", to = 75.0), DataJson.json.decodeFromString(RemoteCommand.serializer(), """{"cmd":"seek","to":75}"""))
        assertEquals(RemoteCommand("blackout", on = true), DataJson.json.decodeFromString(RemoteCommand.serializer(), """{"cmd":"blackout","on":true}"""))
    }

    @Test fun helloAndNowPlayingCarryTheNewFields() {
        val o = DataJson.json.encodeToJsonElement(HelloResponse.serializer(), HelloResponse("t", "n", "1")).jsonObject
        assertEquals(listOf("remote", "siteData", "alerts", "tvBackup", "smart", "playSite", "lock", "moments", "plays", "queue", "playClip", "runs", "upgrade", "takes", "captions"), o["feat"]!!.jsonArray.map { it.toString().trim('"') })
        val n = DataJson.json.encodeToJsonElement(NowPlaying.serializer(), NowPlaying(WatchItem("k"))).jsonObject
        assertEquals("false", n["blackout"].toString()); assertEquals("true", n["canSeek"].toString())
    }

    @Test fun nothingNewForAnOlderPhone() {
        val o = DataJson.json.encodeToJsonElement(StateResponse.serializer(), StateResponse(change = 3)).jsonObject
        for (k in listOf("siteData", "siteDataEmpty", "tvBackup", "tvBackupWant", "alerts")) assertFalse(k, k in o)
        val r = DataJson.json.decodeFromString(StateRequest.serializer(), "{}")
        assertNull(r.siteData); assertNull(r.tvBackupHave); assertFalse(r.siteDataEmpty)
        // a wrong shape in one part doesn't fail the round
        assertNotNull(DataJson.json.decodeFromString(StateRequest.serializer(), """{"siteData":[1,2],"tvBackupHave":5}""").siteData)
    }

    @Test fun alerts() {
        fun kept(page: String, who: String, at: Long) = KeptHit("eporner", "T $page", page, "https://x/$page.jpg", 1800, 1080, listOf(who), at)
        val news = SiteNews.State(
            items = listOf(SiteNews.Item(kept("p1", "a", 10), true, work = "n-p1", orig = "2026-12-20"), SiteNews.Item(kept("p2", "a", 20), false), SiteNews.Item(kept("p3", "m", 30), true, work = "n-p2", orig = "2026-12-20"),
                SiteNews.Item(kept("p4", "u", 30), true, work = "n-p4", orig = "2026-12-20"), SiteNews.Item(kept("p5", "a", 40), true, work = "n-p5", orig = "2026-12-20"), SiteNews.Item(kept("p6", "gone", 40), true, work = "n-p6", orig = "2026-12-20")),
            found = mapOf("w1" to kept("f1", "a", 50), "w2" to kept("f2", "a", 60), "w3" to kept("f3", "a", 70)))
        val lib = LibrarySnapshot(performers = listOf(adult, minor, unknown), works = listOf(Work("w1", t = "Work one", who = listOf("a")), Work("w2", who = listOf("a", "m")), Work("w3", who = listOf("a"), seen = true)))
        val l = Alerts.of(news, SiteMarks.State(hidden = setOf("p5")), lib, today)
        assertEquals(listOf("found:w1", "siteNew:n-p1"), l.map { it.id })
        assertEquals(Alert("found:w1", "found", "a", "w1", "f1", "Work one", "https://x/f1.jpg", 50), l[0])
        assertTrue(Alerts.of(news, SiteMarks.State(ignored = setOf("p:a")), lib, today).isEmpty())
        val many = news.copy(items = List(100) { SiteNews.Item(kept("q$it", "a", it.toLong()), true, work = "n-q$it", orig = "2026-12-20") }, found = emptyMap())
        assertEquals(60, Alerts.of(many, SiteMarks.State(), lib, today).size)
    }

    // ── tvBackup ──

    private fun plan(mode: String, updated: Long, have: Long?, restore: TvBackupData? = null) = TvBackup.plan(mode, updated, have, restore).let { listOf(it.apply, it.own, it.send, it.want) }

    @Test fun aNewTvAsksFirst() {
        assertEquals("the phone has a copy", listOf(false, false, false, true), plan(TvBackup.WANT, 0, 500))
        assertEquals("it arrives", listOf(true, true, false, false), plan(TvBackup.WANT, 0, 500, TvBackupData(500, mapOf("rows" to "[]"))))
        assertEquals("the phone has none: ours counts", listOf(false, true, true, false), plan(TvBackup.WANT, 7, 0))
        assertEquals("a phone without backups", listOf(false, false, false, false), plan(TvBackup.WANT, 0, null))
    }

    @Test fun anOldTvSendsOnlyWhatIsNewer() {
        assertEquals(listOf(false, false, true, false), plan(TvBackup.OWN, 900, 500))
        assertEquals(listOf(false, false, false, false), plan(TvBackup.OWN, 500, 500))
        assertEquals("never overwritten from the phone", false, TvBackup.plan(TvBackup.OWN, 900, 500, TvBackupData(999, mapOf("rows" to "[]"))).apply)
    }

    @Test fun backupStampMovesWithTheContent() {
        assertEquals(100L, TvBackup.stamp(0, "", "", "m", "n", 100))
        assertEquals(100L, TvBackup.stamp(100, "m", "n", "m", "n", 900))
        assertEquals(900L, TvBackup.stamp(100, "m", "n", "M", "n", 900))
        assertEquals("what is found all day waits", 100L, TvBackup.stamp(100, "m", "n", "m", "N", 900))
        assertEquals(50_000_000L, TvBackup.stamp(100, "m", "n", "m", "N", 50_000_000L))
        assertEquals("a clock behind", 101L, TvBackup.stamp(100, "m", "n", "M", "n", 5))
    }

    @Test fun onlyTheListedSettingsLeaveTheTv() {
        val s = WatchLocalPrefs.encode(mapOf("ask_source" to true, "saver_minutes" to 10, "site_kind" to "full"))
        assertEquals(mapOf("ask_source" to true, "saver_minutes" to 10, "site_kind" to "full"), WatchLocalPrefs.decode(s))
        assertTrue(WatchLocalPrefs.decode("""{"pin_hash":"x","rdKey":"y"}""").isEmpty())
    }

    // ── smart ──

    @Test fun listsShowOnlyAdultsWithinTheCaps() {
        val l = SmartLists.clean(listOf(
            SmartList("1", "Works", "works", listOf("w1", "gone", "w1", "w2"), 4), SmartList("2", "People", "performers", listOf("a", "m"), 2), SmartList("", "No id"),
        ) + List(60) { SmartList("x$it", "n") }, setOf("a"), setOf("w1", "w2"))
        assertEquals(40, l.size); assertEquals(listOf("w1", "w2"), l[0].ids); assertEquals(listOf("a"), l[1].ids); assertEquals(4, l[0].count)
        val s = DataJson.json.decodeFromString(LibrarySnapshot.serializer(), """{"smart":[{"id":"1","name":"N","kind":"performers","ids":["a"],"count":120}]}""")
        assertTrue(s.smart.single().people); assertEquals(120, s.smart.single().count)
    }

    @Test fun anOlderPhonesHandMadeListsStillShow() {
        val s = LibrarySnapshot(performers = listOf(adult.copy(lists = listOf("l1")), unknown), lists = listOf(NamedList("l1", "Mine"), NamedList("l2", "Empty")))
        assertEquals(listOf(SmartList("l1", "Mine", "performers", listOf("a"), 1)), SmartLists.of(s))
    }

    @Test fun coverLeadsHerPhotos() {
        val p = adult.copy(photos = listOf("1", "2", "3"))
        assertEquals(listOf("3", "1", "2"), TvCovers.apply(p, "3").photos)
        assertEquals(p, TvCovers.apply(p, "gone")); assertEquals(p, TvCovers.apply(p, null))
    }
}
