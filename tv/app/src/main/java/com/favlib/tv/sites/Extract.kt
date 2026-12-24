package com.favlib.tv.sites

import android.net.Uri
import android.util.Log
import com.favlib.tv.watch.fetchText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

private fun JsonElement?.obj(): JsonObject? = this as? JsonObject
private fun JsonObject.str(k: String): String = (this[k] as? JsonPrimitive)?.contentOrNull ?: ""

/** A direct video link read from a site's page, with the headers its CDN expects. */
data class SiteMedia(
    val url: String,
    val headers: Map<String, String>,
    /** Height in lines (0 = unknown); an HLS master counts as adaptive. */
    val quality: Int = 0,
    val hls: Boolean = false,
    /** Captured from the page in a WebView: the WebView's cookies go with every request (see SiteVideoPlayer). */
    val web: Boolean = false,
    /** The site's own pictures along the video, for ◀ ▶. */
    val story: List<StoryFrame> = emptyList(),
) {
    val label: String get() = when {
        hls && quality == 0 -> "تلقائي"
        quality > 0 -> "${quality}p"
        else -> ""
    }

    /** The client its requests go through: the site's cookie jar, and the WebView's cookies when a page there gave the link. */
    internal fun client(): okhttp3.OkHttpClient {
        val b = Sites.http.newBuilder().callTimeout(0, java.util.concurrent.TimeUnit.SECONDS).readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
        if (web) b.addNetworkInterceptor { chain ->
            val req = chain.request()
            val wc = runCatching { android.webkit.CookieManager.getInstance().getCookie(req.url.toString()) }.getOrNull()
            if (wc.isNullOrBlank()) chain.proceed(req)
            else chain.proceed(req.newBuilder().header("Cookie", Capture.mergeCookies(req.header("Cookie"), wc)).build())
        }
        return b.build()
    }
}

/** One link found in a page before choosing. */
data class MediaCand(val url: String, val quality: Int, val hls: Boolean)

/**
 * Reads the direct mp4/HLS link of a site video the way the site's own player finds it
 * (the same public data yt-dlp's extractors read): Eporner's xhr API, the Pornhub network's mediaDefinitions,
 * XVideos/XNXX html5player calls, SpankBang stream_data, xHamster initials, KVS flashvars (PornTrex, PornHat),
 * 4tube's token API, and the player iframe (HQporner). Nothing is downloaded: the link goes to the player.
 * Every parser is pure (unit-tested); [resolve] does the network part.
 */
object Extract {
    private const val TAG = "FavExtract"
    /** The TV decodes 1080p well; higher costs memory and bandwidth for nothing on this screen. */
    const val MAX_HEIGHT = 1080

    /** Site page (or its embed) → the page that carries the player data. */
    fun watchUrl(page: String): String = watchPage(page)

    /**
     * Embed page → the video's own page (pure, no android types). The search APIs hand out embeds: Eporner
     * (`/embed/ID/` → `/video-ID/`), Pornhub (`/embed/ID` → `view_video.php?viewkey=ID`), RedTube
     * (`embed.redtube.com/?id=N` → `www.redtube.com/N`, as yt-dlp reads it). YouPorn and SpankBang embeds are mapped too
     * (`/embed/N` → `/watch/N/`, `/ID/embed/` → `/ID/video/`). Anything else is returned as it is.
     */
    fun watchPage(page: String): String {
        val host = Capture.host(page)
        if (host.isEmpty()) return page
        val rest = page.substringAfter("://").substringAfter('/', "")
        val path = "/" + rest.substringBefore('?').substringBefore('#')
        val query = rest.substringAfter('?', "").substringBefore('#')
        val base = Sites.baseDomain(host)
        RE_EMBED.find(path)?.let { m ->
            val id = m.groupValues[1]
            when (base) {
                "eporner.com" -> return "https://www.eporner.com/video-$id/"
                "pornhub.com", "pornhub.org" -> return "https://www.$base/view_video.php?viewkey=$id"
                "youporn.com" -> if (id.all(Char::isDigit)) return "https://www.youporn.com/watch/$id/"
                "redtube.com" -> if (id.all(Char::isDigit)) return "https://www.redtube.com/$id"
            }
        }
        if (host == "embed.redtube.com") {
            val id = query.split('&').firstOrNull { it.startsWith("id=") }?.removePrefix("id=").orEmpty()
            if (id.isNotEmpty() && id.all(Char::isDigit)) return "https://www.redtube.com/$id"
        }
        if (base == "spankbang.com") RE_SB_EMBED.find(path)?.let { return "https://spankbang.com/${it.groupValues[1]}/video/" }
        return page
    }

    private val RE_EMBED = Regex("""^/embed/([A-Za-z0-9]+)""")
    private val RE_SB_EMBED = Regex("""^/([a-z0-9]{3,10})/embed/?$""")

