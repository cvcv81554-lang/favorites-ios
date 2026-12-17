package com.favlib.tv.sync

import com.favlib.tv.data.AddonEntry
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Edit
import com.favlib.tv.data.NowPlaying
import com.favlib.tv.data.WatchFix
import com.favlib.tv.data.WatchPrefs
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.data.WatchQueue
import kotlinx.serialization.Serializable

// Request/response bodies of tv/SYNC.md (plaintext JSON before gzip + seal).
// /v1/library's request body is com.favlib.tv.data.LibrarySnapshot itself.

@Serializable
data class HelloRequest(val phone: String = "", val appVersion: String = "")

@Serializable
data class HelloResponse(
    val tvId: String,
    val name: String,
    val tvVersion: String,
    val libraryRev: Long = 0,
    val photos: Int = 0,
    val pendingEdits: Int = 0,
    /** v2: rev of the phone clips we hold ("" = none). Its presence tells the phone this TV speaks v2. */
    val clipsRev: String = "",
)

@Serializable
data class LibraryResponse(val ok: Boolean = true, val missingPhotos: List<String> = emptyList())

@Serializable
data class PhotoUpload(val ref: String, val jpeg: String = "")

@Serializable
data class PhotosRequest(val photos: List<PhotoUpload> = emptyList())

@Serializable
data class PhotosResponse(val ok: Boolean = true, val stored: Int = 0)

/** Phone state. Nullable fields: absent = "not sent", so the TV keeps its value. */
@Serializable
data class StateRequest(
    val addons: List<AddonEntry>? = null,
    val rdKey: String? = null,
    val watchPrefs: WatchPrefs? = null,
    val history: List<WatchProgress> = emptyList(),
    val queue: WatchQueue? = null,
    val fixes: Map<String, WatchFix> = emptyMap(),
    val appliedEdits: List<String> = emptyList(),
    // v2
    val clipMarks: Map<String, ClipMark>? = null,
    /** ms; 0 = a v1 phone (its prefs / add-ons always win, as in v1). */
    val prefsUpdated: Long = 0,
    val addonsUpdated: Long = 0,
    /** Discover keys (phone Keychain). null = not sent (keep), "" = removed on the phone. Never logged. */
    val stashdbKey: String? = null,
    val tpdbKey: String? = null,
)

@Serializable
data class StateResponse(
    val history: List<WatchProgress> = emptyList(),
    val queue: WatchQueue = WatchQueue(),
    val fixes: Map<String, WatchFix> = emptyMap(),
    val edits: List<Edit> = emptyList(),
    // v2 (null fields are left out of the JSON)
    val clipMarks: Map<String, ClipMark>? = null,
    /** Only when the TV's stamp is newer than the phone's. */
    val prefs: WatchPrefs? = null,
    val prefsUpdated: Long = 0,
    val addons: List<AddonEntry>? = null,
    val addonsUpdated: Long = 0,
    val nowPlaying: NowPlaying? = null,
    /** RemoteBus.changed after this round (the phone's next /v1/wait `since`). */
    val change: Long = 0,
)

// ---- v2 ----

@Serializable
data class WaitRequest(val since: Long = 0)

@Serializable
data class WaitResponse(val change: Long = 0, val pending: Boolean = false)

@Serializable
data class ClipsRequest(val rev: String = "", val clips: List<Clip> = emptyList())

@Serializable
data class ClipsResponse(val ok: Boolean = true, val stored: Int = 0)

@Serializable
data class PlayResponse(val ok: Boolean = false, val reason: String = "")
