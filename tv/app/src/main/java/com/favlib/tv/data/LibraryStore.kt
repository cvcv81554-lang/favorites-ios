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
    /** The phone's last snapshot without our edits on top (null until one arrives in this process). Guarded by [lock]. */
    private var base: LibrarySnapshot? = null

    private val covers = TvCovers(File(dir, "tv_covers.json"))
    private val libFile = JsonFile(File(dir, "library.json"), LibrarySnapshot.serializer())
    private val editsFile = JsonFile(File(dir, "edits.json"), ListSerializer(Edit.serializer()))
    private val libSaver = DebouncedSaver(scope, 1500, "library.json") { libFile.write(_snapshot.value) }
    private val editsSaver = DebouncedSaver(scope, 300, "edits.json") { editsFile.write(pendingEdits()) }

    // ---- lookups (index rebuilt lazily whenever the snapshot instance changes) ----

    // A name lookup must never traverse or sort the works on the UI thread.
    internal class Index(val snap: LibrarySnapshot) {
        val performers by lazy { snap.performers.associateBy { it.id } }
        val works by lazy { snap.works.associateBy { it.key } }
        private val byPerformer by lazy {
            val groups = HashMap<String, MutableList<Work>>()
            for (w in snap.works) for (pid in w.who) groups.getOrPut(pid) { ArrayList() }.add(w)
            // the date key is built once per work, not twice per comparison (Work.date allocates a string)
            groups.mapValues { (_, list) -> lazy { list.map { it.date to it }.sortedByDescending { it.first }.map { it.second } } }
        }
        fun worksOf(id: String): List<Work> = byPerformer[id]?.value.orEmpty()
        /** The maps, in the background (see init); per-performer sorting stays lazy. */
        fun warm() { performers.size; works.size; byPerformer.size }
    }

    @Synchronized private fun idx(): Index {
        val s = _snapshot.value
        return index?.takeIf { it.snap === s } ?: Index(s).also { index = it }
    }
    private var index: Index? = null

    init {
        // a new snapshot (sync / edit) gets its maps built off the main thread, before a card asks for a name
        scope.launch(Dispatchers.Default) { _snapshot.collect { runCatching { idx().warm() } } }
    }

    override fun performer(id: String): Performer? = idx().performers[id]
    override fun work(key: String): Work? = idx().works[key] ?: com.favlib.tv.sites.SiteWorks.work(key)
    /** Works featuring the performer, newest first. */
    override fun worksOf(performerId: String): List<Work> = idx().worksOf(performerId)

    // ---- TV edits ----

    // a site video he watched isn't the phone's record: its state lives in the site marks
    private fun site(key: String): Work? = if (key.startsWith(com.favlib.tv.sites.SiteWorkRules.PREFIX)) com.favlib.tv.sites.SiteWorks.work(key) else null
    override fun setWorkSeen(key: String, seen: Boolean) {
        site(key)?.let { com.favlib.tv.sites.SiteMarks.setWatched(it.page, seen); return }
        record(EditLogic.workSeen(key, seen))
        if (!seen) com.favlib.tv.sites.SiteMarks.unseen(com.favlib.tv.sites.SiteWorks.linked(key))
    }
    /** «تراجع»: the day it had. */
    fun seenOn(key: String, ts: Long) = record(EditLogic.workSeen(key, true, ts))
    override fun setWorkOld(key: String, wo: String) {
        site(key)?.let { com.favlib.tv.sites.SiteMarks.setOld(it.page, wo); return }
        record(EditLogic.workOld(key, wo))
    }
    override fun setWorkQueued(key: String, queued: Boolean) {
        site(key)?.let { w -> if (w.q != queued) com.favlib.tv.sites.SiteWorks.queue(w); return }
        record(EditLogic.workQueued(key, queued))
    }
    override fun rateWork(key: String, stars: Int) {
        site(key)?.let { com.favlib.tv.sites.SiteMarks.rate(it.page, stars.toDouble()); return }
        record(EditLogic.workRating(key, stars))
    }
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
        val lists = SmartLists.clean(s.smart, allowed, works.mapTo(HashSet()) { it.key })
        val covered = covers.read().let { c -> if (c.isEmpty()) people else people.map { TvCovers.apply(it, c[it.id]) } }
        return s.copy(performers = covered, works = works, smart = lists)
    }

    /** «غلاف على التلفزيون»: this photo leads her photos on this TV. Not an edit: the phone's order stays as it is. */
    fun setCover(performerId: String, ref: String) {
        covers.set(performerId, ref)
        synchronized(lock) {
            fun put(s: LibrarySnapshot) = s.copy(performers = s.performers.map { if (it.id == performerId) TvCovers.apply(it, ref) else it })
            base = base?.let(::put)
            _snapshot.value = put(_snapshot.value)
        }
        libSaver.schedule()
    }

    fun replaceSnapshot(s: LibrarySnapshot) {
        val pruned = synchronized(lock) {
            val kept = EditLogic.dropStale(pending)
            val dropped = kept !== pending
            pending = kept
            val clean = verified(s)
            base = clean
            _snapshot.value = EditLogic.applyAll(clean, pending)
            dropped
        }
        if (pruned) editsSaver.schedule()
        libSaver.schedule()
    }

    /**
     * The phone handled these edits (`appliedEdits`). It sent its library after handling them, so what it holds is the
     * truth: an edit it ignored as older, or changed again since, must not stay on screen until the next snapshot.
     */
    fun acknowledge(ids: Collection<String>) {
        if (ids.isEmpty()) return
        val set = ids.toHashSet()
        val removed = synchronized(lock) {
            val before = pending.size
            pending = pending.filterNot { it.id in set }
            val b = base
            if (before != pending.size && b != null) _snapshot.value = EditLogic.applyAll(b, pending)
            before != pending.size
        }
        if (removed) {
            editsSaver.schedule()
            libSaver.schedule()
        }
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
