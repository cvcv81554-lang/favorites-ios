package com.favlib.tv.clips

import com.favlib.tv.clips.ClipMatch.Verdict
import com.favlib.tv.data.Moment
import com.favlib.tv.data.MomentItem
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime

/** The clips' rules, the same tests as the phone's ClipRulesTests.swift. Invented names. */
class ClipRulesTest {
    private val names = listOf("Alina Vale", "Mira Stone")
    private val photo = 0x0F0F33CC55AAF00FL
    /** 2026-06-10 12:00 UTC */
    private val june = 1_781_092_800.0
    private val day = 86_400.0
    private fun clip(text: String, who: List<String> = listOf("a"), dur: Double = 20.0, ts: Double = 0.0, hash: Long? = null) = ClipFacts("c", text, who, dur = dur, ts = ts, hash = hash)
    private fun work(id: String, title: String, studio: String = "", who: List<String> = listOf("a"), date: String = "", hash: Long? = null, sec: Int = 1800) =
        ClipMatch.Target(id, title, studio, who, date, hash, sec)
    private fun sure(id: String) = Verdict(id)
    private fun near(vararg ids: String) = Verdict(near = ids.toList())
    private fun judge(c: ClipFacts, vararg l: ClipMatch.Target) = ClipMatch.judge(c, l.toList(), names)

    // ---------- the whole work ----------

    @Test fun fullTitleIsSure() {
        val l = arrayOf(work("1", "Midnight Train Station"), work("2", "Golden Garden Party"))
        assertEquals(sure("1"), judge(clip("Midnight Train Station with Alina Vale is out now!"), *l))
        assertEquals("a glued hashtag", sure("1"), judge(clip("so happy #MidnightTrainStation"), *l))
        assertEquals("the words, not in a row: he chooses", near("1"), judge(clip("the station had a train at midnight"), *l))
        assertEquals(near(), judge(clip("good morning everyone"), *l))
    }

    @Test fun shortTitleNeedsMore() {
        val l = work("1", "Golden Hour", "Amber Gate", date = "2026-06-01")
        assertEquals(near("1"), judge(clip("golden hour selfie"), l))
        assertEquals("the studio in an account", sure("1"), judge(clip("golden hour for @ambergate"), l))
        assertEquals("posted around its release", sure("1"), judge(clip("golden hour", ts = june), l))
        assertEquals(near("1"), judge(clip("golden hour", ts = june - 200 * day), l))
    }

    @Test fun anotherPerformerPartOrLengthIsNotSure() {
        assertEquals(near(), judge(clip("Midnight Train Station"), work("1", "Midnight Train Station", who = listOf("b"))))
        assertEquals("nobody known in the clip", near("1"), judge(clip("Midnight Train Station", who = emptyList()), work("1", "Midnight Train Station")))
        val parts = arrayOf(work("1", "Midnight Train Station"), work("2", "Midnight Train Station 2"))
        assertEquals(sure("2"), judge(clip("Midnight Train Station 2 tonight"), *parts))
        assertEquals(sure("1"), judge(clip("Midnight Train Station"), *parts))
        assertEquals("a part that is not there", near("1", "2"), judge(clip("Midnight Train Station 3"), *parts))
        assertEquals("the clip is longer than the work", near(), judge(clip("Midnight Train Station", dur = 2400.0), work("1", "Midnight Train Station")))
    }

    @Test fun twoSureIsNobody() {
        val l = arrayOf(work("1", "Midnight Train Station", "Amber Gate"), work("2", "Midnight Train Station", "Old Mill"), work("3", "Midnight Garden"), work("4", "Train Ride"))
        assertEquals("three at most, the nearest first", near("1", "2", "3"), judge(clip("Midnight Train Station"), *l))
    }

    @Test fun pictureNeedsASecondClue() {
        val close = photo xor 0b11L
        assertEquals(near("1"), judge(clip("new one", hash = photo), work("1", "Golden Garden Party", hash = close)))
        assertEquals(sure("1"), judge(clip("party time", hash = photo), work("1", "Golden Garden Party", hash = close)))
        assertEquals("a black picture says nothing", near(), judge(clip("new one", hash = 0L), work("1", "Golden Garden Party", hash = 0L)))
    }

