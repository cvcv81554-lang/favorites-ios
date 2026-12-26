package com.favlib.tv.data

import com.favlib.tv.sites.SiteMarks
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/** A list of [PlayLine] kept on this TV and shared with the phone. [life] > 0: an item is gone that long after he chose it. */
open class LineStore(private val file: String, private val life: Long = 0) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _all = MutableStateFlow<Map<String, LineEntry>>(emptyMap())
    /** Changes with every edit; read [items]. */
    val all: StateFlow<Map<String, LineEntry>> = _all
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, file), MapSerializer(String.serializer(), LineEntry.serializer()))
        f.read()?.let { _all.value = PlayLine.merge(it, _all.value) }
        saver = DebouncedSaver(scope, 500, file) { f.write(_all.value) }
    }

    private fun shown(x: WatchItem): Boolean = Moments.adult(x.performerIds) &&
        (sitePage(x)?.let { it !in SiteMarks.state.value.hidden && !com.favlib.tv.sites.Match.isExcluded(x.title) && !com.favlib.tv.sites.SiteGate.minor(x.title) } ?: true)
    fun rows(): List<LineRow> = PlayLine.rows(_all.value, if (life > 0) System.currentTimeMillis() - life else 0).filter { shown(it.item) }
    /** What is shown and played: only videos whose every performer is a confirmed adult of the library. */
    val items: List<WatchItem> get() = rows().map { it.item }
    /** The session the first one came with, "" = none. */
    val title: String get() = rows().firstOrNull()?.from.orEmpty()
    fun contains(key: String): Boolean = _all.value[key]?.on == true

    /** To the end. false = full. */
    fun add(item: WatchItem): Boolean = edit { PlayLine.add(it, item, first = false, now = now()) }
    /** To the front: «شغّله بعده». */
    fun addNext(item: WatchItem): Boolean = edit { PlayLine.add(it, item, first = true, now = now()) }
    fun remove(key: String) { edit { PlayLine.remove(it, key, now()) } }
    fun move(key: String, to: Int) { edit { PlayLine.move(it, key, to, now()) } }
    fun fill(items: List<WatchItem>, title: String) { edit { PlayLine.fill(it, items, title, now()) } }
    fun next(after: String, work: String? = null): WatchItem? = PlayLine.next(items, after, work)
    fun clear() { edit { PlayLine.clear(it, now()) } }

    fun flush() { saver?.flush() }
    private fun now() = System.currentTimeMillis()
    @Synchronized private fun edit(f: (Map<String, LineEntry>) -> Map<String, LineEntry>?): Boolean {
        val m = f(_all.value) ?: return false
        if (m == _all.value) return true
        _all.value = m
        saver?.schedule()
        RemoteBus.touch()
        return true
    }

    /** One sync round: null in = a phone that doesn't speak it, null out = nothing to tell. */
    @Synchronized fun exchange(theirs: Map<String, LineEntry>?): Map<String, LineEntry>? {
        if (theirs == null) return null
        val m = PlayLine.merge(_all.value, theirs)
        if (m != _all.value) { _all.value = m; saver?.schedule() }
        return PlayLine.give(m, theirs).ifEmpty { null }
    }

    companion object {
        /** The page of a site video, null for everything else. */
        fun sitePage(x: WatchItem): String? = if (x.key.startsWith("site:")) x.key.removePrefix("site:") else null
        /** A library work, looked for when its turn comes. */
        fun of(w: Work): WatchItem = WatchItem(if (w.fromSite) "site:" + w.page else "work:" + w.key, w.t, w.date, w.p, w.who, workKey = if (w.fromSite) null else w.key, studio = w.s)
    }
}

/** «التالي»: what he chose to play after this one. In every player: this list, then the running series or session, then the automatic pick. */
object PlayQueue : LineStore("play_queue.json")

/** «موعد الليلة»: chosen on the phone (or here) for tonight; gone after twelve hours or once played. */
object Tonight : LineStore("tonight.json", PlayLine.TONIGHT_MS)
