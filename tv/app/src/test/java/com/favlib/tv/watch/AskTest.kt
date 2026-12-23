package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import org.junit.Assert.*
import org.junit.Test
import java.time.LocalDate

class AskTest {
    private val today = LocalDate.of(2026, 12, 23)
    private val lib = LibrarySnapshot(
        performers = listOf(
            Performer("a", "Alina Vale", birth = "1998-03-01", country = "BR", tags = listOf("Blonde", "Natural"), rating = 4.5, fav = true, height = 172.0),
            Performer("b", "Mira Storm", birth = "1990-03-01", country = "CZ", tags = listOf("Brunette", "Blue Eyes", "Tattoos"), rating = 3.0, height = 158.0),
            Performer("c", "Lexa Rowe", birth = "2003-05-05", country = "US", rating = 0.0),
            Performer("m", "Too Young", birth = "2012-01-01", tags = listOf("Blonde")),
        ),
        works = listOf(
            Work("w1", "Morning Light", "Blue Room", d = "2026-12-01", du = 45, who = listOf("a"), tg = listOf("Massage")),
            Work("w2", "City", "Blue Room", d = "2024-05-01", du = 20, who = listOf("a"), seen = true),
            Work("w3", "Weekend", "Velvet Films", d = "2023-05-01", du = 70, who = listOf("a", "b"), r = 5),
            Work("w4", "Golden Hour", "Velvet Films", d = "2025-05-01", du = 33, who = listOf("c"), tg = listOf("Blonde", "Pool")),
            Work("w5", "Late", "Lumen", d = "2025-06-01", du = 34, who = listOf("c"), tg = listOf("Blonde Hair")),
            Work("w6", "No", "Lumen", d = "2025-06-01", du = 50, who = listOf("m")),
        ),
    )
    private val words = AskWords(lib)
    private fun q(s: String) = AskParser.parse(s, words, today)
    private fun works(s: String) = AskSearch(lib, today).works(q(s)).map { it.key }
    private fun chips(s: String) = q(s).chips { id -> lib.performers.first { it.id == id }.name }.map { it.label }

    // the phone's own examples (EnginesTests.testNaturalLanguage)
    @Test fun samePhrasesAsThePhone() {
        val a = q("شقراء برازيلية بين 20 و25 تقييمها 4 فما فوق")
        assertEquals(setOf("BLONDE"), a.hair); assertEquals(setOf("BR"), a.countries); assertEquals(20, a.minAge); assertEquals(25, a.maxAge); assertEquals(4.0, a.minRating!!, 0.0); assertEquals("", a.text)
        val b = q("سمراء طويلة بدون وشوم")
        assertEquals(false, b.tattoos); assertEquals(setOf("BLACK"), b.eth); assertEquals(170, b.minHeight)
        assertEquals("never under 18", 18, q("عمرها 17").minAge)
        assertTrue(q("Jane Doe").isEmpty); assertFalse(q("Jane Doe").sentence)
    }

    @Test fun theOwnersSentence() {
        val a = q("شقراء أطول من نص ساعة ما شفتها")
        assertEquals(Ask(hair = setOf("BLONDE"), minMin = 30, seen = false), a); assertTrue(a.sentence)
        assertEquals(listOf("شقراء", "المدة 30 وفوق د", "ما شفتها"), chips("شقراء أطول من نص ساعة ما شفتها"))
        // w4, w5: her hair is known from two works she is alone in; the minor's work never
        assertEquals(listOf("w1", "w5", "w4", "w3"), works("شقراء أطول من نص ساعة ما شفتها"))
    }

    @Test fun lengths() {
        assertEquals(90, q("فوق ساعة ونص").minMin); assertEquals(120, q("أطول من ساعتين").minMin); assertEquals(15, q("أقل من ربع ساعة").maxMin); assertEquals(45, q("تحت ساعة إلا ربع").maxMin)
        q("بين 20 و 40 دقيقة").let { assertEquals(20, it.minMin); assertEquals(40, it.maxMin); assertNull(it.minAge) }
        q("من نص ساعة إلى ساعة").let { assertEquals(30, it.minMin); assertEquals(60, it.maxMin) }
        q("longer than 40 minutes").let { assertEquals(40, it.minMin); assertNull(it.minAge); assertEquals("", it.text) }
        assertEquals(180, q("اكثر من ٣ ساعات").minMin); assertEquals(24, q("حدود نص ساعة").minMin); assertEquals(36, q("حدود نص ساعة").maxMin)
        // short is about the video when a video is named, about her otherwise (as on the phone)
        assertEquals(25, q("فيديو قصير").maxMin); assertEquals(160, q("قصيرة").maxHeight); assertNull(q("فيديو قصير").maxHeight)
        assertEquals(170, q("شقراء أطول من 170").minHeight); assertNull(q("شقراء أطول من 170").minMin)
    }

