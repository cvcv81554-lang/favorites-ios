package com.favlib.tv.diag

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDateTime
import java.time.ZoneId

class DiagRulesTest {
    private val front = 100
    private val back = 400

    @Test
    fun exitReasonsMapToKindsAndTitles() {
        val lmk = DiagRules.exitKind(DiagRules.R_LOW_MEMORY, 0, front, null)
        assertEquals("exit", lmk.kind)
        assertEquals("النظام قفل التطبيق: الذاكرة خلصت", lmk.title)
        assertTrue(lmk.record)
        assertEquals("info", DiagRules.exitKind(DiagRules.R_LOW_MEMORY, 0, back, null).kind)

        assertEquals("crash", DiagRules.exitKind(DiagRules.R_CRASH, 0, front, "crash").kind)
        assertEquals("native", DiagRules.exitKind(DiagRules.R_CRASH_NATIVE, 6, back, null).kind)
        assertEquals("anr", DiagRules.exitKind(DiagRules.R_ANR, 0, front, "user request after error").kind)
        assertEquals("crash", DiagRules.exitKind(DiagRules.R_INITIALIZATION_FAILURE, 0, front, null).kind)

        val sig = DiagRules.exitKind(DiagRules.R_SIGNALED, 9, front, null)
        assertEquals("exit", sig.kind)
        assertTrue(sig.title.contains("الذاكرة"))
        assertTrue(DiagRules.exitKind(DiagRules.R_SIGNALED, 15, front, null).title.contains("15"))
        assertTrue(DiagRules.exitKind(DiagRules.R_SIGNALED, 15, front, "lmk").title.contains("الذاكرة"))
        assertEquals("info", DiagRules.exitKind(DiagRules.R_SIGNALED, 9, back, null).kind)
        assertEquals("exit", DiagRules.exitKind(DiagRules.R_EXCESSIVE_RESOURCE_USAGE, 0, front, null).kind)
    }

    @Test
    fun normalExitsAreNotRecorded() {
        for (r in listOf(DiagRules.R_EXIT_SELF, DiagRules.R_USER_REQUESTED, DiagRules.R_USER_STOPPED,
            DiagRules.R_PACKAGE_UPDATED, DiagRules.R_FREEZER, DiagRules.R_PACKAGE_STATE_CHANGE)) {
            assertFalse("reason $r", DiagRules.exitKind(r, 0, front, null).record)
        }
        assertEquals("info", DiagRules.exitKind(DiagRules.R_UNKNOWN, 0, front, null).kind)
        assertEquals("LOW_MEMORY", DiagRules.reasonName(3))
        assertEquals("REASON_99", DiagRules.reasonName(99))
    }

    @Test
    fun crashDedupWindow() {
        assertTrue(DiagRules.nearAny(100_000, listOf(90_000L)))
        assertFalse(DiagRules.nearAny(100_000, listOf(50_000L)))
        assertFalse(DiagRules.nearAny(100_000, emptyList()))
    }

    @Test
    fun redactKeepsHostsOnly() {
        assertEquals("open https://torrentio.strem.fun/… failed",
            DiagRules.redact("open https://torrentio.strem.fun/realdebrid=ABCDEF123/manifest.json failed"))
        assertEquals("GET http://example.com/… 404", DiagRules.redact("GET http://example.com/video.mp4?token=xyz&e=1 404"))
        assertEquals("host https://www.xnxx.com/", DiagRules.redact("host https://www.xnxx.com/"))
        assertEquals("host https://www.xnxx.com", DiagRules.redact("host https://www.xnxx.com"))
        assertEquals("apikey=… other", DiagRules.redact("apikey=SECRET123 other"))
        assertEquals("PrivateKey = …", DiagRules.redact("PrivateKey = abcdEFGH+/="))
        assertEquals("Authorization: …", DiagRules.redact("Authorization: Bearer abc.def"))
        // stack frames stay readable
        val frame = "at com.favlib.tv.watch.AddonClient.get(AddonClient.kt:88)"
        assertEquals(frame, DiagRules.redact(frame))
        assertEquals("itemKey=w1", DiagRules.redact("itemKey=w1"))
    }

