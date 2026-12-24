package com.favlib.tv.watch

import com.favlib.tv.data.AddonEntry
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WMeta
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlin.coroutines.cancellation.CancellationException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Stremio add-on protocol (same as Nuvio): manifest → catalog → meta → stream. Port of FavCore/Addons.swift + App/Watch.swift.

// ---------- tolerant JSON helpers (bad add-on JSON must never crash) ----------

internal fun JsonElement?.obj(): JsonObject? = this as? JsonObject
internal fun JsonElement?.arr(): JsonArray? = this as? JsonArray

/** String or number as text (iOS `JSONValue.text`). */
internal fun JsonElement?.text(): String? {
    val p = this as? JsonPrimitive ?: return null
    if (p is JsonNull) return null
    return p.content
}

/** Strict string (iOS `JSONValue.string`). */
internal fun JsonElement?.str(): String? {
    val p = this as? JsonPrimitive ?: return null
    if (p is JsonNull || !p.isString) return null
    return p.content
}

internal fun JsonElement?.bool(): Boolean? {
    val p = this as? JsonPrimitive ?: return null
    if (p is JsonNull) return null
    return p.booleanOrNull
}

internal fun JsonElement?.num(): Double? {
    val p = this as? JsonPrimitive ?: return null
    if (p is JsonNull) return null
    return p.doubleOrNull
}

internal fun JsonElement?.strings(): List<String> = arr()?.mapNotNull { it.str() } ?: emptyList()

internal fun shortHash(s: String): String {
    val d = MessageDigest.getInstance("SHA-256").digest(s.toByteArray(Charsets.UTF_8))
    val sb = StringBuilder()
    for (i in 0 until 8) sb.append(String.format(Locale.US, "%02x", d[i].toInt() and 0xff))
    return sb.toString()
}

// ---------- models ----------

data class AddonCatalog(
    val type: String,
    val id: String,
    val name: String,
    val searchable: Boolean,
    val searchRequired: Boolean,
    val genres: List<String>,
    val supportsSkip: Boolean = false,
    /** Extras the catalog cannot answer without (extraRequired / isRequired). */
    val requiredExtras: List<String> = emptyList(),
) {
    /** Browse without a search (no required extra). */
    val browsable: Boolean get() = requiredExtras.isEmpty() && !searchRequired
    /** Usable for search: supports search and requires nothing else. */
    val searchUsable: Boolean get() = searchable && requiredExtras.all { it == "search" }
}

class AddonManifest(
    val id: String,
    val name: String,
    val version: String,
    val logo: String,
    val description: String,
    val types: List<String>,
    val idPrefixes: List<String>,
    /** resource → (types, id prefixes); empty = everything. */
    val resources: Map<String, Pair<List<String>, List<String>>>,
    val catalogs: List<AddonCatalog>,
) {
    /** Does the add-on support this resource for this type and id? */
    fun supports(resource: String, type: String, id: String): Boolean {
        val r = resources[resource] ?: return false
        val ts = r.first.ifEmpty { types }
        val ps = r.second.ifEmpty { idPrefixes }
        if (ts.isNotEmpty() && type !in ts) return false
        if (ps.isNotEmpty() && ps.none { id.startsWith(it) }) return false
        return true
    }

    companion object {
        fun parse(o: JsonObject?): AddonManifest? {
            if (o == null) return null
            val id = o["id"].text()
            if (id.isNullOrEmpty()) return null
            val res = LinkedHashMap<String, Pair<List<String>, List<String>>>()
            for (r in o["resources"].arr() ?: JsonArray(emptyList())) {
                val s = r.str()
                if (s != null) { res[s] = Pair(emptyList(), emptyList()); continue }
                val ro = r.obj() ?: continue
                val n = ro["name"].text() ?: continue
                res[n] = Pair(ro["types"].strings(), ro["idPrefixes"].strings())
            }
            val cats = (o["catalogs"].arr() ?: JsonArray(emptyList())).mapNotNull { c ->
                val co = c.obj() ?: return@mapNotNull null
                val t = co["type"].text() ?: return@mapNotNull null
                val cid = co["id"].text() ?: return@mapNotNull null
                val extras = co["extra"].arr()?.mapNotNull { it.obj() } ?: emptyList()
                val search = extras.firstOrNull { it["name"].text() == "search" }
                val legacy = co["extraSupported"].strings().contains("search")
                val req = co["extraRequired"].strings()
                val mustHave = LinkedHashSet(req)
                for (x in extras) if (x["isRequired"].bool() == true) x["name"].text()?.let { mustHave.add(it) }
                val genreOpts = extras.firstOrNull { it["name"].text() == "genre" }?.get("options").arr()
                val genres = (genreOpts ?: co["genres"].arr())?.mapNotNull { it.str() } ?: emptyList()
                AddonCatalog(
                    type = t, id = cid, name = co["name"].text() ?: cid,
                    searchable = search != null || legacy,
                    searchRequired = search?.get("isRequired").bool() == true || req.contains("search"),
                    genres = genres,
                    supportsSkip = extras.any { it["name"].text() == "skip" } || co["extraSupported"].strings().contains("skip"),
                    requiredExtras = mustHave.toList(),
                )
            }
            return AddonManifest(
                id = id,
                name = o["name"].text() ?: id,
                version = o["version"].text() ?: "",
                logo = o["logo"].text() ?: "",
                description = o["description"].text() ?: "",
                types = o["types"].strings(),
                idPrefixes = o["idPrefixes"].strings(),
                resources = res,
                catalogs = cats,
            )
        }
    }
}

