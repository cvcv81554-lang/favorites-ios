package com.favlib.tv.data

import kotlinx.serialization.Serializable

// Shared contracts. Field names match tv/SYNC.md and the iOS Codable types exactly — do not rename.

@Serializable
data class Performer(
    val id: String,
    val name: String = "",
    val aliases: String = "",
    val rating: Double = 0.0,
    val fav: Boolean = false,
    val photos: List<String> = emptyList(),
    val birth: String = "",
    val country: String = "",
    val tags: List<String> = emptyList(),
    val lists: List<String> = emptyList(),
    val notes: String = "",
    val height: Double? = null,
    val added: Long = 0,
    val views: Int = 0,
    val stashId: String = "",
    val pdbId: String = "",
    val status: String = "unknown",
    val statusLabel: String = "",
    /** «مراجعة البيانات» on the phone (optional, read-only here): where the career status comes from, e.g. «معتزلة حسب StashDB (2019)». */
    val careerSrc: String = "",
    /** Review flags from the phone (ReviewKind raw values, e.g. "foreignPhoto"). Display only — fixes happen on the phone. */
    val flags: List<String> = emptyList(),
    /** v4, optional: what the phone knows of her looks, with its own keys and values (`hair_color`, `eye_color`, `ethnicity`, `breast_type`, `tattoos` yes/no). */
    val facts: Map<String, String> = emptyMap(),
    /** v10, optional: where her face is on the cover, found by the phone: middle x, middle y, height (0–1 of the picture), and the picture's width ÷ height. */
    val face: List<Double> = emptyList(),
) {
    val cover: String get() = photos.firstOrNull() ?: ""
}

/** Read-only counts of the phone's «مراجعة البيانات» issues (performers per group). */
object ReviewCounts {
    private val photos = setOf("wrongRecord", "foreignPhoto", "sharedPhoto", "unknownPhoto", "faceMismatch")
    private val identity = setOf("autoAdded", "weakRecord", "nameClash", "mergedRecord")
    private val career = setOf("careerSource")

    data class Counts(val photos: Int, val identity: Int, val career: Int) {
        val total: Int get() = photos + identity + career
    }

    fun of(ps: List<Performer>): Counts = Counts(
        photos = ps.count { p -> p.flags.any { it in photos } },
        identity = ps.count { p -> p.flags.any { it in identity } },
        career = ps.count { p -> p.flags.any { it in career } },
    )
}

@Serializable
data class Work(
    val key: String,
    val t: String = "",
    val s: String = "",
    val d: String = "",
    val y: String = "",
    val p: String = "",
    val u: String = "",
    val ds: String = "",
    val du: Int = 0,
    val r: Int = 0,
    val seen: Boolean = false,
    val wd: String = "",
    val q: Boolean = false,
    val upc: Boolean = false,
    val fav: Boolean = false,
    val tg: List<String> = emptyList(),
    val who: List<String> = emptyList(),
    /** Trailer / preview clip URL (https), "" when none. Feeds the clips section and the work page preview. */
    val tr: String = "",
    /** v5 «شفته من زمان»: "old" or a year ([OldWatch]); the day ([wd]) wins when there is one. */
    val wo: String = "",
    // Only on this TV: a site video he watched or rated (sites/SiteWorks.kt), not one of the phone's works.
    /** The page that plays, every page of the same video, the site's name, and his stars with halves. */
    @kotlinx.serialization.Transient val page: String = "",
    @kotlinx.serialization.Transient val pages: List<String> = emptyList(),
    @kotlinx.serialization.Transient val site: String = "",
    @kotlinx.serialization.Transient val stars: Double = 0.0,
) {
    val fromSite: Boolean get() = page.isNotEmpty()
    /** He watched it long ago and there is no day for it. */
    val isOldWatch: Boolean get() = seen && wd.isEmpty() && OldWatch.clean(wo).isNotEmpty()
    /** For the order by last watched: days, then years, then «من زمان». */
    val seenOrder: String get() = if (wd.isNotEmpty()) wd else if (isOldWatch && wo != OldWatch.LONG) wo else ""
    /** His stars as shown. */
    val rated: Double get() = if (stars > 0) stars else r.toDouble()
    /** yyyy-mm-dd or yyyy-01-01 or "" */
    val date: String get() = if (d.isNotEmpty()) d else if (y.isNotEmpty()) "$y-01-01" else ""
}

