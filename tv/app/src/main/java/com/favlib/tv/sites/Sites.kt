package com.favlib.tv.sites

import android.content.Context
import android.util.Log
import com.favlib.tv.watch.AddonClient
import com.favlib.tv.watch.fetchText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Request
import java.net.URLEncoder
import java.text.Normalizer

/**
 * «من المواقع»: search video sites for a work and play the result in the site's own page/player (WebPlayerScreen).
 * Official search APIs where a site has one (Eporner v2, the Pornhub network's webmaster APIs);
 * the others are read from their public search page (links matched by URL pattern).
 * Nothing here downloads video: playback happens inside the site's page.
 */
enum class SiteKind { EPORNER_API, PORNHUB_API, REDTUBE_API, HTML }

data class SiteDef(
    val id: String,
    val name: String,
    val kind: SiteKind,
    /** Search URL with {q} (url-encoded query) or {qd} (words joined by "-"). */
    val search: String,
    /** HTML only: regex whose group 1 is a video page path or URL. */
    val link: String = "",
    val base: String = "",
    val official: Boolean = false,
    /** The site's own search page (for «تصفّح بنفسك»); HTML sites reuse `search`. */
    val browse: String = "",
) {
    fun browseUrl(text: String): String {
        val enc = URLEncoder.encode(text, "UTF-8")
        val dashed = URLEncoder.encode(Match.words(text).joinToString("-"), "UTF-8")
        return browse.ifEmpty { search }.replace("{q}", enc).replace("{qd}", dashed)
    }
}

data class SiteHit(
    val site: SiteDef,
    val title: String,
    val page: String,          // what the web player opens (embed when the site offers one)
    val thumb: String = "",
    val durSec: Int = 0,
    val names: List<String> = emptyList(),
    val score: Double = 0.0,
)

/** What we are looking for: built from a library work or a watch item. */
@kotlinx.serialization.Serializable
data class SiteQuery(
    val title: String,
    val performers: List<String> = emptyList(),
    val studio: String = "",
    val durSec: Int = 0,
) {
    fun text(): String {
        val t = title.trim()
        val p = performers.take(2).joinToString(" ")
        return listOf(p, t).filter { it.isNotBlank() }.joinToString(" ").take(120)
    }
}

object Sites {
    private const val TAG = "FavSites"