/** Add-on base URL: without /manifest.json at the end. */
fun addonBase(manifestURL: String): String {
    var s = manifestURL.trim()
    if (s.startsWith("stremio://")) s = "https://" + s.substring("stremio://".length)
    if (s.endsWith("/manifest.json")) s = s.substring(0, s.length - "/manifest.json".length)
    while (s.endsWith("/")) s = s.dropLast(1)
    return s
}

// URL path encoding: like iOS urlPathAllowed minus "/?&=#".
private const val PATH_SAFE = "-._~!$'()*,;:@"

private fun enc(s: String): String {
    val sb = StringBuilder()
    for (b in s.toByteArray(Charsets.UTF_8)) {
        val c = b.toInt() and 0xff
        val ch = c.toChar()
        if (c < 0x80 && (ch.isLetterOrDigit() || PATH_SAFE.indexOf(ch) >= 0)) sb.append(ch)
        else sb.append('%').append(String.format(Locale.US, "%02X", c))
    }
    return sb.toString()
}

// extra values (search / genre) like Stremio's encodeURIComponent: «+», «&», «/» are encoded (a raw «+» turns into a space).
private const val EXTRA_SAFE = "-_.!~*'()"

internal fun encExtra(s: String): String {
    val sb = StringBuilder()
    for (b in s.toByteArray(Charsets.UTF_8)) {
        val c = b.toInt() and 0xff
        val ch = c.toChar()
        if (c < 0x80 && (ch in 'a'..'z' || ch in 'A'..'Z' || ch in '0'..'9' || EXTRA_SAFE.indexOf(ch) >= 0)) sb.append(ch)
        else sb.append('%').append(String.format(Locale.US, "%02X", c))
    }
    return sb.toString()
}

fun addonCatalogURL(base: String, c: AddonCatalog, search: String? = null, skip: Int = 0, genre: String? = null): String {
    val extra = ArrayList<String>()
    if (!search.isNullOrEmpty()) extra.add("search=" + encExtra(search))
    if (!genre.isNullOrEmpty()) extra.add("genre=" + encExtra(genre))
    if (skip > 0) extra.add("skip=$skip")
    val tail = if (extra.isEmpty()) "" else "/" + extra.joinToString("&")
    return "$base/catalog/${enc(c.type)}/${enc(c.id)}$tail.json"
}

fun addonMetaURL(base: String, type: String, id: String): String = "$base/meta/${enc(type)}/${enc(id)}.json"
fun addonStreamURL(base: String, type: String, id: String): String = "$base/stream/${enc(type)}/${enc(id)}.json"

