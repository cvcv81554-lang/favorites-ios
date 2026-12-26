package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import java.time.LocalDate
import kotlin.math.ln

// Watch home row planning (pure, unit-tested). Computed off the main thread and cached per library / history state.

/** Category bar filters: «لك · ممثلات · استديوهات · ثنائيات · للمشاهدة». */
enum class HomeCat { ForYou, Performers, Studios, Duos, Watchlist }

/** Two performers who appear together in library works. [works]: unseen first, newest first. */
data class Duo(val a: String, val b: String, val works: List<Work>, val score: Double)

sealed class HomeRowSpec {
    abstract val id: String
    abstract val cats: Set<HomeCat>

    /** A row filled by the UI from live state: "continue", "queue", "feed". */
    data class Fixed(override val id: String, override val cats: Set<HomeCat>) : HomeRowSpec()

    /** Library works (open the matching watch item, else the library work page). */
    data class Works(
        override val id: String,
        val title: String,
        val sub: String,
        val works: List<Work>,
        override val cats: Set<HomeCat>,
        /** «ليش طلع لي هذا؟»: one short reason per work key, shown in the header while the card has focus. */
        val why: Map<String, String> = emptyMap(),
    ) : HomeRowSpec()

    /** Add-on results for one performer (searched lazily when the row is composed). */
    data class PerformerRow(override val id: String, val performerId: String, val name: String) : HomeRowSpec() {
        override val cats: Set<HomeCat> get() = setOf(HomeCat.Performers)
    }

    /** «ثنائيات مفضلة»: pair cards, and below them the chosen pair's works. */
    data class Duos(override val id: String, val duos: List<Duo>) : HomeRowSpec() {
        override val cats: Set<HomeCat> get() = setOf(HomeCat.Duos)
    }
}

class HomeInput(
    val lib: LibrarySnapshot,
    val history: Map<String, WatchProgress>,
    val today: LocalDate,
    /** Visit counter: rotates which performers get a row. */
    val visit: Int,
    /** «يستاهل أعيده» whose time has come ([com.favlib.tv.data.TakeRules.redoNow]), those he said no to, and a small lean of the taste. */
    val redo: List<String> = emptyList(), val never: Set<String> = emptySet(), val lean: Map<String, Double> = emptyMap(),
)

object HomeRows {
    const val MIN_ITEMS = 3
    const val MAX_ROWS = 17
    const val PER_ROW = 20
    const val PERFORMER_ROWS = 7
    /** The rows the watch screen shows as shelves above its «لك» grid, in this order. */
    val SHELVES = listOf("tonight", "forgotten", "redo", "again")
    private const val NEW_DAYS = 60L
    /** «ارجع لها»: liked works not watched for this long. */
    private const val AGAIN_DAYS = 45L
    /** «نسيتها»: works left half way, and favourites not watched, for this long. */
    private const val LEFT_DAYS = 21L
    private const val FORGOT_DAYS = 60L
    /** «سهرة الليلة»: at most this many works, about this long together. */
    private const val EVENING_N = 5
    private const val EVENING_MIN = 150

    private fun rlm(s: String) = if (s.isEmpty()) s else "‏$s‏"

    /**
     * The rows to show: all of them when [cat] is null (capped, by relevance), else the rows of that category.
     * [hidden]: ids of live rows known to be empty right now (they do not take a slot).
     */
    fun visible(all: List<HomeRowSpec>, cat: HomeCat?, hidden: Set<String> = emptySet()): List<HomeRowSpec> =
        all.asSequence()
            .filter { it.id !in hidden }
            .filter { if (cat == null) it !is HomeRowSpec.PerformerRow || it.id.startsWith("p:") else cat in it.cats }
            .take(MAX_ROWS)
            .toList()

    // ---- cache: one plan per (library, history, day, visit) ----

    private class Key(val lib: LibrarySnapshot, val history: Map<String, WatchProgress>, val day: LocalDate, val visit: Int, val redo: List<String>, val never: Set<String>, val lean: Map<String, Double>)
    @Volatile private var cacheKey: Key? = null
    @Volatile private var cacheVal: List<HomeRowSpec> = emptyList()