    /**
     * The pages the capture WebView tries, in order (the second only when the first loaded but showed no video).
     * RedTube's embed player waits for a click and asks almost nothing (owner's diag: 9 requests, no link), so its full
     * video page goes first; other embeds are lighter and go first, the full page is the fallback.
     */
    fun capturePages(page: String): List<String> {
        val watch = watchPage(page)
        if (watch == page) return listOf(page)
        return if (Sites.baseDomain(Capture.host(page)) == "redtube.com") listOf(watch, page) else listOf(page, watch)
    }

    fun supports(page: String): Boolean = Uri.parse(page).host?.let { Sites.byHost(it) } != null

    /** Network: reads the page and returns the best playable link (≤ 1080p), or null → the web player. */
    suspend fun resolve(page: String): SiteMedia? = quick(page).media

    /**
     * What the app's own fetch of the page gave: a playable link, or why not. [net] = the route to the site failed
     * (DNS / connect / TLS / reset / timeout / HTTP block / challenge / redirected off the site), null = the page was read
     * (then [media] == null means the parsers found nothing in it). [ms] = how long it took.
     * [trace] = what each step got, for the diag line ("www.redtube.com/123 200 312KB ph(defs=0) gen=0 title=…").
     * [pageFail] = the page read is an age / ID wall or a block page (its text says so).
     */
    class Quick(
        val media: SiteMedia?, val net: NetFail?, val ms: Long, val cands: Int = 0,
        val trace: String = "", val pageFail: CaptureFail? = null,
    ) {
        /** Short form for the diag line. */
        val diag: String get() = when { media != null -> "ok"; net != null -> net.name.lowercase(); else -> "none($cands)" }
    }

    /**
     * Like [resolve], with the reason. Parsing runs off the main thread (pages are up to a few MB).
     * Reads the video's own page ([watchPage]) and, when that gives no link, the embed it came from.
     */
    suspend fun quick(page: String, limitMs: Long = 15_000, /** The smallest usable picture instead of the best. */ small: Boolean = false): Quick {
        val t0 = System.currentTimeMillis()
        fun ms() = System.currentTimeMillis() - t0
        val host = Uri.parse(page).host ?: return Quick(null, null, 0)
        val def = Sites.byHost(host) ?: return Quick(null, null, 0, trace = "no-extractor")
        val urls = listOf(watchUrl(page), page).distinct()
        val trace = ArrayList<String>()
        var pageFail: CaptureFail? = null
        var total = 0
        return withTimeoutOrNull(limitMs) {
            withContext(Dispatchers.IO) {
                for (watch in urls) {
                    try {
                        val res = Sites.fetchRaw(watch, referer = def.base + "/")
                        val finalHost = Uri.parse(res.url).host ?: host
                        val step = StringBuilder(Sites.hostPath(res.url.ifEmpty { watch })).append(' ').append(res.code)
                            .append(' ').append(res.body.length / 1024).append("KB")
                        // the network sent the page to a filter page (another domain that isn't a filter = a mirror: read it)
                        if (Sites.byHost(finalHost) == null && Capture.looksLikeBlockHost(finalHost)) {
                            Log.w(TAG, "extract off-site site=${def.id} to=${Sites.baseDomain(finalHost)}")
                            trace += "$step off-site"
                            return@withContext Quick(null, NetFail.OFF_SITE, ms(), trace = trace.joinToString(" | "))
                        }
                        Sites.checkCode(res)   // 403/429/451/503 and challenges → the route is refused (thrown)
                        if (res.code !in 200..299) { trace += step.toString(); continue }   // 404 on the full page: try the embed
                        val title = pageTitle(res.body)
                        val text = if (res.body.length < 400_000) pageText(res.body) else ""
                        // a tiny national block page answered with 200
                        val pf = Capture.classifyPage(title, text)
                        if (res.body.length < 20_000 && pf == CaptureFail.BLOCKED) {
                            trace += "$step block-page"
                            return@withContext Quick(null, NetFail.HTTP_BLOCK, ms(), trace = trace.joinToString(" | "))
                        }
                        val at = res.url.ifEmpty { watch }
                        val t = StringBuilder()
                        val cands = candidates(def, at, res.body, t)
                        total += cands.size
                        step.append(' ').append(t)
                        if (title.isNotEmpty()) step.append(" title=").append(title.take(30))
                        trace += step.toString()
                        val best = if (small) pickSmall(cands) else pick(cands)
                        if (best == null) {
                            if (pf != null && pageFail == null) pageFail = pf
                            continue
                        }
                        val url = absolute(best.url, at)
                        val ref = frames.remove(at) ?: at
                        return@withContext Quick(SiteMedia(url, headersFor(url, ref), best.quality, best.hls, story = if (small) emptyList() else withTimeoutOrNull(3_000) { Story.read(res.body, at) }.orEmpty()), null, ms(), cands.size,
                            trace.joinToString(" | "))
                    } catch (e: CancellationException) { throw e } catch (e: Exception) {
                        val f = Capture.netFail(e)
                        Log.w(TAG, "extract failed site=${def.id} cause=${e.javaClass.simpleName} net=$f")
                        trace += Sites.hostPath(watch) + " " + f.name.lowercase()
                        // a refused or dead route won't answer for the embed either
                        if (f != NetFail.OTHER) return@withContext Quick(null, f, ms(), trace = trace.joinToString(" | "))
                    }
                }
                Quick(null, null, ms(), total, trace.joinToString(" | "), pageFail)
            }
        } ?: Quick(null, NetFail.TIMEOUT, ms(), trace = (trace + "timeout").joinToString(" | "))
    }