data class AddonMeta(
    val id: String,
    val type: String = "movie",
    val name: String = "",
    val poster: String = "",
    val background: String = "",
    val logo: String = "",
    val description: String = "",
    val releaseInfo: String = "",
    val posterShape: String = "",
    val cast: List<String> = emptyList(),
    val genres: List<String> = emptyList(),
    val runtime: String = "",
) {
    fun toWMeta(): WMeta = WMeta(
        id = id, type = type, name = name, poster = poster, background = background,
        releaseInfo = releaseInfo, posterShape = posterShape, description = description, cast = cast,
    )

    companion object {
        fun from(w: WMeta): AddonMeta = AddonMeta(
            id = w.id, type = w.type, name = w.name, poster = w.poster, background = w.background,
            description = w.description, releaseInfo = w.releaseInfo, posterShape = w.posterShape, cast = w.cast,
        )

        /** [defaultType]: the catalog type — some add-ons omit «type» per item, and streams must be asked with that type. */
        fun parse(v: JsonElement?, defaultType: String = "movie"): AddonMeta? {
            val o = v.obj() ?: return null
            val id = o["id"].text()
            if (id.isNullOrEmpty()) return null
            val released = o["released"].text()?.take(10)
            // modern Stremio: cast in links (category «Cast») instead of the deprecated cast field
            val cast = ArrayList(o["cast"].strings())
            o["links"].arr()?.forEach { l ->
                val lo = l.obj() ?: return@forEach
                if ((lo["category"].text() ?: "").lowercase() == "cast") {
                    val n = lo["name"].text()?.trim()
                    if (!n.isNullOrEmpty() && n !in cast) cast.add(n)
                }
            }
            val t = o["type"].text()?.trim().orEmpty()
            return AddonMeta(
                id = id,
                type = t.ifEmpty { defaultType.ifEmpty { "movie" } },
                name = (o["name"].text() ?: id).trim(),
                poster = o["poster"].text() ?: "",
                background = o["background"].text() ?: "",
                logo = o["logo"].text() ?: "",
                description = o["description"].text() ?: "",
                releaseInfo = o["releaseInfo"].text() ?: released ?: "",
                posterShape = o["posterShape"].text() ?: "",
                cast = cast,
                genres = (o["genres"].arr() ?: o["genre"].arr())?.mapNotNull { it.str() } ?: emptyList(),
                runtime = o["runtime"].text() ?: "",
            )
        }
    }
}

private val RE_SIZE = Regex("(\\d+(?:[.,]\\d+)?)\\s*(GB|MB|GiB|MiB)", RegexOption.IGNORE_CASE)

data class AddonStream(
    /** Add-on manifest URL this stream came from. */
    val addon: String,
    val name: String,
    val title: String,
    val url: String,
    val infoHash: String,
    val externalUrl: String,
    val notWebReady: Boolean,
    val headers: Map<String, String>,
    val filename: String,
    val size: Long,
    /** File index inside the torrent (Stremio fileIdx, 0-based) — packs with several works. */
    val fileIdx: Int? = null,
) {
    /** Short stable id (safe in navigation routes). */
    val id: String = shortHash(addon + "|" + (url.ifEmpty { infoHash + externalUrl }) + "|" + title)

    /** Direct http(s) link (a raw torrent without debrid is not playable). */
    val playable: Boolean get() = url.startsWith("http://") || url.startsWith("https://")

    /** Torrent info-hash (field or 40 hex chars inside the URL). */
    val hash: String? = torrentHash(infoHash, url)

    /** Resolution from name/title/file name. */
    val resolution: Int = run {
        val s = ("$name $title $filename").lowercase()
        when {
            s.contains("2160") || s.contains("4k") || s.contains("uhd") -> 2160
            s.contains("1440") -> 1440
            s.contains("1080") || s.contains("fhd") || s.contains("full hd") -> 1080
            s.contains("720") -> 720
            s.contains("480") || s.contains("sd") -> 480
            else -> 0
        }
    }

    /** Size in bytes: from behaviorHints or from text like «💾 2.4 GB». */
    val bytes: Long = run {
        if (size > 0) size
        else {
            val m = RE_SIZE.find("$title $name")
            val n = m?.groupValues?.get(1)?.replace(',', '.')?.toDoubleOrNull()
            if (m == null || n == null) 0L
            else {
                val unit = m.groupValues[2].lowercase()
                (n * (if (unit.startsWith("g")) 1_073_741_824.0 else 1_048_576.0)).toLong()
            }
        }
    }

    /** Ready on the debrid (common add-on markers: ⚡ / [RD+] / Instant / Cached). */
    val cached: Boolean = run {
        val s = "$name $title"
        val l = s.lowercase()
        if (l.contains("uncached") || l.contains("not cached")) false
        else s.contains("⚡") || s.contains("RD+") || s.contains("[RD]") || l.contains("instant") || l.contains("cached") || s.contains("✅")
    }

    /** Needs a debrid download first (the add-on would serve a «Caching on your debrid» clip). */
    val notCached: Boolean = run {
        if (cached) false
        else {
            val s = "$name $title".lowercase()
            listOf("download", "⬇", "⏬", "⏳", "uncached", "not cached", "[rd-]", "rd-dl").any { s.contains(it) }
        }
    }

    companion object {
        fun parse(v: JsonElement?, addon: String): AddonStream? {
            val o = v.obj() ?: return null
            val bh = o["behaviorHints"].obj()
            val h = LinkedHashMap<String, String>()
            // some add-ons (Nuvio) put headers straight in «headers»; proxyHeaders wins
            for (src in listOf(o["headers"].obj(), bh?.get("headers").obj(), bh?.get("proxyHeaders").obj()?.get("request").obj())) {
                src?.forEach { (k, value) -> value.text()?.takeIf { it.isNotEmpty() }?.let { h[k] = it } }
            }
            val fi = o["fileIdx"].num()?.takeIf { it.isFinite() && it >= 0 && it < 100_000 }?.toInt()
            val url = o["url"].text() ?: ""
            val infoHash = o["infoHash"].text() ?: ""
            val externalUrl = o["externalUrl"].text() ?: ""
            if (url.isEmpty() && externalUrl.isEmpty() && infoHash.isEmpty()) return null
            return AddonStream(
                addon = addon,
                name = (o["name"].text() ?: "").trim(),
                title = (o["title"].text() ?: o["description"].text() ?: "").trim(),
                url = url,
                infoHash = infoHash,
                externalUrl = externalUrl,
                notWebReady = bh?.get("notWebReady").bool() ?: false,
                headers = h,
                filename = bh?.get("filename").text() ?: "",
                size = (bh?.get("videoSize").num() ?: 0.0).toLong(),
                fileIdx = fi,
            )
        }
    }
}

