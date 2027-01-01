package com.favlib.tv.diag

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

/** Pure rules of «الأداء والأعطال» (plain JVM, unit-tested): exit reasons, redaction, summary, filters, text. */
object DiagRules {
    // ApplicationExitInfo.REASON_* (API 30+; 14–16 newer), copied so this file stays plain JVM.
    const val R_UNKNOWN = 0
    const val R_EXIT_SELF = 1
    const val R_SIGNALED = 2
    const val R_LOW_MEMORY = 3
    const val R_CRASH = 4
    const val R_CRASH_NATIVE = 5
    const val R_ANR = 6
    const val R_INITIALIZATION_FAILURE = 7
    const val R_PERMISSION_CHANGE = 8
    const val R_EXCESSIVE_RESOURCE_USAGE = 9
    const val R_USER_REQUESTED = 10
    const val R_USER_STOPPED = 11
    const val R_DEPENDENCY_DIED = 12
    const val R_OTHER = 13
    const val R_FREEZER = 14
    const val R_PACKAGE_STATE_CHANGE = 15
    const val R_PACKAGE_UPDATED = 16

    /** Kinds that threw the owner out of the app (the «انهيار» tile / filter). */
    val CRASH_KINDS = setOf("crash", "native", "exit", "anr")
    val FREEZE_KINDS = setOf("freeze", "anr")
    val SITE_KINDS = setOf("site", "search")

    data class ExitKind(val kind: String, val title: String, val record: Boolean = true)

    fun reasonName(reason: Int): String = when (reason) {
        R_UNKNOWN -> "UNKNOWN"
        R_EXIT_SELF -> "EXIT_SELF"
        R_SIGNALED -> "SIGNALED"
        R_LOW_MEMORY -> "LOW_MEMORY"
        R_CRASH -> "CRASH"
        R_CRASH_NATIVE -> "CRASH_NATIVE"
        R_ANR -> "ANR"
        R_INITIALIZATION_FAILURE -> "INITIALIZATION_FAILURE"
        R_PERMISSION_CHANGE -> "PERMISSION_CHANGE"
        R_EXCESSIVE_RESOURCE_USAGE -> "EXCESSIVE_RESOURCE_USAGE"
        R_USER_REQUESTED -> "USER_REQUESTED"
        R_USER_STOPPED -> "USER_STOPPED"
        R_DEPENDENCY_DIED -> "DEPENDENCY_DIED"
        R_OTHER -> "OTHER"
        R_FREEZER -> "FREEZER"
        R_PACKAGE_STATE_CHANGE -> "PACKAGE_STATE_CHANGE"
        R_PACKAGE_UPDATED -> "PACKAGE_UPDATED"
        else -> "REASON_$reason"
    }

    /** RunningAppProcessInfo.IMPORTANCE_*: ≤ 230 means the owner could see / hear the app. */
    fun inFront(importance: Int): Boolean = importance in 1..230

    fun importanceLabel(importance: Int): String = when {
        importance == 100 -> "قدامك على الشاشة"
        importance == 125 -> "خدمة شغالة قدام"
        importance in 101..230 -> "ظاهر"
        importance in 231..399 -> "بالخلفية (خدمة)"
        importance >= 400 -> "بالخلفية"
        else -> "$importance"
    }

    /**
     * Android's exit reason → kind + Gulf-Arabic title. Normal exits (the owner closed it, an update,
     * the app quitting itself) are not recorded. A kill while the app sat in the background is only «info».
     */
    fun exitKind(reason: Int, status: Int, importance: Int, description: String?): ExitKind {
        val front = inFront(importance)
        val lmk = description.orEmpty().contains("lmk", ignoreCase = true) ||
            description.orEmpty().contains("low mem", ignoreCase = true)
        return when (reason) {
            R_CRASH -> ExitKind("crash", "التطبيق طاح (خطأ في الكود)")
            R_CRASH_NATIVE -> ExitKind("native", "التطبيق طاح من جزء داخلي (المشغّل أو المتصفح)")
            R_ANR -> ExitKind("anr", "التطبيق علّق وأندرويد قفله")
            R_INITIALIZATION_FAILURE -> ExitKind("crash", "التطبيق ما قدر يشتغل")
            R_LOW_MEMORY ->
                if (front) ExitKind("exit", "النظام قفل التطبيق: الذاكرة خلصت")
                else ExitKind("info", "النظام قفل التطبيق وهو بالخلفية (الذاكرة)")
            R_SIGNALED -> when {
                !front -> ExitKind("info", "النظام قفل التطبيق وهو بالخلفية")
                lmk || status == 9 -> ExitKind("exit", "النظام قفل التطبيق فجأة (غالبًا الذاكرة)")
                else -> ExitKind("exit", "النظام قفل التطبيق (إشارة $status)")
            }
            R_EXCESSIVE_RESOURCE_USAGE -> ExitKind(if (front) "exit" else "info", "النظام قفله: استهلك موارد زيادة")
            R_DEPENDENCY_DIED -> ExitKind(if (front) "exit" else "info", "انقفل لأن جزء يعتمد عليه طاح")
            R_PERMISSION_CHANGE -> ExitKind("info", "انقفل بعد تغيير صلاحية")
            R_OTHER -> ExitKind("info", "انقفل: " + description.orEmpty().ifBlank { "سبب ثاني" }.take(60))
            R_UNKNOWN -> ExitKind("info", "انقفل (السبب مو معروف)")
            R_EXIT_SELF, R_USER_REQUESTED, R_USER_STOPPED, R_FREEZER, R_PACKAGE_STATE_CHANGE, R_PACKAGE_UPDATED ->
                ExitKind("info", "", record = false)
            else -> ExitKind("info", "انقفل (${reasonName(reason)})")
        }
    }