    @Test fun yearsQualityAndMarks() {
        assertEquals(2023 to 2023, q("أعمال سنة 2023").let { it.fromYear to it.toYear }); assertEquals(2023, q("بعد 2022").fromYear); assertEquals(2019, q("قبل 2020").toYear)
        assertEquals(2020 to 2022, q("من 2020 إلى 2022").let { it.fromYear to it.toYear }); assertEquals(2026, q("هالسنة").fromYear); assertEquals(31, q("آخر شهر").days)
        assertEquals(2160, q("شقراء 4K").quality); assertEquals(1080, q("جودة عالية").quality); assertEquals(1080, q("1080").quality); assertNull(q("1080").fromYear)
        assertEquals(true, q("اللي شفتها").seen); assertTrue(q("مفضلاتي").fav); assertTrue(q("للمشاهدة").queued); assertEquals("long", q("الأطول").sort)
        assertEquals(4.5, q("تقييم 4.5").minRating!!, 0.0)
    }

    @Test fun namesStudiosAndTags() {
        val a = q("Alina Vale مع Mira Storm")
        assertEquals(setOf("a", "b"), a.who.toSet()); assertFalse(a.anyOf); assertTrue(a.sentence); assertEquals(listOf("w3"), works("Alina Vale مع Mira Storm"))
        assertTrue(q("alina vale او mira storm").anyOf)
        assertFalse("a name alone is searched as before", q("Alina Vale").sentence)
        assertEquals(listOf("w1"), works("alina vale من blue room ما شفتها")); assertEquals(listOf("Blue Room"), q("alina vale blue room").studios)
        assertEquals("known by the library's own tag", listOf("Massage"), q("شقراء مساج").tags); assertEquals(listOf("w1"), works("شقراء مساج"))
        assertEquals("a tag nobody has stays a word", "يوغا", q("شقراء يوغا").text)
        assertEquals("Alina Vale", q("Alina Vale أطول من ساعة").plain { "Alina Vale" })
    }

    @Test fun herLooksAreNeverGuessed() {
        val s = AskSearch(lib, today)
        assertEquals(listOf("b"), s.performers(q("عيون زرقاء")).map { it.id }); assertEquals(listOf("a", "c"), s.performers(q("شقراء")).map { it.id })
        assertTrue("nobody is known to have them", s.performers(q("عيون خضراء")).isEmpty())
        assertEquals(listOf("b"), s.performers(q("بوشوم")).map { it.id }); assertTrue(s.performers(q("بدون وشوم")).isEmpty())
        assertEquals(listOf("a"), s.performers(q("برازيلية طويلة صدر طبيعي")).map { it.id }); assertEquals(listOf("c"), s.performers(q("عمرها تحت 25")).map { it.id })
        // what the phone says of her counts before any tag
        val told = lib.copy(performers = lib.performers.map { if (it.id == "c") it.copy(facts = mapOf("hair_color" to "RED", "tattoos" to "no")) else it })
        assertEquals(listOf("a"), AskSearch(told, today).performers(q("شقراء")).map { it.id }); assertEquals(listOf("c"), AskSearch(told, today).performers(q("بدون وشوم")).map { it.id })
    }

    @Test fun herAgeAtTheTime() {
        assertEquals(listOf("w3"), works("عمرها 25 وقت التصوير")); assertEquals(listOf("العمر 25 وقت التصوير"), chips("عمرها 25 وقت التصوير"))
        val then17 = lib.copy(works = lib.works + Work("bad", d = "2020-01-01", du = 30, who = listOf("a", "c")))
        assertFalse("bad" in AskSearch(then17, today).works(q("عمرها 21 وقت التصوير")).map { it.key })
    }

    @Test fun chipsComeOff() {
        val a = q("شقراء أطول من نص ساعة ما شفتها تقييمها 4")
        assertEquals(Ask(minMin = 30, seen = false), a.without(listOf("hair:BLONDE", "rating"))); assertTrue(a.without(a.chips { null }.map { it.key }).isEmpty)
        assertEquals(a, a.without("nothing"))
    }

    @Test fun otherResultsAreFilteredByWhatIsKnownOfThem() {
        val a = q("أطول من نص ساعة ما شفتها 1080")
        assertTrue(a.fits(BrowseEntry("x", "t", durSec = 1_900, quality = 1080))); assertFalse(a.fits(BrowseEntry("x", "t", durSec = 1_900))); assertFalse(a.fits(BrowseEntry("x", "t", durSec = 1_900, quality = 1080, seen = true)))
    }
}
