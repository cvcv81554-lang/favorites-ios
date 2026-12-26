package com.favlib.tv.data

import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update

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
    /** «شفته من زمان»: "old" or a year. Seen, without a day. */
    fun setWorkOld(key: String, wo: String)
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
    /** A dead site video was replaced by another copy: its place in «كمّل» goes to [to] (key and time as given). */
    fun moveProgress(from: String, to: WatchProgress) {}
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

/** Clips shown in the clips section (v2). Implemented in clips/ClipStore.kt. */
interface ClipRepo {
    /** Clips received from the phone (social / Stash), newest first. Trailers are not stored here. */
    val phoneClips: StateFlow<List<Clip>>
    val marks: StateFlow<Map<String, ClipMark>>
    fun replaceFromPhone(clips: List<Clip>)
    /** Merges phone marks (larger `updated` wins); returns the merged map to send back. */
    fun mergeMarks(remote: Map<String, ClipMark>): Map<String, ClipMark>
    fun setLike(id: String, like: Boolean)
    fun setSave(id: String, save: Boolean)
    fun markSeen(id: String)
}

/**
 * In-process events between layers (v2).
 * - `changed`: bump (`RemoteBus.touch()`) whenever local TV state that the phone should receive changes
 *   (edits, history, queue, fixes, clip marks, addons, prefs) — wakes the phone's long-poll.
 *   Starts at the process start time in ms, so after a TV restart it never equals a `since` the phone
 *   kept from the previous process.
 * - `play`: a RemotePlay from the phone; the UI shell navigates to the player.
 * - `nowPlaying`: set by the players while something plays (null when stopped).
 * - `locked`: true while the PIN lock screen is up (`/v1/play` then answers "locked").
 */
object RemoteBus {
    val changed = kotlinx.coroutines.flow.MutableStateFlow(System.currentTimeMillis())
    val controls = kotlinx.coroutines.flow.MutableSharedFlow<RemotePlay>(extraBufferCapacity = 4)
    val play = kotlinx.coroutines.flow.MutableSharedFlow<RemotePlay>(extraBufferCapacity = 4)
    val nowPlaying = kotlinx.coroutines.flow.MutableStateFlow<NowPlaying?>(null)
    val locked = kotlinx.coroutines.flow.MutableStateFlow(false)
    /** `/v1/remote` «open»: a route for the shell ("watch" | "library" | "search" | "home"). */
    val open = kotlinx.coroutines.flow.MutableSharedFlow<String>(extraBufferCapacity = 4)
    fun touch() { changed.update { it + 1 } }
}

/** Very small service locator, filled in App.onCreate. */
object Graph {
    lateinit var library: LibraryRepo
    lateinit var watch: WatchStateRepo
    lateinit var pairing: PairingRepo
    lateinit var photos: PhotoRepo
    lateinit var clips: ClipRepo
}