@Serializable
data class NamedList(val id: String, val name: String = "")

@Serializable
data class Suggestion(
    val id: String, val name: String, val birth: String,
    val image: String = "", val why: String = "", val young: Boolean = false,
    // Discover v2 (tv/SYNC.md «Discover»): all optional, older phones leave them out.
    val reasons: List<String> = emptyList(),
    val warn: List<String> = emptyList(),
    /** Taste match 0…100, -1 = not enough evidence. */
    val match: Int = -1,
    val country: String = "",
    val src: String = "",
    val facts: List<String> = emptyList(),
    val lane: String = "",
)

@Serializable
data class TasteItem(val label: String = "", val w: Int = 0)

/** «ذوقك» summary computed on the phone (tv/SYNC.md «Discover»). */
@Serializable
data class TasteSummary(
    val likes: List<TasteItem> = emptyList(),
    val dislikes: List<TasteItem> = emptyList(),
    val performers: Int = 0,
    val works: Int = 0,
    val sufficient: Boolean = false,
    val hasKeys: Boolean = false,
    val updated: Long = 0,
    val errors: List<String> = emptyList(),
)

/**
 * One of his lists as the phone evaluated it (tv/SYNC.md v3 `smart`): smart, saved or hand-made. [ids]: work keys or
 * performer ids in his order, at most 400 ([count] is the real size).
 */
@Serializable
data class SmartList(val id: String = "", val name: String = "", val kind: String = "works", val ids: List<String> = emptyList(), val count: Int = 0) {
    val people: Boolean get() = kind == "performers"
}

@Serializable
data class LibrarySnapshot(
    val rev: Long = 0,
    val generatedAt: Long = 0,
    val performers: List<Performer> = emptyList(),
    val works: List<Work> = emptyList(),
    val studios: List<String> = emptyList(),
    val lists: List<NamedList> = emptyList(),
    val suggestions: List<Suggestion> = emptyList(),
    val taste: TasteSummary? = null,
    /** v3: his lists (empty from an older phone). */
    val smart: List<SmartList> = emptyList(),
)

@Serializable
data class WMeta(
    val id: String,
    val type: String = "movie",
    val name: String = "",
    val poster: String = "",
    val background: String = "",
    val releaseInfo: String = "",
    val posterShape: String = "",
    val description: String = "",
    val cast: List<String> = emptyList(),
)

@Serializable
data class WatchItem(
    val key: String,
    val title: String = "",
    val date: String = "",
    val poster: String = "",
    val performerIds: List<String> = emptyList(),
    val metas: List<WMeta> = emptyList(),
    val workKey: String? = null,
    val studio: String = "",
)

@Serializable
data class WatchProgress(
    val item: WatchItem,
    val pos: Double = 0.0,
    val len: Double = 0.0,
    /** seconds since 1970 (iOS convention) */
    val updated: Double = 0.0,
    val done: Boolean = false,
    val streamURL: String = "",
    val headers: Map<String, String> = emptyMap(),
) {
    val fraction: Double get() = if (len > 0) minOf(1.0, pos / len) else 0.0
    val remaining: Double get() = maxOf(0.0, len - pos)
}

@Serializable
data class WatchQueue(val updated: Long = 0, val items: List<WatchItem> = emptyList())

@Serializable
data class WatchFix(
    val add: List<String> = emptyList(),
    val exclude: List<String> = emptyList(),
    val work: String? = null,
    val hidden: Boolean = false,
    val updated: Long = 0,
)

@Serializable
data class AddonEntry(val url: String, val on: Boolean = true)

@Serializable
data class WatchPrefs(
    val maxres: Int = 2160,
    val maxgb: Int = 0,
    val cached: Boolean = true,
    val autonext: Boolean = true,
)

