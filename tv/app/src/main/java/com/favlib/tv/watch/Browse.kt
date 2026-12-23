package com.favlib.tv.watch

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.time.LocalDate

// «المشاهدة» browser: one list of entries (library works, add-on items, site results) with a filter / sort bar.
// Pure and unit-tested (BrowseTest); the UI builds the entries off the main thread and keeps the result capped.
// Same rules as iOS FavCore/WatchBrowse.swift — change both.

/** The tabs: «لك · كمّل · ممثلاتي · استديوهات · ثنائيات · من المواقع · للمشاهدة». */
enum class BrowseTab(val id: String, val title: String) {
    ForYou("foryou", "لك"),
    Continue("continue", "كمّل"),
    Performers("performers", "ممثلاتي"),
    Studios("studios", "استديوهات"),
    Duos("duos", "ثنائيات"),
    Sites("sites", "من المواقع"),
    Watchlist("watchlist", "للمشاهدة");

    companion object {
        fun of(id: String?): BrowseTab = values().firstOrNull { it.id == id } ?: ForYou
    }
}

/** Where an entry can play from. */
enum class BrowseSrc { LIBRARY, ADDON, RD, SITE }

/** Source filter: «الكل / ريل ديبريد / الإضافات / المواقع». */
enum class SourceFilter(val id: String, val title: String) {
    ALL("all", "الكل"), RD("rd", "ريل ديبريد"), ADDONS("addons", "الإضافات"), SITES("sites", "المواقع");
    companion object { fun of(id: String?) = values().firstOrNull { it.id == id } ?: ALL }
}

/** Length ranges (minutes; upper bound exclusive). Unknown lengths only pass [ANY]. */
enum class DurRange(val id: String, val title: String, val min: Int, val max: Int) {
    ANY("any", "أي مدة", 0, Int.MAX_VALUE),
    SHORT("short", "أقل من 20 د", 1, 20),
    MID("mid", "20–40 د", 20, 40),
    LONG("long", "40–60 د", 40, 60),
    XL("xl", "أكثر من ساعة", 60, Int.MAX_VALUE);
    companion object { fun of(id: String?) = values().firstOrNull { it.id == id } ?: ANY }
}

/** Release date ranges (days back from today). Undated works only pass [ANY]. */
enum class DateRange(val id: String, val title: String) {
    ANY("any", "أي وقت"), WEEK("week", "آخر أسبوع"), MONTH("month", "آخر شهر"),
    YEAR("year", "آخر سنة"), OLDER("older", "أقدم من سنة");
    companion object { fun of(id: String?) = values().firstOrNull { it.id == id } ?: ANY }
}

/**
 * «عمرها وقت التصوير»: her age on the work's date, from 18 up only. Needs a full birth date and a full work date; anything
 * else is unknown and never in the filter's results.
 */
enum class AgeThen(val id: String, val title: String, val min: Int, val max: Int) {
    ANY("any", "أي عمر", 18, Int.MAX_VALUE),
    A18("18", "18–20", 18, 20), A21("21", "21–24", 21, 24), A25("25", "25–29", 25, 29), A30("30", "30–39", 30, 39), A40("40", "40 وفوق", 40, 99);
    companion object {
        fun of(id: String?) = values().firstOrNull { it.id == id } ?: ANY
        private val FULL = Regex("""\d{4}-\d{2}-\d{2}""")

        /** Whole years on [date], null when either date is partial, unreadable or in the wrong order. */
        fun at(birth: String, date: String): Int? {
            if (!FULL.matches(birth.trim()) || !FULL.matches(date.trim())) return null
            val b = runCatching { LocalDate.parse(birth.trim()) }.getOrNull() ?: return null
            val d = runCatching { LocalDate.parse(date.trim()) }.getOrNull() ?: return null
            return if (d.isBefore(b)) null else java.time.Period.between(b, d).years
        }
    }

