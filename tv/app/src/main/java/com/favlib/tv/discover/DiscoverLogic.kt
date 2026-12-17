package com.favlib.tv.discover

import com.favlib.tv.data.Suggestion
import java.time.LocalDate
import java.time.Period
import java.time.format.DateTimeParseException

/**
 * Pure Discover rules for the TV (JVM-tested). The phone ranks and explains; the TV re-checks age itself:
 * - every suggestion needs a birth date that proves 18+ today (unknown / unreadable = hidden);
 * - «من 18 إلى 21» needs a FULL date (yyyy-mm-dd), the phone's flag and an age of 18–21 today;
 * - no Japanese names (house rule), no duplicates, nothing dismissed locally.
 */
object DiscoverLogic {
    private val FULL = Regex("""^\d{4}-\d{2}-\d{2}$""")
    private val JAPANESE = Regex("[\u3040-\u30ff]")

    /** Age in whole years for a full yyyy-mm-dd date, null when partial / invalid / in the future. */
    fun fullAge(birth: String, today: LocalDate): Int? {
        val s = birth.trim()
        if (!FULL.matches(s)) return null
        val d = try { LocalDate.parse(s) } catch (e: DateTimeParseException) { return null }
        if (d.isAfter(today)) return null
        return Period.between(d, today).years
    }

    fun isYoung(s: Suggestion, today: LocalDate): Boolean {
        val a = fullAge(s.birth, today) ?: return false
        return s.young && a in 18..21
    }

    class Split(val picks: List<Suggestion>, val young: List<Suggestion>, val costar: List<Suggestion>)

    fun split(all: List<Suggestion>, today: LocalDate, dismissed: Set<String> = emptySet(), limit: Int = 60): Split {
        val ok = all.asSequence()
            .filter { it.id.isNotBlank() && it.name.isNotBlank() && it.id !in dismissed }
            .filter { !com.favlib.tv.watch.isMinorBirth(it.birth, today) }
            .filter { !JAPANESE.containsMatchIn(it.name) && !it.country.equals("JP", ignoreCase = true) }
            .distinctBy { it.id }
            .take(limit)
            .toList()
        val young = ok.filter { isYoung(it, today) }
        val picks = ok.filterNot { it in young }
        val costar = ok.filter { it.lane == "costar" }
        return Split(picks, young, costar)
    }

    /** Card subtitle: the first reason (Gulf Arabic, from the phone), else the old `why`. */
    fun headline(s: Suggestion): String = s.reasons.firstOrNull() ?: s.why

    fun matchLabel(s: Suggestion): String? = if (s.match in 0..100) "${s.match}٪ تطابق" else null
}
