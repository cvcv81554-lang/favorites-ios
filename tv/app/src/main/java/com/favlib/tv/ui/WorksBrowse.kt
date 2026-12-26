package com.favlib.tv.ui

import com.favlib.tv.watch.Steady
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import java.time.LocalDate
import java.time.temporal.ChronoUnit

// Works list / work page logic (same rules as the phone's FavCore/Works.swift «تصفّح الأعمال»). Pure Kotlin, unit-tested.

/** Length in minutes. The phone sends minutes; a value > 600 can only be seconds (old/foreign data). */
val Work.minutes: Int get() = if (du > 600) (du + 30) / 60 else du

/** Shelves of the works list. Order = order of the tabs; the [more] ones stand behind «المزيد» at their end. */
enum class WorkShelf(val title: String, val more: Boolean = false) {
    LATEST("الأحدث"), UNSEEN("ما شفتها"), SEEN("شفتها"), QUEUE("للمشاهدة"), FROM_FAVS("مفضلاتي"), UPCOMING("القادمة"),
    TOP("الأعلى تقييمًا"), FAVORITES("أعمال مفضّلة", more = true), TO_RATE("بانتظار تقييمي", more = true);

    companion object {
        /** Old tab numbers (WorksTab + 5/6/7) still used by other screens' shortcuts. */
        fun fromTab(i: Int): WorkShelf? = listOf(LATEST, QUEUE, UPCOMING, SEEN, TOP, UNSEEN, FAVORITES, TO_RATE).getOrNull(i)
    }
}

/** Sort. Ordinals 0..3 keep their old meaning in the "works_order" preference. */
enum class WorkSort(val title: String) {
    SMART("ترتيب القسم"), MY_RATING("الأعلى تقييمي"), SHORTEST("الأقصر أول"), LONGEST("الأطول أول"),
    NEWEST("الأحدث إصدارًا"), OLDEST("الأقدم إصدارًا"), TITLE("حسب العنوان"), RECENTLY_SEEN("آخر ما شفت"),
}

enum class WorkLength(val title: String) {
    ANY("أي مدة"), SHORT("أقل من 25 د"), MEDIUM("25–45 د"), LONG("أكثر من 45 د");

    fun fits(min: Int): Boolean = when (this) {
        ANY -> true
        SHORT -> min in 1..24
        MEDIUM -> min in 25..45
        LONG -> min > 45
    }
}

/** «المصدر»: the works of his library, or what he watched on sites. */
enum class WorkSource(val title: String) {
    ALL("الكل"), LIBRARY("مكتبتك"), SITES("المواقع");
    fun fits(w: Work): Boolean = this == ALL || (this == SITES) == w.fromSite
}

enum class WorkGrouping(val title: String) { NONE("بدون تجميع"), WEEK("حسب الأسبوع"), MONTH("حسب الشهر") }

data class WorkFilter(
    val shelf: WorkShelf = WorkShelf.LATEST,
    val query: String = "",
    /** Studio and tag folded (lowercase, trimmed); performer by id. */
    val studio: String = "",
    val performerId: String = "",
    val tag: String = "",
    val length: WorkLength = WorkLength.ANY,
    val sort: WorkSort = WorkSort.SMART,
    val grouping: WorkGrouping = WorkGrouping.NONE,
    /** «عمرها وقت التصوير». */
    val age: com.favlib.tv.watch.AgeThen = com.favlib.tv.watch.AgeThen.ANY,
    /** Works a sentence was answered with ([com.favlib.tv.watch.Ask]); [query] is not read then. */
    val only: Set<String>? = null,
    val source: WorkSource = WorkSource.ALL,
    /** «خلّصت عليها»: only these works. The search still works inside them. */
    val mine: Set<String>? = null,
) {
    /** How many of the filters in «فلترة» are on. */
    val facets: Int get() = listOf(mine != null, source != WorkSource.ALL, age != com.favlib.tv.watch.AgeThen.ANY, studio.isNotEmpty(), performerId.isNotEmpty(), tag.isNotEmpty(), length != WorkLength.ANY).count { it }

    val hasFacets: Boolean get() = facets > 0

    /** Date grouping only makes sense with a date order. */
    val canGroup: Boolean
        get() = when (sort) {
            WorkSort.SMART -> shelf != WorkShelf.TOP
            WorkSort.NEWEST, WorkSort.OLDEST, WorkSort.RECENTLY_SEEN -> true
            else -> false
        }

    internal val groupsBySeenDate: Boolean
        get() = sort == WorkSort.RECENTLY_SEEN || (sort == WorkSort.SMART && (shelf == WorkShelf.SEEN || shelf == WorkShelf.TO_RATE))
}

