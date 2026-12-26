package com.favlib.tv.data

import com.favlib.tv.watch.norm
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.longOrNull
import java.io.File
import java.time.LocalDate

data class TakeVal(val v: String, val ts: Long)
/** Work key → field → value with its stamp. */
typealias TakeMap = Map<String, Map<String, TakeVal>>

/**
 * What he thinks of a work beside the stars (docs/RATING-WORKS.md, part 2): worth watching again, how much it moves him, what he liked, whom,
 * and when he rated. Per field the newer stamp wins. Pure; the phone's FavCore/Takes.swift has the same rules and the same tests: change both.
 */
object TakeRules {
    const val REDO = "redo"; const val HEAT = "heat"; const val LIKE = "like"; const val HER = "her"; const val HIST = "hist"; const val KEEP = "keep"; const val SKIP = "skip"
    const val KEYS = 5_000
    const val VALUE = 400
    private const val DAY = 86_400_000L
    /** «يستاهل أعيده» is suggested again after this long. */
    const val REDO_DAYS = 45L
    /** «لسا على رأيك؟»: a rating older than this, once a week at most, on whichever device. */
    const val DOUBT_AGE = 183 * DAY
    const val DOUBT_EVERY = 7 * DAY
    val ASKED = listOf("ask")

    /** «<second>|<key of what was playing>» */
    fun spot(at: Long) = "at:$at"
    fun minutes(at: Long) = "min:$at"
    /** Goes the way of `fx`: only here while he turned that on. */
    fun isPrivate(f: String) = f == HEAT || f.startsWith("at:") || f.startsWith("min:")

    // ── store ───────────────────────────────────────────────────────────────────

