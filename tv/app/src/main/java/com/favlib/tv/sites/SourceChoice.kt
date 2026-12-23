package com.favlib.tv.sites

import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Only totals and order are saved. No queries, titles, accounts or media URLs. */
internal data class SiteStats(val starts: Int = 0, val failures: Int = 0, val ms: Long = 0L, val height: Int = 0) {
    val attempts get() = starts + failures
    val mean get() = if (starts == 0) 0 else ms / starts
    fun add(ok: Boolean, elapsed: Long, pixels: Int) = if (ok)
        copy(starts = starts + 1, ms = ms + elapsed.coerceIn(1, 180_000),
            height = if (pixels in 144..4320) pixels else height)
        else copy(failures = failures + 1)
}

internal object SourceChoice {
    private var prefs: SharedPreferences? = null
    private val priority = MutableStateFlow<List<String>>(emptyList())
    val order = priority.asStateFlow()
    private val history = MutableStateFlow<Map<String, SiteStats>>(emptyMap())
    val stats = history.asStateFlow()
    private val counts = MutableStateFlow<Map<String, Int>>(emptyMap())
    val works = counts.asStateFlow()
    private val found = HashMap<String, MutableSet<Int>>()
    val full = MutableStateFlow(false)
    fun init(p: SharedPreferences) {
        prefs = p
        priority.value = p.getString("order2", "").orEmpty().split(',').filter { it.isNotBlank() }.distinct()
        full.value = p.getBoolean("fullOnly", false)
        history.value = Sites.all.associate { d ->
            val k = "metrics." + d.id
            d.id to SiteStats(p.getInt(k+"ok",0), p.getInt(k+"fail",0), p.getLong(k+"ms",0L), p.getInt(k+"h",0))
        }
    }

    fun save(ids: List<String>, fullOnly: Boolean) {
        priority.value = ids.distinct()
        full.value = fullOnly
        prefs?.edit()?.putString("order2",priority.value.joinToString(","))?.putBoolean("fullOnly",fullOnly)?.apply()
    }

    @Synchronized fun record(id: String, ok: Boolean, ms: Long, height: Int) {
        val metric = (history.value[id] ?: SiteStats()).add(ok, ms, height)
        history.value = history.value + (id to metric)
        val k = "metrics." + id
        prefs?.edit()?.putInt(k+"ok",metric.starts)?.putInt(k+"fail",metric.failures)
            ?.putLong(k+"ms",metric.ms)?.putInt(k+"h",metric.height)?.apply()
        SiteHealth.played(id, ok, ms, height)
    }

    /** For [com.favlib.tv.sync.TvBackup]: «full» or «all», then his order. */
    internal fun export(): String = (listOf(if (full.value) "full" else "all") + priority.value).joinToString(",")
    internal fun import(s: String) {
        val l = s.split(',').map { it.trim() }.filter { it.isNotEmpty() }
        if (l.isNotEmpty()) save(l.drop(1), l.first() == "full")
    }

    @Synchronized fun count(hits: List<SiteHit>) {
        var changed = false
        for (h in hits) {
            val set = found.getOrPut(h.site.id) { HashSet() }
            if (set.size < 5000 && set.add(h.page.hashCode())) changed = true
        }
        if (changed) counts.value = found.mapValues { it.value.size }
    }

    fun ordered(): List<SiteDef> {
        val rank = priority.value.withIndex().associate { it.value to it.index }
        // the owner's own order first, then the sites that have worked best here (ties keep the built-in order)
        return Sites.all.sortedWith(compareBy<SiteDef> { rank[it.id] ?: Int.MAX_VALUE }.thenByDescending { standing(history.value[it.id] ?: SiteStats()) })
    }

    private val preview = Regex("""(?i)\b(trailer|preview|sample|teaser|promo|excerpt|highlights?)\b""")
    private val quality = Regex("""(?i)\b(4k|2160p|1080p|720p|480p|360p|uhd|hd)\b""")
    fun longForm(h: SiteHit) = h.durSec >= 600 && !preview.containsMatchIn(h.title)
    /** The best known height of a result. */
    fun quality(h: SiteHit): Int = maxOf(h.q, pixels(h.title))
    fun pixels(title: String): Int = when (val q = quality.find(title)?.value?.lowercase()) {
        "4k","uhd" -> 2160
        "hd" -> 720
        else -> q?.removeSuffix("p")?.toIntOrNull() ?: 0
    }
    fun merit(h: SiteHit, stat: SiteStats, preference: Int): Double {
        val resolution = quality(h).takeIf { it > 0 } ?: stat.height
        val reliability = (stat.starts + 2.0) / (stat.attempts + 4.0)
        val speed = if (stat.starts == 0) 0.5 else 1.0 / (1.0 + stat.mean / 4000.0)
        return 4 * reliability + 2 * speed + resolution.coerceAtMost(1080) / 360.0 +
            h.score + if (preference < 0) 0.0 else 1.5 / (1 + preference)
    }

    fun group(hits: List<SiteHit>, fullOnly: Boolean = full.value, preferences: List<String> = priority.value,
              metrics: Map<String, SiteStats> = history.value): List<SiteHit> {
        return HitRules.groups(if (fullOnly) hits.filter { longForm(it) } else hits).map { list ->
            if (list.size == 1) list.first() else {
                // a copy cut much shorter than the others only backs them up
                val longest = list.maxOf { it.durSec }
                val choices = list.sortedWith(compareByDescending<SiteHit> { it.durSec >= longest * 9 / 10 }
                    .thenByDescending { merit(it, metrics[it.site.id] ?: SiteStats(), preferences.indexOf(it.site.id)) })
                val first = choices.first()
                // one proven copy proves them all; the best picture / length known goes on the card
                first.copy(
                    others = choices.drop(1).take(9), sure = list.any { it.sure }, work = list.firstNotNullOfOrNull { it.work },
                    names = first.names.ifEmpty { list.firstOrNull { it.names.isNotEmpty() }?.names.orEmpty() },
                    thumb = first.thumb.ifEmpty { list.firstOrNull { it.thumb.isNotEmpty() }?.thumb.orEmpty() },
                )
            }
        }
    }

    /** 0…1 how well a site has worked on this TV: plays when asked, starts fast, good picture. Not tried enough = the middle. */
    internal fun standing(s: SiteStats): Double {
        if (s.attempts < 3) return 0.55
        val reliability = (s.starts + 1.0) / (s.attempts + 2.0)
        val speed = if (s.starts == 0) 0.0 else 1.0 / (1.0 + s.mean / 6000.0)
        return 0.6 * reliability + 0.2 * speed + 0.2 * s.height.coerceAtMost(1080) / 1080.0
    }
}
