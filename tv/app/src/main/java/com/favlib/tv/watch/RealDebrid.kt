package com.favlib.tv.watch

import com.favlib.tv.data.Graph
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import kotlinx.coroutines.Dispatchers
import kotlinx.serialization.json.JsonElement
import okhttp3.FormBody
import okhttp3.Request
import okhttp3.RequestBody
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlin.coroutines.cancellation.CancellationException

// Real-Debrid straight from the TV with the key synced from the phone (port of App/RealDebrid.swift and FavCore/Debrid.swift).
// addMagnet → info → selectFiles → status «downloaded» → unrestrict. 451 = the file is blocked by RD.

private val RE_HASH40 = Regex("^[0-9a-f]{40}$")
private val RE_HASH_IN_URL = Regex("(?:^|[^0-9A-Fa-f])([0-9A-Fa-f]{40})(?:[^0-9A-Fa-f]|$)")

/** Torrent hash from an add-on stream (infoHash field or 40 hex chars inside the URL). */
fun torrentHash(infoHash: String, url: String): String? {
    val h = infoHash.trim().lowercase()
    if (h.length == 40 && RE_HASH40.matches(h)) return h
    val m = RE_HASH_IN_URL.find(url) ?: return null
    return m.groupValues[1].lowercase()
}

data class DebridFile(val id: Int, val path: String, val bytes: Long)

private val VIDEO_EXT = setOf("mp4", "mkv", "avi", "wmv", "mov", "m4v", "ts", "webm", "flv", "mpg", "mpeg")

private fun lastComponent(p: String): String = p.substringAfterLast('/')
private fun dropExt(p: String): String {
    val i = p.lastIndexOf('.')
    return if (i > 0) p.substring(0, i) else p
}

/** Picks the video file: same name as the hinted file if present, else the biggest (no samples). */
fun pickVideoFile(files: List<DebridFile>, hint: String = ""): DebridFile? {
    val vids = files.filter { f ->
        val e = lastComponent(f.path).substringAfterLast('.', "").lowercase()
        e in VIDEO_EXT && !f.path.lowercase().contains("sample")
    }
    val pool = vids.ifEmpty { files }
    if (hint.isNotEmpty()) {
        val h = normTitle(dropExt(hint))
        pool.firstOrNull { normTitle(dropExt(lastComponent(it.path))) == h }?.let { return it }
    }
    return pool.maxByOrNull { it.bytes }
}

sealed class RDResult {
    data class Ready(val url: String, val filename: String, val size: Long) : RDResult()
    data class Downloading(val id: String, val progress: Double, val speed: Long, val status: String) : RDResult()
    /** RD refused the file (name filter / 451). */
    object Blocked : RDResult()
    /** [dead]: the torrent itself is dead (RD error / virus / no seeds); otherwise a network or account failure. */
    data class Failed(val why: String, val dead: Boolean = false) : RDResult()
}

object RealDebrid {
    private const val BASE = "https://api.real-debrid.com/rest/1.0"

    private val http = AddonClient.http.newBuilder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .callTimeout(25, TimeUnit.SECONDS)
        .build()

    /** hash → RD torrent id (this session). */
    private val jobs = ConcurrentHashMap<String, String>()

    val key: String get() = try { Graph.watch.rdKey.value.trim() } catch (e: Exception) { "" }
    val enabled: Boolean get() = key.isNotEmpty()

    private class Res(val json: JsonElement?, val code: Int)

    private suspend fun call(method: String, path: String, form: Map<String, String> = emptyMap()): Res {
        val b = Request.Builder().url(BASE + path).header("Authorization", "Bearer $key").header("User-Agent", AddonClient.UA)
        val body: RequestBody? = if (form.isEmpty()) null else FormBody.Builder().apply { form.forEach { (k, v) -> add(k, v) } }.build()
        when (method) {
            "POST" -> b.post(body ?: FormBody.Builder().build())
            "DELETE" -> b.delete()
            else -> b.get()
        }
        val r = fetchText(http, b.build(), maxBytes = 2L * 1024 * 1024)
        val j = if (r.body.isBlank()) null else withContext(Dispatchers.Default) {
            try { AddonClient.jsonFmt.parseToJsonElement(r.body) } catch (e: Exception) { null }
        }
        return Res(j, r.code)
    }

