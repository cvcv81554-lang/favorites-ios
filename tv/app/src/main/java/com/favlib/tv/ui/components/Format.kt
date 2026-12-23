package com.favlib.tv.ui.components

import com.favlib.tv.data.Work
import java.time.LocalDate
import java.time.Period
import java.time.temporal.ChronoUnit
import java.util.Locale

/** Small formatting helpers. Western digits everywhere (one digit system per screen). */
object Fmt {
    private val months = arrayOf(
        "يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو",
        "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر",
    )
    private val arabic: Locale = Locale.forLanguageTag("ar")

    fun today(): String = LocalDate.now().toString()
    fun daysAgo(n: Long): String = LocalDate.now().minusDays(n).toString()

    fun parse(iso: String): LocalDate? =
        if (iso.length < 10) null else runCatching { LocalDate.parse(iso.substring(0, 10)) }.getOrNull()

    /** Age in whole years from a yyyy-mm-dd birth date. */
    fun age(birth: String): Int? {
        val b = parse(birth) ?: return null
        val y = Period.between(b, LocalDate.now()).years
        return if (y in 0..120) y else null
    }

    /** "26 نوفمبر 2026" */
    fun date(iso: String): String {
        val d = parse(iso) ?: return iso
        return "${d.dayOfMonth} ${months[d.monthValue - 1]} ${d.year}"
    }

    /** Card date: the year only when it is not this one («21 ديسمبر»، «3 يناير 2027»). */
    fun shortDate(iso: String, now: LocalDate = LocalDate.now()): String {
        val d = parse(iso) ?: return iso
        return if (d.year == now.year) "${d.dayOfMonth} ${months[d.monthValue - 1]}" else date(iso)
    }

    fun shortDate(w: Work): String = if (w.d.isNotEmpty()) shortDate(w.d) else w.y

    fun workDate(w: Work): String = if (w.d.isNotEmpty()) date(w.d) else w.y

    /** Months since a yyyy-mm-dd date, or null. */
    fun monthsSince(iso: String): Long? {
        val d = parse(iso) ?: return null
        return ChronoUnit.MONTHS.between(d, LocalDate.now()).coerceAtLeast(0)
    }

    /** 4.5 -> "4.5", 4.0 -> "4" */
    fun one(x: Double): String {
        val s = String.format(Locale.US, "%.1f", x)
        return if (s.endsWith(".0")) s.dropLast(2) else s
    }

    fun percent(part: Int, total: Int): String =
        if (total <= 0) "0%" else "${(part * 100.0 / total).toInt()}%"

    /** ISO country code -> Arabic name; anything else is returned as is. */
    fun country(code: String): String {
        val c = code.trim()
        if (c.length != 2) return c
        val name = runCatching { Locale.Builder().setRegion(c.uppercase(Locale.US)).build().getDisplayCountry(arabic) }.getOrNull()
        return if (name.isNullOrBlank()) c else name
    }

    /** Arabic counted noun: 1 → one, 2 → two, 3..10 → "n few", else "n many". */
    fun count(n: Long, one: String, two: String, few: String, many: String): String = when {
        n == 1L -> one
        n == 2L -> two
        n in 3..10 -> "$n $few"
        else -> "$n $many"
    }

    /** Works counter with the Arabic plural: «عمل واحد»، «عملين»، «3 أعمال»، «11 عمل». */
    fun works(n: Int): String = count(n.toLong(), "عمل واحد", "عملين", "أعمال", "عمل")

    /** Studios counter: «استديو واحد»، «استديوهين»، «3 استديوهات»، «11 استديو». */
    fun studios(n: Int): String = count(n.toLong(), "استديو واحد", "استديوهين", "استديوهات", "استديو")

    /**
     * Keeps a Latin part from dragging neighbouring numbers (e.g. «26 نوفمبر») out of order inside an
     * Arabic line. Only RLM marks: the embedding and isolate controls rendered dates and spacing
     * wrongly on the Android 11 TV emulator, so they are not used.
     */
    fun iso(s: String): String = if (s.isEmpty()) s else "\u200F$s\u200F"

    /**
     * Joins non-empty parts, apart by space only, as one right-to-left line; each part keeps its own order and
     * the RLMs around the space stop digits from joining the Latin part before them.
     */
    fun meta(vararg parts: String): String {
        val kept = parts.filter { it.isNotEmpty() }
        return if (kept.isEmpty()) "" else "\u200F" + kept.joinToString("\u200F   \u200F")
    }

    /** "قبل 5 دقايق" style relative time for a ms timestamp. */
    fun ago(ms: Long, now: Long = System.currentTimeMillis()): String {
        if (ms <= 0) return "ما صار للحين"
        val min = (now - ms) / 60_000
        return when {
            min < 1 -> "الحين"
            min < 60 -> "قبل " + count(min, "دقيقة", "دقيقتين", "دقايق", "دقيقة")
            min < 1440 -> "قبل " + count(min / 60, "ساعة", "ساعتين", "ساعات", "ساعة")
            min < 2880 -> "أمس"
            min < 30L * 1440 -> "قبل " + count(min / 1440, "يوم", "يومين", "أيام", "يوم")
            else -> date(java.time.Instant.ofEpochMilli(ms).atZone(java.time.ZoneId.systemDefault()).toLocalDate().toString())
        }
    }

    /** Seconds -> "31 د", "1 س 5 د" or "2 س" (rounded, never "0 د"): the one duration format. */
    fun duration(sec: Int): String {
        if (sec <= 0) return ""
        val m = maxOf(1, (sec + 30) / 60)
        return if (m < 60) "$m د" else "${m / 60} س" + (if (m % 60 > 0) " ${m % 60} د" else "")
    }

    /** Seconds -> "12.5 ساعة" */
    fun hours(sec: Double): String {
        val h = sec / 3600.0
        return if (h < 1) "${(sec / 60).toInt()} دقيقة" else "${one(h)} ساعة"
    }
}
