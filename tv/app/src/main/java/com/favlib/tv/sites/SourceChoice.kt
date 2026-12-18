package com.favlib.tv.sites

import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.text.Normalizer
import kotlin.math.abs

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
        return Sites.all.sortedBy { rank[it.id] ?: Int.MAX_VALUE }
    }

    private val preview = Regex("""(?i)\b(trailer|preview|sample|teaser|promo|excerpt|highlights?)\b""")
    private val quality = Regex("""(?i)\b(4k|2160p|1080p|720p|480p|360p|uhd|hd)\b""")
    private val spaces = Regex("""[^\p{L}\p{N}]+""")
    fun longForm(h: SiteHit) = h.durSec >= 600 && !preview.containsMatchIn(h.title)
    fun pixels(title: String): Int = when (val q = quality.find(title)?.value?.lowercase()) {
        "4k","uhd" -> 2160
        "hd" -> 720
        else -> q?.removeSuffix("p")?.toIntOrNull() ?: 0
    }
    // Keep scene numbers and sequels. An unverified duration or generic title cannot establish identity.
    private fun titleKey(h: SiteHit): String {
        if (h.durSec < 60) return h.page
        val key = Normalizer.normalize(quality.replace(h.title.lowercase(), " "), Normalizer.Form.NFC)
            .replace(spaces, " ").trim()
        return if (key.length < 15 || key.count { it == ' ' } < 2) h.page else key
    }
    fun merit(h: SiteHit, stat: SiteStats, preference: Int): Double {
        val resolution = pixels(h.title).takeIf { it > 0 } ?: stat.height
        val reliability = (stat.starts + 2.0) / (stat.attempts + 4.0)
        val speed = if (stat.starts == 0) 0.5 else 1.0 / (1.0 + stat.mean / 4000.0)
        return 4 * reliability + 2 * speed + resolution.coerceAtMost(1080) / 540.0 +
            h.score + if (preference < 0) 0.0 else 1.5 / (1 + preference)
    }

    fun group(hits: List<SiteHit>, fullOnly: Boolean = full.value, preferences: List<String> = priority.value,
              metrics: Map<String, SiteStats> = history.value): List<SiteHit> {
        val seen = HashSet<String>()
        val buckets = HashMap<String, MutableList<MutableList<SiteHit>>>()
        val groups = ArrayList<MutableList<SiteHit>>()
        for (h in hits) {
            if (!seen.add(h.page) || (fullOnly && !longForm(h))) continue
            val bucket = buckets.getOrPut(titleKey(h)) { ArrayList() }
            val group = bucket.firstOrNull { list ->
                val a = list.first()
                a.site.id != h.site.id && abs(a.durSec - h.durSec) <= minOf(40, a.durSec / 20) &&
                    (a.names.isEmpty() || h.names.isEmpty() || a.names.any { x -> h.names.any { x.equals(it, true) } })
            } ?: ArrayList<SiteHit>().also { bucket.add(it); groups.add(it) }
            group.add(h)
        }
        return groups.map { list ->
            if (list.size == 1) list.first() else {
                val choices = list.sortedByDescending { merit(it, metrics[it.site.id] ?: SiteStats(), preferences.indexOf(it.site.id)) }
                    .distinctBy { it.site.id }
                choices.first().copy(others = choices.drop(1))
            }
        }
    }
}