    fun read(e: JsonElement?): TakeMap {
        val out = LinkedHashMap<String, Map<String, TakeVal>>()
        for ((k, m) in (e as? JsonObject).orEmpty()) {
            if (k.isBlank() || k.length > 900) continue
            val o = LinkedHashMap<String, TakeVal>()
            for ((f, x) in (m as? JsonObject).orEmpty()) {
                val l = x as? JsonArray ?: continue
                val v = (l.getOrNull(0) as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull ?: continue
                val ts = (l.getOrNull(1) as? JsonPrimitive)?.longOrNull ?: continue
                if (l.size == 2 && ts > 0 && v.length <= VALUE) o[f] = TakeVal(v, ts)
            }
            if (o.isNotEmpty()) out[k] = o
        }
        return cap(out)
    }
    fun json(m: TakeMap): JsonObject = JsonObject(m.mapValues { (_, l) -> JsonObject(l.mapValues { (_, x) -> JsonArray(listOf(JsonPrimitive(x.v), JsonPrimitive(x.ts))) }) })

    private fun wins(a: TakeVal, b: TakeVal?) = b == null || a.ts > b.ts || (a.ts == b.ts && a.v > b.v)
    fun merge(a: TakeMap, b: TakeMap): TakeMap {
        val out = LinkedHashMap(a)
        for ((k, m) in b) { val o = LinkedHashMap(out[k].orEmpty()); for ((f, x) in m) if (wins(x, o[f])) o[f] = x; if (o.isNotEmpty()) out[k] = o }
        return cap(out)
    }
    private fun cap(m: TakeMap): TakeMap {
        if (m.size <= KEYS) return m
        val keep = m.entries.sortedWith(compareByDescending<Map.Entry<String, Map<String, TakeVal>>> { e -> e.value.values.maxOf { it.ts } }.thenBy { it.key }).take(KEYS).mapTo(HashSet()) { it.key }
        return m.filterKeys { it in keep }
    }
    fun give(ours: TakeMap, theirs: TakeMap): TakeMap = ours.mapNotNull { (k, v) -> val had = theirs[k].orEmpty(); v.filter { (f, x) -> had[f] != x }.ifEmpty { null }?.let { k to it } }.toMap()
    /** Without the private fields. */
    fun open(m: TakeMap): TakeMap = m.mapValues { (_, l) -> l.filterKeys { !isPrivate(it) } }.filterValues { it.isNotEmpty() }

    private fun newest(m: TakeMap, keys: List<String>, f: String): TakeVal? { var out: TakeVal? = null; for (k in keys) m[k]?.get(f)?.let { if (wins(it, out)) out = it }; return out }
    fun get(m: TakeMap, keys: List<String>, f: String): String = newest(m, keys, f)?.v.orEmpty()
    fun at(m: TakeMap, keys: List<String>, f: String): Long = newest(m, keys, f)?.ts ?: 0
    fun set(m: TakeMap, keys: List<String>, f: String, v: String, now: Long): TakeMap {
        val k = keys.firstOrNull()?.ifBlank { null } ?: return m
        if (v.length > VALUE || get(m, keys, f) == v) return m
        return merge(m, mapOf(k to mapOf(f to TakeVal(v, maxOf(now, at(m, keys, f) + 1)))))
    }
    /** The mark got another time: its second and its minutes go with it. */
    fun move(m: TakeMap, keys: List<String>, from: Long, to: Long, now: Long): TakeMap {
        var out = m
        if (from != to) for ((a, b) in listOf(spot(from) to spot(to), minutes(from) to minutes(to))) {
            val v = get(out, keys, a)
            if (v.isNotEmpty()) out = set(set(out, keys, b, v, now), keys, a, "", now)
        }
        return out
    }

    // ── reading ─────────────────────────────────────────────────────────────────

    /** null = he didn't say. */
    fun redo(m: TakeMap, keys: List<String>): Boolean? = when (get(m, keys, REDO)) { "1" -> true; "0" -> false; else -> null }
    fun heat(m: TakeMap, keys: List<String>): Double = EditLogic.roundRating(get(m, keys, HEAT).toDoubleOrNull() ?: 0.0)
    fun her(m: TakeMap, keys: List<String>): String = get(m, keys, HER)
    /** `her`, `perf`, `story`, `photo` or «#tag». */
    fun likes(m: TakeMap, keys: List<String>): List<String> = get(m, keys, LIKE).split('\n').filter { it.isNotEmpty() }
    fun toggleLike(m: TakeMap, keys: List<String>, x: String, now: Long): TakeMap {
        val l = likes(m, keys)
        return set(m, keys, LIKE, (if (x in l) l - x else l + x).takeLast(8).joinToString("\n"), now)
    }
    fun history(m: TakeMap, keys: List<String>): List<Pair<Long, Double>> = get(m, keys, HIST).split(',').mapNotNull { x ->
        val p = x.split(':')
        val t = p.getOrNull(0)?.toLongOrNull(); val s = p.getOrNull(1)?.toDoubleOrNull()
        if (p.size == 2 && t != null && s != null) t to s else null
    }
    /** Every rating is kept with its time; stars pressed one after the other within ten minutes are the last of them. */
    fun rated(m: TakeMap, keys: List<String>, stars: Double, was: Double, now: Long): TakeMap {
        var l = history(m, keys)
        if (l.isEmpty() && was > 0 && was != stars) l = listOf(1L to was)   // rated before the times were kept
        l.lastOrNull()?.let { if (it.first > 1 && now - it.first < 600_000) l = l.dropLast(1) }
        return set(m, keys, HIST, (l + (now to stars)).takeLast(12).joinToString(",") { "${it.first}:${it.second}" }, now)
    }
    /** Second of the mark, and what was playing ("" = unknown). */
    fun spotOf(m: TakeMap, keys: List<String>, at: Long): Pair<Int, String>? {
        val v = get(m, keys, spot(at))
        val s = v.substringBefore('|').toIntOrNull()?.takeIf { it > 0 } ?: return null
        return s to v.substringAfter('|', "")
    }

    fun minutesOf(m: TakeMap, keys: List<String>, at: Long): Int = get(m, keys, minutes(at)).toIntOrNull() ?: 0
    /** The newest mark that has its second. */
    fun lastSpot(m: TakeMap, keys: List<String>, times: List<Long>): Pair<Int, String>? = times.asReversed().firstNotNullOfOrNull { spotOf(m, keys, it) }

    /** The rows of the private page with «كم يثيرك», and those he only said that about. */
    fun heatRows(rows: List<FxRow>, l: List<Row>, m: TakeMap): List<FxRow> {
        val heat = l.associate { it.w.key to heat(m, it.keys) }
        val had = rows.mapTo(HashSet()) { it.w.key }
        return rows.map { FxRow(it.w, it.times, heat[it.w.key] ?: 0.0) } +
            l.filter { it.w.key !in had && (heat[it.w.key] ?: 0.0) > 0 }.map { FxRow(it.w, emptyList(), heat.getValue(it.w.key)) }
    }
    class Minutes(val average: Int, val least: Int, val most: Int, val count: Int)
    /** «كم أخذ منك»: from the players only. null = nothing measured. */
    fun minutesStats(rows: List<FxRow>, m: TakeMap, keys: (Work) -> List<String>): Minutes? {
        val l = rows.flatMap { r -> val k = keys(r.w); r.times.map { minutesOf(m, k, it) } }.filter { it > 0 }
        return if (l.isEmpty()) null else Minutes(Math.round(l.average()).toInt(), l.min(), l.max(), l.size)
    }

    // ── what follows from it ────────────────────────────────────────────────────

    class Row(val w: Work, val keys: List<String>)

    /** Worth watching again and not watched for a while (or long ago): the longest first. [last]: 0 = nobody knows. */
    fun redoNow(l: List<Row>, m: TakeMap, last: (Work) -> Long, now: Long): List<Work> =
        l.filter { redo(m, it.keys) == true }.map { it.w to last(it.w) }.filter { now - it.second >= REDO_DAYS * DAY }
            .sortedWith(compareBy<Pair<Work, Long>> { it.second }.thenBy { it.first.key }).map { it.first }

    /** A small lean for suggestions, keys `pf:` performer, `tg:` tag, `st:` studio. The reason shown never says where it is from. */
    fun bonus(l: List<Row>, m: TakeMap, strong: List<Strong> = emptyList()): Map<String, Double> {
        val n = HashMap<String, Double>()
        fun plus(k: String, v: Double) { n[k] = (n[k] ?: 0.0) + v }
        for (r in l) {
            val her = her(m, r.keys); val likes = likes(m, r.keys)
            if (her.isNotEmpty() && her in r.w.who) plus("pf:$her", 1.0) else if ("her" in likes && r.w.who.size == 1) plus("pf:" + r.w.who[0], 1.0)
            for (x in likes) if (x.startsWith("#")) plus("tg:" + norm(x.drop(1)), 1.0)
            if (("photo" in likes || "story" in likes) && r.w.s.isNotEmpty()) plus("st:" + norm(r.w.s), 0.5)
        }
        val out = HashMap<String, Double>()
        for ((k, v) in n) out[k] = minOf(0.3, v * 0.1)
        for (s in strong) { val k = s.kind.id + ":" + if (s.kind == Strong.Kind.PERFORMER) s.id else norm(s.id); out[k] = minOf(0.4, (out[k] ?: 0.0) + s.lift * 0.3) }
        return out
    }

    /** Liked or disliked strongly, and rated long ago: asked about once. null = nothing to ask this week. */
    fun doubt(l: List<Row>, m: TakeMap, now: Long, today: LocalDate = LocalDate.now()): Row? {
        if (now - at(m, ASKED, KEEP) < DOUBT_EVERY) return null
        val before = today.minusDays(183).toString()
        return l.filter { r ->
            val s = r.w.rated
            if (!(s >= 4.5 || (s > 0 && s <= 2)) || now - at(m, r.keys, KEEP) < 2 * DOUBT_AGE) return@filter false
            val last = history(m, r.keys).lastOrNull { it.first > 1 }
            // rated before the times were kept: the day he watched it is enough
            if (last != null) now - last.first >= DOUBT_AGE else r.w.isOldWatch || (r.w.wd.length == 10 && r.w.wd <= before)
        }.minWithOrNull(compareBy<Row> { at(m, it.keys, KEEP) }.thenBy { it.w.seenOrder }.thenBy { it.w.key })
    }

    /** «قيّم القديم»: seen and not rated; what he skipped comes last. */
    fun unrated(l: List<Row>, m: TakeMap): List<Row> = l.filter { it.w.seen && it.w.rated <= 0 }
        .sortedWith(compareBy<Row> { at(m, it.keys, SKIP) }.thenByDescending { it.w.seenOrder }.thenBy { it.w.key })
}

/** «الأقوى عليك»: a performer, a tag, a studio; how many of the works he saw have the mark. */
class Strong(val kind: Kind, val id: String, val hits: Int, val seen: Int, /** Its share above his own (0…1), pulled to it while there is little. */ val lift: Double) {
    enum class Kind(val id: String) { PERFORMER("pf"), TAG("tg"), STUDIO("st") }

