package com.favlib.tv.data

import kotlinx.coroutines.flow.StateFlow

// Interfaces every layer codes against. Implementations live in data/ and sync/ (data agent);
// the UI and watch layers only use these, obtained from `Graph`.

interface LibraryRepo {
    /** Current library (empty until the first sync). */
    val snapshot: StateFlow<LibrarySnapshot>
    fun performer(id: String): Performer?
    fun work(key: String): Work?
    fun worksOf(performerId: String): List<Work>
    /** Edits made on the TV: applied locally at once and queued for the phone. */
    fun setWorkSeen(key: String, seen: Boolean)
    fun setWorkQueued(key: String, queued: Boolean)
    fun rateWork(key: String, stars: Int)          // 0 = remove
    fun setFav(performerId: String, fav: Boolean)
    fun ratePerformer(performerId: String, stars: Double)   // 0 = remove
}

interface WatchStateRepo {
    val addons: StateFlow<List<AddonEntry>>
    val rdKey: StateFlow<String>
    val prefs: StateFlow<WatchPrefs>
    val history: StateFlow<Map<String, WatchProgress>>   // by item.key
    val queue: StateFlow<WatchQueue>
    val fixes: StateFlow<Map<String, WatchFix>>
    fun saveProgress(p: WatchProgress)
    fun markDone(item: WatchItem, done: Boolean)
    fun removeProgress(key: String)
    fun toggleQueue(item: WatchItem)
    fun setFix(metaId: String, fix: WatchFix?)
}

interface PairingRepo {
    /** Pairing data for the current server address; null until the server is up. Build the QR text with `Qr.payload(info)`. */
    val pairInfo: StateFlow<PairInfo?>
    val paired: StateFlow<Boolean>        // true after the first successful sync
    val status: StateFlow<SyncStatus>
    /** Regenerates the key (phones must pair again). */
    fun unpair()
}

interface PhotoRepo {
    /**
     * Something Coil can load for a photo ref: an https URL as is, a local File for synced "file:" refs,
     * or null when not available (yet).
     */
    fun model(ref: String): Any?
    /** Increases whenever synced photos are added/removed — screens re-resolve `model(ref)` when it changes. */
    val revision: StateFlow<Int>
}

/** Very small service locator, filled in App.onCreate. */
object Graph {
    lateinit var library: LibraryRepo
    lateinit var watch: WatchStateRepo
    lateinit var pairing: PairingRepo
    lateinit var photos: PhotoRepo
}