    private class Info(
        val status: String = "",
        val progress: Double = 0.0,
        val speed: Long = 0,
        val links: List<String> = emptyList(),
        val files: List<DebridFile> = emptyList(),
        val code: Int = 0,
    )

    private suspend fun info(id: String): Info {
        val r = call("GET", "/torrents/info/$id")
        val o = r.json.obj() ?: return Info(code = r.code)
        return Info(
            status = o["status"].text() ?: "",
            progress = o["progress"].num() ?: 0.0,
            speed = (o["speed"].num() ?: 0.0).toLong(),
            links = o["links"].strings(),
            files = o["files"].arr()?.mapNotNull { f ->
                val fo = f.obj() ?: return@mapNotNull null
                val fid = fo["id"].num()?.toInt() ?: return@mapNotNull null
                DebridFile(fid, fo["path"].text() ?: "", (fo["bytes"].num() ?: 0.0).toLong())
            } ?: emptyList(),
            code = r.code,
        )
    }

    /**
     * Direct play link for a torrent. [keepIfDownloading]: when not ready, leave it downloading on RD
     * (else delete it so the account stays clean).
     */
    suspend fun resolve(hash: String, filenameHint: String = "", keepIfDownloading: Boolean = true): RDResult {
        if (!enabled) return RDResult.Failed("بدون مفتاح")
        return try {
            var id = jobs[hash] ?: ""
            if (id.isNotEmpty()) {
                val st = try { info(id) } catch (e: IOException) { null }
                if (st?.code == 404) { id = ""; jobs.remove(hash) }
            }
            if (id.isEmpty()) {
                val r = call("POST", "/torrents/addMagnet", mapOf("magnet" to "magnet:?xt=urn:btih:$hash"))
                if (r.code == 451) return RDResult.Blocked
                if (r.code == 401 || r.code == 403) return RDResult.Failed("مفتاح الريل ديبريد ما يشتغل")
                val newId = r.json.obj()?.get("id").text()
                if (newId.isNullOrEmpty()) return RDResult.Failed("ما قبل التورنت (${r.code})")
                id = newId
                jobs[hash] = id
            }
            var st = info(id)
            if (st.status == "waiting_files_selection" || st.status == "magnet_conversion") {
                // the file list can take a moment
                var n = 0
                while (n < 6 && st.files.isEmpty() && st.status == "magnet_conversion") {
                    delay(700); st = info(id); n++
                }
                val f = pickVideoFile(st.files, filenameHint)
                if (f != null) {
                    val sc = call("POST", "/torrents/selectFiles/$id", mapOf("files" to f.id.toString()))
                    if (sc.code == 451) { delete(hash); return RDResult.Blocked }
                    st = info(id)
                }
            }
            when (st.status) {
                "downloaded" -> {
                    val link = st.links.firstOrNull() ?: return RDResult.Failed("بدون رابط")
                    val u = call("POST", "/unrestrict/link", mapOf("link" to link))
                    if (u.code == 451) { delete(hash); return RDResult.Blocked }
                    val uo = u.json.obj()
                    val dl = uo?.get("download").text()
                    if (dl.isNullOrEmpty()) return RDResult.Failed("فك الرابط فشل (${u.code})")
                    RDResult.Ready(dl, uo?.get("filename").text() ?: "", (uo?.get("filesize").num() ?: 0.0).toLong())
                }
                "magnet_error", "error", "virus", "dead" -> {
                    delete(hash); RDResult.Failed("التورنت ميت", dead = true)
                }
                else -> {
                    val d = RDResult.Downloading(id, st.progress, st.speed, st.status)
                    if (!keepIfDownloading) delete(hash)
                    d
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            RDResult.Failed("الريل ديبريد ما رد")
        }
    }

    /** True when this session already has an RD torrent for [hash] (resolve will not add a new one). */
    fun hasJob(hash: String): Boolean = jobs.containsKey(hash)

    /** Removes a torrent this app added. */
    suspend fun delete(hash: String) {
        val id = jobs.remove(hash) ?: return
        try { call("DELETE", "/torrents/delete/$id") } catch (e: CancellationException) { throw e } catch (e: Exception) { }
    }
}