    private val RE_PAGE_TITLE = Regex("""(?is)<title[^>]*>(.*?)</title>""")
    private val RE_SCRIPTS = Regex("""(?is)<(script|style|noscript)[^>]*>.*?</\1>""")
    private val RE_ANY_TAG = Regex("""(?s)<[^>]+>""")

    internal fun pageTitle(html: String): String =
        RE_PAGE_TITLE.find(html.take(200_000))?.groupValues?.get(1)?.let { Sites.unescape(it) }.orEmpty().take(80)

    /** The page's visible text, roughly (scripts and tags dropped), first 3000 characters: for [Capture.classifyPage]. */
    internal fun pageText(html: String): String {
        val body = html.substringAfter("<body", html)
        return Sites.unescape(body.take(300_000).replace(RE_SCRIPTS, " ").replace(RE_ANY_TAG, " ")).take(3000)
    }

    /** The site's own parser over a page's HTML (read by us, or the live page from the capture WebView), then generic. */
    internal suspend fun candidates(def: SiteDef?, watch: String, html: String, trace: StringBuilder? = null): List<MediaCand> {
        if (def == null) {
            val gen = generic(html)
            trace?.append("gen=")?.append(gen.size)
            return gen
        }
        val own = when (def.media) {
            SiteMediaKind.EPORNER -> eporner(watch, html)
            SiteMediaKind.PH_NETWORK -> phNetwork(watch, html, trace)
            SiteMediaKind.XVIDEOS -> xvideos(html)
            SiteMediaKind.SPANKBANG -> spankbang(html)
            SiteMediaKind.XHAMSTER -> xhamster(html)
            SiteMediaKind.KVS -> kvs(html)
            SiteMediaKind.FOURTUBE -> fourtube(watch, html)
            SiteMediaKind.IFRAME -> iframe(watch, html)
            SiteMediaKind.GENERIC -> emptyList()
        }
        if (trace != null && def.media != SiteMediaKind.GENERIC) {
            if (trace.isNotEmpty()) trace.append(' ')
            trace.append(def.media.name.lowercase()).append('=').append(own.size)
        }
        if (own.isNotEmpty()) return own
        val gen = generic(html).ifEmpty { encodings(html) }.ifEmpty { playerConfig(watch, html) }.ifEmpty { if (def.media == SiteMediaKind.GENERIC) iframe(watch, html, own = true) else emptyList() }
        if (trace != null) trace.append(if (trace.isEmpty()) "gen=" else " gen=").append(gen.size)
        return gen
    }

    /** Headers the CDN wants: the page as Referer/Origin, the UA the page was read with, the site's cookies. */
    fun headersFor(media: String, referer: String): Map<String, String> {
        val origin = Uri.parse(referer).let { "${it.scheme ?: "https"}://${it.host ?: ""}" }
        val h = linkedMapOf("User-Agent" to Sites.DESKTOP_UA, "Referer" to referer, "Origin" to origin)
        val cookie = Sites.Jar.header(media)
        if (cookie.isNotEmpty() && Uri.parse(media).host?.let { Sites.byHost(it) } != null) h["Cookie"] = cookie
        return h
    }

    /** Best ≤ 1080p; same height → mp4 (seeks instantly) before HLS; unknown heights last, HLS master before unknown mp4. */
    internal fun pick(cands: List<MediaCand>): MediaCand? {
        val ok = cands.filter { it.url.startsWith("http") || it.url.startsWith("//") || it.url.startsWith("/") }
            .filterNot { bad(it.url) }
        if (ok.isEmpty()) return null
        fun rank(c: MediaCand): Int = when {
            c.quality in 1..MAX_HEIGHT -> c.quality * 10 + if (c.hls) 0 else 1
            c.quality > MAX_HEIGHT -> 5 - c.quality / 1000       // 4K only when nothing else
            c.hls -> 7_000                                         // adaptive master: the player picks (≈ 720p)
            else -> 3_000                                          // unknown mp4 (≈ 360/480p)
        }
        return ok.maxByOrNull { rank(it) }
    }

    /** The smallest picture still fit for [Recognize] (240 lines or more), an mp4 before HLS. */
    internal fun pickSmall(cands: List<MediaCand>): MediaCand? =
        cands.filter { it.quality in 240..720 && !it.hls && pick(listOf(it)) != null }.minByOrNull { it.quality } ?: pick(cands)

    /** Previews, thumbnails and ads are never the video. */
    private fun bad(u: String): Boolean {
        val l = u.lowercase()
        return listOf("preview", "thumb", "/tn/", "sprite", "teaser", "trailer", "/ads/", "advert", "vast", "doubleclick", "_small.mp4")
            .any { l.contains(it) }
    }

