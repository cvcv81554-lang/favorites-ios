package com.favlib.tv.watch

import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SitePlayed
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

/** «الرئيسية تتبع الوقت»: what fits this hour and this day, from when he watched what. Pure (DayRhythmTest). */
object DayRhythm {
    enum class Part { MORNING, NOON, EVENING, LATE }
    enum class Length { SHORT, LONG, ANY }
    /** One video he watched: when, and how long it is (seconds). */
    class Play(val at: LocalDateTime, val sec: Int)
    /** [learned]: from his own history, not from the usual rule. */
    data class Mood(val part: Part, val free: Boolean, val length: Length, val learned: Boolean = false)

    const val SHORT_MIN = 30
    const val LONG_MIN = 40
    /** Fewer plays at such a time say nothing. */
    private const val LEAST = 6

    fun part(hour: Int): Part = when (hour) { in 5..11 -> Part.MORNING; in 12..16 -> Part.NOON; in 17..21 -> Part.EVENING; else -> Part.LATE }

    /** The weekend, from Thursday evening to Saturday evening. Hours after midnight belong to the day before. */
    fun free(t: LocalDateTime): Boolean {
        val d = if (t.hour < 5) t.minusDays(1) else t
        return when (d.dayOfWeek) {
            DayOfWeek.THURSDAY -> d.hour >= 17 || t.hour < 5
            DayOfWeek.FRIDAY -> true
            DayOfWeek.SATURDAY -> t.hour in 5..21
            else -> false
        }
    }

    fun mood(plays: List<Play>, now: LocalDateTime): Mood {
        val part = part(now.hour); val free = free(now)
        val from = now.minusDays(120)
        val same = plays.filter { it.sec > 0 && it.at.isAfter(from) && !it.at.isAfter(now) && part(it.at.hour) == part && free(it.at) == free }
        if (same.size >= LEAST) {
            val short = same.count { it.sec < SHORT_MIN * 60 } / same.size.toDouble()
            val long = same.count { it.sec >= LONG_MIN * 60 } / same.size.toDouble()
            return Mood(part, free, if (short >= 0.6) Length.SHORT else if (long >= 0.6) Length.LONG else Length.ANY, learned = true)
        }
        return Mood(part, free, when { part == Part.LATE -> Length.SHORT; free && part != Part.MORNING -> Length.LONG; else -> Length.ANY })
    }

    fun fits(minutes: Int, l: Length): Boolean = when (l) { Length.ANY -> true; Length.SHORT -> minutes in 1 until SHORT_MIN; Length.LONG -> minutes >= LONG_MIN }

    /** Those that fit first, each half in the order it had. */
    fun <T> lead(l: List<T>, m: Mood?, minutes: (T) -> Int): List<T> =
        if (m == null || m.length == Length.ANY) l else l.partition { fits(minutes(it), m.length) }.let { it.first + it.second }

    /** The rows of the home page from top to bottom. null = the switch is off: as it always was. */
    fun order(m: Mood?): List<String> {
        val end = listOf("birthdays", "added", "favs")
        return listOf("continue", "mine") + when {
            m == null -> listOf("fresh", "upcoming", "top", "clips", "queued", "moments") + end
            m.part == Part.LATE -> listOf("time", "clips", "top", "fresh", "moments", "queued", "upcoming") + end
            m.part == Part.MORNING -> listOf("fresh", "upcoming", "birthdays", "time", "top", "queued", "clips", "moments", "added", "favs")
            m.free -> listOf("time", "queued", "fresh", "top", "moments", "clips", "upcoming") + end
            m.part == Part.EVENING -> listOf("time", "fresh", "top", "queued", "clips", "moments", "upcoming") + end
            else -> listOf("fresh", "upcoming", "time", "top", "clips", "queued", "moments") + end
        }
    }

    fun title(m: Mood): Pair<String, String> = when (m.length) {
        Length.SHORT -> (if (m.part == Part.LATE) "قصيرة لآخر الليل" else "قصيرة على وقتك") to "أقل من $SHORT_MIN دقيقة وما شفتها"
        Length.LONG -> (if (m.free) "طويلة ليوم راحتك" else "طويلة على مهلك") to "$LONG_MIN دقيقة وفوق وما شفتها"
        Length.ANY -> "" to ""
    }

    fun plays(history: Collection<WatchProgress>, sites: List<SitePlayed>, zone: ZoneId = ZoneId.systemDefault()): List<Play> {
        fun at(ms: Long) = LocalDateTime.ofInstant(Instant.ofEpochMilli(ms), zone)
        return history.filter { it.len > 60 && it.pos > 120 && !it.item.key.startsWith("site:") }.map { Play(at((it.updated * 1000).toLong()), it.len.toInt()) } +
            sites.filter { it.dur > 60 && it.watched > 120 }.map { Play(at(it.at), it.dur) }
    }

    // ── kept for a while, so the page doesn't change its order each time he comes back to it ──

    private var kept: Mood? = null
    private var keptAt = 0L
    /** null = he turned it off. */
    @Synchronized fun now(): Mood? {
        if (!WatchLocalPrefs.homeTime.value) return null
        val t = System.currentTimeMillis()
        kept?.takeIf { t - keptAt < 45 * 60_000L }?.let { return it }
        return mood(plays(Graph.watch.history.value.values, SiteMarks.state.value.played), LocalDateTime.now()).also { kept = it; keptAt = t }
    }
}
