package com.favlib.tv.data

import com.favlib.tv.sync.Merge
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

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

    private val historySaver = DebouncedSaver(scope, 1000, "history.json") { historyFile.write(_history.value.values.toList()) }
    private val queueSaver = DebouncedSaver(scope, 300, "queue.json") { queueFile.write(_queue.value) }
    private val fixesSaver = DebouncedSaver(scope, 300, "fixes.json") { fixesFile.write(_fixes.value) }
    private val addonsSaver = DebouncedSaver(scope, 300, "addons.json") { addonsFile.write(_addons.value) }
    private val prefsSaver = DebouncedSaver(scope, 300, "prefs.json") { prefsFile.write(_prefs.value) }

    private fun nowSeconds(): Double = System.currentTimeMillis() / 1000.0

    // ---- WatchStateRepo ----

    override fun saveProgress(p: WatchProgress) {
        if (p.item.key.isEmpty()) return
        synchronized(lock) {
            _history.value = _history.value + (p.item.key to p.copy(updated = nowSeconds()))
        }
        historySaver.schedule()
    }

    override fun markDone(item: WatchItem, done: Boolean) {
        if (item.key.isEmpty()) return
        synchronized(lock) {
            val old = _history.value[item.key]
            val next = old?.copy(item = item, done = done, updated = nowSeconds())
                ?: WatchProgress(item = item, done = done, updated = nowSeconds())
            _history.value = _history.value + (item.key to next)
        }
        historySaver.schedule()
    }

    // Not deleted: history merges as a union, so a deletion would come back from the phone.
    // Reset to position 0 with a fresh timestamp instead — it leaves «أكمل المشاهدة» on both devices.
    override fun removeProgress(key: String) {
        synchronized(lock) {
            val cur = _history.value[key] ?: return
            _history.value = _history.value + (key to cur.copy(pos = 0.0, updated = System.currentTimeMillis() / 1000.0))
        }
        historySaver.schedule()
    }

    override fun toggleQueue(item: WatchItem) {
        synchronized(lock) {
            val q = _queue.value
            val items = if (q.items.any { it.key == item.key }) {
                q.items.filterNot { it.key == item.key }
            } else {
                q.items + item
            }
            _queue.value = WatchQueue(updated = System.currentTimeMillis(), items = items)
        }
        queueSaver.schedule()
    }

    /** null clears the fix (stored as an empty fix with a new `updated` so the clear wins the merge). */
    override fun setFix(metaId: String, fix: WatchFix?) {
        if (metaId.isEmpty()) return
        val now = System.currentTimeMillis()
        synchronized(lock) {
            val f = fix?.copy(updated = now) ?: WatchFix(updated = now)
            _fixes.value = _fixes.value + (metaId to f)
        }
        fixesSaver.schedule()
    }

    // ---- used by the sync layer ----

    /** Result of merging the phone's state into ours (already stored). */
    class Merged(val history: List<WatchProgress>, val queue: WatchQueue, val fixes: Map<String, WatchFix>)

    /**
     * Applies a phone `/v1/state` request: phone-wins fields are replaced (null = not sent, keep),
     * history/queue/fixes are merged. Runs on a server thread.
     */
    fun mergeFromPhone(
        addons: List<AddonEntry>?,
        rdKey: String?,
        prefs: WatchPrefs?,
        history: List<WatchProgress>,
        queue: WatchQueue?,
        fixes: Map<String, WatchFix>,
    ): Merged {
        var rdChanged = false
        val merged = synchronized(lock) {
            if (addons != null && addons != _addons.value) {
                _addons.value = addons
                addonsSaver.schedule()
            }
            if (prefs != null && prefs != _prefs.value) {
                _prefs.value = prefs
                prefsSaver.schedule()
            }
            if (rdKey != null && rdKey != _rdKey.value) {
                _rdKey.value = rdKey
                rdChanged = true
            }
            // Capped like the phone (newest 250), so neither side sends back what the other trimmed.
            val h = Merge.capHistory(Merge.history(_history.value, history))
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
            Merged(
                history = h.values.sortedByDescending { it.updated },
                queue = q,
                fixes = f,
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
        val rd = secrets.get(SecretStore.RD_KEY) ?: ""
        synchronized(lock) {
            _history.value = Merge.capHistory(Merge.history(_history.value, h))
            if (q != null) _queue.value = Merge.queue(_queue.value, q)
            _fixes.value = Merge.fixes(_fixes.value, f)
            if (a != null && _addons.value.isEmpty()) _addons.value = a
            if (p != null) _prefs.value = p
            if (_rdKey.value.isEmpty()) _rdKey.value = rd
        }
        FavLog.i("watch state loaded: history=${_history.value.size} queue=${_queue.value.items.size}")
    }

    fun flush() {
        historySaver.flush()
        queueSaver.flush()
        fixesSaver.flush()
        addonsSaver.flush()
        prefsSaver.flush()
    }
}
