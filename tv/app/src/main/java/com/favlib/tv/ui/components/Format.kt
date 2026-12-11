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

    /** Seconds -> "31 د" or "1 س 5 د". */
    fun duration(sec: Int): String {
        if (sec <= 0) return ""
        val m = sec / 60
        return if (m < 60) "$m د" else "${m / 60} س ${m % 60} د"
    }

    /** Seconds -> "12.5 ساعة" */
    fun hours(sec: Double): String {
        val h = sec / 3600.0
        return if (h < 1) "${(sec / 60).toInt()} دقيقة" else "${one(h)} ساعة"
    }
}