    @Test fun searchPhrase() {
        assertEquals("late night library", ClipText.query("Alina Vale in “Late Night Library” — full video https://x.example/a", names))
        assertEquals("rainy window morning", ClipText.query("Out now! Rainy window morning with @mira #new", names))
        assertEquals("", ClipText.query("link in bio", names))
        assertEquals(listOf("beach day", "solo time"), ClipText.hashtags("hi #BeachDay #solo_time #solo_time"))
        assertEquals(setOf("massage", "outdoor"), ClipText.known(ClipFacts("k", "relax #OilMassage", tags = listOf("Outdoors"))).toSet())
    }

    @Test fun gateIsTheSameForEverySource() {
        fun ok(c: ClipFacts, focus: String? = null) = ClipGate.allows(c, setOf("skip"), focus)
        assertTrue(ok(clip("Sunny day")))
        assertFalse(ok(clip("x", who = listOf("a", "skip"))))
        assertTrue(ok(clip("x", who = listOf("skip")), focus = "skip"))
        assertFalse(ok(clip("she is 17 years old"), focus = "a"))
    }

    // ---------- the mix ----------

    private fun cards(lane: ClipLane, n: Int, who: (Int) -> List<String> = { emptyList() }) = (0 until n).map { ClipMix.Card("$lane$it", lane, who(it)) }

    @Test fun mixTakesTurnsAndKeepsEachOrder() {
        val three = listOf(ClipLane.ACCOUNTS to 8, ClipLane.LIBRARY to 6, ClipLane.GLIMPSE to 6)
        val out = ClipMix.order(three.associate { (l, n) -> l to cards(l, n) })
        assertEquals(20, out.map { it.key }.toSet().size)
        for ((l, n) in three) assertEquals((0 until n).map { "$l$it" }, out.filter { it.lane == l }.map { it.key })
        assertEquals("every source from the start", 3, out.take(3).map { it.lane }.toSet().size)
        assertEquals(4, out.take(10).count { it.lane == ClipLane.ACCOUNTS })
        for (i in 2 until out.size) assertFalse("$i", out[i].lane == out[i - 1].lane && out[i].lane == out[i - 2].lane)
    }

    @Test fun mixSpreadsPerformers() {
        val out = ClipMix.order(mapOf(ClipLane.ACCOUNTS to cards(ClipLane.ACCOUNTS, 6) { if (it < 3) listOf("a") else listOf("b$it") }))
        assertEquals(6, out.size)
        assertEquals(listOf(0, 3, 4, 1).map { "ACCOUNTS$it" }, out.take(4).map { it.key })
    }

    @Test fun momentsNowAndThen() {
        val out = ClipMix.order(mapOf(ClipLane.ACCOUNTS to cards(ClipLane.ACCOUNTS, 30), ClipLane.MOMENT to cards(ClipLane.MOMENT, 5)))
        assertEquals(listOf(5, 18, 31), out.indices.filter { out[it].lane == ClipLane.MOMENT })
        assertEquals("nothing else there", 2, ClipMix.order(mapOf(ClipLane.MOMENT to cards(ClipLane.MOMENT, 2))).size)
        val more = ClipMix.order(mapOf(ClipLane.ACCOUNTS to cards(ClipLane.ACCOUNTS, 40), ClipLane.MOMENT to cards(ClipLane.MOMENT, 5)), before = out.take(10))
        assertFalse(more.any { it in out.take(10) })
        assertEquals("goes on counting from the last moment", 8, more.indexOfFirst { it.lane == ClipLane.MOMENT })
    }

    // ---------- moments ----------

    private fun moments(vararg l: Pair<String, Int>) = l.groupBy({ it.first }) { it.second }.mapValues { (k, s) -> MomentItem(WatchItem(k), s.associate { it.toString() to Moment(ts = 5, t = if (it == 100) "بداية" else "") }) }

    @Test fun theSameDrawAsThePhone() {
        assertEquals(0x811C9DC5u, MomentClips.mark(""))
        assertEquals(0xE40C292Cu, MomentClips.mark("a"))
        assertEquals(0xBF9CF968u, MomentClips.mark("foobar"))
    }

