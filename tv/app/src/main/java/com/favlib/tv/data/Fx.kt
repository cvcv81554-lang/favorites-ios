package com.favlib.tv.data

import com.favlib.tv.sites.SiteWorkRules
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File
import kotlin.math.abs

/** Work key → when → stamp: > 0 it is there, < 0 it was taken away. */
typealias FxMap = Map<String, Map<String, Long>>

/** A work with its times, oldest first. */
class FxRow(val w: Work, val times: List<Long>, /** «كم يثيرك» (Takes.kt), 0 = he didn't say. */ val heat: Double = 0.0) { val last: Long get() = times.lastOrNull() ?: 0 }

/**
 * `fx` of tv/SYNC.md v5: a private mark he puts on a work beside the stars, more than once, each with its time. Pure; the phone's
 * FavCore/Fx.swift has the same rules and the same tests: change both.
 */
object FxRules {
    /** "When" is a time in ms; or this (nobody knows when); or a year (1950…2200). */
    const val UNDATED = 1L
    /** Two presses at one time, or the same watch marked on both devices, are one. */
    const val GAP = 10 * 60_000L
    const val EACH = 100
    const val KEYS = 5_000

    fun dated(t: Long) = t > 9_999
    private fun wins(new: Long, old: Long?) = old == null || abs(new) > abs(old) || (abs(new) == abs(old) && new > old)
    private fun whenOf(s: String): Long? = s.toLongOrNull()?.takeIf { it > 0 }

    fun merge(a: FxMap, b: FxMap): FxMap {
        val out = LinkedHashMap(a)
        for ((k, r) in b) {
            if (k.isBlank() || k.length > 900) continue
            val m = LinkedHashMap(out[k].orEmpty())
            for ((t, s) in r) { val w = whenOf(t) ?: continue; if (s != 0L && s != Long.MIN_VALUE && wins(s, m[w.toString()])) m[w.toString()] = s }
            if (m.isNotEmpty()) out[k] = if (m.size <= EACH) m else m.entries.sortedWith(compareByDescending<Map.Entry<String, Long>> { abs(it.value) }.thenBy { it.key.toLong() }).take(EACH).associate { it.key to it.value }
        }
        if (out.size <= KEYS) return out
        val keep = out.entries.sortedWith(compareByDescending<Map.Entry<String, Map<String, Long>>> { e -> e.value.values.maxOf { abs(it) } }.thenBy { it.key }).take(KEYS).mapTo(HashSet()) { it.key }
        return out.filterKeys { it in keep }
    }
    /** What the phone lacks or holds another copy of. */
    fun give(ours: FxMap, theirs: FxMap): FxMap = ours.mapNotNull { (k, v) ->
        val had = theirs[k].orEmpty()
        v.filter { (t, s) -> had[t] != s }.ifEmpty { null }?.let { k to it }
    }.toMap()

    fun used(m: FxMap) = m.values.any { l -> l.values.any { it > 0 } }

    /** Every time once, oldest first (those without a time before all). */
    fun times(m: FxMap, keys: Collection<String>): List<Long> {
        val all = HashMap<Long, Long>()
        for (k in keys.toSet()) for ((t, s) in m[k].orEmpty()) { val w = whenOf(t) ?: continue; if (wins(s, all[w])) all[w] = s }
        val out = ArrayList<Long>()
        for (t in all.filterValues { it > 0 }.keys.sorted()) { val l = out.lastOrNull(); if (l == null || !dated(t) || !dated(l) || t - l >= GAP) out += t }
        return out
    }
    private fun put(m: FxMap, k: String, t: Long, on: Boolean, now: Long): FxMap {
        val s = maxOf(now, abs(m[k]?.get(t.toString()) ?: 0) + 1)
        return merge(m, mapOf(k to mapOf(t.toString() to if (on) s else -s)))
    }
    private fun near(a: Long, b: Long) = a == b || (dated(a) && dated(b) && abs(a - b) < GAP)