    @Test
    fun anrExcerptStartsAtMainThread() {
        val trace = "\n----- pid 123 at 2026-12-18 -----\nCmd line: com.favlib.favoritestv\nBuild: x\n" +
            "lots of runtime stats\n".repeat(50) +
            "\n\"main\" prio=5 tid=1 Blocked\n  at com.favlib.tv.Foo.bar(Foo.kt:1)\n  - waiting on https://cdn.site.com/a?b=c\n"
        val out = DiagRules.traceExcerpt(trace.toByteArray())
        assertTrue(out.startsWith("----- pid 123"))
        assertTrue(out.contains("\"main\" prio=5"))
        assertFalse(out.contains("lots of runtime stats"))
        assertTrue(out.contains("https://cdn.site.com/…"))
        assertFalse(out.contains("b=c"))
        assertTrue(DiagRules.traceExcerpt(ByteArray(20_000) { 'a'.code.toByte() }).length <= 6000)
        assertEquals("", DiagRules.traceExcerpt(ByteArray(0)))
    }

    @Test
    fun tombstoneBinaryBecomesStrings() {
        val bin = byteArrayOf(0x0A, 0x02, 0x01, 0x00) + "Abort message: 'bad'".toByteArray() + byteArrayOf(0x00, 0x12, 0x03) +
            "libwebviewchromium.so".toByteArray() + byteArrayOf(0x01, 0x02)
        assertTrue(DiagRules.looksBinary(bin))
        val out = DiagRules.traceExcerpt(bin)
        assertTrue(out.contains("Abort message: 'bad'"))
        assertTrue(out.contains("libwebviewchromium.so"))
        assertFalse(DiagRules.looksBinary("plain text\nline two\ttab".toByteArray()))
    }

    private fun ev(kind: String, at: Long, ms: Long = 0) = DiagEvent(at, kind, "t", ms = ms)

    @Test
    fun summaryCountsLastSevenDays() {
        val now = 30L * 86_400_000L
        val day = 86_400_000L
        val events = listOf(
            ev("crash", now - day), ev("native", now - 2 * day), ev("exit", now - 3 * day), ev("anr", now - day),
            ev("crash", now - 10 * day),                      // older than a week
            ev("freeze", now - day, 1200), ev("freeze", now - 2 * day, 4300), ev("freeze", now - 9 * day, 9000),
            ev("memory", now - day), ev("site", now - day), ev("info", now - day),
            ev("launch", now - day, 2000), ev("launch", now - 20 * day, 4000),
        )
        val s = DiagRules.summary(events, now)
        assertEquals(4, s.crashes)
        assertEquals(2, s.freezes)
        assertEquals(1, s.memory)
        assertEquals(3000L, s.avgLaunchMs)
        assertEquals(4300L, s.worstFreeze?.ms)
        val empty = DiagRules.summary(emptyList(), now)
        assertNull(empty.avgLaunchMs)
        assertNull(empty.worstFreeze)
        assertEquals(0, empty.crashes)
    }

    @Test
    fun filters() {
        assertTrue(DiagRules.Filter.ALL.matches("info"))
        assertTrue(DiagRules.Filter.PROBLEMS.matches("freeze"))
        assertTrue(DiagRules.Filter.PROBLEMS.matches("site"))
        assertFalse(DiagRules.Filter.PROBLEMS.matches("launch"))
        assertFalse(DiagRules.Filter.PROBLEMS.matches("info"))
        assertTrue(DiagRules.Filter.CRASH.matches("exit"))
        assertTrue(DiagRules.Filter.CRASH.matches("anr"))
        assertFalse(DiagRules.Filter.CRASH.matches("freeze"))
        assertTrue(DiagRules.Filter.FREEZE.matches("anr"))
        assertTrue(DiagRules.Filter.SITES.matches("search"))
        assertTrue(DiagRules.Filter.LAUNCH.matches("launch"))
        assertEquals(listOf("الكل", "المشاكل", "الانهيار", "التجمّد", "المواقع", "الفتح"), DiagRules.Filter.entries.map { it.label })
    }