    fun cached(input: HomeInput): List<HomeRowSpec>? {
        val k = cacheKey ?: return null
        return if (k.lib === input.lib && k.history === input.history && k.day == input.today && k.visit == input.visit &&
            k.redo == input.redo && k.never == input.never && k.lean == input.lean) cacheVal else null
    }

    fun planCached(input: HomeInput): List<HomeRowSpec> {
        cached(input)?.let { return it }
        val v = plan(input)
        cacheVal = v
        cacheKey = Key(input.lib, input.history, input.today, input.visit, input.redo, input.never, input.lean)
        return v
    }

    /**
     * Every candidate row in relevance order. Rows that end up with fewer than [MIN_ITEMS] works are left out.
     * Performer rows: the first [PERFORMER_ROWS] (rotated by visit) are interleaved and get ids "p:…";
     * the rest are appended at the end with ids "pm:…" (shown only under «ممثلات»).
     */
    fun plan(input: HomeInput): List<HomeRowSpec> {
        val lib = input.lib
        val today = input.today
        val todayStr = today.toString()
        val perf = HashMap<String, Performer>()
        for (p in lib.performers) if (!perf.containsKey(p.id)) perf[p.id] = p
        val minors = lib.performers.filter { isMinorBirth(it.birth, today) }.map { it.id }.toHashSet()
        val works = lib.works.filter { w -> w.who.none { it in minors } }
        val worksByKey = works.associateBy { it.key }

        // finished in history, by library work key
        val doneKeys = HashSet<String>()
        for (h in input.history.values) if (h.done) {
            val k = h.item.workKey ?: h.item.key.takeIf { it.startsWith("w:") }?.removePrefix("w:")
            if (k != null) doneKeys.add(k)
        }
        fun seen(w: Work) = w.seen || w.key in doneKeys
        fun released(w: Work) = !w.upc && (w.date.isEmpty() || w.date <= todayStr)
        val pool = works.filter { !seen(it) && released(it) }
        val byDate = Comparator<Work> { a, b -> b.date.compareTo(a.date) }

        val favs = lib.performers.filter { it.fav && it.id !in minors }.map { it.id }.toHashSet()

        // ---- when each work / performer was last watched (history on the TV, watch dates from the library) ----
        val lastWork = HashMap<String, LocalDate>()
        val lastPerf = HashMap<String, LocalDate>()
        fun <K> newest(m: HashMap<K, LocalDate>, k: K, d: LocalDate) { val o = m[k]; if (o == null || d > o) m[k] = d }
        for (w in works) if (w.seen) day(w.wd)?.let { d -> newest(lastWork, w.key, d); w.who.forEach { newest(lastPerf, it, d) } }
        for (h in input.history.values) {
            val d = day(h.updated) ?: continue
            (h.item.workKey ?: h.item.key.takeIf { it.startsWith("w:") }?.removePrefix("w:"))?.let { newest(lastWork, it, d) }
            h.item.performerIds.forEach { newest(lastPerf, it, d) }
        }

        // ---- «جديد لممثلاتك»: fav performers, released in the last ~60 days, not seen ----
        val from = today.minusDays(NEW_DAYS).toString()
        val newForFavs = pool.filter { w -> w.date.isNotEmpty() && w.date >= from && w.who.any { it in favs } }
            .sortedWith(byDate).take(PER_ROW)

        // ---- «لأنك شفت …» ----
        var because: HomeRowSpec.Works? = null
        val lastDone = input.history.values.filter { it.done }.maxByOrNull { it.updated }
        val srcWork: Work? = lastDone?.item?.workKey?.let { worksByKey[it] }
            ?: if (lastDone == null) works.filter { it.seen && it.wd.isNotEmpty() }.maxByOrNull { it.wd } else null
        val srcPerf: List<String> = srcWork?.who ?: lastDone?.item?.performerIds ?: emptyList()
        val srcStudio = norm(srcWork?.s ?: lastDone?.item?.studio ?: "")
        val srcTags = srcWork?.tg?.map { norm(it) }?.toHashSet() ?: hashSetOf()
        val srcTitle = srcWork?.t?.ifEmpty { null } ?: lastDone?.item?.title ?: ""
        if (srcTitle.isNotEmpty() && (srcPerf.isNotEmpty() || srcStudio.isNotEmpty())) {
            val scored = pool.asSequence()
                .filter { it.key != srcWork?.key && it.key != lastDone?.item?.workKey }
                .map { w ->
                    var sc = 0.0
                    sc += 3.0 * w.who.count { it in srcPerf }
                    if (srcStudio.isNotEmpty() && norm(w.s) == srcStudio) sc += 2.0
                    sc += minOf(3, w.tg.count { norm(it) in srcTags }).toDouble()
                    Pair(w, sc)
                }
                .filter { it.second >= 2.0 }
                .sortedWith(compareByDescending<Pair<Work, Double>> { it.second }.thenByDescending { it.first.date })
                .take(PER_ROW).map { it.first }.toList()
            if (scored.size >= MIN_ITEMS) {
                because = HomeRowSpec.Works("because", "لأنك شفت " + rlm(srcTitle), "نفس الممثلات أو الاستديو أو الطابع", scored, setOf(HomeCat.ForYou))
            }
        }

        // ---- taste profile (performers, studios, tags) ----
        val pw = HashMap<String, Double>()
        val sw = HashMap<String, Double>()
        val tw = HashMap<String, Double>()
        for (p in lib.performers) if (p.id !in minors) {
            var v = p.rating * 0.8
            if (p.fav) v += 3.0
            if (v > 0) pw[p.id] = v
        }
        for (w in works) {
            val liked = w.r >= 4
            val weight = when {
                liked -> 1.0
                seen(w) -> 0.3
                else -> 0.0
            }
            if (weight == 0.0) continue
            for (id in w.who) pw[id] = (pw[id] ?: 0.0) + weight
            if (w.s.isNotEmpty()) { val k = norm(w.s); sw[k] = (sw[k] ?: 0.0) + weight * 1.5 }
            for (t in w.tg) { val k = norm(t); tw[k] = (tw[k] ?: 0.0) + weight }
        }
        for (h in input.history.values) if (h.done) {
            for (id in h.item.performerIds) if (id !in minors) pw[id] = (pw[id] ?: 0.0) + 1.5
            if (h.item.studio.isNotEmpty()) { val k = norm(h.item.studio); sw[k] = (sw[k] ?: 0.0) + 1.0 }
        }
        for ((k, v) in input.lean) {
            val id = k.drop(3)
            val m = when (k.take(3)) { "pf:" -> pw.takeIf { id !in minors }; "st:" -> sw; "tg:" -> tw; else -> null } ?: continue
            m[id] = (m[id] ?: 0.0) + v * 2.5
        }
        val followed = lib.studios.map { norm(it) }.filter { it.isNotEmpty() }.toHashSet()
        for (s in followed) sw[s] = (sw[s] ?: 0.0) + 1.0
        val maxTag = (tw.values.maxOrNull() ?: 1.0).coerceAtLeast(1.0)

        // ---- «مقترحة لك» ----
        val shown = HashSet<String>()
        newForFavs.forEach { shown.add(it.key) }
        because?.works?.forEach { shown.add(it.key) }
        val ranked = pool.asSequence()
            .map { w ->
                val ps = w.who.take(3).sumOf { pw[it] ?: 0.0 }
                val ss = if (w.s.isNotEmpty()) sw[norm(w.s)] ?: 0.0 else 0.0
                val ts = minOf(2.0, w.tg.sumOf { (tw[norm(it)] ?: 0.0) / maxTag })
                val fresh = if (w.date.isNotEmpty() && w.date >= today.minusDays(365).toString()) 0.5 else 0.0
                Pair(w, ps + ss + ts + fresh)
            }
            .filter { it.second >= 2.0 }
            .sortedWith(compareByDescending<Pair<Work, Double>> { it.second }.thenByDescending { it.first.date })
            .map { it.first }.toList()
        val tonight = evening(ranked.take(60), today)
        val tonightKeys = tonight.map { it.key }.toHashSet()
        val others = ranked.filter { it.key !in shown }
        // tonight's works are not repeated under «مقترحة لك», unless that would leave the row too short
        val suggested = (others.filter { it.key !in tonightKeys }.takeIf { it.size >= MIN_ITEMS } ?: others).take(PER_ROW)
        suggested.forEach { shown.add(it.key) }

        fun tasteWhy(w: Work): String {
            val parts = ArrayList<String>()
            w.who.filter { (pw[it] ?: 0.0) > 0 }.maxByOrNull { pw[it] ?: 0.0 }?.let { id ->
                val p = perf[id]
                if (p != null) parts += when {
                    p.fav -> "من مفضلتك " + rlm(p.name)
                    p.rating >= 4 -> "مقيّم " + rlm(p.name) + " عالي"
                    else -> "شفت لـ" + rlm(p.name) + " قبل"
                }
            }
            val k = norm(w.s)
            if (k.isNotEmpty() && (sw[k] ?: 0.0) > 0) parts += if (k in followed) "تتابع " + rlm(w.s.trim()) else "تشوف لـ" + rlm(w.s.trim())
            w.tg.filter { (tw[norm(it)] ?: 0.0) >= maxTag * 0.4 }.maxByOrNull { tw[norm(it)] ?: 0.0 }?.let { parts += "تحب " + rlm(it.trim()) }
            return parts.take(3).joinToString(" · ")
        }

        // ---- «ارجع لها»: liked, watched, and not for a while ----
        val again = works.filter { w ->
            seen(w) && w.key !in input.never && w.key !in input.redo && (w.r >= 4 || w.fav) && lastWork[w.key]?.let { it <= today.minusDays(AGAIN_DAYS) } != false
        }.sortedWith(compareByDescending<Work> { it.r }.thenByDescending { it.fav }.thenBy { lastWork[it.key] ?: LocalDate.MIN }.thenBy { it.key })
            .let { rotate(it.take(60), (today.toEpochDay() % 1000).toInt(), PER_ROW) }
        val againWhy = again.associate { w ->
            w.key to listOfNotNull(
                lastWork[w.key]?.let { "آخر مرة " + ago(it, today) },
                if (w.r > 0) "قيّمته ${w.r} من 5" else "من أعمالك المفضلة",
            ).joinToString(" · ")
        }

        // ---- «نسيتها»: left half way, then unseen works of favourites you have not watched for a while ----
        val forgotWhy = LinkedHashMap<String, String>()
        val forgotten = ArrayList<Work>()
        for (h in input.history.values.filter { !it.done && it.pos >= 60 && it.remaining > 60 }.sortedByDescending { it.fraction }) {
            val w = h.item.workKey?.let { worksByKey[it] } ?: continue
            val d = day(h.updated) ?: continue
            if (seen(w) || d > today.minusDays(LEFT_DAYS) || w.key in forgotWhy) continue
            forgotWhy[w.key] = "وقفت عند الدقيقة ${(h.pos / 60).toInt()} · " + ago(d, today)
            forgotten += w
            if (forgotten.size >= PER_ROW / 2) break
        }
        val away = favs.filter { id -> lastPerf[id]?.let { it <= today.minusDays(FORGOT_DAYS) } == true }
            .sortedWith(compareByDescending<String> { perf[it]?.rating ?: 0.0 }.thenBy { lastPerf[it] })
        val poolByPerf = HashMap<String, MutableList<Work>>()
        for (w in pool) for (id in w.who) if (id in favs) poolByPerf.getOrPut(id) { ArrayList() }.add(w)
        for (l in poolByPerf.values) l.sortWith(compareByDescending<Work> { it.r }.thenByDescending { it.date })
        for (turn in 0 until 3) for (id in away) {
            if (forgotten.size >= PER_ROW) break
            val w = poolByPerf[id]?.firstOrNull { it.key !in forgotWhy } ?: continue
            forgotWhy[w.key] = "شفت لها " + ago(lastPerf.getValue(id), today) + " · من مفضلتك " + rlm(perf[id]?.name.orEmpty())
            forgotten += w
        }

        // ---- «الأعلى تقييمًا وما شفته» ----
        fun perfAvg(w: Work): Double {
            val rs = w.who.mapNotNull { perf[it]?.rating?.takeIf { r -> r > 0 } }
            return if (rs.isEmpty()) 0.0 else rs.average()
        }
        val topRated = pool.asSequence()
            .map { w -> Triple(w, w.r, perfAvg(w)) }
            .filter { it.second >= 4 || it.third >= 4.0 }
            .sortedWith(
                compareByDescending<Triple<Work, Int, Double>> { it.second }
                    .thenByDescending { it.third }
                    .thenByDescending { it.first.date },
            )
            .take(PER_ROW).map { it.first }.toList()

        // ---- library «للمشاهدة» (works you queued in the library) ----
        val libQueue = works.filter { it.q && !seen(it) }.sortedWith(byDate).take(PER_ROW)

        // ---- studios: followed + most watched ----
        val watchedCount = HashMap<String, Int>()
        for (w in works) if (seen(w) && w.s.isNotEmpty()) { val k = norm(w.s); watchedCount[k] = (watchedCount[k] ?: 0) + 1 }
        for (h in input.history.values) if (h.done && h.item.studio.isNotEmpty()) {
            val k = norm(h.item.studio); watchedCount[k] = (watchedCount[k] ?: 0) + 1
        }
        val studioName = HashMap<String, String>()
        for (s in lib.studios) studioName.putIfAbsent(norm(s), s.trim())
        for (w in works) if (w.s.isNotEmpty()) studioName.putIfAbsent(norm(w.s), w.s.trim())
        val studioOrder = ArrayList<Pair<String, Boolean>>()   // (norm name, followed)
        for (s in lib.studios) { val k = norm(s); if (k.isNotEmpty() && studioOrder.none { it.first == k }) studioOrder.add(Pair(k, true)) }
        watchedCount.entries.filter { it.value >= 2 }.sortedByDescending { it.value }
            .forEach { e -> if (studioOrder.none { it.first == e.key }) studioOrder.add(Pair(e.key, false)) }
        val poolByStudio = pool.filter { it.s.isNotEmpty() }.groupBy { norm(it.s) }
        val studioRows = ArrayList<HomeRowSpec.Works>()
        for ((k, isFollowed) in studioOrder) {
            val l = poolByStudio[k].orEmpty().sortedWith(byDate).take(PER_ROW)
            if (l.size < MIN_ITEMS) continue
            val name = studioName[k] ?: k
            studioRows.add(
                HomeRowSpec.Works(
                    "s:$k", "من استديو " + rlm(name),
                    if (isFollowed) "استديو تتابعه — الجديد أول" else "من أكثر الاستديوهات اللي تشوفها",
                    l, setOf(HomeCat.Studios),
                ),
            )
            if (studioRows.size >= 8) break
        }

        // ---- duos ----
        val duos = duos(works, perf, minors, ::seen, ::released)
        val duoSpec = if (duos.size >= MIN_ITEMS) HomeRowSpec.Duos("duos", duos) else null
        val strongPair = if (duoSpec == null) duos.firstOrNull { it.works.size >= MIN_ITEMS } else null
        val pairRow = strongPair?.let { d ->
            HomeRowSpec.Works(
                "pair:${d.a}|${d.b}",
                rlm(perf[d.a]?.name ?: "") + " و " + rlm(perf[d.b]?.name ?: ""),
                "ثنائي تحبه — ${d.works.size} أعمال مع بعض", d.works.take(PER_ROW), setOf(HomeCat.Duos),
            )
        }

        // ---- performer rows (rotated) ----
        val perfCands = lib.performers
            .filter { it.id !in minors && (it.fav || it.rating >= 4.0) }
            .sortedWith(compareByDescending<Performer> { it.fav }.thenByDescending { it.rating }.thenBy { it.name })
            .take(24)
        val rotated = rotate(perfCands, input.visit, PERFORMER_ROWS)
        val rotatedIds = rotated.map { it.id }.toHashSet()
        val perfRows = rotated.map { HomeRowSpec.PerformerRow("p:" + it.id, it.id, it.name) }
        val moreRows = perfCands.filter { it.id !in rotatedIds }.map { HomeRowSpec.PerformerRow("pm:" + it.id, it.id, it.name) }

        // ---- assemble by relevance ----
        val out = ArrayList<HomeRowSpec>()
        out.add(HomeRowSpec.Fixed("continue", setOf(HomeCat.ForYou, HomeCat.Watchlist)))
        out.add(HomeRowSpec.Fixed("queue", setOf(HomeCat.Watchlist)))
        if (tonight.size >= MIN_ITEMS) {
            val min = tonight.sumOf { it.minutes }
            val sub = if (min > 0 && tonight.all { it.minutes > 0 }) "${tonight.size} أعمال، " + hours(min) + ". تتغيّر كل يوم" else "${tonight.size} أعمال، تتغيّر كل يوم"
            out.add(HomeRowSpec.Works("tonight", "سهرة الليلة", sub, tonight, setOf(HomeCat.ForYou), tonight.associate { it.key to tasteWhy(it) }))
        }
        if (newForFavs.size >= MIN_ITEMS) {
            out.add(HomeRowSpec.Works("newFavs", "جديد لممثلاتك", "من مكتبتك — آخر شهرين وما شفته", newForFavs, setOf(HomeCat.ForYou, HomeCat.Performers)))
        }
        because?.let { out.add(it) }
        if (suggested.size >= MIN_ITEMS) {
            out.add(HomeRowSpec.Works("suggested", "مقترحة لك", "على ذوقك: ممثلاتك واستديوهاتك وتقييماتك", suggested, setOf(HomeCat.ForYou), suggested.associate { it.key to tasteWhy(it) }))
        }
        out.add(HomeRowSpec.Fixed("feed", setOf(HomeCat.ForYou)))
        val worth = input.redo.mapNotNull { worksByKey[it] }.take(PER_ROW)
        if (worth.isNotEmpty()) out.add(HomeRowSpec.Works("redo", "يستاهل تعيدها", "قلت إنها تستاهل، وصار لك فترة عنها", worth, setOf(HomeCat.ForYou),
            worth.associate { w -> w.key to (lastWork[w.key]?.let { "آخر مرة " + ago(it, today) } ?: if (w.isOldWatch) com.favlib.tv.data.OldWatch.label(w.wo) else "قلت إنه يستاهل") }))
        if (again.size >= MIN_ITEMS) out.add(HomeRowSpec.Works("again", "ارجع لها", "أعمال عجبتك وصار لك فترة عنها", again, setOf(HomeCat.ForYou), againWhy))
        if (forgotten.size >= MIN_ITEMS) out.add(HomeRowSpec.Works("forgotten", "نسيتها", "بديتها وما كملتها، أو من مفضلاتك اللي ما شفت لهن من فترة", forgotten, setOf(HomeCat.ForYou), forgotWhy))
        // interleave performers, studios, duos and top rated so no one kind fills the screen
        val pIt = perfRows.iterator()
        val sIt = studioRows.iterator()
        fun p() { if (pIt.hasNext()) out.add(pIt.next()) }
        fun s() { if (sIt.hasNext()) out.add(sIt.next()) }
        p(); s()
        duoSpec?.let { out.add(it) }
        pairRow?.let { out.add(it) }
        p()
        if (topRated.size >= MIN_ITEMS) {
            out.add(HomeRowSpec.Works("top", "الأعلى تقييمًا وما شفته", "تقييمك أو تقييم ممثلاتها عالي", topRated, setOf(HomeCat.ForYou)))
        }
        s(); p()
        if (libQueue.size >= MIN_ITEMS) {
            out.add(HomeRowSpec.Works("libQueue", "للمشاهدة من مكتبتك", "أعمال حطيتها «للمشاهدة» في المكتبة", libQueue, setOf(HomeCat.Watchlist)))
        }
        while (pIt.hasNext() || sIt.hasNext()) { p(); s() }
        out.addAll(moreRows)
        return out
    }