    internal fun absolute(u: String, page: String): String = when {
        u.startsWith("//") -> "https:$u"
        u.startsWith("/") -> Uri.parse(page).let { "https://${it.host}$u" }
        u.startsWith("http://") -> "https://" + u.removePrefix("http://")
        else -> u
    }

    private fun clean(u: String) = u.replace("\\/", "/").replace("\\u0026", "&").replace("\\u002F", "/").replace("\\u002f", "/")
        .replace("&amp;", "&").trim()

    private fun height(s: String): Int =
        Regex("""(?i)(\d{3,4})p""").find(s)?.groupValues?.get(1)?.toIntOrNull()
            ?: if (s.equals("4k", true)) 2160 else s.toIntOrNull() ?: 0

    // ── Eporner: hash in the page → xhr/video JSON with mp4 per quality and an HLS master ──

    /** "EP.video.player.hash" (32 hex) → the xhr hash: each 8-hex block in base 36. */
    internal fun epornerHash(h: String): String? {
        if (!Regex("^[0-9a-f]{32}$").matches(h)) return null
        return (0 until 32 step 8).joinToString("") { java.lang.Long.toString(h.substring(it, it + 8).toLong(16), 36) }
    }

    internal fun epornerParams(html: String): Pair<String, String>? {
        val hash = Regex("""hash\s*[:=]\s*["']([\da-f]{32})""").find(html)?.groupValues?.get(1) ?: return null
        val vid = Regex("""EP\.video\.player\.vid\s*=\s*["']([0-9A-Za-z]+)""").find(html)?.groupValues?.get(1)
            ?: Regex("""vid\s*[:=]\s*["']([0-9A-Za-z]{5,20})["']""").find(html)?.groupValues?.get(1) ?: return null
        return vid to hash
    }

    internal fun parseEpornerXhr(body: String): List<MediaCand> {
        val o = Sites.json(body).obj() ?: return emptyList()
        if ((o["available"] as? JsonPrimitive)?.contentOrNull == "false") return emptyList()
        val src = o["sources"].obj() ?: return emptyList()
        val out = ArrayList<MediaCand>()
        for ((kind, v) in src) {
            val group = v.obj() ?: continue
            for ((label, f) in group) {
                val u = f.obj()?.str("src") ?: continue
                if (!u.startsWith("http")) continue
                out += MediaCand(u, if (kind == "hls") 0 else height(label), kind == "hls")
            }
        }
        return out
    }

    private suspend fun eporner(page: String, html: String): List<MediaCand> {
        val (vid, hash) = epornerParams(html) ?: return emptyList()
        val x = epornerHash(hash) ?: return emptyList()
        val body = Sites.get("https://www.eporner.com/xhr/video/$vid?hash=$x&device=generic&domain=www.eporner.com&fallback=false&embed=false&supportedFormats=hls,mp4",
            referer = page, accept = "application/json")
        return parseEpornerXhr(body)
    }

    // ── Pornhub network (Pornhub, RedTube, YouPorn): mediaDefinitions; "remote" mp4 entries list the qualities ──

    /** The JSON array after `mediaDefinitions:` / `"mediaDefinition":` (bracket-matched, strings respected). */
    internal fun mediaDefinitions(html: String): JsonArray? {
        val m = Regex("""mediaDefinitions?["']?\s*[:=]\s*\[""").find(html) ?: return null
        val start = m.range.last
        val end = matchBracket(html, start) ?: return null
        return Sites.json(html.substring(start, end + 1)) as? JsonArray
    }

    /** Index of the bracket closing the one at [open] ('[' or '{'), skipping string contents. */
    internal fun matchBracket(s: String, open: Int): Int? {
        var depth = 0
        var i = open
        var quote: Char? = null
        val limit = minOf(s.length, open + 200_000)
        while (i < limit) {
            val c = s[i]
            if (quote != null) {
                if (c == '\\') i++ else if (c == quote) quote = null
            } else when (c) {
                '"', '\'' -> quote = c
                '[', '{' -> depth++
                ']', '}' -> { depth--; if (depth == 0) return i }
            }
            i++
        }
        return null
    }

    /** Entries with a quality (direct) and "remote" entries (a URL returning the list). */
    internal fun phEntries(defs: JsonArray): Pair<List<MediaCand>, List<String>> {
        val direct = ArrayList<MediaCand>()
        val remote = ArrayList<String>()
        for (e in defs) {
            val o = e.obj() ?: continue
            val u = clean(o.str("videoUrl"))
            if (u.isEmpty()) continue
            val format = o.str("format").lowercase()
            val q = (o["quality"] as? JsonPrimitive)?.contentOrNull?.let { height(it) } ?: 0
            val hls = format == "hls" || u.contains(".m3u8")
            // a link to the site's media API ("/media/hls?s=…", "get_media?s=…") answers with a JSON list, not a video:
            // every "hls" entry without a playlist link is one (RedTube; yt-dlp fetches it as JSON the same way)
            val viaApi = !u.contains(".m3u8") && (u.contains("get_media") || u.contains("/media/mp4") || u.contains("/media/hls"))
            if (o["quality"] is JsonArray || (o["remote"] as? JsonPrimitive)?.contentOrNull == "true" ||
                (format == "hls" && !u.contains(".m3u8")) || (viaApi && q == 0)) remote += u
            else direct += MediaCand(u, q, hls)
        }
        return direct to remote
    }