    @Test fun momentClips() {
        val m = moments("x" to 100, "x" to 900, "y" to 2, "z" to 50)
        var l = MomentClips.pick(m, emptyMap(), june)
        assertEquals("one of each video", listOf("x", "y", "z"), l.map { it.item }.sorted())
        assertEquals(0, l.first { it.item == "y" }.start)
        assertEquals(46, l.first { it.item == "z" }.start)
        assertEquals(20, l[0].len)
        assertEquals("the same all day", l, MomentClips.pick(m, emptyMap(), june + 60))
        l = MomentClips.pick(m, mapOf("mom:x@100" to june - day, "mom:z@50" to june - 6 * day), june)
        assertEquals("yesterday's rests, what was never shown first", listOf("y", "z"), l.map { it.item })
        l = MomentClips.pick(m, mapOf("mom:x@100" to june - 9 * day), june) { it == "x" }
        assertEquals(listOf(900), l.map { it.second })
    }

    // ---------- one taste ----------

    @Test fun clipTasteIsSmallAndNotCountedTwice() {
        assertEquals(mapOf("a" to 0.2, "c" to -0.2), OneTaste.clips(mapOf("a" to 2.0, "b" to 0.1, "c" to -2.0)))
        assertEquals(0.15, OneTaste.joined(0.15, 0.1), 1e-9)
        assertEquals(-0.2, OneTaste.joined(-0.1, -0.2), 1e-9)
        assertEquals(0.1, OneTaste.joined(0.2, -0.1), 1e-9)
    }

    @Test fun ratingsLiftClips() {
        val t = OneTaste.works(listOf(Work("w", r = 5, who = listOf("a")), Work("v", r = 1, who = listOf("b")), Work("u", who = listOf("c"))))
        assertTrue(t.getValue("a") > 0 && t.getValue("a") <= 0.4)
        assertTrue(t.getValue("b") < 0)
        assertFalse("c" in t)
    }

    @Test fun signsFadeAndStaySmall() {
        assertEquals(-0.35, ClipSigns.view(0.05, 2.0), 1e-9)
        assertEquals("a long look at a long video is no skip", 0.15, ClipSigns.view(0.05, 25.0), 1e-9)
        assertEquals(1.0, ClipSigns.view(2.0, 20.0), 1e-9)
        var s = ClipSigns.State()
        repeat(20) { s = ClipSigns.add(s, listOf("a"), 1.0, 100) }
        assertEquals(2.0, s.aff.getValue("a"), 1e-9)
        assertTrue(ClipSigns.fade(s, 160).aff.getValue("a") < 1.0)
        assertEquals(s, ClipSigns.fade(s, 100))
    }

    // ---------- the same clip twice ----------

    private fun copy(k: String, h: Int = 720, dur: Double = 12.0, hash: Long?, lib: Boolean = false, video: String = "") = ClipDupes.Copy(ClipFacts(k, dur = dur, hash = hash, height = h), video, inLibrary = lib)

    @Test fun sameClipOnce() {
        val g = ClipDupes.groups(listOf(copy("low", 480, hash = photo), copy("best", 1080, 12.8, photo xor 1), copy("other", hash = photo.inv()), copy("long", dur = 40.0, hash = photo)))
        assertEquals(listOf(listOf("best", "low"), listOf("other"), listOf("long")), g.map { l -> l.map { it.facts.key } })
        assertEquals("the one known to be hers first", listOf("hers", "hd"), ClipDupes.groups(listOf(copy("hd", 1080, hash = photo), copy("hers", hash = photo, lib = true)))[0].map { it.facts.key })
        assertEquals("a black picture", 2, ClipDupes.groups(listOf(copy("a", hash = 0L), copy("b", hash = 0L))).size)
        assertEquals("an unknown length needs a closer picture", 2, ClipDupes.groups(listOf(copy("a", dur = 0.0, hash = photo), copy("b", hash = photo xor 7))).size)
        assertEquals(2, ClipDupes.groups(listOf(copy("a", hash = null, video = "u"), copy("b", hash = null, video = "u"), copy("c", hash = null))).size)
    }