data class WorkFacet(val id: String, val label: String, val count: Int)

data class WorkSection(val id: String, val title: String, val items: List<Work>, val total: Int = items.size)

class WorkBrowseResult(val items: List<Work>, val sections: List<WorkSection>, val minutes: Int) {
    companion object { val EMPTY = WorkBrowseResult(emptyList(), emptyList(), 0) }

    /** The same result with the works of [old] in their places and the new ones after them (a sync while he is among them). */
    fun steady(old: WorkBrowseResult): WorkBrowseResult {
        val was = old.sections.associateBy { it.id }
        val secs = sections.map { s -> s.copy(items = Steady.order(was[s.id]?.items.orEmpty(), s.items) { it.key }) }
        return WorkBrowseResult(Steady.order(old.items, items) { it.key }, Steady.order(old.sections, secs) { it.id }, minutes)
    }
}

private fun fold(s: String) = s.trim().lowercase()

/** «From my favourites»: a favourite or rated 4+. */
fun isMyPerformer(p: Performer?): Boolean = p != null && (p.fav || p.rating >= 4.0)

/** Index built once per library snapshot (off the main thread); every filter / search / sort after that is a cheap pass. */
class WorkBrowser(val works: List<Work>, val today: String, private val byId: Map<String, Performer>) {
    private val hay = ArrayList<String>(works.size)
    private val studioF = ArrayList<String>(works.size)
    private val tagsF = ArrayList<List<String>>(works.size)
    private val up = BooleanArray(works.size)
    private val mine = BooleanArray(works.size)
    val counts: Map<WorkShelf, Int>
    val studios: List<WorkFacet>
    val performers: List<WorkFacet>
    val tags: List<WorkFacet>

    init {
        val sN = HashMap<String, Pair<String, Int>>()
        val pN = HashMap<String, Pair<String, Int>>()
        val tN = HashMap<String, Pair<String, Int>>()
        works.forEachIndexed { i, w ->
            val s = fold(w.s)
            val tg = w.tg.map(::fold)
            val h = StringBuilder(fold(w.t)).append('\n').append(s).append('\n').append(w.date)
            for (id in w.who) {
                val p = byId[id] ?: continue
                h.append('\n').append(fold(p.name))
                if (p.aliases.isNotEmpty()) h.append('\n').append(fold(p.aliases))
            }
            for (t in tg) h.append('\n').append(t)
            hay.add(h.toString()); studioF.add(s); tagsF.add(tg)
            up[i] = isUpcoming(w, today)
            mine[i] = w.who.any { isMyPerformer(byId[it]) }
            if (s.isNotEmpty()) sN[s] = (sN[s]?.first ?: w.s.trim()) to ((sN[s]?.second ?: 0) + 1)
            for (id in w.who) {
                val name = byId[id]?.name ?: continue
                pN[id] = (pN[id]?.first ?: name) to ((pN[id]?.second ?: 0) + 1)
            }
            tg.forEachIndexed { j, t -> if (t.isNotEmpty()) tN[t] = (tN[t]?.first ?: w.tg[j].trim()) to ((tN[t]?.second ?: 0) + 1) }
        }
        fun facets(m: Map<String, Pair<String, Int>>) =
            m.map { WorkFacet(it.key, it.value.first, it.value.second) }.sortedWith(compareByDescending<WorkFacet> { it.count }.thenBy { it.label })
        studios = facets(sN); performers = facets(pN); tags = facets(tN)
        val c = HashMap<WorkShelf, Int>()
        for (sh in WorkShelf.entries) c[sh] = 0
        works.forEachIndexed { i, w -> for (sh in WorkShelf.entries) if (inShelf(w, sh, up[i], mine[i])) c[sh] = (c[sh] ?: 0) + 1 }
        counts = c
    }

    /** Up to two performer names, for the cards. */
    fun cast(w: Work): String = w.who.asSequence().mapNotNull { byId[it]?.name }.take(2).joinToString("، ")

