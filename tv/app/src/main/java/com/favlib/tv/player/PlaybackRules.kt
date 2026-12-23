package com.favlib.tv.player

import androidx.media3.common.MimeTypes

// Pure playback rules (JVM-tested in PlaybackRulesTest): buffer size for the heap, stream type, probe verdicts.

/**
 * Media3 keeps its buffer on the Java heap (64 KB segments). 96 MB on a TV whose app heap is 192–256 MB plus
 * posters is an OutOfMemoryError while playing: at most a quarter of the heap, between 32 MB and 96 MB.
 */
fun bufferTargetBytes(maxHeap: Long): Int {
    val mb = 1024L * 1024L
    if (maxHeap <= 0L || maxHeap == Long.MAX_VALUE) return (64 * mb).toInt()
    return (maxHeap / 4).coerceIn(32 * mb, 96 * mb).toInt()
}

/** HLS / DASH by the URL path or the server's content type (playlist URLs without «.m3u8» are common); null = let Media3 tell. */
fun streamMime(url: String, contentType: String? = null): String? {
    val path = url.substringBefore('?').substringBefore('#').lowercase()
    val type = (contentType ?: "").lowercase()
    return when {
        path.endsWith(".m3u8") || path.endsWith(".m3u") || type.contains("mpegurl") -> MimeTypes.APPLICATION_M3U8
        path.endsWith(".mpd") || type.contains("dash+xml") -> MimeTypes.APPLICATION_MPD
        else -> null
    }
}

/** A link that expired (RD / host links have a life): a fresh unrestrict of the same file fixes it. */
fun isExpiredHttp(code: Int): Boolean = code == 403 || code == 404 || code == 410

/** Coming back to a stopped video starts a little earlier: the last seconds are the ones he forgot. */
const val REWIND_SEC = 8.0
fun resumeAt(sec: Double): Double = (sec - REWIND_SEC).coerceAtLeast(0.0)

/** Remembers when the video was paused: after five minutes it goes on a little earlier, the same as a resume. */
class PauseClock(private val longMs: Long = 5 * 60_000L) {
    private var at = -1L
    fun paused(now: Long) { if (at < 0) at = now }
    /** He plays again: how far back to go (ms). */
    fun playing(now: Long): Long {
        val since = at
        at = -1L
        return if (since >= 0 && now - since >= longMs) (REWIND_SEC * 1000).toLong() else 0L
    }
}

/** What a two-byte range probe says about a link. */
sealed class ProbeVerdict {
    data class Ok(val url: String, val mime: String?) : ProbeVerdict()
    object NotReady : ProbeVerdict()
    data class Http(val code: Int) : ProbeVerdict()
    object Unknown : ProbeVerdict()
}

/**
 * [code]: HTTP status of `Range: bytes=0-1`; [total]: the size from Content-Range (or Content-Length on a 200), 0 unknown.
 * Some servers refuse a range or HEAD-like probe (405 / 416 / 501) but play fine: unknown, the player tries it.
 */
fun probeVerdict(code: Int, finalUrl: String, contentType: String?, total: Long): ProbeVerdict {
    if (code == 405 || code == 416 || code == 501) return ProbeVerdict.Unknown
    if (code >= 400) return ProbeVerdict.Http(code)
    val low = finalUrl.lowercase()
    if (low.contains("caching") || low.contains("placeholder") || low.contains("not_cached") || low.contains("notcached")) return ProbeVerdict.NotReady
    val type = (contentType ?: "").lowercase()
    // playlists (HLS / DASH) are small by nature
    val mime = streamMime(finalUrl, type)
    if (mime != null) return ProbeVerdict.Ok(finalUrl, mime)
    if (type.contains("text/html") || type.contains("json")) return if (total in 1 until 2_000_000) ProbeVerdict.Http(415) else ProbeVerdict.Unknown
    // a whole work is far bigger than 40 MB; smaller = the waiting clip
    if (total in 1 until 40_000_000) return ProbeVerdict.NotReady
    return ProbeVerdict.Ok(finalUrl, null)
}
