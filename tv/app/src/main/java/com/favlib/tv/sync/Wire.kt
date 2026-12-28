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
import kotlinx.serialization.json.JsonElement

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
    /** v3: what else this TV understands. */
    val feat: List<String> = FEATURES,
) {
    companion object { val FEATURES = listOf("remote", "siteData", "alerts", "tvBackup", "smart", "playSite", "lock", "moments", "plays", "queue", "playClip", "runs", "upgrade", "takes", "captions")
        /** The private marks are asked for only while they are on here. */
        fun features(fx: Boolean) = if (fx) FEATURES + "fx" else FEATURES }
}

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
    /** Cloudflare Workers AI for captions: the same rules, never logged. */
    val cfAccount: String? = null,
    val cfToken: String? = null,
    val cfModel: String? = null,
    val cfReview: String? = null,
    // v3 (read one by one: a mistake in one never fails the round)
    val siteData: JsonElement? = null,
    /** The phone holds no site data (new install): it wants all of ours. */
    val siteDataEmpty: Boolean = false,
    /** ms of the phone's copy of the TV's settings, 0 = none, null = a phone that keeps none. */
    val tvBackupHave: Long? = null,
    val tvBackupRestore: JsonElement? = null,
    // v4 (null = a phone that doesn't speak it)
    val moments: JsonElement? = null,
    val plays: JsonElement? = null,
    // v6
    val playQueue: JsonElement? = null,
    val tonight: JsonElement? = null,
    /** v6: how far he is in «أعمالها بالترتيب» of each performer. */
    val runs: JsonElement? = null,
    // v5
    val fx: JsonElement? = null,
    val takes: JsonElement? = null,
)

/** The TV's own settings as the phone keeps them ([com.favlib.tv.sync.TvBackup]). */
@Serializable
data class TvBackupData(val updated: Long = 0, val data: Map<String, String> = emptyMap())

/** Something new the TV found; the phone turns it into a notification once per [id]. */
@Serializable
data class Alert(val id: String, val kind: String, val pid: String? = null, val workKey: String? = null, val page: String = "",
                 val title: String = "", val thumb: String = "", val at: Long = 0)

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
    /** v7: the video that plays wants Arabic captions. */
    val captions: com.favlib.tv.data.CaptionWant? = null,
    /** v9: videos whose captions this TV made; the phone takes them with /v1/captions `get`. */
    val captionsMade: List<com.favlib.tv.data.CaptionMade> = emptyList(),
    /** RemoteBus.changed after this round (the phone's next /v1/wait `since`). */
    val change: Long = 0,
    // v3 (null = left out)
    val siteData: com.favlib.tv.sites.SiteData? = null,
    /** Our store was empty before this round: the phone sends everything next time. */
    val siteDataEmpty: Boolean? = null,
    val tvBackup: TvBackupData? = null,
    val tvBackupWant: Boolean? = null,
    val alerts: List<Alert>? = null,
    // v4: what the phone lacks or holds an older copy of
    val moments: Map<String, com.favlib.tv.data.MomentItem>? = null,
    val plays: Map<String, List<Long>>? = null,
    // v6: the same
    val playQueue: Map<String, com.favlib.tv.data.LineEntry>? = null,
    val tonight: Map<String, com.favlib.tv.data.LineEntry>? = null,
    // v6
    val runs: Map<String, com.favlib.tv.watch.SeriesRun>? = null,
    // v5: only while he has it on here
    val fx: com.favlib.tv.data.FxMap? = null,
    val takes: JsonElement? = null,
)

/** `/v1/remote`: a button, text for the focused field, a seek, the black screen, a section. */
@Serializable
data class RemoteCommand(val cmd: String = "", val key: String = "", val text: String = "", val to: Double = -1.0, val on: Boolean = false, val route: String = "")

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