    @Test
    fun formattingAndScreens() {
        assertEquals("1.8 ث", DiagRules.secs(1834))
        assertEquals("المشاهدة", DiagRules.screenName("watch"))
        assertEquals("صفحة ممثلة", DiagRules.screenName("performer"))
        assertEquals("other", DiagRules.screenName("other"))
        val z = ZoneId.of("Asia/Riyadh")
        val now = LocalDateTime.of(2026, 12, 18, 22, 0).atZone(z).toInstant().toEpochMilli()
        val today = LocalDateTime.of(2026, 12, 18, 21, 14).atZone(z).toInstant().toEpochMilli()
        val yest = LocalDateTime.of(2026, 12, 17, 9, 5).atZone(z).toInstant().toEpochMilli()
        val old = LocalDateTime.of(2026, 12, 2, 0, 30).atZone(z).toInstant().toEpochMilli()
        assertEquals("اليوم 9:14 م", DiagRules.whenLabel(today, now, z))
        assertEquals("أمس 9:05 ص", DiagRules.whenLabel(yest, now, z))
        assertEquals("2 ديسمبر 12:30 ص", DiagRules.whenLabel(old, now, z))
    }

    @Test
    fun shareTextIsRedactedAndComplete() {
        val now = 10L * 86_400_000L
        val events = listOf(
            DiagEvent(now - 1000, "freeze", "الواجهة وقفت 2.0 ث", "at x\nurl https://a.b/c?key=1", "المشاهدة", 2000),
            DiagEvent(now - 5000, "crash", "التطبيق طاح · IllegalStateException", "token=abc"),
        )
        val txt = DiagRules.shareText(events, listOf("الإصدار: 1.0.1"), "crash at https://x.y/z", now, ZoneId.of("UTC"))
        assertTrue(txt.contains("الإصدار: 1.0.1"))
        assertTrue(txt.contains("انهيار 1"))
        assertTrue(txt.contains("تجمّد 1"))
        assertTrue(txt.contains("الشاشة: المشاهدة"))
        assertFalse(txt.contains("key=1"))
        assertFalse(txt.contains("abc"))
        assertTrue(txt.contains("https://x.y/…"))
        // newest first
        assertTrue(txt.indexOf("الواجهة وقفت") < txt.indexOf("التطبيق طاح"))
        assertNotNull(DiagRules.trimTitle(15))
        assertNull(DiagRules.trimTitle(20))
    }

    @Test
    fun exitDetailLines() {
        val d = DiagRules.exitDetail(DiagRules.R_LOW_MEMORY, 0, 100, 512_000, 600_000, "lmk", "", "المشاهدة", "")
        assertTrue(d.contains("LOW_MEMORY"))
        assertTrue(d.contains("PSS 500 MB"))
        assertTrue(d.contains("آخر شاشة: المشاهدة"))
        assertTrue(d.contains("قدامك على الشاشة"))
    }

    @Test
    fun mappingKinds() {
        assertEquals("anon", DiagRules.mapKind(""))
        assertEquals("webview", DiagRules.mapKind("/data/app/~~x/com.google.android.webview-1/base.apk"))
        assertEquals("java", DiagRules.mapKind("[anon:dalvik-main space]"))
        assertEquals("stacks", DiagRules.mapKind("[anon:stack_and_tls:1234]"))
        assertEquals("malloc", DiagRules.mapKind("[anon:scudo:primary]"))
        assertEquals("gpu", DiagRules.mapKind("/dev/mali0"))
        assertEquals("libs", DiagRules.mapKind("/system/lib/libstagefright_foundation.so"))
        assertEquals("libs", DiagRules.mapKind("/system/lib/libunwindstack.so"))
    }
}