    /**
     * One of [who] (or of [only], when he chose performers) was of this age on [date], and nobody in the work is known to
     * have been under 18 then. [ANY] lets everything through: the age gate itself is elsewhere.
     */
    fun fits(who: List<String>, only: Collection<String>, date: String, birth: (String) -> String?): Boolean {
        if (this == ANY) return true
        val ages = who.associateWith { id -> birth(id)?.let { at(it, date) } }
        if (ages.values.any { it != null && it < 18 }) return false
        return ages.any { (id, a) -> a != null && a >= maxOf(18, min) && a <= max && (only.isEmpty() || id in only) }
    }
}

enum class BrowseSort(val id: String, val title: String) {
    NEWEST("newest", "الأحدث"), RATING("rating", "التقييم"), LENGTH("length", "المدة"), MATCH("match", "الأقرب");
    companion object { fun of(id: String?) = values().firstOrNull { it.id == id } ?: NEWEST }
}

/** One card of the browser. [id]: "w:<work key>" for library works (add-on items linked to a work use the same key), else the add-on item key or "site:<page>". */
data class BrowseEntry(
    val id: String,
    val title: String,
    val date: String = "",
    /** [date] when the day is really known (a year alone is shown as its first day), else "". */
    val exactDate: String = "",
    val durSec: Int = 0,
    /** Best known resolution (2160/1080/720…), 0 = unknown. */
    val quality: Int = 0,
    val performerIds: List<String> = emptyList(),
    val studio: String = "",
    val tags: List<String> = emptyList(),
    /** 0–5 (my rating of the work, else 0). */
    val rating: Double = 0.0,
    val seen: Boolean = false,
    /** Known to be ready on Real-Debrid (cached stream / prefetched). */
    val cached: Boolean = false,
    val queued: Boolean = false,
    val sources: Set<BrowseSrc> = emptySet(),
    /** 0–1: relevance in its tab («لك» order, site match score, recency for «كمّل»). */
    val match: Double = 0.0,
    val poster: String = "",
    val workKey: String? = null,
    val itemKey: String? = null,
    val page: String? = null,
    /** 0–1 watched, 0 = not started. */
    val progress: Double = 0.0,
    /** Site name for site results (shown on the card). */
    val siteName: String = "",
    // TV UI only. Never persisted or sent to the phone.
    val siteHit: com.favlib.tv.sites.SiteHit? = null,
    /** Site video: the library work it is, if it is proven to be hers, and if it is the whole work. */
    val link: String? = null,
    val sure: Boolean = true,
    val full: Boolean = true,
    /** Site video: what it is about ([com.favlib.tv.sites.SiteTags] ids). */
    val siteTags: List<String> = emptyList(),
    /** What happened to a kept site video («انحذف من الموقع»، «لقيت له نسخة ثانية»), always on the card. */
    val note: String = "",
    /** «ليش طلع لي هذا؟» («لك» only): on the shelf cards and at the top of the card menu. */
    val why: String = "",
)

/** The filter bar. Stored in saved views: add fields with defaults, never rename (old views must still load). */
@Serializable
data class BrowseFilter(
    val source: String = SourceFilter.ALL.id,
    /** Minimum resolution: 0 = any, 720, 1080, 2160. */
    val quality: Int = 0,
    val dur: String = DurRange.ANY.id,
    val date: String = DateRange.ANY.id,
    val performers: List<String> = emptyList(),
    /** true: every chosen performer must be in the work (duos); false: any of them. */
    val allPerformers: Boolean = false,
    val studio: String = "",
    val tags: List<String> = emptyList(),
    val unseen: Boolean = false,
    val cached: Boolean = false,
    val sort: String = BrowseSort.NEWEST.id,
    /** [AgeThen] */
    val age: String = AgeThen.ANY.id,
    /** «من المواقع»: known tags the video must all have, and ones it must not have. */
    val siteTags: List<String> = emptyList(),
    val noTags: List<String> = emptyList(),
) {
    /** How many filters are set (the «فلترة» button shows it). Sort is not counted. */
    val activeCount: Int get() =
        listOf(source != SourceFilter.ALL.id, quality > 0, dur != DurRange.ANY.id, date != DateRange.ANY.id,
            performers.isNotEmpty(), studio.isNotBlank(), tags.isNotEmpty(), unseen, cached, AgeThen.of(age) != AgeThen.ANY, siteTags.isNotEmpty() || noTags.isNotEmpty()).count { it }
}