    // ---------- around a release, groups, digest, session ----------

    @Test fun aroundRelease() {
        val w = work("1", "Midnight Train Station", date = "2026-06-10")
        fun c(k: String, d: Int, text: String = "", who: String = "a") = ClipFacts(k, text, listOf(who), ts = if (d == 0) 0.0 else june + d * day)
        val l = listOf(c("far", -46), c("edge", 45), c("near", -3), c("named", 300, "Midnight Train Station again"), c("hers", 1, who = "b"), c("undated", 0))
        assertEquals(listOf("named", "near", "edge"), ClipsAround.shelf(w, l, names))
        assertEquals("a year only: the title alone", listOf("named"), ClipsAround.shelf(w.copy(date = "2026"), l, names))
        assertEquals(listOf("named"), ClipsAround.shelf(w, l, names, limit = 1))
    }

    @Test fun savedGroups() {
        fun c(k: String, who: String, text: String) = ClipFacts(k, text, listOf(who).filter { it.isNotEmpty() })
        fun g(id: String, vararg keys: String) = ClipGroups.Group(id, keys.toList())
        val l = listOf(c("1", "a", "#massage"), c("2", "b", "#massage #outdoor"), c("3", "b", "rough"), c("4", "", "hello"), c("5", "a", "#massage"))
        assertEquals(listOf(g("a", "1", "5"), g("b", "2", "3"), g("", "4")), ClipGroups.make(l, ClipGroups.By.WHO))
        assertEquals("a tag met once is no group", listOf(g("massage", "1", "2", "5"), g("", "3", "4")), ClipGroups.make(l, ClipGroups.By.TAG))
        assertEquals(listOf(g("calm", "1", "2"), g("wild", "3"), g("", "4")), ClipGroups.make(l, ClipGroups.By.MOOD, filed = setOf("5")))
        assertNull(ClipGroups.mood(emptyList()))
    }

    @Test fun digestDay() {
        fun week(s: String) = ClipDigest.week(LocalDateTime.parse(s))
        assertEquals("2026-12-25", week("2026-12-25T13:00:00"))
        assertEquals("Saturday = yesterday's", "2026-12-25", week("2026-12-26T13:00:00"))
        assertNull(week("2026-12-24T23:00:00"))
        assertEquals("2026-12-25", week("2026-12-25T00:30:00"))
        assertNull(week("2026-12-27T13:00:00"))
    }

    @Test fun digestPick() {
        fun i(k: String, who: String, s: Double, dur: Double = 60.0, ago: Int = 1) = ClipDigest.Item(ClipFacts(k, who = listOf(who), dur = dur, ts = june - ago * day), s)
        val l = listOf(i("a1", "a", 9.0), i("a2", "a", 8.0), i("a3", "a", 7.0), i("b1", "b", 6.0), i("old", "b", 5.0, ago = 8), i("seen", "b", 5.0), i("long", "b", 5.0, dur = 400.0), i("z", "z", 5.0), i("b2", "b", 1.0), i("a4", "a", 0.5))
        val out = ClipDigest.pick(l, setOf("a", "b"), setOf("seen"), june)
        assertEquals("five minutes, two of each before a third", setOf("a1", "a2", "b1", "b2", "a3"), out.toSet())
        assertEquals("not her twice in a row", listOf("a1", "b1"), out.take(2))
        assertEquals("fewer than three", emptyList<String>(), ClipDigest.pick(l.take(2), setOf("a"), emptySet(), june))
    }

    @Test fun session() {
        val c = ClipFacts("k", "relax #OilMassage", listOf("a"), "Old Mill", listOf("Outdoors"))
        assertTrue(ClipFocus.fits(c, "pf", "a"))
        assertFalse(ClipFocus.fits(c, "pf", "b"))
        for (v in listOf("massage", "#oil massage", "outdoors", "outdoor")) assertTrue(v, ClipFocus.fits(c, "tg", v))
        assertFalse(ClipFocus.fits(c, "tg", "solo"))
        assertEquals(listOf(12.0, 30.0, 90.0, 90.0), listOf(4.0, 30.0, 1800.0, Double.NaN).map { ClipFocus.stay(it) })
    }
}