    companion object {
        private class N(val kind: Kind, val id: String) { var hits = 0; var seen = 0; var plus = 0.0 }

        /** Fewer than three works seen or two marks: nothing is said. */
        fun of(works: List<Work>, rows: List<FxRow>, her: Map<String, String> = emptyMap(), top: Int = 10): List<Strong> {
            val hit = rows.mapTo(HashSet()) { it.w.key }
            val seen = works.filter { it.seen || it.key in hit }
            if (seen.size < 5 || hit.isEmpty()) return emptyList()
            val base = hit.size.toDouble() / seen.size
            val n = LinkedHashMap<String, N>()
            for (w in seen) {
                val on = w.key in hit
                fun add(k: Kind, id: String, plus: Double = 0.0) { val x = n.getOrPut(k.id + id) { N(k, id) }; x.seen++; if (on) { x.hits++; x.plus += plus } }
                for (p in w.who.distinct()) add(Kind.PERFORMER, p, if (her[w.key] == p && w.who.size > 1) 0.5 else 0.0)
                for (t in w.tg.distinct()) add(Kind.TAG, t)
                if (w.s.isNotEmpty()) add(Kind.STUDIO, w.s)
            }
            val l = n.values.filter { it.seen >= 3 && it.hits >= 2 }.map { Strong(it.kind, it.id, it.hits, it.seen, ((it.hits + it.plus + 4 * base) / (it.seen + 4) - base).coerceIn(0.0, 1.0)) }
                .filter { it.lift > 0 }.sortedWith(compareByDescending<Strong> { it.lift }.thenByDescending { it.hits }.thenBy { it.id })
            return Kind.entries.flatMap { k -> l.filter { it.kind == k }.take(top) }
        }
    }
}

/** His takes on this TV, shared with the phone. The private fields only while [Fx.on]. */
object Takes {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _all = MutableStateFlow<TakeMap>(emptyMap())
    val all: StateFlow<TakeMap> = _all
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "takes.json"), JsonElement.serializer())
        f.read()?.let { _all.value = TakeRules.merge(TakeRules.read(it), _all.value) }
        saver = DebouncedSaver(scope, 500, "takes.json") { f.write(TakeRules.json(_all.value)) }
    }
    fun flush() { saver?.flush() }

    @Synchronized fun edit(f: (TakeMap, Long) -> TakeMap) {
        val next = f(_all.value, System.currentTimeMillis())
        if (next == _all.value) return
        _all.value = next
        saver?.schedule()
        RemoteBus.touch()
    }
    fun set(keys: List<String>, field: String, v: String) = edit { m, now -> TakeRules.set(m, keys, field, v, now) }

    /** SyncHandler: null in = a phone that doesn't speak it, null out = nothing to tell. */
    @Synchronized fun exchange(theirs: JsonElement?): JsonElement? {
        if (theirs == null) return null
        val t = TakeRules.read(theirs)
        val m = TakeRules.merge(_all.value, if (Fx.on.value) t else TakeRules.open(t))
        if (m != _all.value) { _all.value = m; saver?.schedule() }
        return TakeRules.give(if (Fx.on.value) m else TakeRules.open(m), t).ifEmpty { null }?.let(TakeRules::json)
    }
    internal fun put(m: TakeMap) { _all.value = m }
}
