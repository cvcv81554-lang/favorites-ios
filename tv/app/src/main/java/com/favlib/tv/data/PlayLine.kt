package com.favlib.tv.data

import kotlinx.serialization.Serializable

/** One place in «التالي». [i] is null once it is taken out. [from]: the session it came with, "" = he put it there himself. */
@Serializable
data class LineEntry(val on: Boolean = true, val ts: Long = 0, val pos: Double = 0.0, val i: WatchItem? = null, val from: String = "")

class LineRow(val item: WatchItem, val from: String, val ts: Long)

/**
 * The rules of «التالي» (`playQueue`) and «موعد الليلة» (`tonight`) of tv/SYNC.md v6: every item has its own stamp, so the phone and the TV can
 * edit at the same time. Same as FavCore `PlayLine.swift`, same tests (PlayLineTest). Pure: every edit gives a new map.
 */
object PlayLine {
    const val MAX_ON = 100
    const val MAX_OFF = 200
    /** «موعد الليلة» is gone after this. */
    const val TONIGHT_MS = 12 * 3_600_000L

    private fun LineEntry.beats(o: LineEntry?): Boolean = o == null || when {
        ts != o.ts -> ts > o.ts
        on != o.on -> on
        else -> on && pos < o.pos
    }
    private val byPlace = compareBy<Map.Entry<String, LineEntry>> { it.value.pos }.thenBy { it.key }

    fun rows(m: Map<String, LineEntry>, since: Long = 0): List<LineRow> = m.entries.filter { it.value.on && it.value.i != null && it.value.ts >= since }
        .sortedWith(byPlace).map { LineRow(it.value.i!!.copy(key = it.key), it.value.from, it.value.ts) }

    /** The first one that is not what plays now and is allowed. */
    fun next(rows: List<WatchItem>, after: String, work: String? = null, ok: (WatchItem) -> Boolean = { true }): WatchItem? {
        val w = (work ?: rows.firstOrNull { it.key == after }?.workKey).orEmpty()
        return rows.firstOrNull { it.key != after && (w.isEmpty() || it.workKey != w) && ok(it) }
    }

    private fun MutableMap<String, LineEntry>.put(key: String, now: Long, on: Boolean, pos: Double? = null, item: WatchItem? = null, from: String = "") {
        val old = this[key]
        this[key] = LineEntry(on, maxOf(now, (old?.ts ?: 0) + 1), pos ?: old?.pos ?: 0.0, if (on) item ?: old?.i else null, if (on) from else "")
    }
    /** The same work from another place (add-on and library): only one. */
    private fun MutableMap<String, LineEntry>.dropTwins(item: WatchItem, now: Long) {
        val w = item.workKey?.ifEmpty { null } ?: return
        for (k in filter { (k, e) -> k != item.key && e.on && e.i?.workKey == w }.keys) put(k, now, on = false)
    }

    /** null = full (or nothing to add). */
    fun add(m: Map<String, LineEntry>, item: WatchItem, first: Boolean, now: Long): Map<String, LineEntry>? {
        if (item.key.isBlank()) return null
        val out = LinkedHashMap(m)
        out.dropTwins(item, now)
        val others = out.filter { it.value.on && it.key != item.key }.values.map { it.pos }
        if (others.size >= MAX_ON) return null
        out.put(item.key, now, on = true, pos = if (first) (others.minOrNull() ?: 1.0) - 1 else (others.maxOrNull() ?: 0.0) + 1, item = item)
        return cap(out)
    }
    fun remove(m: Map<String, LineEntry>, key: String, now: Long): Map<String, LineEntry> =
        if (m[key]?.on != true) m else cap(LinkedHashMap(m).apply { put(key, now, on = false) })

    /** [to]: its new place among the others. */
    fun move(m: Map<String, LineEntry>, key: String, to: Int, now: Long): Map<String, LineEntry> {
        val e = m[key]?.takeIf { it.on } ?: return m
        val rest = rows(m).map { it.item.key }.filter { it != key }
        val at = to.coerceIn(0, rest.size)
        val before = rest.getOrNull(at - 1)?.let { m.getValue(it).pos }
        val after = rest.getOrNull(at)?.let { m.getValue(it).pos }
        val out = LinkedHashMap(m)
        if (before != null && after != null && after - before < 1e-6) {   // no room left between two: number them all again
            (rest.take(at) + key + rest.drop(at)).forEachIndexed { n, k -> out.put(k, now, on = true, pos = n.toDouble(), from = m[k]?.from.orEmpty()) }
            return out
        }
        val pos = when {
            before != null && after != null -> (before + after) / 2
            before != null -> before + 1
            after != null -> after - 1
            else -> return m
        }
        out.put(key, now, on = true, pos = pos, from = e.from)
        return out
    }

    /** A session that starts now: before what he added himself, and instead of the session before it. */
    fun fill(m: Map<String, LineEntry>, items: List<WatchItem>, title: String, now: Long): Map<String, LineEntry> {
        val l = items.filter { it.key.isNotBlank() }.distinctBy { it.key }
        val keys = l.mapTo(HashSet()) { it.key }
        val out = LinkedHashMap(m)
        for ((k, e) in m) if (e.on && e.from.isNotEmpty() && k !in keys) out.put(k, now, on = false)
        val mine = out.filter { it.value.on && it.key !in keys }
        val take = l.take((MAX_ON - mine.size).coerceAtLeast(0))
        val first = (mine.values.minOfOrNull { it.pos } ?: 0.0) - take.size
        take.forEachIndexed { n, x -> out.dropTwins(x, now); out.put(x.key, now, on = true, pos = first + n, item = x, from = title) }
        for (x in l.drop(take.size)) if (out[x.key]?.on == true) out.put(x.key, now, on = false)
        return cap(out)
    }
    fun clear(m: Map<String, LineEntry>, now: Long): Map<String, LineEntry> = cap(LinkedHashMap(m).apply { for ((k, e) in m) if (e.on) put(k, now, on = false) })

    fun merge(ours: Map<String, LineEntry>, theirs: Map<String, LineEntry>): Map<String, LineEntry> {
        val out = LinkedHashMap(ours)
        for ((k, e) in theirs) {
            if (k.isBlank() || k.length > 900 || (e.on && e.i == null) || !e.pos.isFinite()) continue
            if (e.beats(out[k])) out[k] = if (e.on) e else e.copy(i = null, from = "")
        }
        return cap(out)
    }
    /** What the phone lacks or holds another copy of. */
    fun give(ours: Map<String, LineEntry>, theirs: Map<String, LineEntry>): Map<String, LineEntry> =
        ours.filter { (k, v) -> theirs[k].let { it == null || it.ts != v.ts || it.on != v.on || it.pos != v.pos } }

    private fun newest(m: Map<String, LineEntry>, n: Int): Map<String, LineEntry> = if (m.size <= n) m else
        m.entries.sortedWith(compareByDescending<Map.Entry<String, LineEntry>> { it.value.ts }.thenBy { it.key }).take(n).associate { it.key to it.value }
    private fun cap(m: Map<String, LineEntry>): Map<String, LineEntry> = newest(m.filterValues { it.on }, MAX_ON) + newest(m.filterValues { !it.on }, MAX_OFF)
}