    /** The same map = counted a moment ago. */
    fun add(m: FxMap, key: String, t: Long, also: List<String>, now: Long): FxMap {
        if (key.isBlank() || t <= 0 || times(m, also + key).any { near(it, t) }) return m
        var out = put(m, key, t, true, now)
        for (k in also) if (k != key && m[k]?.containsKey(t.toString()) == true) out = put(out, k, t, true, now)
        return out
    }
    /** Off every key of the work, with those counted as one with it. */
    fun remove(m: FxMap, keys: List<String>, t: Long, now: Long): FxMap {
        var out = m
        for (k in keys.toSet()) for ((w, s) in m[k].orEmpty()) { val x = whenOf(w) ?: continue; if (s > 0 && near(x, t)) out = put(out, k, x, false, now) }
        return out
    }
    /** He said when he watched it after marking it: the same one, another time. */
    fun move(m: FxMap, keys: List<String>, from: Long, to: Long, now: Long): FxMap {
        val key = keys.firstOrNull { (m[it]?.get(from.toString()) ?: 0) > 0 } ?: return m
        return if (from == to) m else add(remove(m, keys, from, now), key, to, keys, now)
    }
    /** The time of a new mark: now, but the first one of a work seen long ago has its year or none (never this month). */
    fun whenFor(wo: String, had: List<Long>, now: Long): Long {
        val c = OldWatch.clean(wo)
        if (c.isEmpty() || had.any { !dated(it) }) return now
        return if (c == OldWatch.LONG) UNDATED else c.toLong()
    }

    /** Every key a work's marks may be under (the phone also writes it as an add-on item). */
    fun keys(w: Work, linked: List<String> = emptyList()): List<String> =
        if (w.fromSite) w.pages.ifEmpty { listOf(w.page) }.map { SiteWorkRules.PREFIX + it } else listOf(w.key, "w:" + w.key) + linked.map { SiteWorkRules.PREFIX + it }

    /** A mark belongs to one work, a work is one row, however many performers it has. */
    fun rows(works: List<Work>, m: FxMap, linked: (String) -> List<String>): List<FxRow> =
        if (m.isEmpty()) emptyList() else works.mapNotNull { w -> times(m, keys(w, if (w.fromSite) emptyList() else linked(w.key))).ifEmpty { null }?.let { FxRow(w, it) } }

    enum class Sort(val title: String) { MOST("الأكثر"), NEWEST("الأحدث"), BEST("الأقوى"), HEAT("كم يثيرك") }
    fun sorted(l: List<FxRow>, s: Sort): List<FxRow> {
        val most = compareByDescending<FxRow> { it.times.size }
        val newest = compareByDescending<FxRow> { it.last }
        return l.sortedWith(when (s) {
            Sort.MOST -> most.then(newest)
            Sort.NEWEST -> newest.then(most)
            Sort.BEST -> compareByDescending<FxRow> { it.w.rated }.then(most).then(newest)
            Sort.HEAT -> compareByDescending<FxRow> { it.heat }.then(most).then(newest)
        }.thenBy { it.w.key })
    }

    class Stats(val total: Int, val works: Int, val month: Int, /** Of all he has seen, 0…1. */ val share: Double, val performers: List<Pair<String, Int>>, val tags: List<Pair<String, Int>>, val studios: List<Pair<String, Int>>)
    /** Those without a time are in the totals, never in a month. */
    fun stats(rows: List<FxRow>, seen: Int, now: Long, tz: java.util.TimeZone = java.util.TimeZone.getDefault(), top: Int = 8): Stats {
        val her = HashMap<String, Int>(); val tag = HashMap<String, Int>(); val studio = HashMap<String, Int>()
        val month = EditLogic.day(now, tz).take(7)
        for (r in rows) {
            val n = r.times.size
            for (p in r.w.who.distinct()) her.merge(p, n, Int::plus)
            for (t in r.w.tg.distinct()) tag.merge(t, n, Int::plus)
            if (r.w.s.isNotBlank()) studio.merge(r.w.s, n, Int::plus)
        }
        fun best(m: Map<String, Int>) = m.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).take(top).map { it.key to it.value }
        val all = seen + rows.count { !it.w.seen }
        return Stats(rows.sumOf { it.times.size }, rows.size, rows.sumOf { r -> r.times.count { dated(it) && EditLogic.day(it, tz).startsWith(month) } },
            if (all > 0) minOf(1.0, rows.size.toDouble() / all) else 0.0, best(her), best(tag), best(studio))
    }
    fun count(n: Int): String = when (n) { 1 -> "مرة"; 2 -> "مرتين"; in 3..10 -> "$n مرات"; else -> "$n مرة" }
}

