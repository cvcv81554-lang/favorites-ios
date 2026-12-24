package com.favlib.tv.news

import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.news.NewsItem
import com.favlib.tv.ui.news.NewsRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** نفس حالات FavCore/PressTests.swift — القاعدتان لازم تتطابقان. */
class NewsRulesTest {

    @Test
    fun keepsRealNewsDropsReleases() {
        val keep = listOf(
            "Jane Doe Nominated for Best Actress" to "award",
            "Jane Doe Wins Award for Best Scene" to "award",
            "Jane Doe Retires From Adult Entertainment" to "career",
            "Jane Doe Makes Comeback After 3-Year Hiatus" to "career",
            "Jane Doe Sits Down With Podcast Host" to "interview",
            "Q&A: Jane Doe on Her First Year" to "interview",
            "Jane Doe Inks Deal With Talent Agency" to "signing",
            "Studio X Names Jane Doe Its Newest Contract Star" to "signing",
            "Jane Doe Parts Ways With Studio X" to "move",
            "Jane Doe Launches Clothing Line" to "venture",
            "Jane Doe Makes Directorial Debut" to "venture",
            "Jane Doe to Appear at Exxxotica Booth" to "event",
            "Jane Doe Set for Feature Dancing Weekend in Vegas" to "event",
            "Jane Doe Announces Engagement" to "announce",
            "مقابلة مع جين دو عن بدايتها" to "interview",
            "جين دو تعلن اعتزالها" to "career",
            "جين دو فازت بجائزة أفضل ممثلة" to "award",
        )
        for ((t, k) in keep) assertEquals(t, k, NewsRules.classify(t))
        val drop = listOf(
            "Jane Doe Stars in New Scene for Studio X",
            "Award-Winning Jane Doe Headlines Studio X Feature",
            "Studio X Releases 'Title 4' Starring Jane Doe",
            "Jane Doe, John Roe Pair Up in Latest Release",
            "Studio X Debuts New Series With Jane Doe",
            "Contract Star Jane Doe Stars in New Movie",
            "This Week's Top 10 Bestsellers",
            "Behind the Scenes With Jane Doe",
            "Trailer: Jane Doe in Title",
            "مشهد جديد لجين دو مع استوديو إكس",
            "فيلم جديد من بطولة جين دو",
        )
        for (t in drop) assertNull(t, NewsRules.classify(t))
        assertEquals("news", NewsRules.classify("Weather report"))
        assertNull(NewsRules.classify("Jane Doe Goes Big", "Her new scene for Studio X is out now."))
        assertEquals("award", NewsRules.classify("Jane Doe Goes Big", "She was nominated for three awards."))
        assertNull(NewsRules.classify("Good morning everyone, love you all", strict = true))
        assertEquals("event", NewsRules.classify("See you at the AVN Expo this week, booth 412!", strict = true))
        assertNull(NewsRules.classify("New scene out now with @studio", strict = true))
    }

    @Test
    fun shorterNameInsideLongerNameDoesNotMatch() {
        val ann = Performer(id = "a", name = "Ann Smith", fav = true, birth = "1990-01-01")
        val mary = Performer(id = "m", name = "Mary Ann Smith", fav = true, birth = "1990-01-01")
        val item = NewsItem("Mary Ann Smith Retires", "https://e.com/1", 1, "S")
        assertEquals(listOf("m"), NewsRules.match(listOf(item), listOf(ann, mary))["https://e.com/1"]?.map { it.id })
        val item2 = NewsItem("Mary talks retirement", "https://e.com/2", 1, "S")
        assertTrue(NewsRules.match(listOf(item2), listOf(ann, mary)).isEmpty())
        val noBirth = Performer(id = "x", name = "Kim Example", fav = true)
        val item3 = NewsItem("Kim Example Interview", "https://e.com/3", 1, "S")
        assertTrue(NewsRules.match(listOf(item3), listOf(noBirth)).isEmpty())
    }

    @Test
    fun storiesDedupeAcrossSources() {
        val day = 86_400_000L
        val jane = Performer(id = "j", name = "Jane Doe", rating = 2.0, birth = "1990-01-01")
        val items = listOf(
            NewsItem("Jane Doe Wins Best Newcomer at Awards", "https://xbiz.example/1", 2 * day, "XBIZ"),
            NewsItem("Jane Doe wins Best Newcomer at the awards", "https://avn.example/9", 3 * day, "AVN"),
            NewsItem("Jane Doe Stars in New Scene", "https://avn.example/10", 3 * day, "AVN"),
            NewsItem("Industry Group Announces Safety Summit", "https://xbiz.example/2", day, "XBIZ"),
        )
        val s = NewsRules.stories(items, listOf(jane))
        assertEquals(2, s.size)
        val award = s.first { it.category == "award" }
        assertEquals(setOf("XBIZ", "AVN"), award.sources.toSet())
        assertEquals(listOf("j"), award.performers.map { it.id })
        assertTrue(s.any { it.performers.isEmpty() })
    }

    @Test
    fun googleNewsAndSocial() {
        val raw = listOf(
            NewsItem("Jane Doe Opens Up About Retirement - Example Times", "https://news.google.com/a", 1, "Google News", "x"),
            NewsItem("ジェーン 記事", "https://news.google.com/b", 1, "Google News"),
        )
        val c = NewsRules.cleanGoogleNews(raw)
        assertEquals(1, c.size)
        assertEquals("Jane Doe Opens Up About Retirement", c[0].title)
        assertEquals("Example Times", c[0].source)
        val jane = Performer(id = "j", name = "Jane Doe", fav = true, birth = "1990-01-01")
        assertNotNull(NewsRules.googleNewsUrl(jane))
        assertNull(NewsRules.googleNewsUrl(Performer(id = "m", name = "Mononym", fav = true, birth = "1990-01-01")))
        assertEquals(0, NewsRules.googleTargets(listOf(jane), mapOf("j" to 1000L), now = 2000L).size)
        assertEquals(listOf("j"), NewsRules.googleTargets(listOf(jane), emptyMap(), now = 2000L).map { it.id })
        val clips = listOf(
            Clip(id = "1", url = "https://v/1.mp4", title = "See you at the AVN Expo this week, booth 412!", src = "x", who = listOf("j"), date = "2026-12-10", handle = "jane"),
            Clip(id = "2", url = "https://v/2.mp4", title = "New scene out now with @studio", src = "x", who = listOf("j"), date = "2026-12-10", handle = "jane"),
            Clip(id = "3", url = "https://v/3.mp4", title = "See you at the AVN Expo this week, booth 9!", src = "redgifs", who = listOf("j"), date = "2026-12-10", handle = "jane"),
        )
        val st = NewsRules.socialStories(clips, listOf(jane), 0)
        assertEquals(1, st.size)
        assertEquals("event", st[0].category)
        assertEquals(listOf("https://x.com/jane"), st[0].links)
    }

    @Test
    fun picturesOfAStory() {
        assertTrue(NewsRules.isPicture("https://x.test/a.jpg?w=1", null))
        assertTrue(NewsRules.isPicture("https://x.test/a", "image/webp"))
        assertFalse(NewsRules.isPicture("http://x.test/a.jpg", "image/jpeg"))
        assertFalse(NewsRules.isPicture("https://x.test/a.mp4", "video/mp4"))
        assertFalse(NewsRules.isPicture(null, null))
        assertEquals("https://x.test/a.jpg?a=1&b=2", NewsRules.firstPicture("<p>Hi</p><img class=\"w\" src=\"https://x.test/a.jpg?a=1&amp;b=2\">"))
        assertEquals("", NewsRules.firstPicture("plain words"))
    }
}