    val all: List<SiteDef> = listOf(
        SiteDef("eporner", "Eporner", SiteKind.EPORNER_API,
            "https://www.eporner.com/api/v2/video/search/?query={q}&per_page=30&page=1&thumbsize=big&order=most-popular&gay=0&lq=1&format=json",
            official = true, browse = "https://www.eporner.com/search/{qd}/"),
        SiteDef("pornhub", "Pornhub", SiteKind.PORNHUB_API,
            "https://www.pornhub.com/webmasters/search?search={q}&thumbsize=large", official = true,
            browse = "https://www.pornhub.com/video/search?search={q}"),
        SiteDef("redtube", "RedTube", SiteKind.REDTUBE_API,
            "https://api.redtube.com/?data=redtube.Videos.searchVideos&output=json&search={q}&thumbsize=big", official = true,
            browse = "https://www.redtube.com/?search={q}"),
        SiteDef("spankbang", "SpankBang", SiteKind.HTML, "https://spankbang.com/s/{q}/?o=all",
            link = """href="(/[a-z0-9]{3,10}/video/[^"?#]+)"""", base = "https://spankbang.com"),
        SiteDef("hqporner", "HQporner", SiteKind.HTML, "https://hqporner.com/?q={q}",
            link = """href="(/hdporn/[0-9]+-[^"?#]+\.html)"""", base = "https://hqporner.com"),
        SiteDef("porntrex", "PornTrex", SiteKind.HTML, "https://www.porntrex.com/search/{qd}/",
            link = """href="(https://www\.porntrex\.com/video/[0-9]+/[^"?#]+)"""", base = "https://www.porntrex.com"),
        SiteDef("xvideos", "XVideos", SiteKind.HTML, "https://www.xvideos.com/?k={q}",
            link = """href="(/video\.?[a-z0-9]+/[^"?#]+)"""", base = "https://www.xvideos.com"),
        SiteDef("xhamster", "xHamster", SiteKind.HTML, "https://xhamster.com/search/{q}",
            link = """href="(https://xhamster\.com/videos/[^"?#]+)"""", base = "https://xhamster.com"),
        SiteDef("xnxx", "XNXX", SiteKind.HTML, "https://www.xnxx.com/search/{q}",
            link = """href="(/video-[a-z0-9]+/[^"?#]+)"""", base = "https://www.xnxx.com"),
        SiteDef("youporn", "YouPorn", SiteKind.HTML, "https://www.youporn.com/search/?query={q}",
            link = """href="(/watch/[0-9]+/[^"?#]+)"""", base = "https://www.youporn.com"),
        SiteDef("4tube", "4tube", SiteKind.HTML, "https://www.4tube.com/search?q={q}",
            link = """href="((?:https://www\.4tube\.com)?/videos/[0-9]+/[^"?#]+)"""", base = "https://www.4tube.com"),
        SiteDef("tnaflix", "TNAFlix", SiteKind.HTML, "https://www.tnaflix.com/search?what={q}",
            link = """href="(/[a-z0-9-]+/[a-z0-9-]+/video[0-9]+)"""", base = "https://www.tnaflix.com"),
        SiteDef("pornhat", "PornHat", SiteKind.HTML, "https://www.pornhat.com/search/{qd}/",
            link = """href="((?:https://www\.pornhat\.com)?/video/[^"?#]+)"""", base = "https://www.pornhat.com"),
    )

    /** Light set used for the watch-home performer rows (official APIs + two big sites), to keep the TV fast. */
    val homeSet = setOf("eporner", "pornhub", "redtube", "spankbang", "xvideos", "xnxx", "youporn")

    // ── enabled sites (local prefs) ─────────────────────────────────────────────
    private val _enabled = MutableStateFlow(all.map { it.id }.toSet())
    val enabled: StateFlow<Set<String>> = _enabled
    private var prefs: android.content.SharedPreferences? = null

    fun init(ctx: Context) {
        if (prefs != null) return
        val p = ctx.applicationContext.getSharedPreferences("sites", Context.MODE_PRIVATE)
        prefs = p
        p.getStringSet("off", null)?.let { off -> _enabled.value = all.map { it.id }.toSet() - off }
    }

    fun setEnabled(id: String, on: Boolean) {
        val now = if (on) _enabled.value + id else _enabled.value - id
        _enabled.value = now
        prefs?.edit()?.putStringSet("off", all.map { it.id }.toSet() - now)?.apply()
    }

    /** Last source the user picked in the play choice ("rd" or "sites"), so it gets first focus next time. */
    var lastChoice: String
        get() = prefs?.getString("choice", "rd") ?: "rd"
        set(v) { prefs?.edit()?.putString("choice", v)?.apply() }

    /** Saved playback position per page (seconds), so a site video resumes where it stopped. */
    fun position(page: String): Double = prefs?.getFloat("pos:" + page.hashCode(), 0f)?.toDouble() ?: 0.0
    fun savePosition(page: String, sec: Double) {
        prefs?.edit()?.putFloat("pos:" + page.hashCode(), sec.toFloat())?.apply()
    }

    // ── search ────────────────────────────────────────────────────────────────────

    /** Searches every enabled site in parallel (12 s each), ranks hits against the query. */
    suspend fun searchAll(q: SiteQuery, only: Set<String>? = null, onSite: (String, Int) -> Unit = { _, _ -> }): List<SiteHit> = coroutineScope {
        val text = q.text()
        if (text.isBlank()) return@coroutineScope emptyList()
        val defs = all.filter { it.id in _enabled.value && (only == null || it.id in only) }
        val slots = Semaphore(4)
        val alternate = q.title.trim().take(120)
        defs.map { def ->
            async(Dispatchers.IO) {
                var failure = 0
                val hits = slots.withPermit { withTimeoutOrNull(12_000) { try {
                    val initial = search(def, text)
                    if (initial.isEmpty() && alternate.length >= 6 && alternate != text) search(def, alternate)
                    else initial
                } catch (e: kotlinx.coroutines.CancellationException) { throw e }
                catch (e: Exception) {
                    failure = -1
                    Log.w(TAG, "search failed site=${def.id} cause=${e.javaClass.simpleName}")
                    emptyList()
                } } ?: run { failure = -2; emptyList() } }
                    .filterNot { Match.isExcluded(it.title) }.distinctBy { it.page }
                withContext(Dispatchers.Main) { onSite(def.id, if (failure < 0) failure else hits.size) }
                hits.take(40)
            }
        }.awaitAll().flatten()
            .filterNot { Match.isExcluded(it.title) }
            .map { it.copy(score = Match.score(q, it)) }
            .distinctBy { it.page }
            .sortedByDescending { it.score }
    }

    /** Free search by text (used when the query box is edited). */
    suspend fun search(def: SiteDef, text: String): List<SiteHit> {
        val enc = URLEncoder.encode(text, "UTF-8")
        val dashed = Match.words(text).joinToString("-").ifEmpty { enc }
        val url = def.search.replace("{q}", enc).replace("{qd}", URLEncoder.encode(dashed, "UTF-8"))
        val req = Request.Builder().url(url)
            .header("User-Agent", WEB_UA)
            .header("Accept-Language", "en-US,en;q=0.8")
            .build()
        val res = fetchText(AddonClient.http, req, maxBytes = 4L * 1024 * 1024)
        if (res.code !in 200..299) {
            Log.w(TAG, "search http site=${def.id} code=${res.code}")
            throw java.io.IOException("HTTP ${res.code}")
        }
        if (def.official && json(res.body).obj()?.arr("videos") == null)
            throw java.io.IOException("Invalid video response")
        return when (def.kind) {
            SiteKind.EPORNER_API -> parseEporner(def, res.body)
            SiteKind.PORNHUB_API -> parsePornhub(def, res.body)
            SiteKind.REDTUBE_API -> parseRedtube(def, res.body)
            SiteKind.HTML -> parseHtml(def, res.body)
        }
    }

    /** Chrome on Android without the WebView marker: some sites block "wv". */
    const val WEB_UA = "Mozilla/5.0 (Linux; Android 11; SmartTV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    // ── parsers (lenient: field names checked against the documented APIs, unknown fields ignored) ──

    private fun json(body: String): JsonElement? = runCatching { AddonClient.jsonFmt.parseToJsonElement(body) }.getOrNull()
    private fun JsonElement?.obj(): JsonObject? = this as? JsonObject
    private fun JsonObject.str(k: String): String = (this[k] as? JsonPrimitive)?.contentOrNull ?: ""
    private fun JsonObject.arr(k: String): JsonArray? = this[k] as? JsonArray

    internal fun parseEporner(def: SiteDef, body: String): List<SiteHit> {
        val vids = json(body).obj()?.arr("videos") ?: return emptyList()
        return vids.mapNotNull { e ->
            val o = e.obj() ?: return@mapNotNull null
            val id = o.str("id")
            val page = o.str("embed").ifEmpty { if (id.isNotEmpty()) "https://www.eporner.com/embed/$id/" else o.str("url") }
            if (page.isEmpty()) return@mapNotNull null
            val thumb = o["default_thumb"].obj()?.str("src") ?: ""
            SiteHit(def, o.str("title"), https(page), https(thumb), o.str("length_sec").toIntOrNull() ?: 0)
        }
    }

    internal fun parsePornhub(def: SiteDef, body: String): List<SiteHit> {
        val vids = json(body).obj()?.arr("videos") ?: return emptyList()
        return vids.mapNotNull { e ->
            val o = e.obj() ?: return@mapNotNull null
            val id = o.str("video_id")
            val page = if (id.isNotEmpty()) "https://www.pornhub.com/embed/$id" else o.str("url")
            if (page.isEmpty()) return@mapNotNull null
            val names = o.arr("pornstars")?.mapNotNull { it.obj()?.str("pornstar_name")?.ifEmpty { null } } ?: emptyList()
            SiteHit(def, o.str("title"), https(page), https(o.str("default_thumb").ifEmpty { o.str("thumb") }),
                Match.clock(o.str("duration")), names)
        }
    }

    internal fun parseRedtube(def: SiteDef, body: String): List<SiteHit> {
        val vids = json(body).obj()?.arr("videos") ?: return emptyList()
        return vids.mapNotNull { e ->
            val o = e.obj()?.let { it["video"].obj() ?: it } ?: return@mapNotNull null
            val id = o.str("video_id")
            val page = o.str("embed_url").ifEmpty { if (id.isNotEmpty()) "https://embed.redtube.com/?id=$id" else o.str("url") }
            if (page.isEmpty()) return@mapNotNull null
            SiteHit(def, o.str("title"), https(page), https(o.str("default_thumb").ifEmpty { o.str("thumb") }), Match.clock(o.str("duration")))
        }
    }

    /** Video links matched by the site's URL pattern; title/thumbnail/duration read from the markup right around each link. */
    internal fun parseHtml(def: SiteDef, body: String): List<SiteHit> {
        val rx = Regex(def.link)
        val seen = HashSet<String>()
        val out = ArrayList<SiteHit>()
        for (m in rx.findAll(body)) {
            val path = m.groupValues[1]
            val url = if (path.startsWith("http")) path else def.base + path
            if (!seen.add(url)) continue
            val from = (m.range.first - 900).coerceAtLeast(0)
            val to = (m.range.last + 1400).coerceAtMost(body.length)
            val around = body.substring(from, to)
            val after = body.substring(m.range.last.coerceAtMost(body.length - 1), to)
            val title = Regex("""title="([^"]{6,200})"""").find(after)?.groupValues?.get(1)
                ?: Regex("""alt="([^"]{6,200})"""").find(around)?.groupValues?.get(1)
                ?: slugTitle(url)
            val thumb = Regex("""(?:data-src|data-original|data-thumb_url|data-mediumthumb|src)="(https?://[^"]+\.(?:jpe?g|webp|png)[^"]*)"""")
                .find(around)?.groupValues?.get(1) ?: ""
            val dur = Regex(""">\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*<""").find(around)?.groupValues?.get(1)?.let { Match.clock(it) }
                ?: Regex(""">\s*(\d{1,3})\s*(?:m|min)\s*<""").find(around)?.groupValues?.get(1)?.toIntOrNull()?.times(60)
                ?: 0
            out += SiteHit(def, unescape(title), url, https(thumb), dur)
            if (out.size >= 30) break
        }
        return out
    }

    private fun slugTitle(url: String): String =
        url.trimEnd('/').substringAfterLast('/').removeSuffix(".html")
            .replace(Regex("^[0-9]+-"), "").replace('-', ' ').replace('_', ' ').trim()
            .replaceFirstChar { it.uppercase() }

    private fun unescape(s: String) = s.replace("&amp;", "&").replace("&quot;", "\"").replace("&#39;", "'")
        .replace("&#039;", "'").replace("&lt;", "<").replace("&gt;", ">").trim()

    private fun https(u: String) = if (u.startsWith("http://")) "https://" + u.removePrefix("http://") else if (u.startsWith("//")) "https:$u" else u
}

/** Pure matching helpers (unit-tested). */
object Match {
    private val stop = setOf("the", "a", "an", "and", "with", "in", "on", "of", "to", "for", "her", "his", "is", "at", "scene", "video", "hd", "4k", "1080p", "720p", "full")

    fun words(s: String): List<String> =
        Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "")
            .split(Regex("[^\\p{L}\\p{Nd}]+")).filter { it.length > 1 && it !in stop }

    /** "12:34" / "1:02:03" / "754" (seconds) → seconds. */
    fun clock(s: String): Int {
        val t = s.trim()
        if (t.isEmpty()) return 0
        if (t.all { it.isDigit() }) return t.toIntOrNull() ?: 0
        val parts = t.split(':').map { it.toIntOrNull() ?: return 0 }
        return parts.fold(0) { acc, v -> acc * 60 + v }
    }

    /** House rule: no Japanese content/sources. */
    fun isExcluded(title: String): Boolean {
        if (title.any { Character.UnicodeBlock.of(it).let { b -> b == Character.UnicodeBlock.HIRAGANA || b == Character.UnicodeBlock.KATAKANA } }) return true
        val w = words(title)
        return w.any { it == "jav" || it == "japanese" || it == "japan" || it == "uncensored" && "jav" in w }
    }

    /**
     * 0..1: how likely the hit is this work. Title words carry most weight, then performer names, then duration.
     */
    fun score(q: SiteQuery, h: SiteHit): Double {
        val hw = words(h.title + " " + h.names.joinToString(" ")).toSet()
        val tw = words(q.title).toSet()
        val titlePart = if (tw.isEmpty()) 0.0 else tw.count { it in hw }.toDouble() / tw.size
        val names = q.performers.filter { it.isNotBlank() }
        val namePart = if (names.isEmpty()) 0.0 else names.count { n -> words(n).let { nw -> nw.isNotEmpty() && nw.all { it in hw } } }.toDouble() / names.size
        val studioPart = if (q.studio.isNotBlank() && words(q.studio).let { sw -> sw.isNotEmpty() && sw.all { it in hw } }) 1.0 else 0.0
        val durPart = if (q.durSec > 0 && h.durSec > 0) {
            val d = kotlin.math.abs(q.durSec - h.durSec).toDouble() / q.durSec
            when { d < 0.05 -> 1.0; d < 0.15 -> 0.6; d < 0.35 -> 0.2; else -> -0.3 }
        } else 0.0
        return (0.5 * titlePart + 0.3 * namePart + 0.1 * studioPart + 0.1 * durPart).coerceIn(0.0, 1.0)
    }

    fun label(score: Double): String = when {
        score >= 0.6 -> "تطابق قوي"
        score >= 0.35 -> "ممكن يكون هو"
        else -> ""
    }
}