    private suspend fun phNetwork(page: String, html: String, trace: StringBuilder? = null): List<MediaCand> {
        var defs = mediaDefinitions(html)
        if (defs == null && page.contains("youporn.com")) {
            Regex("""/watch/(\d+)""").find(page)?.groupValues?.get(1)?.let { id ->
                defs = Sites.json(Sites.get("https://www.youporn.com/api/video/media_definitions/$id/", referer = page, accept = "application/json")) as? JsonArray
            }
        }
        val list = defs
        if (list == null) { trace?.append("defs=none"); return emptyList() }
        val (direct, remote) = phEntries(list)
        val out = ArrayList(direct)
        val codes = ArrayList<String>()
        for (r in remote.take(3)) {
            val res = runCatching { Sites.fetchRaw(absolute(r, page), referer = page, accept = "application/json") }.getOrNull()
            if (res == null) { codes += "x"; continue }
            val got = (Sites.json(res.body) as? JsonArray)?.let { phEntries(it).first }.orEmpty()
            codes += "${res.code}:${got.size}"
            out += got
        }
        trace?.append("defs=${list.size} direct=${direct.size}")?.append(if (codes.isEmpty()) "" else " remote=" + codes.joinToString(","))
        return out
    }

    // ── XVideos / XNXX ──

    /**
     * XVideos / XNXX watch page (confirmed format, same as yt-dlp's extractor): `html5player.setVideoHLS('…hls.m3u8')`,
     * `setVideoUrlHigh('…mp4')` (≈ 480p), `setVideoUrlLow('…mp4')` (≈ 240p). Older pages: `flv_url=` in flashvars.
     */
    internal fun xvideos(html: String): List<MediaCand> {
        val out = ArrayList<MediaCand>()
        Regex("""setVideoHLS\(\s*['"]([^'"]+)['"]""").find(html)?.let { out += MediaCand(clean(it.groupValues[1]), 0, true) }
        Regex("""setVideoUrlHigh\(\s*['"]([^'"]+)['"]""").find(html)?.let { out += MediaCand(clean(it.groupValues[1]), 480, false) }
        Regex("""setVideoUrlLow\(\s*['"]([^'"]+)['"]""").find(html)?.let { out += MediaCand(clean(it.groupValues[1]), 240, false) }
        if (out.isEmpty()) Regex("""flv_url=([^&'"]+)""").find(html)?.let {
            val u = runCatching { java.net.URLDecoder.decode(it.groupValues[1], "UTF-8") }.getOrDefault(it.groupValues[1])
            if (u.startsWith("http")) out += MediaCand(u, 0, u.contains(".m3u8"))
        }
        return out.filter { it.url.startsWith("http") || it.url.startsWith("//") }
    }

    // ── SpankBang: stream_data = {'240p': ['…mp4'], '720p': [...], 'm3u8': ['…']} ──

    internal fun spankbang(html: String): List<MediaCand> {
        val m = Regex("""stream_data\s*=\s*\{""").find(html) ?: return emptyList()
        val end = matchBracket(html, m.range.last) ?: return emptyList()
        val body = html.substring(m.range.last, end + 1)
        // keys: '240p'…'4k' (mp4), 'm3u8' (master), 'm3u8_720p' (a single-quality playlist)
        return Regex("""["'](\d{3,4}p|4k|m3u8(?:_\d{3,4}p|_4k)?)["']\s*:\s*\[\s*["']([^"']+)["']""").scan(body).map { e ->
            val k = e.groupValues[1]
            val hls = k.startsWith("m3u8")
            MediaCand(clean(e.groupValues[2]), if (k == "m3u8") 0 else height(k.removePrefix("m3u8_")), hls)
        }.filter { it.url.startsWith("http") || it.url.startsWith("//") }.toList()
    }

    // ── xHamster: window.initials → xplayerSettings.sources (hls.h264.url, standard.h264[{quality,url}]) ──

