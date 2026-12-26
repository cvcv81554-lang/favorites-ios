package com.favlib.tv.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/** «لحظة»: one second of a video he marked. Never deleted, only turned off with a newer stamp. */
@Serializable
data class Moment(val on: Boolean = true, val ts: Long = 0, val t: String = "")

/** The moments of one video: what it is (enough to show and play it) and its seconds. */
@Serializable
data class MomentItem(val i: WatchItem, val m: Map<String, Moment> = emptyMap())

/** One moment as the screens show it. */
class MomentAt(val item: WatchItem, val sec: Int, val label: String, val ts: Long)

/** `moments` of tv/SYNC.md v4: keys are item keys or `site:<page>`. Pure (MomentsTest). */
object MomentRules {
    const val ITEMS = 400
    const val PER_ITEM = 60
    /** Two presses at nearly the same place are the same moment. */
    const val NEAR = 3

    /** Larger `ts` wins, a tie keeps the one that is on. */
    fun wins(new: Moment, old: Moment?): Boolean = old == null || new.ts > old.ts || (new.ts == old.ts && new.on && !old.on)
    private fun newest(x: MomentItem) = x.m.values.maxOfOrNull { it.ts } ?: 0
    private fun second(s: String): String? = s.trim().toIntOrNull()?.takeIf { it >= 0 }?.toString()

    fun merge(a: Map<String, MomentItem>, b: Map<String, MomentItem>): Map<String, MomentItem> {
        val out = LinkedHashMap(a)
        for ((k, r) in b) {
            if (k.isBlank()) continue
            val l = out[k]
            val m = LinkedHashMap(l?.m.orEmpty())
            for ((s, v) in r.m) { val sec = second(s) ?: continue; if (wins(v, m[sec])) m[sec] = v }
            // the side that knows more about the video says what it is
            val item = when { l == null -> r.i; l.i.title.isBlank() || (l.i.poster.isBlank() && r.i.poster.isNotBlank()) -> r.i; else -> l.i }
            out[k] = MomentItem(item.copy(key = k), cap(m))
        }
        if (out.size <= ITEMS) return out
        val keep = out.entries.sortedWith(compareByDescending<Map.Entry<String, MomentItem>> { newest(it.value) }.thenBy { it.key }).take(ITEMS).mapTo(HashSet()) { it.key }
        return out.filterKeys { it in keep }
    }
    /** The newest by `ts`; the smaller second first between equal ones, so both sides keep the same. */
    private fun cap(m: Map<String, Moment>): Map<String, Moment> =
        if (m.size <= PER_ITEM) m else m.entries.sortedWith(compareByDescending<Map.Entry<String, Moment>> { it.value.ts }.thenBy { it.key.toInt() }).take(PER_ITEM).associate { it.key to it.value }

    /** What the phone lacks or holds an older copy of. */
    fun give(ours: Map<String, MomentItem>, theirs: Map<String, MomentItem>): Map<String, MomentItem> = ours.mapNotNull { (k, v) ->
        val had = theirs[k]?.m.orEmpty()
        val m = v.m.filter { (s, x) -> had[s].let { it == null || it.ts != x.ts || it.on != x.on } }
        if (m.isEmpty()) null else k to v.copy(m = m)
    }.toMap()

    fun on(x: MomentItem?): List<Int> = x?.m.orEmpty().filter { it.value.on }.keys.mapNotNull { it.toIntOrNull() }.sorted()

    /** Newest first. [adult]: every performer of the video that has a name in the library is a confirmed adult there. */
    fun list(all: Map<String, MomentItem>, adult: (List<String>) -> Boolean): List<MomentAt> = all.values.asSequence().filter { adult(it.i.performerIds) }
        .flatMap { x -> x.m.asSequence().filter { it.value.on }.mapNotNull { (s, v) -> s.toIntOrNull()?.let { MomentAt(x.i, it, v.t, v.ts) } } }
        .sortedByDescending { it.ts }.toList()
}

/** `plays` of tv/SYNC.md v4: when something was really watched. Pure (MomentsTest). */
object PlayRules {
    const val GAP = 6 * 3600_000L
    const val PER_KEY = 50
    const val KEYS = 3_000

    /** Sixty percent really watched, or its end reached after a real look (not a jump to the end). */
    fun counts(watchedSec: Int, durSec: Int, ended: Boolean): Boolean =
        durSec > 0 && (watchedSec >= durSec * 0.6 || (ended && watchedSec >= minOf(120.0, durSec * 0.3)))