    fun run(f: WorkFilter): WorkBrowseResult {
        val words = if (f.only != null) emptyList() else fold(f.query).split(' ').filter { it.isNotEmpty() }
        val st = fold(f.studio)
        val tg = fold(f.tag)
        val out = ArrayList<Work>()
        for (i in works.indices) {
            val w = works[i]
            if (!inShelf(w, f.shelf, up[i], mine[i])) continue
            if (f.only != null && w.key !in f.only) continue
            if (!f.source.fits(w)) continue
            if (f.mine != null && w.key !in f.mine) continue
            if (st.isNotEmpty() && studioF[i] != st) continue
            if (tg.isNotEmpty() && tg !in tagsF[i]) continue
            if (f.performerId.isNotEmpty() && f.performerId !in w.who) continue
            if (!f.length.fits(w.minutes)) continue
            if (!f.age.fits(w.who, listOf(f.performerId).filter { it.isNotEmpty() }, w.d) { byId[it]?.birth }) continue
            if (words.isNotEmpty() && !words.all { hay[i].contains(it) }) continue
            out.add(w)
        }
        val sorted = sortWorks(out, f.sort, f.shelf)
        val secs = if (f.grouping != WorkGrouping.NONE && f.canGroup) workSections(sorted, f.grouping, f.groupsBySeenDate, today)
        else listOf(WorkSection("all", "", sorted))
        return WorkBrowseResult(sorted, secs, sorted.sumOf { it.minutes.coerceAtLeast(0) })
    }

    companion object {
        fun isUpcoming(w: Work, today: String): Boolean = !w.seen && (w.upc || (w.date.isNotEmpty() && w.date > today))

        internal fun inShelf(w: Work, s: WorkShelf, up: Boolean, mine: Boolean): Boolean = when (s) {
            WorkShelf.LATEST -> !up
            WorkShelf.UNSEEN -> !up && !w.seen
            WorkShelf.FROM_FAVS -> !up && !w.seen && mine
            WorkShelf.UPCOMING -> up
            WorkShelf.QUEUE -> w.q && !w.seen
            WorkShelf.TOP -> w.r > 0
            WorkShelf.SEEN -> w.seen
            WorkShelf.FAVORITES -> w.fav
            WorkShelf.TO_RATE -> w.seen && w.r == 0
        }

        @Volatile private var last: WorkBrowser? = null

        /** One browser per snapshot (and day), shared by the works list and the work page. */
        fun of(x: LibIndex): WorkBrowser {
            val l = last
            if (l != null && l.works === x.snap.works && l.today == x.today) return l
            return WorkBrowser(x.snap.works, x.today, x.byId).also { last = it }
        }
    }
}

/** Stable sort (ties ⇒ key) so rows don't jump between updates. */
fun sortWorks(l: List<Work>, s: WorkSort, shelf: WorkShelf): List<Work> {
    val newer = compareByDescending<Work> { it.date }.thenBy { it.key }
    val older = compareBy<Work> { it.date.isEmpty() }.thenBy { it.date }.thenBy { it.key }   // undated last
    val seenLater = compareByDescending<Work> { it.seenOrder }.then(newer)
    val rated = compareByDescending<Work> { it.r }.then(newer)
    return when (s) {
        WorkSort.SMART -> when (shelf) {
            WorkShelf.UPCOMING -> l.sortedWith(older)
            WorkShelf.SEEN, WorkShelf.TO_RATE -> l.sortedWith(seenLater)
            WorkShelf.TOP -> l.sortedWith(rated)
            else -> l.sortedWith(newer)
        }
        WorkSort.MY_RATING -> l.sortedWith(rated)
        WorkSort.SHORTEST -> l.sortedWith(compareBy<Work> { if (it.minutes > 0) it.minutes else Int.MAX_VALUE }.then(newer))
        WorkSort.LONGEST -> l.sortedWith(compareByDescending<Work> { it.minutes }.then(newer))
        WorkSort.NEWEST -> l.sortedWith(newer)
        WorkSort.OLDEST -> l.sortedWith(older)
        WorkSort.TITLE -> l.sortedWith(compareBy<Work> { fold(it.t) }.thenBy { it.key })
        WorkSort.RECENTLY_SEEN -> l.sortedWith(seenLater)
    }
}

private val monthNames = listOf("يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر")

private fun day(iso: String): LocalDate? = if (iso.length < 10) null else runCatching { LocalDate.parse(iso.take(10)) }.getOrNull()

/** Sunday-based week start. */
private fun weekStart(d: LocalDate): LocalDate = d.minusDays((d.dayOfWeek.value % 7).toLong())

/** «26 نوفمبر 2026», the year alone, or "". */
fun workDateLabel(iso: String): String {
    val d = day(iso) ?: return if (iso.length == 4) iso else ""
    return "${d.dayOfMonth} ${monthNames[d.monthValue - 1]} ${d.year}"
}

fun workDateLabel(w: Work): String = if (w.d.isEmpty()) w.y else workDateLabel(w.d)

/** Days from today to a date (negative = past); null without a full date. */
fun daysUntilDate(iso: String, today: String): Int? {
    val a = day(iso) ?: return null
    val t = day(today) ?: return null
    return ChronoUnit.DAYS.between(t, a).toInt()
}