/** Where a player was when he pressed: its second, the minutes really played in this sitting, and the key of what was playing. */
class PlaySpot(val sec: Int, val minutes: Int, val key: String)

/** The marks on this TV. Nothing of it is shown, asked or synced while [on] is off (الخصوصية والقفل). */
object Fx {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _all = MutableStateFlow<FxMap>(emptyMap())
    val all: StateFlow<FxMap> = _all
    private val _on = MutableStateFlow(false)
    val on: StateFlow<Boolean> = _on
    private var saver: DebouncedSaver? = null
    private var flag: File? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "fx.json"), MapSerializer(String.serializer(), MapSerializer(String.serializer(), Long.serializer())))
        f.read()?.let { _all.value = FxRules.merge(it, _all.value) }
        saver = DebouncedSaver(scope, 500, "fx.json") { f.write(_all.value) }
        flag = File(dir, "fx_on").also { _on.value = it.exists() }
    }
    fun flush() { saver?.flush() }
    fun turn(v: Boolean) {
        _on.value = v
        runCatching { flag?.let { if (v) it.writeText("1") else it.delete() } }
        RemoteBus.touch()
    }

    @Synchronized private fun edit(f: (FxMap) -> FxMap): Boolean {
        val next = f(_all.value)
        if (next == _all.value) return false
        _all.value = next
        saver?.schedule()
        RemoteBus.touch()
        return true
    }
    fun times(keys: List<String>): List<Long> = FxRules.times(_all.value, keys)
    /** The time it was written with, null = counted a moment ago. */
    fun add(keys: List<String>, wo: String, spot: PlaySpot? = null): Long? {
        val now = System.currentTimeMillis()
        val t = FxRules.whenFor(wo, times(keys), now)
        if (keys.isEmpty() || !edit { FxRules.add(it, keys.first(), t, keys, now) }) return null
        if (spot != null && spot.sec > 0) Takes.edit { m, n ->
            val at = TakeRules.set(m, keys, TakeRules.spot(t), "${spot.sec}|${spot.key}", n)
            if (spot.minutes > 0) TakeRules.set(at, keys, TakeRules.minutes(t), spot.minutes.toString(), n) else at
        }
        return t
    }
    fun remove(keys: List<String>, t: Long) {
        edit { FxRules.remove(it, keys, t, System.currentTimeMillis()) }
        Takes.edit { m, now -> TakeRules.set(TakeRules.set(m, keys, TakeRules.spot(t), "", now), keys, TakeRules.minutes(t), "", now) }
    }
    fun move(keys: List<String>, from: Long, to: Long) {
        edit { FxRules.move(it, keys, from, to, System.currentTimeMillis()) }
        Takes.edit { m, now -> TakeRules.move(m, keys, from, to, now) }
    }

    /** SyncHandler: null in = a phone that doesn't speak it, null out = nothing to tell. */
    @Synchronized fun exchange(theirs: FxMap?): FxMap? {
        if (theirs == null || !_on.value) return null
        val m = FxRules.merge(_all.value, theirs)
        if (m != _all.value) { _all.value = m; saver?.schedule() }
        return FxRules.give(m, theirs).ifEmpty { null }
    }
    internal fun put(m: FxMap, on: Boolean) { _all.value = m; _on.value = on }
}
