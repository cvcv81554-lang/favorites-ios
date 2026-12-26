package com.favlib.tv.clips

import android.content.Context
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipRepo
import com.favlib.tv.data.Graph
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * Process-wide clips state: one shuffle seed per app session (Home row and player agree on the order),
 * clips that failed to play (hidden until the app restarts), where the viewer was (Back from a work or
 * performer page lands on the same clip), and a clip handed over by the shell (phone «شغّل على التلفزيون»).
 */
object ClipSession {
    val seed: Long = System.currentTimeMillis()

    private val failedIds = HashSet<String>()
    val failed: Set<String> get() = synchronized(failedIds) { HashSet(failedIds) }
    fun fail(id: String) { synchronized(failedIds) { failedIds.add(id) } }
    fun clearFailed() { synchronized(failedIds) { failedIds.clear() } }

    /** «جرّب مرة ثانية»: also forgets the clips remembered as dead. */
    fun clearFailed(prefs: ClipPrefs) {
        clearFailed()
        prefs.clearDead()
    }

    /** A clip whose host answered 403 / 404 / 410: hidden now and for [ClipPrefs.DEAD_MS] after a restart. */
    fun markDead(prefs: ClipPrefs, id: String) {
        fail(id)
        prefs.markDead(id, System.currentTimeMillis())
    }

    @Volatile private var deadLoaded = false

    /** Loads the remembered dead clips once per process (Home row and player then skip them). */
    fun loadDead(prefs: ClipPrefs) {
        if (deadLoaded) return
        deadLoaded = true
        for (id in prefs.deadIds(System.currentTimeMillis())) fail(id)
    }

    /** Where the viewer left the clips screen. */
    data class Resume(val tab: Int, val ids: List<String>, val index: Int, val posMs: Long, val at: Long, /** The feed itself while the app lives: looks and moments can't be built again. */ val clips: List<Clip> = emptyList())
    @Volatile var resume: Resume? = null

    /** Clips picked elsewhere that a clips screen plays by themselves: a shelf from one clip on, the week's digest, a session ([focus]). */
    class Strip(val clips: List<Clip>, val title: String = "", val startMs: Long = 0L, val focus: ClipFocus? = null, val handsFree: Boolean = false) { val id = ids.incrementAndGet() }
    private val ids = java.util.concurrent.atomic.AtomicInteger()
    /** The last few: a session can be opened from a strip. */
    private val strips = LinkedHashMap<Int, Strip>()
    /** What a strip played as it was, and where he left it (Back from a page opened over it). */
    class StripAt(val clips: List<Clip>, val index: Int, val posMs: Long)
    private val places = HashMap<Int, StripAt>()
    fun putStrip(l: Strip) = synchronized(strips) {
        strips[l.id] = l
        while (strips.size > 5) strips.keys.first().let { strips.remove(it); places.remove(it) }
    }
    fun strip(id: Int): Strip? = synchronized(strips) { strips[id] }
    fun stripAt(id: Int): StripAt? = synchronized(strips) { places[id] }
    fun leaveStrip(id: Int, at: StripAt) = synchronized(strips) { if (id in strips) places[id] = at }

    /** A clip to insert at the top of the feed on the next open (taken once). */
    @Volatile private var extra: Clip? = null
    fun putExtra(c: Clip) { extra = c }
    fun takeExtra(id: String?): Clip? {
        val e = extra ?: return null
        if (id != null && e.id != id) return null
        extra = null
        return e
    }

    /** `playClip` (tv/SYNC.md v6): what plays after [first] and from where in it (ms). Taken once by the clips screen. */
    class Line(val first: Clip, val rest: List<Clip>, val posMs: Long)
    @Volatile private var line: Line? = null
    fun putLine(first: Clip, rest: List<Clip>, startAt: Double) {
        line = Line(first, rest.filter { it.id.isNotEmpty() && it.id != first.id && ClipFeed.isHttps(it.url) }.distinctBy { it.id }.take(30), if (startAt > 0) (startAt * 1000).toLong() else 0L)
    }
    fun takeLine(id: String?): Line? = line?.takeIf { id == null || it.first.id == id }?.also { line = null }

    /** A clip request for an already open clips screen (it jumps to it at once). */
    val jump = MutableStateFlow<Clip?>(null)
}

/** «تشغيل متواصل» and mute, remembered on the TV. */
class ClipPrefs(context: Context) {
    private val sp = context.applicationContext.getSharedPreferences("clips_prefs", Context.MODE_PRIVATE)
    var autoplay: Boolean
        get() = sp.getBoolean("autoplay", true)
        set(v) { sp.edit().putBoolean("autoplay", v).apply() }
    var muted: Boolean
        get() = sp.getBoolean("muted", false)
        set(v) { sp.edit().putBoolean("muted", v).apply() }