    private fun day(s: String): LocalDate? = runCatching { LocalDate.parse(s.take(10)) }.getOrNull()
    private fun day(sec: Double): LocalDate? =
        if (sec < 1_000_000_000) null else java.time.Instant.ofEpochSecond(sec.toLong()).atZone(java.time.ZoneId.systemDefault()).toLocalDate()

    /** «قبل شهرين». */
    internal fun ago(d: LocalDate, today: LocalDate): String {
        val days = java.time.temporal.ChronoUnit.DAYS.between(d, today).coerceAtLeast(0)
        fun n(v: Long, one: String, two: String, few: String, many: String) = when { v <= 1L -> one; v == 2L -> two; v <= 10 -> "$v $few"; else -> "$v $many" }
        return "قبل " + when {
            days < 30 -> n(days, "يوم", "يومين", "أيام", "يوم")
            days < 365 -> n(days / 30, "شهر", "شهرين", "شهور", "شهر")
            else -> n(days / 365, "سنة", "سنتين", "سنوات", "سنة")
        }
    }

    internal fun hours(min: Int): String {
        val h = min / 60
        val m = min % 60
        return listOfNotNull(if (h > 0) "$h س" else null, if (m > 0) "$m د" else null).joinToString(" ")
    }

    /**
     * «سهرة الليلة»: up to [EVENING_N] works from the best matches [ranked], each with other performers, together about
     * [EVENING_MIN] minutes. The same all day, different tomorrow.
     */
    internal fun evening(ranked: List<Work>, today: LocalDate): List<Work> {
        if (ranked.size < MIN_ITEMS) return emptyList()
        val rnd = java.util.Random(today.toEpochDay() * 7919L)
        // a light shuffle: good matches stay near the front
        val order = ranked.mapIndexed { i, w -> Pair(i + rnd.nextInt(25), w) }.sortedBy { it.first }.map { it.second }
        val out = ArrayList<Work>()
        val who = HashSet<String>()
        var min = 0
        for (w in order) {
            if (out.size >= EVENING_N) break
            if (w.who.any { it in who }) continue
            if (out.size >= MIN_ITEMS && min + w.minutes > EVENING_MIN) continue
            out += w
            who.addAll(w.who)
            min += w.minutes
        }
        return if (out.size >= MIN_ITEMS) out else emptyList()
    }