    internal fun xhamster(html: String): List<MediaCand> {
        val t = html.replace("\\/", "/")
        val at = t.indexOf("\"xplayerSettings\"").takeIf { it >= 0 } ?: t.indexOf("\"sources\"").takeIf { it >= 0 } ?: return emptyList()
        val s = t.substring(at, minOf(t.length, at + 60_000))
        val out = ArrayList<MediaCand>()
        Regex(""""hls"\s*:\s*\{\s*"h264"\s*:\s*\{[^{}]*?"url"\s*:\s*"(https://[^"]+)"""").find(s)?.let { out += MediaCand(it.groupValues[1], 0, true) }
        // newer layouts: "hls":{"url":"…"} or any master playlist inside the player settings
        if (out.isEmpty()) Regex(""""hls"\s*:\s*\{[^{}]*?"url"\s*:\s*"(https://[^"]+)"""").find(s)?.let { out += MediaCand(it.groupValues[1], 0, true) }
        if (out.isEmpty()) Regex("""https://[^"\s]+?\.m3u8[^"\s]*""").find(s)?.let { out += MediaCand(it.value, 0, true) }
        Regex("""\{[^{}]*?"quality"\s*:\s*"(\d{3,4})p"[^{}]*?\}""").scan(s).forEach { o ->
            Regex(""""url"\s*:\s*"(https://[^"]+)"""").find(o.value)?.let { u ->
                val url = u.groupValues[1]
                if (url.contains(".av1.") || url.contains("/av1/")) return@forEach   // the TV may not decode AV1
                out += MediaCand(url, o.groupValues[1].toIntOrNull() ?: 0, url.contains(".m3u8"))
            }
        }
        return out
    }

    // ── KVS (PornTrex, PornHat): flashvars video_url / video_alt_url{n} + their _text quality; "function/0/" links ──

    internal fun kvs(html: String): List<MediaCand> {
        val license = Regex("""license_code\s*:\s*['"](\$?[0-9]+)['"]""").find(html)?.groupValues?.get(1) ?: ""
        val urls = Regex("""(video_(?:alt_)?url\d*)\s*:\s*['"]([^'"]+)['"]""").scan(html).associate { it.groupValues[1] to it.groupValues[2] }
        val texts = Regex("""(video_(?:alt_)?url\d*)_text\s*:\s*['"]([^'"]*)['"]""").scan(html).associate { it.groupValues[1] to it.groupValues[2] }
        return urls.mapNotNull { (k, v) ->
            val real = kvsRealUrl(clean(v), license) ?: return@mapNotNull null
            if (!real.contains("get_file") && !real.contains(".mp4")) return@mapNotNull null
            MediaCand(real, height(texts[k] ?: real), false)
        }
    }

    /** KVS obfuscation (as in yt-dlp's `_kvs_get_real_url`): the 32-char hash in the path is shuffled with the license. */
    internal fun kvsRealUrl(videoUrl: String, license: String): String? {
        if (!videoUrl.startsWith("function/0/")) return videoUrl
        val token = kvsLicenseToken(license) ?: return null
        val url = videoUrl.removePrefix("function/0/")
        val schemeEnd = url.indexOf("://").takeIf { it > 0 } ?: return null
        val pathStart = url.indexOf('/', schemeEnd + 3).takeIf { it > 0 } ?: return null
        val queryStart = url.indexOf('?', pathStart).let { if (it < 0) url.length else it }
        val parts = url.substring(pathStart, queryStart).split('/').toMutableList()
        if (parts.size < 4 || parts[3].length < 32 || token.size < 32) return null
        val hash = parts[3].substring(0, 32)
        val idx = IntArray(32) { it }
        var accum = 0
        for (src in 31 downTo 0) {
            accum += token[src]
            val dest = (src + accum) % 32
            val tmp = idx[src]; idx[src] = idx[dest]; idx[dest] = tmp
        }
        parts[3] = idx.joinToString("") { hash[it].toString() } + parts[3].substring(32)
        return url.substring(0, pathStart) + parts.joinToString("/") + url.substring(queryStart)
    }

    internal fun kvsLicenseToken(license: String): IntArray? {
        val lic = license.replace("$", "")
        if (lic.length < 8 || !lic.all(Char::isDigit)) return null
        val values = lic.map { it - '0' }
        val mod = lic.replace('0', '1')
        val center = mod.length / 2
        val front = mod.substring(0, center + 1).toLongOrNull() ?: return null
        val back = mod.substring(center).toLongOrNull() ?: return null
        val m2 = (4 * kotlin.math.abs(front - back)).toString().take(center + 1)
        val out = ArrayList<Int>()
        for ((index, ch) in m2.withIndex()) {
            val cur = ch - '0'
            for (offset in 0 until 4) {
                val v = values.getOrNull(index + offset) ?: return null
                out += (v + cur) % 10
            }
        }
        return out.toIntArray()
    }

    // ── 4tube: data-id + data-quality buttons → POST token.4tube.com/{id}/desktop/{q+q} ──

    internal fun fourtubeParams(html: String): Pair<String, List<String>>? {
        val id = Regex("""<button[^>]+data-id=["'](\d+)["'][^>]+data-quality=""").find(html)?.groupValues?.get(1) ?: return null
        val qs = Regex("""<button[^>]+data-quality=["'](\d{3,4})["']""").scan(html).map { it.groupValues[1] }.distinct().toList()
        return if (qs.isEmpty()) null else id to qs
    }

    private suspend fun fourtube(page: String, html: String): List<MediaCand> {
        val (id, qs) = fourtubeParams(html) ?: return emptyList()
        val req = Request.Builder().url("https://token.4tube.com/$id/desktop/${qs.joinToString("+")}")
            .header("User-Agent", Sites.DESKTOP_UA).header("Origin", "https://www.4tube.com").header("Referer", page)
            .post("{}".toRequestBody("application/x-www-form-urlencoded".toMediaType())).build()
        val res = fetchText(Sites.http, req, 512 * 1024)
        if (res.code !in 200..299) return emptyList()
        val o = Sites.json(res.body).obj() ?: return emptyList()
        return qs.mapNotNull { q -> o[q].obj()?.str("token")?.takeIf { it.startsWith("http") }?.let { MediaCand(it, q.toIntOrNull() ?: 0, false) } }
    }

    // ── Player iframe (HQporner → mydaddy.cc …): read the iframe page with the site as Referer ──

    /** page → the player page its link was read from: that one is the Referer the video server wants. */
    private val frames = java.util.concurrent.ConcurrentHashMap<String, String>()

    /** [own]: the player page may be on the site itself («player.site.com/…»). */
    internal fun playerIframe(html: String, page: String, own: Boolean = false): String? {
        val home = Sites.baseDomain(Capture.host(page))
        return Regex("""<iframe[^>]+src=["']((?:https?:)?//[^"']+)["']""").scan(html).map { it.groupValues[1] }
            .map { if (it.startsWith("//")) "https:$it" else it }
            .firstOrNull { u ->
                val h = Sites.baseDomain(Capture.host(u))
                (h != home || (own && u.substringBefore('?') != page.substringBefore('?'))) && !bad(u) && !AD_FRAME.containsMatchIn(u) && (u.contains("/video/") || u.contains("embed") || u.contains("player"))
            }
            // HQporner (assumed format): the player page is written by script — "…altplayer.php?i=//mydaddy.cc/video/<id>/"
            ?: Regex("""(?:https?:)?//(?:www\.)?(?:mydaddy\.cc|[a-z0-9-]+\.bigcdn\.cc)/video/[A-Za-z0-9]+/?""").find(html)?.value
                ?.let { if (it.startsWith("//")) "https:$it" else it }
    }

    private val AD_FRAME = Regex("(?i)syndication|exosrv|exoclick|magsrv|adserv|/ads?[/.-]|/spots?/|googletag|banner|chaturbate|/zone/")

    private suspend fun iframe(page: String, html: String, own: Boolean = false): List<MediaCand> {
        val src = playerIframe(html, page, own) ?: return emptyList()
        val inner = Sites.get(src, referer = page)
        // the Pornhub network's own embeds have their own reader
        val found = if (own && Sites.byHost(Capture.host(src))?.media == SiteMediaKind.PH_NETWORK) phNetwork(src, inner) else generic(inner)
        if (found.isNotEmpty()) { if (frames.size > 40) frames.clear(); frames[page] = src }
        return found
    }

    // ── Generic: <source src>, jwplayer/fluid "file", KVS-like video_url, HLS links in the page ──

    internal fun generic(raw: String): List<MediaCand> {
        // players written by script carry escaped markup (<source src=\"//cdn…\">) and escaped slashes
        val html = if (raw.contains("\\\"") || raw.contains("\\/") || raw.contains("\\u002F", ignoreCase = true))
            raw.replace("\\\"", "\"").replace("\\/", "/").replace("\\u002F", "/").replace("\\u002f", "/") else raw
        val out = ArrayList<MediaCand>()
        // <video src> / data-src
        Regex("""<video[^>]+?(?:data-)?src=["']([^"']+\.(?:mp4|m3u8)[^"']*)["']""").scan(html).forEach {
            val u = clean(it.groupValues[1]); out += MediaCand(u, height(u), u.contains(".m3u8"))
        }
        // og:video / twitter:player:stream / itemprop=contentUrl (meta tags, attributes in either order)
        Regex("""<meta[^>]+>""").scan(html).forEach { tag ->
            val t = tag.value
            if (!Regex("""(?i)(?:og:video(?::url|:secure_url)?|twitter:player:stream|contentUrl)["']""").containsMatchIn(t)) return@forEach
            val c = Regex("""content=["']([^"']+)["']""").find(t)?.groupValues?.get(1) ?: return@forEach
            val u = clean(c)
            if (u.contains(".mp4") || u.contains(".m3u8")) out += MediaCand(u, height(u), u.contains(".m3u8"))
        }
        Regex("""<source[^>]+>""").scan(html).forEach { tag ->
            val t = tag.value
            val src = Regex("""src=["']([^"']+)["']""").find(t)?.groupValues?.get(1) ?: return@forEach
            val u = clean(src)
            if (!(u.contains(".mp4") || u.contains(".m3u8") || u.contains("get_file"))) return@forEach
            val q = Regex("""(?:size|res|label|title|data-res|data-quality)=["']([^"']+)["']""").find(t)?.groupValues?.get(1)?.let { height(it) } ?: height(u)
            out += MediaCand(u, q, u.contains(".m3u8"))
        }
        Regex("""["']?(?:file|src|videoUrl|video_url|contentUrl|hls|hlsUrl|mp4|url)["']?\s*:\s*["']((?:https?:)?\\?/\\?/[^"']+?\.(?:mp4|m3u8)[^"']*)["']""").scan(html).forEach {
            val u = clean(it.groupValues[1])
            out += MediaCand(u, height(u), u.contains(".m3u8"))
        }
        // page data written into an attribute: «&quot;mp4&quot;:[1,[[0,&quot;https://cdn…mp4&quot;]]]»
        if ("&quot;mp4&quot;" in html) Regex("""&quot;mp4&quot;.{0,60}?&quot;((?:https?:)?//[^&\s]{8,500}?\.mp4[^&\s]*)&quot;""").scan(html).forEach {
            val u = clean(it.groupValues[1]); out += MediaCand(u, height(u), false)
        }
        // players that build their <source> by script
        Regex("""setAttribute\(\s*["']src["']\s*,\s*["']((?:https?:)?//[^"']+?\.(?:mp4|m3u8)[^"']*)["']""").scan(html).forEach {
            val u = clean(it.groupValues[1])
            // «123_360p.mp4» beside a plain «123.mp4»: the plain one is the better file
            out += MediaCand(u, height(u).takeIf { h -> h > 0 } ?: if ("p.mp4" in html) 720 else 0, u.contains(".m3u8"))
        }
        if (out.isEmpty()) Regex("""https?:\\?/\\?/[^\s"'<>]+?\.m3u8(?:\?[^\s"'<>]*)?""").find(html)?.let { out += MediaCand(clean(it.value), 0, true) }
        return out.distinctBy { it.url }
    }

    /** YouJizz: `dataEncodings = [{"quality":"720","filename":"\/\/cdn…"}]`; «Auto» is its HLS master. */
    internal fun encodings(html: String): List<MediaCand> {
        val at = Regex("""\bdataEncodings\s*=\s*\[""").find(html) ?: return emptyList()
        val list = matchBracket(html, at.range.last)?.let { end -> runCatching { Sites.json(html.substring(at.range.last, end + 1)) }.getOrNull() } as? JsonArray ?: return emptyList()
        return list.mapNotNull { e ->
            val o = e.obj() ?: return@mapNotNull null
            val u = clean(o.str("filename")).ifEmpty { return@mapNotNull null }
            MediaCand(u, height(o.str("quality")).takeIf { it in 100..4400 } ?: height(o.str("name")).takeIf { it in 100..4400 } ?: 0, u.contains(".m3u8"))
        }.distinctBy { it.url }
    }

    private val RE_CONFIG_ID = Regex("""/videos?/(\d{3,})""")
    /** DrTuber, Nuvid and their sister sites: the page's player asks «/player_config_json/» for its files. */
    private suspend fun playerConfig(page: String, html: String): List<MediaCand> {
        if ("player_config" !in html && "config_json" !in html && Sites.baseDomain(Capture.host(page)) !in CONFIG_SITES) return emptyList()
        val id = RE_CONFIG_ID.find(page.substringAfter("://"))?.groupValues?.get(1) ?: return emptyList()
        val body = Sites.get("https://${Capture.host(page)}/player_config_json/?vid=$id&aid=0&domain_id=0&embed=0&ref=null&check_speed=0", referer = page, accept = "application/json, text/javascript, */*; q=0.01")
        return configFiles(body)
    }
    private val CONFIG_SITES = setOf("drtuber.com", "nuvid.com", "viptube.com", "vivatube.com", "tubeon.com", "hd21.com", "iceporn.com", "winporn.com", "yeptube.com", "proporn.com")

    /** `{"files":{"lq":"https://…","hq":"…","4k":"…"}}`; the names carry no height («hq» is 720 or more on these sites, «lq» 360 or 480). */
    internal fun configFiles(body: String): List<MediaCand> {
        val files = Sites.json(body).obj()?.get("files").obj() ?: return emptyList()
        return files.keys.mapNotNull { k ->
            val u = clean(files.str(k)).takeIf { it.startsWith("http") || it.startsWith("//") } ?: return@mapNotNull null
            MediaCand(u, height(u).takeIf { it > 0 } ?: when (k.lowercase()) { "4k" -> 2160; "hq" -> 720; "lq" -> 360; else -> 0 }, u.contains(".m3u8"))
        }.distinctBy { it.url }
    }

    /** A media request the web page made (sniffed in the web player) → a candidate, or null when it isn't the video. */
    fun sniffed(url: String): MediaCand? {
        val l = url.lowercase().substringBefore('#')
        val path = l.substringBefore('?')
        if (bad(l)) return null
        return when {
            path.endsWith(".m3u8") -> MediaCand(url, height(path), true)
            path.endsWith(".mp4") || path.contains(".mp4/") || path.contains("/get_file/") -> MediaCand(url, height(path), false)
            else -> null
        }
    }

    /** Best of what the page loaded, as a playable link for the native player. */
    fun fromSniffed(cands: List<MediaCand>, page: String): SiteMedia? {
        val hls = cands.filter { it.hls }
        // the first HLS playlist a player loads is its master; segments' own playlists come after
        val best = if (hls.isNotEmpty()) hls.first() else pick(cands) ?: return null
        return SiteMedia(best.url, headersFor(best.url, page), best.quality, best.hls)
    }
}