    /** The digest he was told about last (its week). */
    var week: String
        get() = sp.getString("week", "").orEmpty()
        set(v) { sp.edit().putString("week", v).apply() }
    /** «ثلاثة جنب بعض». */
    var wall: Boolean
        get() = sp.getBoolean("wall", true)
        set(v) { sp.edit().putBoolean("wall", v).apply() }

    // ---------- dead clips: "<ms>|<id>" entries, newest kept ----------

    fun deadIds(now: Long): Set<String> = liveDead(rawDead(), now)

    fun markDead(id: String, now: Long) {
        if (id.isEmpty()) return
        sp.edit().putStringSet("dead", addDead(rawDead(), id, now)).apply()
    }

    private fun rawDead(): Set<String> = runCatching { sp.getStringSet("dead", emptySet()) }.getOrNull().orEmpty()

    fun clearDead() { sp.edit().remove("dead").apply() }

    // ---------- «من لحظاتك»: when each was shown last ----------

    /** Moment id → seconds. */
    fun moments(): Map<String, Double> = runCatching { sp.getStringSet("moments", emptySet()) }.getOrNull().orEmpty()
        .mapNotNull { e -> e.substringBefore('|').toDoubleOrNull()?.let { e.substringAfter('|', "") to it } }.toMap()
    fun momentShown(id: String, nowMs: Long) {
        val keep = (moments() + (id to nowMs / 1000.0)).entries.sortedByDescending { it.value }.take(400)
        sp.edit().putStringSet("moments", keep.mapTo(HashSet()) { "${it.value.toLong()}|${it.key}" }).apply()
    }

    // ---------- where the viewer left (survives the TV killing the app) ----------

    fun saveResume(r: ClipSession.Resume) {
        if (r.ids.isEmpty()) return
        // a window around the current clip keeps the file small
        val from = (r.index - 100).coerceIn(0, r.ids.size - 1)
        val ids = r.ids.subList(from, minOf(r.ids.size, from + MAX_RESUME_IDS))
        sp.edit()
            .putInt("resume_tab", r.tab)
            .putString("resume_ids", ids.joinToString("\n"))
            .putInt("resume_index", r.index - from)
            .putLong("resume_pos", r.posMs)
            .putLong("resume_at", r.at)
            .apply()
    }

    fun loadResume(): ClipSession.Resume? {
        val at = sp.getLong("resume_at", 0L)
        if (at <= 0L) return null
        val ids = sp.getString("resume_ids", "").orEmpty().split('\n').filter { it.isNotEmpty() }
        if (ids.isEmpty()) return null
        val i = sp.getInt("resume_index", 0)
        if (i !in ids.indices) return null
        return ClipSession.Resume(sp.getInt("resume_tab", 0), ids, i, sp.getLong("resume_pos", 0L).coerceAtLeast(0L), at)
    }

    companion object {
        const val DEAD_MS = 3L * 24 * 60 * 60 * 1000
        const val MAX_DEAD = 300
        const val MAX_RESUME_IDS = 300

        /** Ids of the "<ms>|<id>" entries still inside [DEAD_MS]. */
        fun liveDead(raw: Set<String>, now: Long): Set<String> {
            val out = HashSet<String>()
            for (e in raw) {
                val ms = e.substringBefore('|').toLongOrNull() ?: continue
                val id = e.substringAfter('|', "")
                if (id.isNotEmpty() && now - ms in 0..DEAD_MS) out.add(id)
            }
            return out
        }

        /** [raw] with [id] stamped [now]: expired entries dropped, the newest [MAX_DEAD] kept. */
        fun addDead(raw: Set<String>, id: String, now: Long): Set<String> {
            val kept = raw.filter { e ->
                val ms = e.substringBefore('|').toLongOrNull() ?: return@filter false
                now - ms in 0..DEAD_MS && e.substringAfter('|', "") != id
            }.sortedByDescending { it.substringBefore('|').toLongOrNull() ?: 0L }.take(MAX_DEAD - 1)
            return HashSet(kept + "$now|$id")
        }
    }
}

/** The clips repo; falls back to a local store when DataModule has not registered one (never crashes the UI). */
object Clips {
    @Volatile private var fallback: ClipRepo? = null

    fun repo(context: Context): ClipRepo {
        runCatching { ClipSession.loadDead(ClipPrefs(context)) }
        val r = runCatching { Graph.clips }.getOrNull()
        if (r != null) return r
        synchronized(this) {
            val f = fallback ?: ClipStore(context.applicationContext).also { fallback = it }
            runCatching { Graph.clips = f }
            return f
        }
    }
}
