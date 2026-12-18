package com.favlib.tv.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.builtins.ListSerializer
import java.io.File

/**
 * LibraryRepo backed by library.json (the phone snapshot with pending TV edits applied) and
 * edits.json (TV edits the phone has not acknowledged yet).
 *
 * Thread safety: mutations hold [lock]; readers use the immutable snapshot in the StateFlow.
 */
class LibraryStore(dir: File, scope: CoroutineScope) : LibraryRepo {

    private val lock = Any()
    private val _snapshot = MutableStateFlow(LibrarySnapshot())
    override val snapshot: StateFlow<LibrarySnapshot> = _snapshot.asStateFlow()

    private var pending: List<Edit> = emptyList()

    private val libFile = JsonFile(File(dir, "library.json"), LibrarySnapshot.serializer())
    private val editsFile = JsonFile(File(dir, "edits.json"), ListSerializer(Edit.serializer()))
    private val libSaver = DebouncedSaver(scope, 1500, "library.json") { libFile.write(_snapshot.value) }
    private val editsSaver = DebouncedSaver(scope, 300, "edits.json") { editsFile.write(pendingEdits()) }

    // ---- lookups ----
    // The index is rebuilt for every new snapshot instance: in the background as soon as the snapshot changes
    // (see init), so the main thread normally only reads it. It holds cheap maps only; a performer's works are
    // sorted (newest first) the first time someone asks for them, once per snapshot — sorting every performer's
    // works on the main thread froze «الرئيسية» for 1.6 s on the TV (a card asking for one performer's name).

    private class Index(
        val snap: LibrarySnapshot,
        val performers: Map<String, Performer>,
        val works: Map<String, Work>,
        val byPerformer: Map<String, List<Work>>,
    ) {
        val sorted = java.util.concurrent.ConcurrentHashMap<String, List<Work>>()
    }

    @Volatile private var index: Index? = null

    init {
        scope.launch(Dispatchers.Default) { _snapshot.collect { runCatching { idx() } } }
    }

    private fun idx(): Index {
        val s = _snapshot.value
        val cur = index
        if (cur != null && cur.snap === s) return cur
        val byPerformer = HashMap<String, MutableList<Work>>()
        for (w in s.works) for (pid in w.who) byPerformer.getOrPut(pid) { ArrayList() }.add(w)
        val built = Index(
            snap = s,
            performers = s.performers.associateBy { it.id },
            works = s.works.associateBy { it.key },
            byPerformer = byPerformer,
        )
        index = built
        return built
    }

    override fun performer(id: String): Performer? = idx().performers[id]
    override fun work(key: String): Work? = idx().works[key]
    /** Works featuring the performer, newest first (sorted once per snapshot, the date key computed once per work). */
    override fun worksOf(performerId: String): List<Work> {
        val i = idx()
        i.sorted[performerId]?.let { return it }
        val list = i.byPerformer[performerId] ?: return emptyList()
        val out = list.map { it.date to it }.sortedByDescending { it.first }.map { it.second }
        i.sorted[performerId] = out
        return out
    }

    // ---- TV edits ----

    override fun setWorkSeen(key: String, seen: Boolean) = record(EditLogic.workSeen(key, seen))
    override fun setWorkQueued(key: String, queued: Boolean) = record(EditLogic.workQueued(key, queued))
    override fun rateWork(key: String, stars: Int) = record(EditLogic.workRating(key, stars))
    override fun setFav(performerId: String, fav: Boolean) = record(EditLogic.performerFav(performerId, fav))
    override fun ratePerformer(performerId: String, stars: Double) = record(EditLogic.performerRating(performerId, stars))

    /** Discover: add / dismiss a phone suggestion (the phone does the real work on its next round). */
    fun suggestionAction(id: String, act: String) = record(EditLogic.suggestion(id, act))

    private fun record(e: Edit) {
        synchronized(lock) {
            val before = _snapshot.value
            val after = EditLogic.apply(before, e)
            if (after === before) return   // no change (or unknown record): nothing to tell the phone
            _snapshot.value = after
            pending = EditLogic.coalesce(pending, e)
        }
        editsSaver.schedule()
        libSaver.schedule()
        RemoteBus.touch()   // v2: wakes the phone's /v1/wait so it fetches the edit at once
    }

    // ---- used by the sync layer ----

    val rev: Long get() = _snapshot.value.rev

    fun pendingEdits(): List<Edit> = synchronized(lock) { pending.sortedBy { it.ts } }

    fun pendingCount(): Int = synchronized(lock) { pending.size }

    /** A new full snapshot from the phone: replace, then re-apply still-pending edits on top. */
    private fun verified(s: LibrarySnapshot): LibrarySnapshot {
        val today = java.time.LocalDate.now()
        val people = s.performers.filterNot { com.favlib.tv.watch.isMinorBirth(it.birth, today) }
        val allowed = people.mapTo(HashSet()) { it.id }
        val works = s.works.filter { w -> w.who.isNotEmpty() && w.who.all { it in allowed } }
        return if (people.size == s.performers.size && works.size == s.works.size) s
            else s.copy(performers = people, works = works)
    }

    fun replaceSnapshot(s: LibrarySnapshot) {
        val pruned = synchronized(lock) {
            val kept = EditLogic.dropStale(pending)
            val dropped = kept !== pending
            pending = kept
            _snapshot.value = EditLogic.applyAll(verified(s), pending)
            dropped
        }
        if (pruned) editsSaver.schedule()
        libSaver.schedule()
    }

    /** The phone applied these edits (`appliedEdits`); the current view already reflects them. */
    fun acknowledge(ids: Collection<String>) {
        if (ids.isEmpty()) return
        val set = ids.toHashSet()
        val removed = synchronized(lock) {
            val before = pending.size
            pending = pending.filterNot { it.id in set }
            before != pending.size
        }
        if (removed) editsSaver.schedule()
    }

    /** Reads library.json and edits.json (call once, off the main thread). */
    fun load() {
        val loadedEdits = editsFile.read() ?: emptyList()
        val loadedLib = libFile.read()
        synchronized(lock) {
            // Keep any edit made before loading finished.
            pending = EditLogic.dropStale((loadedEdits + pending).distinctBy { it.id })
            val cur = _snapshot.value
            if (loadedLib != null && cur.rev == 0L && cur.performers.isEmpty() && cur.works.isEmpty()) {
                _snapshot.value = EditLogic.applyAll(verified(loadedLib), pending)
            }
        }
        FavLog.i("library loaded: rev=${rev} pendingEdits=${pendingCount()}")
    }

    /** Writes pending changes now (background thread). */
    fun flush() {
        editsSaver.flush()
        libSaver.flush()
    }
}