    /** True when a crash event the app wrote itself sits within [windowMs] of an exit (same crash twice). */
    fun nearAny(at: Long, times: Collection<Long>, windowMs: Long = 20_000): Boolean =
        times.any { kotlin.math.abs(it - at) <= windowMs }

    fun exitDetail(
        reason: Int, status: Int, importance: Int, pssKb: Long, rssKb: Long,
        description: String?, process: String, screen: String, trace: String,
    ): String = buildString {
        append("السبب: ").append(reasonName(reason)).append(" · الحالة: ").append(status).append('\n')
        append("وضع التطبيق: ").append(importanceLabel(importance)).append(" (").append(importance).append(")\n")
        if (pssKb > 0 || rssKb > 0) append("الذاكرة وقتها: PSS ").append(pssKb / 1024).append(" MB · RSS ").append(rssKb / 1024).append(" MB\n")
        if (!description.isNullOrBlank()) append("وصف النظام: ").append(redact(description.take(300))).append('\n')
        if (process.isNotEmpty()) append("العملية: ").append(process).append('\n')
        if (screen.isNotEmpty()) append("آخر شاشة: ").append(screen).append('\n')
        if (trace.isNotEmpty()) append('\n').append(trace)
    }.trimEnd()

    private val urlRe = Regex("""(?i)\b((?:https?|wss?|ftp|rtmp)://)([^/\s?#"'<>]+)([^\s"'<>]*)""")
    private val secretRe = Regex("""(?i)\b(api[_-]?key|apikey|access[_-]?token|token|auth|authorization|password|passwd|secret|private[_-]?key|privatekey|cookie|set-cookie)(\s*[=:]\s*)((?:Bearer\s+)?[^\s&,;]+)""")

    /**
     * Strips what must never leave the TV: a URL keeps only scheme + host (add-on URLs carry keys in the
     * path, queries carry tokens), and «key=…»/«token: …» style values become «…».
     */
    fun redact(s: String): String {
        if (s.isEmpty()) return s
        val noUrls = urlRe.replace(s) { m ->
            val rest = m.groupValues[3]
            m.groupValues[1] + m.groupValues[2] + if (rest.isEmpty() || rest == "/") rest else "/…"
        }
        return secretRe.replace(noUrls) { m -> m.groupValues[1] + m.groupValues[2] + "…" }
    }

    /** True for bytes that are not text (a native-crash tombstone is protobuf). */
    fun looksBinary(b: ByteArray): Boolean {
        if (b.isEmpty()) return false
        val n = minOf(b.size, 4096)
        var ctl = 0
        for (i in 0 until n) {
            val c = b[i].toInt() and 0xFF
            if (c < 0x09 || c in 0x0E..0x1F) ctl++
        }
        return ctl * 50 > n   // > 2 %
    }

    /** `strings`-style printable runs (≥ 4 chars) of binary data, one per line. */
    fun printableRuns(b: ByteArray, min: Int = 4): String {
        val out = StringBuilder()
        val cur = StringBuilder()
        fun flush() { if (cur.length >= min) out.append(cur).append('\n'); cur.setLength(0) }
        for (x in b) {
            val c = x.toInt() and 0xFF
            if (c in 0x20..0x7E || c == 0x09) cur.append(c.toChar()) else flush()
            if (out.length > 64_000) break
        }
        flush()
        return out.toString()
    }