/** A saved view: tab + filters under a name (chips at the top of the browser). */
@Serializable
data class SavedView(val name: String, val tab: String, val filter: BrowseFilter = BrowseFilter())

data class Facet(val value: String, val count: Int)

object Browse {
    /** Most cards one tab shows (memory on a 2 GB TV; the grid is lazy but the list is kept). */
    const val CAP = 180   // bounded grid for a ~2 GB TV
    /** «من المواقع» shows every work found (cards are light: one thumbnail each). */
    const val SITES_CAP = 2000
    const val MAX_VIEWS = 12

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }

    fun encodeViews(v: List<SavedView>): String = json.encodeToString(ListSerializer(SavedView.serializer()), v)
    fun decodeViews(s: String?): List<SavedView> =
        if (s.isNullOrBlank()) emptyList() else runCatching { json.decodeFromString(ListSerializer(SavedView.serializer()), s) }.getOrDefault(emptyList())

    private val filtersSer = MapSerializer(String.serializer(), BrowseFilter.serializer())

    /** Per-tab filters (kept while the screen is in the back stack). */
    fun encodeFilters(m: Map<String, BrowseFilter>): String = json.encodeToString(filtersSer, m)
    fun decodeFilters(s: String?): Map<String, BrowseFilter> =
        if (s.isNullOrBlank()) emptyMap() else runCatching { json.decodeFromString(filtersSer, s) }.getOrDefault(emptyMap())

    /** A tab's starting filter: relevance first where the tab has an order of its own, else newest. */
    fun defaultFilter(tab: BrowseTab): BrowseFilter = when (tab) {
        BrowseTab.ForYou, BrowseTab.Continue, BrowseTab.Sites -> BrowseFilter(sort = BrowseSort.MATCH.id)
        else -> BrowseFilter()
    }

    /** Site card label: «Eporner · Ana, Mia» — the site, then every library performer found in the video. */
    fun siteLabel(site: String, names: List<String>): String {
        val who = names.map { it.trim() }.filter { it.isNotEmpty() }.distinct().joinToString(", ")
        return listOf(site.trim().ifEmpty { "موقع" }, who).filter { it.isNotEmpty() }.joinToString(" · ")
    }

    /** The tags chip: «شقراء · تدليك · بدون جماعي», cut after three. */
    fun tagLine(f: BrowseFilter): String {
        val l = f.siteTags.map { com.favlib.tv.sites.SiteTags.title(it) } + f.noTags.map { "بدون " + com.favlib.tv.sites.SiteTags.title(it) }
        return l.take(3).joinToString(" · ") + if (l.size > 3) " +${l.size - 3}" else ""
    }

    fun qualityLabel(q: Int): String = when {
        q >= 2160 -> "4K"
        q > 0 -> "${q}p"
        else -> "أي جودة"
    }

    /** Suggested name for a saved view: the tab and what is set, e.g. «ممثلاتي · 4K · ما شفته». */
    fun autoName(tab: BrowseTab, f: BrowseFilter): String {
        val parts = ArrayList<String>()
        parts += tab.title
        SourceFilter.of(f.source).takeIf { it != SourceFilter.ALL }?.let { parts += it.title }
        if (f.quality > 0) parts += qualityLabel(f.quality)
        DurRange.of(f.dur).takeIf { it != DurRange.ANY }?.let { parts += it.title }
        DateRange.of(f.date).takeIf { it != DateRange.ANY }?.let { parts += it.title }
        if (f.performers.isNotEmpty()) parts += "${f.performers.size} ممثلات"
        if (f.studio.isNotBlank()) parts += f.studio.trim()
        if (f.tags.isNotEmpty()) parts += f.tags.take(2).joinToString("، ")
        AgeThen.of(f.age).takeIf { it != AgeThen.ANY }?.let { parts += "عمرها " + it.title }
        if (f.siteTags.isNotEmpty()) parts += f.siteTags.take(2).joinToString("، ") { com.favlib.tv.sites.SiteTags.title(it) }
        if (f.noTags.isNotEmpty()) parts += "بدون " + f.noTags.take(2).joinToString("، ") { com.favlib.tv.sites.SiteTags.title(it) }
        if (f.unseen) parts += "ما شفته"
        if (f.cached) parts += "جاهز"
        return parts.joinToString(" · ").take(60)
    }

    /** Adds or replaces (same name, case-insensitive) a view; newest first, at most [MAX_VIEWS]. */
    fun saveView(list: List<SavedView>, v: SavedView): List<SavedView> {
        val name = v.name.trim()
        if (name.isEmpty()) return list
        return (listOf(v.copy(name = name)) + list.filterNot { it.name.trim().equals(name, ignoreCase = true) }).take(MAX_VIEWS)
    }

    /** Merges entries with the same id (a library work and its add-on item, the same site page twice). Order of first sight. */
    fun merge(lists: List<List<BrowseEntry>>): List<BrowseEntry> {
        val out = LinkedHashMap<String, BrowseEntry>()
        for (l in lists) for (e in l) {
            val cur = out[e.id]
            out[e.id] = if (cur == null) e else combine(cur, e)
        }
        return out.values.toList()
    }

    internal fun combine(a: BrowseEntry, b: BrowseEntry) = a.copy(
        title = a.title.ifBlank { b.title },
        date = a.date.ifEmpty { b.date },
        exactDate = a.exactDate.ifEmpty { b.exactDate },
        durSec = maxOf(a.durSec, b.durSec),
        quality = maxOf(a.quality, b.quality),
        performerIds = (a.performerIds + b.performerIds).distinct(),
        studio = a.studio.ifBlank { b.studio },
        tags = (a.tags + b.tags).distinct(),
        rating = maxOf(a.rating, b.rating),
        seen = a.seen || b.seen,
        cached = a.cached || b.cached,
        queued = a.queued || b.queued,
        sources = a.sources + b.sources,
        match = maxOf(a.match, b.match),
        poster = a.poster.ifEmpty { b.poster },
        workKey = a.workKey ?: b.workKey,
        itemKey = a.itemKey ?: b.itemKey,
        page = a.page ?: b.page,
        progress = maxOf(a.progress, b.progress),
        siteName = a.siteName.ifEmpty { b.siteName },
        siteHit = a.siteHit ?: b.siteHit,
        siteTags = (a.siteTags + b.siteTags).distinct(),
        link = a.link ?: b.link,
    )

    /** Filters, sorts and caps. [today] decides the date ranges. Stable: equal keys keep their input order. */
    fun apply(entries: List<BrowseEntry>, f: BrowseFilter, today: LocalDate, cap: Int = CAP,
              /** performer → birth date, for [BrowseFilter.age] */ births: Map<String, String> = emptyMap()): List<BrowseEntry> {
        val age = AgeThen.of(f.age)
        val src = SourceFilter.of(f.source)
        val dur = DurRange.of(f.dur)
        val dr = DateRange.of(f.date)
        val week = today.minusDays(7).toString()
        val month = today.minusDays(30).toString()
        val year = today.minusDays(365).toString()
        val todayS = today.toString()
        val perf = f.performers.toSet()
        val studio = normTitle(f.studio)
        val tags = f.tags.map { normTitle(it) }.toSet()
        val kept = entries.filter { e ->
            when (src) {
                SourceFilter.ALL -> true
                SourceFilter.RD -> e.cached || BrowseSrc.RD in e.sources
                SourceFilter.ADDONS -> BrowseSrc.ADDON in e.sources || BrowseSrc.RD in e.sources
                SourceFilter.SITES -> BrowseSrc.SITE in e.sources
            } &&
                (f.quality <= 0 || e.quality >= f.quality) &&
                (dur == DurRange.ANY || (e.durSec > 0 && (e.durSec / 60).let { m -> m >= dur.min && m < dur.max })) &&
                dateOk(e.date.take(10), dr, todayS, week, month, year) &&
                (perf.isEmpty() || if (f.allPerformers) e.performerIds.containsAll(perf) else e.performerIds.any { it in perf }) &&
                (studio.isEmpty() || normTitle(e.studio) == studio) &&
                (tags.isEmpty() || e.tags.any { normTitle(it) in tags }) &&
                com.favlib.tv.sites.SiteTags.fits(e.siteTags, f.siteTags, f.noTags) &&
                (age == AgeThen.ANY || age.fits(e.performerIds, f.performers, e.exactDate) { births[it] }) &&
                (!f.unseen || !e.seen) &&
                (!f.cached || e.cached)
        }
        return sort(kept.distinctBy { it.id }, BrowseSort.of(f.sort)).take(cap)   // unique ids: a duplicate key crashes the lazy grid
    }

    private fun dateOk(d: String, r: DateRange, today: String, week: String, month: String, year: String): Boolean = when (r) {
        DateRange.ANY -> true
        DateRange.WEEK -> d.length == 10 && d >= week && d <= today
        DateRange.MONTH -> d.length == 10 && d >= month && d <= today
        DateRange.YEAR -> d.length == 10 && d >= year && d <= today
        DateRange.OLDER -> d.length == 10 && d < year
    }

    fun sort(l: List<BrowseEntry>, s: BrowseSort): List<BrowseEntry> {
        val byDate = compareByDescending<BrowseEntry> { it.date }
        val c: Comparator<BrowseEntry> = when (s) {
            BrowseSort.NEWEST -> byDate
            BrowseSort.RATING -> compareByDescending<BrowseEntry> { it.rating }.then(byDate)
            BrowseSort.LENGTH -> compareByDescending<BrowseEntry> { it.durSec }.then(byDate)
            BrowseSort.MATCH -> compareByDescending<BrowseEntry> { it.match }.then(byDate)
        }
        return l.sortedWith(c)
    }

    /** Studios / tags in [entries], most frequent first (filter panel options). */
    fun studios(entries: List<BrowseEntry>, max: Int = 40): List<Facet> =
        facet(entries.map { it.studio }.filter { it.isNotBlank() }, max)

    fun tags(entries: List<BrowseEntry>, max: Int = 40): List<Facet> = facet(entries.flatMap { it.tags }, max)

    private fun facet(values: List<String>, max: Int): List<Facet> {
        val count = LinkedHashMap<String, Int>()
        val label = HashMap<String, String>()
        for (v in values) {
            val k = normTitle(v)
            if (k.isEmpty()) continue
            label.putIfAbsent(k, v.trim())
            count[k] = (count[k] ?: 0) + 1
        }
        return count.entries.sortedByDescending { it.value }.take(max).map { Facet(label[it.key]!!, it.value) }
    }

    /** Performer pairs that share ≥ [min] entries, most shared first ("a|b" with a < b). */
    fun duos(entries: List<BrowseEntry>, allowed: Set<String>, min: Int = 2, max: Int = 30): List<Pair<Pair<String, String>, Int>> {
        val n = HashMap<Pair<String, String>, Int>()
        for (e in entries) {
            val ids = e.performerIds.filter { it in allowed }.distinct().sorted().take(6)
            for (i in ids.indices) for (j in i + 1 until ids.size) {
                val k = ids[i] to ids[j]
                n[k] = (n[k] ?: 0) + 1
            }
        }
        return n.entries.filter { it.value >= min }
            .sortedWith(compareByDescending<Map.Entry<Pair<String, String>, Int>> { it.value }.thenBy { it.key.first + "|" + it.key.second })
            .take(max).map { it.key to it.value }
    }

    /**
     * One-tap play order: a link known to work (cached on Real-Debrid / add-on stream) first, else the best site
     * match when it is a strong one (≥ [strong]), else null (show the choices).
     */
    enum class Pick { ADDON, SITE, CHOOSE }

    fun pick(hasPlayableStream: Boolean, bestSiteScore: Double?, strong: Double = 0.6): Pick = when {
        hasPlayableStream -> Pick.ADDON
        bestSiteScore != null && bestSiteScore >= strong -> Pick.SITE
        else -> Pick.CHOOSE
    }
}
