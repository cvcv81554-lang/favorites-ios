package com.favlib.tv.player

import com.favlib.tv.watch.AddonClient
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume

/**
 * Checks a link really holds the work before playing (port of iOS StreamProbe): some add-ons answer with a short
 * «Caching on your debrid» clip when the torrent is not ready — recognised by its small size.
 */
object StreamProbe {
    sealed class Result {
        data class Ok(val url: String) : Result()
        object NotReady : Result()
        data class Http(val code: Int) : Result()
        /** Could not tell (timeout / network): let the player try it with more patience. */
        object Unknown : Result()
    }

    private val http = AddonClient.http.newBuilder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(12, TimeUnit.SECONDS)
        .callTimeout(14, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    suspend fun check(url: String, headers: Map<String, String>): Result {
        if (!url.startsWith("http")) return Result.Ok(url)
        val req = try {
            val b = Request.Builder().url(url).header("Range", "bytes=0-1")
            if (headers.keys.none { it.equals("User-Agent", ignoreCase = true) }) b.header("User-Agent", AddonClient.UA)
            for ((k, v) in headers) b.header(k, v)
            b.get().build()
        } catch (e: IllegalArgumentException) {
            return Result.Http(400)
        }
        return withTimeoutOrNull(12_000L) { probe(req, url) } ?: Result.Unknown
    }

    private suspend fun probe(req: Request, url: String): Result = suspendCancellableCoroutine { cont ->
        val call = http.newCall(req)
        cont.invokeOnCancellation { try { call.cancel() } catch (_: Throwable) { } }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (cont.isActive) cont.resume(Result.Unknown)
            }

            override fun onResponse(call: Call, response: Response) {
                // headers only: never download the body
                val r = try { analyse(response, url) } catch (e: Exception) { Result.Unknown } finally { response.close() }
                if (cont.isActive) cont.resume(r)
            }
        })
    }

    fun isPlaylistUrl(u: String): Boolean {
        val p = u.substringBefore('?').lowercase()
        return p.endsWith(".m3u8") || p.endsWith(".m3u") || p.endsWith(".mpd")
    }

    private fun analyse(h: Response, url: String): Result {
        val final = h.request.url.toString().ifEmpty { url }
        if (h.code >= 400) return Result.Http(h.code)
        var total = 0L
        val cr = h.header("Content-Range")
        if (cr != null) total = cr.substringAfterLast('/').trim().toLongOrNull() ?: 0L
        else if (h.code == 200) total = h.body?.contentLength() ?: 0L
        val low = final.lowercase()
        if (low.contains("caching") || low.contains("placeholder") || low.contains("not_cached") || low.contains("notcached")) return Result.NotReady
        val type = (h.header("Content-Type") ?: "").lowercase()
        // playlists (HLS / DASH) are small by nature
        if (type.contains("mpegurl") || type.contains("dash+xml") || isPlaylistUrl(final)) return Result.Ok(final)
        if (type.contains("text/html") || type.contains("json")) return if (total in 1 until 2_000_000) Result.Http(415) else Result.Unknown
        // a whole work is far bigger than 40 MB; smaller = the waiting clip
        if (total in 1 until 40_000_000) return Result.NotReady
        return Result.Ok(final)
    }
}