    /**
     * The useful start of an exit trace: an ANR dump from the «"main"» thread on (after a short header),
     * a tombstone as printable strings. Redacted, at most [max] chars.
     */
    fun traceExcerpt(bytes: ByteArray, max: Int = 6000): String {
        if (bytes.isEmpty()) return ""
        val text = if (looksBinary(bytes)) printableRuns(bytes) else String(bytes, Charsets.UTF_8)
        val main = text.indexOf("\n\"main\"")
        val body = if (main > 0) {
            val header = text.lineSequence().filter { it.isNotBlank() }.take(3).joinToString("\n")
            header + "\n…\n" + text.substring(main + 1)
        } else text
        return redact(body).take(max).trimEnd()
    }

    /** Clear again? Only when 40 MB (or 80 MB of address space) came since the last time, or ten minutes went by. A playing video sits at 400 MB by itself. KB. */
    fun worthClearing(rss: Long, vm: Long, rssAfter: Long, vmAfter: Long, since: Long): Boolean =
        rssAfter == 0L || rss > rssAfter + 40 * 1024 || vm > vmAfter + 80 * 1024 || since > 10 * 60_000L

    /** onTrimMemory level → title, null = not worth a line. */
    fun trimTitle(level: Int): String? = when (level) {
        10 -> "ذاكرة قليلة: الجهاز بدأ يضيق"              // TRIM_MEMORY_RUNNING_LOW
        15 -> "ذاكرة قليلة جدًا: ممكن النظام يقفل التطبيق" // TRIM_MEMORY_RUNNING_CRITICAL
        80 -> "التطبيق بالخلفية وهو أول واحد بينقفل"       // TRIM_MEMORY_COMPLETE
        else -> null
    }

    /** Short Arabic name of a navigation route base ("performer/{id}" → "performer"). */
    fun screenName(base: String): String = when (base) {
        "home" -> "الرئيسية"
        "library" -> "المكتبة"
        "works" -> "الأعمال"
        "watch" -> "المشاهدة"
        "clips", "glimpses" -> "المقاطع"
        "discover" -> "اكتشف"
        "news" -> "الأخبار"
        "stats" -> "الإحصائيات"
        "settings" -> "الإعدادات"
        "performer" -> "صفحة ممثلة"
        "work" -> "صفحة عمل"
        "watchItem" -> "روابط المشاهدة"
        "watchSearch" -> "بحث المشاهدة"
        "vpn" -> "VPN"
        "sites" -> "المواقع"
        "web" -> "مشغّل المواقع"
        "player" -> "المشغّل"
        "fx" -> "صفحة خاصة"
        "diag" -> "الأداء والأعطال"
        "siteHealth" -> "صحة المواقع"
        "lists", "list" -> "قوائمي"
        "album" -> "ألبوم الصور"
        "channel" -> "قناتك"
        "moments" -> "لحظاتي"
        "saved" -> "محفوظاتي"
        "line" -> "أعمالها بالترتيب"
        "games" -> "الألعاب"
        "" -> ""
        else -> base
    }

    // --- summary + filters ---

    data class Summary(
        val crashes: Int,
        val freezes: Int,
        val memory: Int,
        /** Average of the last 10 launches, null when none. */
        val avgLaunchMs: Long?,
        val worstFreeze: DiagEvent?,
    )

    fun summary(events: List<DiagEvent>, now: Long, days: Int = 7): Summary {
        val from = now - days * 86_400_000L
        val week = events.filter { it.at >= from }
        val launches = events.filter { it.kind == "launch" && it.ms > 0 }.sortedByDescending { it.at }.take(10)
        return Summary(
            crashes = week.count { it.kind in CRASH_KINDS },
            freezes = week.count { it.kind == "freeze" },
            memory = week.count { it.kind == "memory" },
            avgLaunchMs = if (launches.isEmpty()) null else launches.sumOf { it.ms } / launches.size,
            worstFreeze = week.filter { it.kind == "freeze" }.maxByOrNull { it.ms },
        )
    }

    enum class Filter(val label: String) {
        ALL("الكل"), PROBLEMS("المشاكل"), CRASH("الانهيار"), FREEZE("التجمّد"), SITES("المواقع"), LAUNCH("الفتح");

        fun matches(kind: String): Boolean = when (this) {
            ALL -> true
            PROBLEMS -> kind != "launch" && kind != "info"
            CRASH -> kind in CRASH_KINDS
            FREEZE -> kind in FREEZE_KINDS
            SITES -> kind in SITE_KINDS
            LAUNCH -> kind == "launch"
        }
    }

    fun kindLabel(kind: String): String = when (kind) {
        "crash" -> "انهيار"
        "native" -> "انهيار داخلي"
        "exit" -> "قفل من النظام"
        "anr" -> "تعليق (ANR)"
        "freeze" -> "تجمّد"
        "memory" -> "ذاكرة"
        "site" -> "موقع"
        "search" -> "بحث"
        "launch" -> "فتح"
        else -> "معلومة"
    }