// ---------- HTTP ----------

/** [url] = the final URL after redirects. */
class HttpText(val code: Int, val body: String, val url: String = "")

/** Suspends on an OkHttp call; cancelling the coroutine cancels the call. Body is read off the main thread. */
internal suspend fun fetchText(client: OkHttpClient, req: Request, maxBytes: Long = 8L * 1024 * 1024): HttpText =
    suspendCancellableCoroutine { cont ->
        val call = client.newCall(req)
        cont.invokeOnCancellation { try { call.cancel() } catch (_: Throwable) { } }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (cont.isActive) cont.resumeWithException(e)
            }

            override fun onResponse(call: Call, response: Response) {
                val result = try {
                    response.use { r -> HttpText(r.code, readLimited(r, maxBytes), r.request.url.toString()) }
                } catch (e: Throwable) {
                    if (cont.isActive) cont.resumeWithException(if (e is IOException) e else IOException(e.toString()))
                    return
                }
                if (cont.isActive) cont.resume(result)
            }
        })
    }

private fun readLimited(r: Response, maxBytes: Long): String {
    val body = r.body ?: return ""
    val src = body.source()
    src.request(maxBytes + 1)
    if (src.buffer.size > maxBytes) throw IOException("response too large")
    return src.buffer.readUtf8()
}

object AddonClient {
    const val UA = "Mozilla/5.0 (Linux; Android 11; TV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36 FavoritesTV"

    val http: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .callTimeout(30, TimeUnit.SECONDS)
        .connectionPool(ConnectionPool(6, 2, TimeUnit.MINUTES))
        // the TV ran out of threads (pthread_create OOM) with many searches at once: cap parallel calls
        .dispatcher(okhttp3.Dispatcher().apply { maxRequests = 16; maxRequestsPerHost = 4 })
        .retryOnConnectionFailure(true)
        .addInterceptor(com.favlib.tv.data.DemoWall).addNetworkInterceptor(com.favlib.tv.data.DemoWall)   // redirects too
        .build()

    val jsonFmt = Json { ignoreUnknownKeys = true; isLenient = true; coerceInputValues = true }

    /** GET + parse JSON. Throws IOException on network/HTTP errors. */
    suspend fun json(url: String): JsonElement {
        val req = try {
            Request.Builder().url(url).header("Accept", "application/json").header("User-Agent", UA).get().build()
        } catch (e: IllegalArgumentException) {
            throw IOException("bad url")
        }
        val r = fetchText(http, req)
        if (r.code !in 200..299) throw IOException("HTTP ${r.code}")
        return withContext(Dispatchers.Default) {
            try { jsonFmt.parseToJsonElement(r.body) } catch (e: Exception) { throw IOException("bad json") }
        }
    }

