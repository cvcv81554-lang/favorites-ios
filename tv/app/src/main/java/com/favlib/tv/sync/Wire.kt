package com.favlib.tv.sync

import com.favlib.tv.data.AddonEntry
import com.favlib.tv.data.Edit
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
)

@Serializable
data class StateResponse(
    val history: List<WatchProgress> = emptyList(),
    val queue: WatchQueue = WatchQueue(),
    val fixes: Map<String, WatchFix> = emptyMap(),
    val edits: List<Edit> = emptyList(),
)