/** Gulf countdown: «ينزل اليوم», «ينزل بكرة», «بعد 3 أيام»… */
fun countdownLabel(days: Int): String = when {
    days < 0 -> "نزل"
    days == 0 -> "ينزل اليوم"
    days == 1 -> "ينزل بكرة"
    days == 2 -> "بعد يومين"
    days <= 10 -> "بعد $days أيام"
    else -> "بعد $days يوم"
}

/** Splits a sorted list into weeks or months, in order of appearance (titles relative to today). */
fun workSections(l: List<Work>, by: WorkGrouping, seenDate: Boolean, today: String): List<WorkSection> {
    if (by == WorkGrouping.NONE) return listOf(WorkSection("all", "", l))
    val t = day(today) ?: LocalDate.now()
    val order = ArrayList<String>()
    val items = HashMap<String, MutableList<Work>>()
    val titles = HashMap<String, String>()
    for (w in l) {
        val iso = if (seenDate) w.wd else w.d.ifEmpty { w.y }
        var key = "none"
        var title = if (seenDate) "بدون تاريخ مشاهدة" else "بدون تاريخ"
        val d = day(iso)
        if (seenDate && w.isOldWatch) { key = "old"; title = "من زمان" }
        else if (d != null) {
            if (by == WorkGrouping.WEEK) {
                val ws = weekStart(d)
                val diff = ChronoUnit.WEEKS.between(weekStart(t), ws).toInt()
                key = "w$ws"
                title = when (diff) {
                    0 -> "هالأسبوع"
                    -1 -> "الأسبوع الماضي"
                    1 -> "الأسبوع الجاي"
                    else -> "أسبوع ${ws.dayOfMonth} ${monthNames[ws.monthValue - 1]}" + if (ws.year == t.year) "" else " ${ws.year}"
                }
            } else {
                key = "m${d.year}-${d.monthValue}"
                title = when ((d.year - t.year) * 12 + (d.monthValue - t.monthValue)) {
                    0 -> "هالشهر"
                    -1 -> "الشهر الماضي"
                    1 -> "الشهر الجاي"
                    else -> "${monthNames[d.monthValue - 1]} ${d.year}"
                }
            }
        } else if (iso.length == 4 && by == WorkGrouping.MONTH) {
            key = "y$iso"; title = iso
        }
        if (key !in items) { order.add(key); titles[key] = title }
        items.getOrPut(key) { ArrayList() }.add(w)
    }
    return order.map { WorkSection(it, titles[it].orEmpty(), items[it].orEmpty()) }
}

/** The first n works of the sections (paging on a weak TV). */
fun clipSections(s: List<WorkSection>, n: Int): List<WorkSection> {
    var left = n
    val out = ArrayList<WorkSection>()
    for (x in s) {
        if (left <= 0) break
        if (x.items.size <= left) { out.add(x); left -= x.items.size }
        else { out.add(WorkSection(x.id, x.title, x.items.take(left), x.total)); left = 0 }
    }
    return out
}

/** Close works: same performers first, then same studio and shared tags; seen ones a bit lower, upcoming never. */
fun similarWorks(w: Work, all: List<Work>, today: String, limit: Int = 12): List<Work> {
    val ids = w.who.toSet()
    val tags = w.tg.map(::fold).toSet()
    val st = fold(w.s)
    val scored = ArrayList<Pair<Work, Double>>()
    for (o in all) {
        if (o.key == w.key || WorkBrowser.isUpcoming(o, today)) continue
        val p = o.who.count { it in ids } * 3.0
        val t = o.tg.count { fold(it) in tags } * 0.6
        val s = if (st.isNotEmpty() && fold(o.s) == st) 1.2 else 0.0
        val score = p + t + s + (if (o.seen) -0.5 else 0.0) + (if (o.r >= 4) 0.3 else 0.0)
        if (score >= 2) scored.add(o to score)
    }
    return scored.sortedWith(compareByDescending<Pair<Work, Double>> { it.second }.thenByDescending { it.first.date }).take(limit).map { it.first }
}

/** Latest works of the same studio (not the work itself, not the excluded ones). */
fun studioWorks(w: Work, all: List<Work>, excluding: Set<String> = emptySet(), limit: Int = 12): List<Work> {
    val st = fold(w.s)
    if (st.isEmpty()) return emptyList()
    return all.asSequence().filter { it.key != w.key && it.key !in excluding && fold(it.s) == st }
        .sortedWith(compareByDescending<Work> { it.date }.thenBy { it.key }).take(limit).toList()
}
