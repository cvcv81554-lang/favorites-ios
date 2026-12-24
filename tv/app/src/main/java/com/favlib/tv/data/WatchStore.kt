package com.favlib.tv.data

import com.favlib.tv.sync.Merge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/**
 * «حد سجل المشاهدة» (TV only, never synced): how many history entries the TV keeps, newest by `updated`.
 * 0 = no limit. The phone keeps its own 250; the wire format does not change (tv/SYNC.md «history»).
 */
object HistoryCap {
    const val DEFAULT = 250
    const val UNLIMITED = 0
    val OPTIONS: List<Int> = listOf(250, 500, 1000, 2000, UNLIMITED)

    /** A stored value → a known option (anything unknown or broken = the default). */
    fun parse(v: Int?): Int = if (v != null && v in OPTIONS) v else DEFAULT

    /** The entry limit for [Merge.capHistory]. */
    fun limit(v: Int): Int = if (v == UNLIMITED) Int.MAX_VALUE else parse(v)

    fun label(v: Int): String = if (v == UNLIMITED) "بدون حد" else v.toString()
}

@Serializable
data class HistoryCapSetting(val max: Int = HistoryCap.DEFAULT)

/** When prefs / add-ons last changed (ms), for the v2 two-way merge (tv/SYNC.md «v2»). 0 = never on this TV. */
@Serializable
data class WatchStamps(val prefs: Long = 0, val addons: Long = 0)

/**
 * WatchStateRepo backed by history.json, queue.json, fixes.json, addons.json, prefs.json;
 * rdKey lives in [SecretStore]. Mutations hold [lock]; StateFlows are always readable.
 */