    // --- formatting ---

    /** 1834 → "1.8 ث" */
    fun secs(ms: Long): String = String.format(Locale.US, "%.1f", ms / 1000.0) + " ث"

    private val months = arrayOf(
        "يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
        "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر",
    )

    /** «اليوم 9:14 م» / «أمس 11:02 ص» / «16 ديسمبر 9:14 م». */
    fun whenLabel(at: Long, now: Long, zone: ZoneId = ZoneId.systemDefault()): String {
        val t = Instant.ofEpochMilli(at).atZone(zone)
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val d: LocalDate = t.toLocalDate()
        val h12 = (t.hour % 12).let { if (it == 0) 12 else it }
        val time = String.format(Locale.US, "%d:%02d", h12, t.minute) + if (t.hour < 12) " ص" else " م"
        val day = when (d) {
            today -> "اليوم"
            today.minusDays(1) -> "أمس"
            else -> "${d.dayOfMonth} ${months[d.monthValue - 1]}" + if (d.year != today.year) " ${d.year}" else ""
        }
        return "$day $time"
    }

    /** The plain-text log sent to the phone: header, summary, events newest first. Fully redacted. */
    fun shareText(events: List<DiagEvent>, header: List<String>, lastCrash: String, now: Long, zone: ZoneId = ZoneId.systemDefault()): String {
        val sorted = events.sortedByDescending { it.at }
        val s = summary(sorted, now)
        val out = StringBuilder()
        out.append("المفضلة TV — سجل الأداء والأعطال\n")
        header.forEach { out.append(it).append('\n') }
        out.append("آخر 7 أيام: انهيار ").append(s.crashes).append(" · تجمّد ").append(s.freezes)
            .append(" · ذاكرة قليلة ").append(s.memory)
            .append(" · متوسط الفتح ").append(s.avgLaunchMs?.let { secs(it) } ?: "—").append('\n')
        out.append("عدد السطور: ").append(sorted.size).append("\n\n")
        if (lastCrash.isNotBlank()) {
            out.append("==== آخر خطأ محفوظ ====\n").append(lastCrash.trim()).append("\n\n")
        }
        out.append("==== السجل (الأحدث أول) ====\n")
        for (e in sorted) {
            val ts = Instant.ofEpochMilli(e.at).atZone(zone)
            out.append('[').append(String.format(Locale.US, "%04d-%02d-%02d %02d:%02d:%02d", ts.year, ts.monthValue, ts.dayOfMonth, ts.hour, ts.minute, ts.second)).append("] ")
            out.append(kindLabel(e.kind)).append(" · ").append(e.title)
            if (e.ms > 0) out.append(" · ").append(secs(e.ms))
            if (e.screen.isNotEmpty()) out.append(" · الشاشة: ").append(e.screen)
            out.append('\n')
            if (e.detail.isNotBlank()) out.append(e.detail.trimEnd()).append('\n')
            out.append("--------\n")
        }
        return redact(out.toString())
    }

    /**
     * The kind of one /proc/self/smaps mapping, from its path or [anon:…] name, for the memory breakdown
     * (no file names beyond the kind, nothing personal).
     */
    fun mapKind(path: String): String {
        val p = path.lowercase()
        return when {
            p.isEmpty() -> "anon"
            p.contains("webview") || p.contains("chromium") || p.contains("partition_alloc") || p.contains("v8") -> "webview"
            p.startsWith("[anon:dalvik") || p.endsWith(".art") || p.endsWith(".oat") || p.endsWith(".vdex") ||
                p.endsWith(".odex") || p.endsWith(".dex") || p.endsWith(".jar") || p.endsWith(".apk") -> "java"
            p.startsWith("[stack") || p.startsWith("[anon:stack") || p.contains("thread signal stack") -> "stacks"
            p.startsWith("[anon:") && (p.contains("malloc") || p.contains("scudo") || p.contains("jemalloc")) -> "malloc"
            p.contains("libwg") || p.contains("wireguard") -> "vpn"
            p.startsWith("/dev/") || p.contains("dmabuf") || p.contains("gralloc") || p.contains("kgsl") || p.contains("mali") -> "gpu"
            p.startsWith("[anon:") && (p.contains("media") || p.contains("codec") || p.contains("omx")) -> "media"
            p.endsWith(".so") -> "libs"
            p.startsWith("[anon:") -> "anon:" + p.removePrefix("[anon:").substringBefore(':').substringBefore(']').take(16)
            p.startsWith("[") -> p.take(12)
            else -> "files"
        }
    }
}