/** A library change made on the TV, sent to the phone (tv/SYNC.md «Edit»). */
@Serializable
data class Edit(
    val id: String,
    val ts: Long,
    val kind: String,            // "work" | "performer"
    val key: String,             // work key or performer id
    val set: Map<String, kotlinx.serialization.json.JsonElement>,
)

/** Pairing data shown in the QR code. */
@Serializable
data class PairInfo(
    val app: String = "favtv",
    val v: Int = 1,
    val id: String,
    val n: String,
    val h: String,
    val p: Int,
    val k: String,
)

enum class SyncPhase { Idle, Syncing, Done, Error }

data class SyncStatus(
    val phase: SyncPhase = SyncPhase.Idle,
    val lastSync: Long = 0,           // ms
    val phoneName: String = "",
    val message: String = "",
    val photosPending: Int = 0,
)

// ── v2: clips, live sync, remote play (tv/SYNC.md «v2») ──────────────────────────────

/**
 * A short clip the TV can play. Trailers are built on the TV from Work.tr; social / Stash clips
 * arrive from the phone (POST /v1/clips) because the phone holds the logins.
 */
@Serializable
data class Clip(
    val id: String,                 // stable: "tr:<workKey>" for trailers, phone id otherwise
    val url: String,                // https media URL (mp4 / m3u8)
    val thumb: String = "",
    val title: String = "",
    val src: String = "",           // "trailer" | "stash" | "x" | "instagram" | "redgifs" | "bluesky" | …
    val who: List<String> = emptyList(),   // performer ids
    val workKey: String? = null,
    val w: Int = 0,                 // pixel size when known (vertical when h > w)
    val h: Int = 0,
    val dur: Double = 0.0,          // seconds, 0 = unknown
    val date: String = "",          // yyyy-mm-dd
    val headers: Map<String, String> = emptyMap(),   // e.g. User-Agent / Referer the host requires
    val handle: String = "",        // account handle for social clips
    // Only on this TV, never sent: the page of the video a look is of, the watch item a moment is in, and the part of [url] that plays (seconds, [to] 0 = its end).
    @kotlinx.serialization.Transient val page: String = "",
    @kotlinx.serialization.Transient val from: Double = 0.0,
    @kotlinx.serialization.Transient val to: Double = 0.0,
)

/** Per-clip user state; merged by larger `updated` (ms). */
@Serializable
data class ClipMark(
    val like: Boolean = false,
    val save: Boolean = false,
    val seen: Long = 0,             // ms of last full view, 0 = never
    val updated: Long = 0,
)

/** "Play this on the TV" command from the phone (POST /v1/play). */
@Serializable
data class RemotePlay(
    val kind: String,               // "item" (watch item) | "work" (library work) | "clip" | "site" (v4: a site video); inside the TV also "seekCurrent" (to startAt)
    val item: WatchItem? = null,
    val workKey: String? = null,
    val clip: Clip? = null,
    val startAt: Double = -1.0,     // seconds, -1 = resume / start
    // v4, kind "site"
    val page: String = "",
    val title: String = "",
    val thumb: String = "",
    val site: String = "",
    val who: List<String> = emptyList(),
    /** v6, kind "clip": the clips after it, in his order (≤ 30). */
    val line: List<Clip> = emptyList(),
)

/** What the TV is playing now; sent back in /v1/state so the phone can offer «كمّل على الجوال». */
@Serializable
data class NowPlaying(
    val item: WatchItem,
    val pos: Double = 0.0,
    val len: Double = 0.0,
    val playing: Boolean = false,
    val updated: Long = 0,          // ms
    /** v3: the screen is blacked out («تعتيم»); filled in when the reply is written. */
    val blackout: Boolean = false,
    /** v3: `/v1/remote` seek works on it. */
    val canSeek: Boolean = true,
    /** v3: a site video: its page (`item.key` is then `site:<page>`), "" for everything else. */
    val page: String = "",
)