class WatchStore(
    dir: File,
    scope: CoroutineScope,
    private val secrets: SecretStore,
) : WatchStateRepo {

    private val lock = Any()

    private val _addons = MutableStateFlow<List<AddonEntry>>(emptyList())
    private val _rdKey = MutableStateFlow("")
    private val _prefs = MutableStateFlow(WatchPrefs())
    private val _history = MutableStateFlow<Map<String, WatchProgress>>(emptyMap())
    private val _queue = MutableStateFlow(WatchQueue())
    private val _fixes = MutableStateFlow<Map<String, WatchFix>>(emptyMap())

    override val addons: StateFlow<List<AddonEntry>> = _addons.asStateFlow()
    override val rdKey: StateFlow<String> = _rdKey.asStateFlow()
    override val prefs: StateFlow<WatchPrefs> = _prefs.asStateFlow()
    override val history: StateFlow<Map<String, WatchProgress>> = _history.asStateFlow()
    override val queue: StateFlow<WatchQueue> = _queue.asStateFlow()
    /** By meta id. A fix with no add/exclude/work and hidden=false is a cleared fix (kept as a tombstone for sync). */
    override val fixes: StateFlow<Map<String, WatchFix>> = _fixes.asStateFlow()

    private val historyFile = JsonFile(File(dir, "history.json"), ListSerializer(WatchProgress.serializer()))
    private val queueFile = JsonFile(File(dir, "queue.json"), WatchQueue.serializer())
    private val fixesFile = JsonFile(File(dir, "fixes.json"), MapSerializer(String.serializer(), WatchFix.serializer()))
    private val addonsFile = JsonFile(File(dir, "addons.json"), ListSerializer(AddonEntry.serializer()))
    private val prefsFile = JsonFile(File(dir, "prefs.json"), WatchPrefs.serializer())
    private val stampsFile = JsonFile(File(dir, "watch_stamps.json"), WatchStamps.serializer())
    /** New, TV-local file (absent = 250, as before). */
    private val capFile = JsonFile(File(dir, "history_cap.json"), HistoryCapSetting.serializer())

    private val _historyCap = MutableStateFlow(HistoryCap.DEFAULT)
    /** «حد سجل المشاهدة»: see [HistoryCap]. */
    val historyCap: StateFlow<Int> = _historyCap.asStateFlow()
    private fun cap(h: Map<String, WatchProgress>) = Merge.capHistory(h, HistoryCap.limit(_historyCap.value))

    /** Guarded by [lock]. */
    private var stamps = WatchStamps()

    private val historySaver = DebouncedSaver(scope, 1000, "history.json") { historyFile.write(_history.value.values.toList()) }
    private val queueSaver = DebouncedSaver(scope, 300, "queue.json") { queueFile.write(_queue.value) }
    private val fixesSaver = DebouncedSaver(scope, 300, "fixes.json") { fixesFile.write(_fixes.value) }
    private val addonsSaver = DebouncedSaver(scope, 300, "addons.json") { addonsFile.write(_addons.value) }
    private val prefsSaver = DebouncedSaver(scope, 300, "prefs.json") { prefsFile.write(_prefs.value) }
    private val stampsSaver = DebouncedSaver(scope, 300, "watch_stamps.json") { stampsFile.write(synchronized(lock) { stamps }) }
    private val capSaver = DebouncedSaver(scope, 300, "history_cap.json") { capFile.write(HistoryCapSetting(_historyCap.value)) }

    /** Sets the TV's history limit; a lower one trims the oldest entries now. */
    fun setHistoryCap(v: Int) {
        val c = HistoryCap.parse(v)
        synchronized(lock) {
            if (c == _historyCap.value) return
            _historyCap.value = c
            val h = cap(_history.value)
            if (h.size != _history.value.size) _history.value = h
        }
        capSaver.schedule()
        historySaver.schedule()
    }

    // Live sync: progress saves wake the phone at most every 20 s per item while playing; the trailing
    // touch reports the last save of a burst (e.g. the one written when the player closes).
    private val progressThrottle = TouchThrottle(20_000L)
    private val trailingTouch = DebouncedSaver(scope, 20_000, "touch") { RemoteBus.touch() }

    private fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

    // ---- WatchStateRepo ----

    override fun saveProgress(p: WatchProgress) {
        if (p.item.key.isEmpty()) return
        synchronized(lock) {
            // capped here too (like the merge): a TV that never syncs must not grow history.json without end
            val at = Merge.stampAfter(nowSeconds(), _history.value[p.item.key]?.updated)
            _history.value = cap(_history.value + (p.item.key to p.copy(updated = at)))
        }
        historySaver.schedule()
        val key = p.item.key
        if (!TouchThrottle.isWhilePlaying(RemoteBus.nowPlaying.value, key)) {
            progressThrottle.reset(key)
            RemoteBus.touch()
        } else if (progressThrottle.shouldTouch(key, System.currentTimeMillis())) {
            RemoteBus.touch()
        } else {
            trailingTouch.schedule()
        }
    }

    override fun markDone(item: WatchItem, done: Boolean) {
        if (item.key.isEmpty()) return
        synchronized(lock) {
            val old = _history.value[item.key]
            val at = Merge.stampAfter(nowSeconds(), old?.updated)
            val next = old?.copy(item = item, done = done, updated = at) ?: WatchProgress(item = item, done = done, updated = at)
            _history.value = cap(_history.value + (item.key to next))
        }
        historySaver.schedule()
        progressThrottle.reset(item.key)
        RemoteBus.touch()
    }

    // Not deleted: history merges as a union, so a deletion would come back from the phone.
    // Reset to position 0 with a fresh timestamp instead — it leaves «أكمل المشاهدة» on both devices.
    override fun moveProgress(from: String, to: WatchProgress) {
        if (to.item.key.isEmpty()) return
        synchronized(lock) {
            // he may have started the other copy himself: the newer place stays
            val had = _history.value[to.item.key]
            if (had == null || had.updated < to.updated) _history.value = cap(_history.value + (to.item.key to to))
        }
        historySaver.schedule()
        removeProgress(from)
    }

    override fun removeProgress(key: String) {
        synchronized(lock) {
            val cur = _history.value[key] ?: return
            _history.value = _history.value + (key to cur.copy(pos = 0.0, updated = Merge.stampAfter(nowSeconds(), cur.updated)))
        }
        historySaver.schedule()
        progressThrottle.reset(key)
        RemoteBus.touch()
    }

    override fun toggleQueue(item: WatchItem) {
        synchronized(lock) {
            val q = _queue.value
            val items = if (q.items.any { it.key == item.key }) {
                q.items.filterNot { it.key == item.key }
            } else {
                q.items + item
            }
            _queue.value = WatchQueue(updated = nextStamp(q.updated), items = items)
        }
        queueSaver.schedule()
        RemoteBus.touch()
    }

    /** null clears the fix (stored as an empty fix with a new `updated` so the clear wins the merge). */
    override fun setFix(metaId: String, fix: WatchFix?) {
        if (metaId.isEmpty()) return
        synchronized(lock) {
            val now = nextStamp(_fixes.value[metaId]?.updated ?: 0)
            val f = fix?.copy(updated = now) ?: WatchFix(updated = now)
            _fixes.value = _fixes.value + (metaId to f)
        }
        fixesSaver.schedule()
        RemoteBus.touch()
    }

    // ---- TV-side prefs / add-on edits (v2: they now sync back to the phone) ----
    // The UI reaches these through `Graph.watch.setWatchPrefs(…)` / `Graph.watch.setAddons(…)` (WatchEdits.kt).

    fun updatePrefs(p: WatchPrefs) {
        synchronized(lock) {
            if (p == _prefs.value) return
            _prefs.value = p
            stamps = stamps.copy(prefs = nextStamp(stamps.prefs))
        }
        prefsSaver.schedule()
        stampsSaver.schedule()
        RemoteBus.touch()
    }

    fun updateAddons(list: List<AddonEntry>) {
        val clean = list.filter { it.url.isNotBlank() }.distinctBy { it.url }
        synchronized(lock) {
            if (clean == _addons.value) return
            _addons.value = clean
            stamps = stamps.copy(addons = nextStamp(stamps.addons))
        }
        addonsSaver.schedule()
        stampsSaver.schedule()
        RemoteBus.touch()
    }

    /** Now (ms), but always after [old] so a quick second edit still wins the merge. */
    private fun nextStamp(old: Long): Long = maxOf(System.currentTimeMillis(), old + 1)

    // ---- used by the sync layer ----

    /** Result of merging the phone's state into ours (already stored). */
    class Merged(
        val history: List<WatchProgress>,
        val queue: WatchQueue,
        val fixes: Map<String, WatchFix>,
        /** v2: our prefs / add-ons when our stamp is newer than the phone's (else null), with our stamps. */
        val prefs: WatchPrefs? = null,
        val prefsUpdated: Long = 0,
        val addons: List<AddonEntry>? = null,
        val addonsUpdated: Long = 0,
    )

    /**
     * Applies a phone `/v1/state` request (null = not sent, keep): rdKey from the phone; prefs and add-ons
     * by the larger stamp (a v1 phone, stamp 0, always wins); history/queue/fixes are merged.
     * Changes that came from the phone do not touch [RemoteBus] (the phone already has them).
     * Runs on a server thread.
     */
    fun mergeFromPhone(
        addons: List<AddonEntry>?,
        rdKey: String?,
        prefs: WatchPrefs?,
        history: List<WatchProgress>,
        queue: WatchQueue?,
        fixes: Map<String, WatchFix>,
        prefsUpdated: Long = 0,
        addonsUpdated: Long = 0,
    ): Merged {
        var rdChanged = false
        val merged = synchronized(lock) {
            if (addons != null && Merge.phoneWins(addonsUpdated, stamps.addons)) {
                if (addons != _addons.value) {
                    _addons.value = addons
                    addonsSaver.schedule()
                }
                if (addonsUpdated > 0 && addonsUpdated != stamps.addons) {
                    stamps = stamps.copy(addons = addonsUpdated)
                    stampsSaver.schedule()
                }
            }
            if (prefs != null && Merge.phoneWins(prefsUpdated, stamps.prefs)) {
                if (prefs != _prefs.value) {
                    _prefs.value = prefs
                    prefsSaver.schedule()
                }
                if (prefsUpdated > 0 && prefsUpdated != stamps.prefs) {
                    stamps = stamps.copy(prefs = prefsUpdated)
                    stampsSaver.schedule()
                }
            }
            if (rdKey != null && rdKey != _rdKey.value) {
                _rdKey.value = rdKey
                rdChanged = true
            }
            // Capped like the phone (newest 250) unless the owner chose a bigger TV limit («حد سجل المشاهدة»); the
            // phone trims what it gets back to its own 250, so nothing ping-pongs and the wire format is unchanged.
            val h = cap(Merge.history(_history.value, history))
            if (h != _history.value) {
                _history.value = h
                historySaver.schedule()
            }
            val q = Merge.queue(_queue.value, queue)
            if (q != _queue.value) {
                _queue.value = q
                queueSaver.schedule()
            }
            val f = Merge.fixes(_fixes.value, fixes)
            if (f != _fixes.value) {
                _fixes.value = f
                fixesSaver.schedule()
            }
            val sendPrefs = Merge.tvNewer(prefsUpdated, stamps.prefs)
            val sendAddons = Merge.tvNewer(addonsUpdated, stamps.addons)
            Merged(
                history = h.values.sortedByDescending { it.updated },
                queue = q,
                fixes = f,
                prefs = if (sendPrefs) _prefs.value else null,
                prefsUpdated = stamps.prefs,
                addons = if (sendAddons) _addons.value else null,
                addonsUpdated = stamps.addons,
            )
        }
        if (rdChanged) secrets.put(SecretStore.RD_KEY, _rdKey.value.ifEmpty { null })
        return merged
    }

    /** Reads all files (call once, off the main thread); merges with anything changed before loading finished. */
    fun load() {
        val h = historyFile.read() ?: emptyList()
        val q = queueFile.read()
        val f = fixesFile.read() ?: emptyMap()
        val a = addonsFile.read()
        val p = prefsFile.read()
        val st = stampsFile.read()
        val rd = secrets.get(SecretStore.RD_KEY) ?: ""
        // the limit first: history.json may hold more than 250 entries when a bigger limit was chosen
        val capSetting = capFile.read()
        synchronized(lock) {
            _historyCap.value = HistoryCap.parse(capSetting?.max)
            _history.value = cap(Merge.history(_history.value, h))
            if (q != null) _queue.value = Merge.queue(_queue.value, q)
            _fixes.value = Merge.fixes(_fixes.value, f)
            if (a != null && _addons.value.isEmpty()) _addons.value = a
            if (p != null) _prefs.value = p
            if (_rdKey.value.isEmpty()) _rdKey.value = rd
            if (st != null) stamps = WatchStamps(maxOf(st.prefs, stamps.prefs), maxOf(st.addons, stamps.addons))
        }
        FavLog.i("watch state loaded: history=${_history.value.size} queue=${_queue.value.items.size}")
    }

    fun flush() {
        historySaver.flush()
        queueSaver.flush()
        fixesSaver.flush()
        addonsSaver.flush()
        prefsSaver.flush()
        stampsSaver.flush()
        capSaver.flush()
    }
}