    /** Times within six hours of one that is kept are the same play (the earlier one stays). Newest [PER_KEY], in order. */
    fun join(a: List<Long>, b: List<Long>): List<Long> {
        val out = ArrayList<Long>()
        for (t in (a + b).filter { it > 0 }.sorted()) if (out.isEmpty() || t - out.last() >= GAP) out += t
        return out.takeLast(PER_KEY)
    }
    fun merge(a: Map<String, List<Long>>, b: Map<String, List<Long>>): Map<String, List<Long>> {
        val out = LinkedHashMap(a)
        out.keys.removeAll { it.isBlank() }
        for ((k, v) in b) if (k.isNotBlank()) join(out[k].orEmpty(), v).let { if (it.isNotEmpty()) out[k] = it }
        if (out.size <= KEYS) return out
        val keep = out.entries.sortedWith(compareByDescending<Map.Entry<String, List<Long>>> { it.value.last() }.thenBy { it.key }).take(KEYS).mapTo(HashSet()) { it.key }
        return out.filterKeys { it in keep }
    }
    fun give(ours: Map<String, List<Long>>, theirs: Map<String, List<Long>>): Map<String, List<Long>> = ours.filter { (k, v) -> theirs[k] != v }
}

/** His moments and the count of plays on this TV, shared with the phone. */
object Moments {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _all = MutableStateFlow<Map<String, MomentItem>>(emptyMap())
    val all: StateFlow<Map<String, MomentItem>> = _all
    private val _plays = MutableStateFlow<Map<String, List<Long>>>(emptyMap())
    val plays: StateFlow<Map<String, List<Long>>> = _plays
    private var saver: DebouncedSaver? = null
    private var playSaver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "moments.json"), MapSerializer(String.serializer(), MomentItem.serializer()))
        val p = JsonFile(File(dir, "plays.json"), MapSerializer(String.serializer(), ListSerializer(Long.serializer())))
        f.read()?.let { _all.value = MomentRules.merge(it, _all.value) }
        p.read()?.let { _plays.value = PlayRules.merge(it, _plays.value) }
        saver = DebouncedSaver(scope, 500, "moments.json") { f.write(_all.value) }
        playSaver = DebouncedSaver(scope, 700, "plays.json") { p.write(_plays.value) }
    }
    fun flush() { saver?.flush(); playSaver?.flush() }

    /** Is a video with these performers allowed on the screen? Unknown ids are not in the library of confirmed adults. */
    fun adult(who: List<String>): Boolean = who.all { id -> Graph.library.performer(id)?.let { !com.favlib.tv.watch.isMinorBirth(it.birth) } == true }

    fun of(key: String): List<Int> = MomentRules.on(_all.value[key])
    fun near(key: String, sec: Int): Int? = of(key).filter { kotlin.math.abs(it - sec) <= MomentRules.NEAR }.minByOrNull { kotlin.math.abs(it - sec) }

    @Synchronized fun set(item: WatchItem, sec: Int, on: Boolean) {
        if (item.key.isBlank() || sec < 0) return
        val cur = _all.value[item.key]
        val old = cur?.m?.get(sec.toString())
        val mark = Moment(on, maxOf(System.currentTimeMillis(), (old?.ts ?: 0) + 1), old?.t.orEmpty())
        _all.value = MomentRules.merge(_all.value, mapOf(item.key to MomentItem(cur?.i ?: item, mapOf(sec.toString() to mark))))
        saver?.schedule()
        RemoteBus.touch()
    }

    /** The same video is on another page now ([com.favlib.tv.sites.Upgrades]): its moments go with it. */
    @Synchronized fun move(from: String, to: String, poster: String) {
        val x = _all.value[from] ?: return
        val item = x.i.copy(key = to, poster = poster.ifEmpty { x.i.poster })
        val on = x.m.filterValues { it.on }
        if (on.isEmpty()) return
        val now = System.currentTimeMillis()
        val had = _all.value[to]?.m.orEmpty()
        _all.value = MomentRules.merge(_all.value, mapOf(
            to to MomentItem(item, on.mapValues { (s, v) -> v.copy(ts = maxOf(now, (had[s]?.ts ?: 0) + 1)) }),
            from to MomentItem(x.i, on.mapValues { (_, v) -> v.copy(on = false, ts = maxOf(now, v.ts + 1)) })))
        saver?.schedule()
        RemoteBus.touch()
    }

    @Synchronized fun played(key: String, now: Long = System.currentTimeMillis()) {
        if (key.isBlank()) return
        val next = PlayRules.merge(_plays.value, mapOf(key to listOf(now)))
        if (next[key] == _plays.value[key]) return
        _plays.value = next
        playSaver?.schedule()
        RemoteBus.touch()
    }

    // ── sync (SyncHandler): null in = a phone that doesn't speak it, null out = nothing to tell ──

    @Synchronized fun exchange(theirs: Map<String, MomentItem>?): Map<String, MomentItem>? {
        if (theirs == null) return null
        val m = MomentRules.merge(_all.value, theirs)
        if (m != _all.value) { _all.value = m; saver?.schedule() }
        return MomentRules.give(m, theirs).ifEmpty { null }
    }
    @Synchronized fun exchangePlays(theirs: Map<String, List<Long>>?): Map<String, List<Long>>? {
        if (theirs == null) return null
        val m = PlayRules.merge(_plays.value, theirs)
        if (m != _plays.value) { _plays.value = m; playSaver?.schedule() }
        return PlayRules.give(m, theirs).ifEmpty { null }
    }
}