    suspend fun metas(url: String): List<AddonMeta> = try {
        json(url).obj()?.get("metas").arr()?.mapNotNull { AddonMeta.parse(it) } ?: emptyList()
    } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }

    class Timed(val addon: String, val ok: Boolean, val ms: Double, val metas: List<AddonMeta>)

    /** [metas] with timing and success (for add-on health). */
    suspend fun timedMetas(addon: String, url: String, type: String = "movie"): Timed {
        val t0 = System.nanoTime()
        return try {
            val v = json(url)
            val l = v.obj()?.get("metas").arr()?.mapNotNull { AddonMeta.parse(it, type) } ?: emptyList()
            Timed(addon, true, (System.nanoTime() - t0) / 1e6, l)
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            Timed(addon, false, 0.0, emptyList())
        }
    }

    suspend fun streams(addon: String, url: String): List<AddonStream> = try {
        json(url).obj()?.get("streams").arr()?.mapNotNull { AddonStream.parse(it, addon) } ?: emptyList()
    } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
}

/** Runs [f] over [xs] with at most [limit] at the same time. Results keep input order. */
suspend fun <T, R> boundedMap(xs: List<T>, limit: Int, f: suspend (T) -> R): List<R> = coroutineScope {
    val sem = Semaphore(maxOf(1, limit))
    xs.map { x -> async { sem.withPermit { f(x) } } }.awaitAll()
}

// ---------- manifests of the add-ons synced from the phone ----------

object Addons {
    private val manifests = ConcurrentHashMap<String, AddonManifest>()
    private val errors = ConcurrentHashMap<String, String>()

    fun enabled(): List<AddonEntry> =
        Graph.watch.addons.value.filter { it.on && (it.url.startsWith("http") || it.url.startsWith("stremio://")) }

    fun manifest(url: String): AddonManifest? = manifests[url]
    fun error(url: String): String? = errors[url]
    fun base(url: String): String = addonBase(url)

    /** Display name: manifest name or host. */
    fun name(url: String): String = manifests[url]?.name ?: try {
        java.net.URI(addonBase(url)).host ?: url
    } catch (e: Exception) { url }

    private fun manifestURL(url: String): String {
        val b = addonBase(url)
        return "$b/manifest.json"
    }

    /** Fetches missing manifests (or all when [force]); at most ~8 s. */
    suspend fun refresh(entries: List<AddonEntry> = enabled(), force: Boolean = false) {
        val todo = entries.filter { force || manifests[it.url] == null }
        if (todo.isEmpty()) return
        withTimeoutOrNull(8_000) {
            boundedMap(todo, 6) { e ->
                try {
                    val m = AddonManifest.parse(AddonClient.json(manifestURL(e.url)).obj())
                    if (m != null) { manifests[e.url] = m; errors.remove(e.url) } else errors[e.url] = "manifest غير صالح"
                } catch (ce: CancellationException) {
                    throw ce
                } catch (ex: Exception) {
                    errors[e.url] = ex.message ?: "ما ردت"
                }
            }
        }
    }
}

// ---------- add-on health (in memory) ----------

object AddonHealth {
    private class H(var ok: Int = 0, var fail: Int = 0, var ms: Double = 0.0, var playOK: Int = 0, var playFail: Int = 0, var streak: Int = 0)

    private val h = ConcurrentHashMap<String, H>()

    fun record(addon: String, ok: Boolean, ms: Double) {
        val x = h.getOrPut(addon) { H() }
        synchronized(x) {
            if (ok) {
                x.ok += 1
                x.streak = 0
                x.ms = if (x.ms == 0.0) ms else x.ms * 0.8 + ms * 0.2
            } else {
                x.fail += 1
                x.streak += 1
            }
            Unit
        }
    }

    fun play(addon: String, ok: Boolean) {
        if (addon.isEmpty()) return
        val x = h.getOrPut(addon) { H() }
        synchronized(x) {
            if (ok) { x.playOK += 1 } else { x.playFail += 1 }
            Unit
        }
    }

    /** 0…1 per add-on: how often its links actually played. */
    fun playScores(): Map<String, Double> = h.mapValues { (_, x) -> (x.playOK + 1).toDouble() / (x.playOK + x.playFail + 2).toDouble() }
}