    /** [n] items starting at visit × n (wrapping), so each visit shows other performers. */
    fun <T> rotate(l: List<T>, visit: Int, n: Int): List<T> {
        if (l.size <= n) return l
        val start = ((visit.toLong() * n) % l.size).toInt().let { if (it < 0) it + l.size else it }
        return List(n) { i -> l[(start + i) % l.size] }
    }

    /** How much you like a performer, for ranking pairs. */
    private fun like(p: Performer): Double = 0.5 + p.rating + (if (p.fav) 2.0 else 0.0)

    /**
     * Pairs that appear together in ≥ 2 works, ranked by how much you like both (and how often they pair).
     * A 2-work pair is kept on purpose: the duo section (WatchRows.DuoSection) shows a pair's works from 2.
     */
    fun duos(
        works: List<Work>,
        perf: Map<String, Performer>,
        minors: Set<String>,
        seen: (Work) -> Boolean,
        released: (Work) -> Boolean,
    ): List<Duo> {
        val together = HashMap<String, MutableList<Work>>()
        for (w in works) {
            val who = w.who.filter { it in perf && it !in minors }.distinct().take(4)
            if (who.size < 2) continue
            for (i in who.indices) for (j in i + 1 until who.size) {
                val a = minOf(who[i], who[j])
                val b = maxOf(who[i], who[j])
                together.getOrPut("$a\u0000$b") { ArrayList() }.add(w)
            }
        }
        val out = ArrayList<Duo>()
        for ((k, ws) in together) {
            if (ws.size < 2) continue
            val a = k.substringBefore('\u0000')
            val b = k.substringAfter('\u0000')
            val pa = perf[a] ?: continue
            val pb = perf[b] ?: continue
            // at least one of them must be someone you like
            if (!pa.fav && !pb.fav && pa.rating < 3.5 && pb.rating < 3.5) continue
            val score = like(pa) * like(pb) * (1.0 + ln(ws.size.toDouble()))
            val sorted = ws.filter(released).sortedWith(
                compareBy<Work> { seen(it) }.thenByDescending { it.date },
            )
            if (sorted.size < 2) continue
            out.add(Duo(a, b, sorted.take(PER_ROW), score))
        }
        return out.sortedWith(compareByDescending<Duo> { it.score }.thenBy { it.a }.thenBy { it.b }).take(12)
    }
}
