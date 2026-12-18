package com.favlib.tv.sites

import android.content.Context
import android.util.Log
import com.favlib.tv.watch.AddonClient
import com.favlib.tv.watch.HttpText
import com.favlib.tv.watch.fetchText
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.net.ConnectException
import java.net.SocketTimeoutException
import java.net.URLEncoder
import java.net.UnknownHostException
import java.text.Normalizer
import javax.net.ssl.SSLException

/**
 * «من المواقع»: search video sites for a work and play the result.
 * Official search APIs where a site has one (Eporner v2, the Pornhub network's webmaster APIs);
 * the others are read from their public search page (video links matched by URL pattern, details read
 * from the markup between one link and the next). Playback: a direct mp4/HLS link read from the video's
 * page ([Extract]) plays in the app's own player; otherwise the site's page plays in the web player.
 */
enum class SiteKind { EPORNER_API, PORNHUB_API, REDTUBE_API, HTML }

/** How the video's own page is read for a direct media link (see [Extract]). */
enum class SiteMediaKind { EPORNER, PH_NETWORK, XVIDEOS, SPANKBANG, XHAMSTER, KVS, FOURTUBE, IFRAME, GENERIC }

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
    /** Optional performer page with {slug} ("first-last"), tried first when only a performer is searched. */
    val performer: String = "",
    val media: SiteMediaKind = SiteMediaKind.GENERIC,
    /** Registrable domains of this site (mirrors, embed and player hosts) — the web player may move between them. */
    val domains: List<String> = emptyList(),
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
    val page: String,          // what the players open (embed when the site offers one)
    val thumb: String = "",
    val durSec: Int = 0,
    /** Performer names the site lists for the video (API cast, Eporner keywords, or the performer page searched). */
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

    /** True when only a performer is searched (her rows, «كل نتايجها»). */
    val performerOnly: Boolean get() = title.isBlank() && performers.any { it.isNotBlank() }

    /**
     * The searches tried in order, stopping once a strong match is found:
     * "first performer + title", then the title alone, then the performers alone.
     */
    fun variants(): List<String> {
        val t = Match.cleanTitle(title).take(110)
        val names = performers.map { it.trim() }.filter { it.isNotEmpty() }
        if (t.isBlank()) return listOfNotNull(names.take(2).joinToString(" ").ifBlank { null })
        val out = ArrayList<String>()
        names.firstOrNull()?.let { out += "$it $t".take(120) }
        if (Match.words(t).size >= 2 || names.isEmpty()) out += t
        if (names.isNotEmpty()) out += names.take(2).joinToString(" ")
        return out.distinct()
    }
}

/** How one site answered (chips on the results screen, health for the home rows). */
enum class SiteState { OK, EMPTY, BLOCKED, OFFLINE, TIMEOUT, ERROR }

data class SiteResult(val state: SiteState, val count: Int = 0, val at: Long = System.currentTimeMillis()) {
    val failed: Boolean get() = state == SiteState.BLOCKED || state == SiteState.OFFLINE || state == SiteState.TIMEOUT || state == SiteState.ERROR
}

/** A site said no (bot check, geo block, captcha): different from "can't reach it". */
class SiteBlocked(msg: String) : IOException(msg)

object Sites {
    private const val TAG = "FavSites"

    val all: List<SiteDef> = listOf(
        SiteDef("eporner", "Eporner", SiteKind.EPORNER_API,
            "https://www.eporner.com/api/v2/video/search/?query={q}&per_page=40&page={p}&thumbsize=big&order=most-popular&gay=0&lq=1&format=json",
            official = true, browse = "https://www.eporner.com/search/{qd}/", media = SiteMediaKind.EPORNER,
            domains = listOf("eporner.com")),
        SiteDef("pornhub", "Pornhub", SiteKind.PORNHUB_API,
            "https://www.pornhub.com/webmasters/search?search={q}&thumbsize=large&page={p}", official = true,
            browse = "https://www.pornhub.com/video/search?search={q}", media = SiteMediaKind.PH_NETWORK,
            domains = listOf("pornhub.com", "pornhub.org", "phncdn.com")),
        SiteDef("redtube", "RedTube", SiteKind.REDTUBE_API,
            "https://api.redtube.com/?data=redtube.Videos.searchVideos&output=json&search={q}&thumbsize=big&page={p}", official = true,
            browse = "https://www.redtube.com/?search={q}", media = SiteMediaKind.PH_NETWORK,
            domains = listOf("redtube.com", "rdtcdn.com")),
        SiteDef("spankbang", "SpankBang", SiteKind.HTML, "https://spankbang.com/s/{q}/?o=all",
            link = """href="(/[a-z0-9]{3,10}/video/[^"?#]+)"""", base = "https://spankbang.com",
            media = SiteMediaKind.SPANKBANG, domains = listOf("spankbang.com", "sb-cd.com")),
        SiteDef("hqporner", "HQporner", SiteKind.HTML, "https://hqporner.com/?q={q}",
            link = """href="((?:https?://(?:www\.)?hqporner\.com)?/hdporn/[0-9]+-[^"?#]+\.html)"""", base = "https://hqporner.com",
            performer = "https://hqporner.com/actress/{slug}", media = SiteMediaKind.IFRAME,
            domains = listOf("hqporner.com", "mydaddy.cc", "bigcdn.cc")),
        SiteDef("porntrex", "PornTrex", SiteKind.HTML, "https://www.porntrex.com/search/{qd}/",
            link = """href="((?:https://www\.porntrex\.com)?/video/[0-9]+/[^"?#]+)"""", base = "https://www.porntrex.com",
            performer = "https://www.porntrex.com/models/{slug}/", media = SiteMediaKind.KVS, domains = listOf("porntrex.com")),
        SiteDef("xvideos", "XVideos", SiteKind.HTML, "https://www.xvideos.com/?k={q}",
            link = """href="((?:https://www\.xvideos\.com)?/video\.?[a-z0-9]+/[^"?#]+)"""", base = "https://www.xvideos.com",
            media = SiteMediaKind.XVIDEOS, domains = listOf("xvideos.com", "xvideos-cdn.com")),
        SiteDef("xhamster", "xHamster", SiteKind.HTML, "https://xhamster.com/search/{q}",
            link = """href="(https://(?:[a-z]{2}\.)?xhamster[0-9]*\.[a-z]+/videos/[^"?#]+)"""", base = "https://xhamster.com",
            performer = "https://xhamster.com/pornstars/{slug}", media = SiteMediaKind.XHAMSTER,
            domains = listOf("xhamster.com", "xhamster.desi", "xhamster2.com", "xhamster3.com", "xhamster19.com", "xhcdn.com")),
        SiteDef("xnxx", "XNXX", SiteKind.HTML, "https://www.xnxx.com/search/{q}",
            link = """href="((?:https://www\.xnxx\.com)?/video-[a-z0-9]+/[^"?#]+)"""", base = "https://www.xnxx.com",
            media = SiteMediaKind.XVIDEOS, domains = listOf("xnxx.com", "xnxx-cdn.com")),
        SiteDef("youporn", "YouPorn", SiteKind.HTML, "https://www.youporn.com/search/?query={q}",
            link = """href="((?:https://www\.youporn\.com)?/watch/[0-9]+/[^"?#]*)"""", base = "https://www.youporn.com",
            performer = "https://www.youporn.com/pornstar/{slug}/", media = SiteMediaKind.PH_NETWORK,
            domains = listOf("youporn.com", "ypncdn.com")),
        SiteDef("4tube", "4tube", SiteKind.HTML, "https://www.4tube.com/search?q={q}",
            link = """href="((?:https://www\.4tube\.com)?/videos/[0-9]+/[^"?#]+)"""", base = "https://www.4tube.com",
            media = SiteMediaKind.FOURTUBE, domains = listOf("4tube.com")),
        SiteDef("tnaflix", "TNAFlix", SiteKind.HTML, "https://www.tnaflix.com/search?what={q}",
            link = """href="((?:https://www\.tnaflix\.com)?/[a-z0-9-]+/[a-z0-9-]+/video[0-9]+)"""", base = "https://www.tnaflix.com",
            domains = listOf("tnaflix.com")),
        SiteDef("pornhat", "PornHat", SiteKind.HTML, "https://www.pornhat.com/search/{qd}/",
            link = """href="((?:https://www\.pornhat\.com)?/video/[^"?#]+)"""", base = "https://www.pornhat.com",
            media = SiteMediaKind.KVS, domains = listOf("pornhat.com")),
    )

    /** Light set used for the watch-home performer rows (official APIs + the big sites), to keep the TV fast. */
    val homeSet = setOf("eporner", "pornhub", "redtube", "xvideos", "xnxx", "xhamster", "youporn")

    fun byHost(host: String): SiteDef? {
        val d = baseDomain(host)
        return all.firstOrNull { s -> s.domains.any { it == d } || baseDomain(s.base.substringAfter("://")) == d }
    }

    // ── enabled sites, player choice, health (local prefs) ───────────────────────
    private val _enabled = MutableStateFlow(all.map { it.id }.toSet())
    val enabled: StateFlow<Set<String>> = _enabled
    private var prefs: android.content.SharedPreferences? = null

    /** Last answer per site (in memory): the home rows skip a site that just failed. */
    private val _health = MutableStateFlow<Map<String, SiteResult>>(emptyMap())
    val health: StateFlow<Map<String, SiteResult>> = _health

    /** Small disk cache for the per-performer site results ([com.favlib.tv.ui.sites.SiteFeed]). */
    @Volatile var cacheDir: java.io.File? = null
        private set

    fun init(ctx: Context) {
        if (prefs != null) return
        val p = ctx.applicationContext.getSharedPreferences("sites", Context.MODE_PRIVATE)
        cacheDir = java.io.File(ctx.applicationContext.cacheDir, "sitefeed")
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

    /** true = try the app's own player first (direct link from the page), false = always the site's page. */
    var preferNative: Boolean
        get() = prefs?.getBoolean("native", true) ?: true
        set(v) { prefs?.edit()?.putBoolean("native", v)?.apply() }

    /** Saved playback position per page (seconds), so a site video resumes where it stopped. */
    fun position(page: String): Double = prefs?.getFloat("pos:" + page.hashCode(), 0f)?.toDouble() ?: 0.0
    fun savePosition(page: String, sec: Double) {
        prefs?.edit()?.putFloat("pos:" + page.hashCode(), sec.toFloat())?.apply()
    }

    private fun note(id: String, r: SiteResult) { _health.value = _health.value + (id to r) }

    /** True when the site failed in the last 15 minutes (the home rows don't ask it again). */
    fun recentlyFailed(id: String): Boolean {
        val r = _health.value[id] ?: return false
        return r.failed && System.currentTimeMillis() - r.at < 15 * 60_000
    }

    // ── HTTP: own client with an in-memory cookie jar (age cookies, session cookies a media link may need) ──

    /** Desktop Chrome: the pages we read for links have the most stable markup on desktop. */
    const val DESKTOP_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    /** Chrome on Android without the WebView marker: some sites block "wv". */
    const val WEB_UA = "Mozilla/5.0 (Linux; Android 11; SmartTV) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    internal object Jar : CookieJar {
        private val store = LinkedHashMap<String, Cookie>()
        @Synchronized override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
            for (c in cookies) store[c.domain + "|" + c.path + "|" + c.name] = c
            while (store.size > 300) store.remove(store.keys.first())
        }
        @Synchronized override fun loadForRequest(url: HttpUrl): List<Cookie> {
            val now = System.currentTimeMillis()
            store.values.removeAll { it.expiresAt < now }
            return store.values.filter { it.matches(url) } + ageCookies(url)
        }
        /** "I'm 18+" cookies for the site's own domain (never sent anywhere else). */
        private fun ageCookies(url: HttpUrl): List<Cookie> {
            val d = baseDomain(url.host)
            if (byHost(url.host) == null) return emptyList()
            return listOf("age_verified", "accessAgeDisclaimerPH", "accessAgeDisclaimerUK", "accessPH", "over18", "agecheck")
                .filter { n -> store.values.none { it.name == n && it.matches(url) } }
                .map { n -> Cookie.Builder().name(n).value("1").domain(d).path("/").build() }
        }
        @Synchronized fun header(url: String): String {
            val u = url.toHttpUrlOrNull() ?: return ""
            return loadForRequest(u).joinToString("; ") { it.name + "=" + it.value }
        }
    }

    val http: OkHttpClient by lazy { AddonClient.http.newBuilder().cookieJar(Jar).followRedirects(true).followSslRedirects(true).build() }

    internal suspend fun get(url: String, referer: String? = null, accept: String? = null, maxBytes: Long = 4L * 1024 * 1024): String =
        getFinal(url, referer, accept, maxBytes).body

    /** Like [get], but also returns the final URL after redirects. */
    internal suspend fun getFinal(url: String, referer: String? = null, accept: String? = null, maxBytes: Long = 4L * 1024 * 1024): HttpText {
        val b = try { Request.Builder().url(url) } catch (e: IllegalArgumentException) { throw IOException("bad url") }
        b.header("User-Agent", DESKTOP_UA).header("Accept-Language", "en-US,en;q=0.8")
        if (referer != null) b.header("Referer", referer)
        if (accept != null) b.header("Accept", accept)
        val res = fetchText(http, b.build(), maxBytes)
        if (res.code == 403 || res.code == 429 || res.code == 451 || res.code == 503) throw SiteBlocked("HTTP ${res.code}")
        if (res.code !in 200..299) throw IOException("HTTP ${res.code}")
        if (looksBlocked(res.body)) throw SiteBlocked("challenge")
        return res
    }

    /** Bot checks / captchas answered with 200. */
    internal fun looksBlocked(body: String): Boolean {
        val head = body.take(6000)
        return head.contains("cf-chl-") || head.contains("challenge-platform") || head.contains("<title>Just a moment") ||
            head.contains("g-recaptcha") && head.length < 6000 || head.contains("Attention Required! | Cloudflare")
    }

    // ── search ────────────────────────────────────────────────────────────────────

    /** Shared by every search in the app (rows, tabs, works), so a busy screen can't open dozens of requests. */
    private val searchSlots = Semaphore(4)

    /**
     * Searches every enabled site in parallel (4 at a time, 18 s per site): each tries the query [SiteQuery.variants]
     * until a strong match turns up; performer-only queries try the site's performer page first.
     */
    suspend fun searchAll(
        q: SiteQuery,
        only: Set<String>? = null,
        deep: Boolean = false,
        onSite: (String, SiteResult) -> Unit = { _, _ -> },
    ): List<SiteHit> = coroutineScope {
        val variants = q.variants()
        if (variants.isEmpty()) return@coroutineScope emptyList()
        val defs = all.filter { it.id in _enabled.value && (only == null || it.id in only) }
        defs.map { def ->
            async(Dispatchers.IO) {
                val (hits, state) = guarded(def, if (deep) 30_000 else 18_000) { searchSite(def, q, variants, deep) }
                withContext(Dispatchers.Main) { onSite(def.id, SiteResult(state ?: SiteState.EMPTY, hits.size)) }
                hits.take(if (deep) 200 else 60)
            }
        }.awaitAll().flatten()
            .map { it.copy(score = Match.score(q, it)) }
            .distinctBy { it.page }
            .let { Match.rank(it) }
    }

    /**
     * One request to one site through the app-wide slots, with a timeout: failures become a [SiteState] and the site's
     * health is noted. [skipFailed]: a site that failed recently is not asked (state null, nothing noted) — checked when
     * the slot is free, so queued requests for a site that just went down are dropped too.
     */
    internal suspend fun guarded(
        def: SiteDef,
        timeoutMs: Long,
        skipFailed: Boolean = false,
        block: suspend () -> List<SiteHit>,
    ): Pair<List<SiteHit>, SiteState?> = searchSlots.withPermit {
        if (skipFailed && recentlyFailed(def.id)) return@withPermit emptyList<SiteHit>() to null
        var failure: SiteState? = null
        val found = withTimeoutOrNull(timeoutMs) {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                failure = classify(e)
                Log.w(TAG, "search failed site=${def.id} cause=${e.javaClass.simpleName}")
                emptyList()
            }
        } ?: run { failure = SiteState.TIMEOUT; emptyList() }
        val hits = found.filterNot { Match.isExcluded(it.title) }.distinctBy { it.page }
        val state = failure ?: if (hits.isEmpty()) SiteState.EMPTY else SiteState.OK
        note(def.id, SiteResult(state, hits.size))
        hits to state
    }

    internal fun classify(e: Throwable): SiteState = when (e) {
        is SiteBlocked -> SiteState.BLOCKED
        is UnknownHostException, is ConnectException, is SSLException -> SiteState.OFFLINE
        is SocketTimeoutException -> SiteState.TIMEOUT
        else -> SiteState.ERROR
    }

    private suspend fun searchSite(def: SiteDef, q: SiteQuery, variants: List<String>, deep: Boolean): List<SiteHit> {
        val out = ArrayList<SiteHit>()
        var firstError: Exception? = null
        // her own page on the site: every video there is hers even when the title doesn't say so
        if (q.performerOnly && def.performer.isNotEmpty()) {
            try { out += performerPage(def, q.performers.first { it.isNotBlank() }.trim()) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { firstError = e }
            if (out.size >= 8 && !deep) return out
        }
        for ((i, v) in variants.withIndex()) {
            try {
                val hits = search(def, v)
                out += hits
                // «كل الأعمال»: more result pages while the site keeps returning full pages (only where the URL has pages)
                if (deep && q.performerOnly && hits.size >= 20 && pages(def) > 1) {
                    var pg = 2
                    while (pg <= 4) {
                        val more = try { search(def, v, page = pg) } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
                        val fresh = more.filter { m -> out.none { it.page == m.page } }
                        out += fresh
                        if (more.size < 20 || fresh.isEmpty()) break
                        pg++
                    }
                }
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                if (firstError == null) firstError = e
                if (e is SiteBlocked || classify(e) == SiteState.OFFLINE) break   // the next query won't do better
            }
            val best = out.maxOfOrNull { Match.score(q, it) } ?: 0.0
            if (!deep && (best >= 0.62 || (q.performerOnly && out.size >= 10))) break
            if (i >= 2) break
        }
        if (out.isEmpty()) firstError?.let { throw it }
        return out
    }

    /**
     * Her page on the site ("/pornstars/first-last"). Its videos are credited to her (her name added to [SiteHit.names])
     * only when the page really is hers ([isHerPage]); a missing page (404, redirect) is just "nothing here" and does not
     * count as the site failing. Blocks and network errors are thrown.
     */
    internal suspend fun performerPage(def: SiteDef, name: String): List<SiteHit> {
        val slug = Match.words(name).joinToString("-")
        if (def.performer.isEmpty() || slug.isEmpty()) return emptyList()
        val res = try { getFinal(def.performer.replace("{slug}", slug)) }
        catch (e: SiteBlocked) { throw e }
        catch (e: IOException) { if (classify(e) == SiteState.OFFLINE || e is SocketTimeoutException) throw e else return emptyList() }
        val hits = parsePage(def, res.body)
        return if (isHerPage(res.url, res.body, name)) hits.map { it.copy(names = (it.names + name).distinct()) } else hits
    }

    /**
     * The performer page we asked for, not a redirect to search / the home page or a look-alike: the final URL still has
     * her slug, her name has two words or more, and the page's <title> or first <h1> has her whole name in order.
     */
    internal fun isHerPage(finalUrl: String, body: String, name: String): Boolean {
        val nw = Match.words(name)
        if (nw.size < 2 || !finalUrl.lowercase().contains(nw.joinToString("-"))) return false
        val head = body.take(200_000)
        val title = RE_TITLE.find(head)?.groupValues?.get(1).orEmpty()
        val h1 = RE_H1.find(head)?.groupValues?.get(1)?.replace(RE_TAGS, " ").orEmpty()
        return listOf(title, h1).any { t -> containsRun(Match.words(unescape(t)), nw) }
    }

    private fun containsRun(a: List<String>, r: List<String>): Boolean {
        if (r.isEmpty() || r.size > a.size) return false
        for (i in 0..(a.size - r.size)) if (a.subList(i, i + r.size) == r) return true
        return false
    }

    private val RE_TITLE = Regex("""(?is)<title[^>]*>(.*?)</title>""")
    private val RE_H1 = Regex("""(?is)<h1[^>]*>(.*?)</h1>""")
    private val RE_TAGS = Regex("<[^>]+>")

    /** How many result pages a site's search URL can give (HTML search URLs without {p} have only one). */
    internal fun pages(def: SiteDef): Int = if (def.search.contains("{p}")) 4 else 1

    /**
     * The steps of a performer search on one site, in order: 0 = her performer page (where the site has one),
     * 1…n = search result pages for her name.
     */
    internal fun steps(def: SiteDef): List<Int> = (if (def.performer.isNotEmpty()) listOf(0) else emptyList()) + (1..pages(def))

    /** One step of [steps] for [name]. */
    internal suspend fun performerStep(def: SiteDef, name: String, step: Int): List<SiteHit> =
        if (step == 0) performerPage(def, name) else search(def, name, page = step)

    /**
     * Free search on one site through the app-wide slots (same limit as every site search), with a timeout.
     * Errors are thrown so the caller can say why ([classify]); a timeout is a SocketTimeoutException, not a cancellation.
     */
    suspend fun searchLimited(def: SiteDef, text: String, page: Int = 1, timeoutMs: Long = 20_000): List<SiteHit> =
        searchSlots.withPermit {
            withTimeoutOrNull(timeoutMs) { search(def, text, page) } ?: throw SocketTimeoutException("site search timeout")
        }

    /** Free search by text (used when the query box is edited). */
    suspend fun search(def: SiteDef, text: String, page: Int = 1): List<SiteHit> {
        val enc = URLEncoder.encode(text, "UTF-8")
        val dashed = Match.words(text).joinToString("-").ifEmpty { enc }
        val url = def.search.replace("{q}", enc).replace("{qd}", URLEncoder.encode(dashed, "UTF-8")).replace("{p}", page.toString())
        val body = get(url, accept = if (def.official) "application/json" else null)
        if (def.official && json(body).obj()?.get("videos") == null) {
            // the APIs answer "no videos" with an error object; anything else is not the API
            if (body.contains("\"code\"") || body.contains("No Videos", ignoreCase = true) || body.contains("\"count\"")) return emptyList()
            throw IOException("Invalid video response")
        }
        return when (def.kind) {
            SiteKind.EPORNER_API -> parseEporner(def, body)
            SiteKind.PORNHUB_API -> parsePornhub(def, body)
            SiteKind.REDTUBE_API -> parseRedtube(def, body)
            SiteKind.HTML -> parsePage(def, body)
        }
    }

    /** An HTML page of the site (search, performer page). */
    internal fun parsePage(def: SiteDef, body: String): List<SiteHit> =
        if (def.id == "xhamster") parseXhamster(def, body).ifEmpty { parseHtml(def, body) } else parseHtml(def, body)

    // ── parsers (lenient: field names checked against the documented APIs, unknown fields ignored) ──

    internal fun json(body: String): JsonElement? = runCatching { AddonClient.jsonFmt.parseToJsonElement(body) }.getOrNull()
    internal fun JsonElement?.obj(): JsonObject? = this as? JsonObject
    internal fun JsonObject.str(k: String): String = (this[k] as? JsonPrimitive)?.contentOrNull ?: ""
    internal fun JsonObject.arr(k: String): JsonArray? = this[k] as? JsonArray

    internal fun parseEporner(def: SiteDef, body: String): List<SiteHit> {
        val vids = json(body).obj()?.arr("videos") ?: return emptyList()
        return vids.mapNotNull { e ->
            val o = e.obj() ?: return@mapNotNull null
            val id = o.str("id")
            val page = o.str("embed").ifEmpty { if (id.isNotEmpty()) "https://www.eporner.com/embed/$id/" else o.str("url") }
            if (page.isEmpty()) return@mapNotNull null
            val thumb = o["default_thumb"].obj()?.str("src") ?: ""
            // keywords carry the cast on Eporner ("Alina Vale, blonde, …"): kept as names for matching
            val kw = o.str("keywords").split(',').map { it.trim() }.filter { it.contains(' ') && it.length in 5..40 }
            SiteHit(def, unescape(o.str("title")), https(page), https(thumb), o.str("length_sec").toIntOrNull() ?: 0, kw.take(12))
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
            SiteHit(def, unescape(o.str("title")), https(page), https(o.str("default_thumb").ifEmpty { o.str("thumb") }),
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
            val names = o.arr("pornstars")?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull ?: it.obj()?.str("pornstar_name") }
                ?.filter { it.isNotBlank() } ?: emptyList()
            SiteHit(def, unescape(o.str("title")), https(page), https(o.str("default_thumb").ifEmpty { o.str("thumb") }),
                Match.clock(o.str("duration")), names)
        }
    }

    /**
     * xHamster renders its lists from `window.initials` JSON: each video has "pageURL", "title", "duration" (s) and
     * "thumbURL". Read per object between one pageURL and the next.
     */
    internal fun parseXhamster(def: SiteDef, body: String): List<SiteHit> {
        val text = body.replace("\\/", "/")
        val ms = RE_XH_PAGE.findAll(text).toList()
        val out = ArrayList<SiteHit>()
        val seen = HashSet<String>()
        for ((i, m) in ms.withIndex()) {
            val url = m.groupValues[1]
            if (!seen.add(url)) continue
            val from = (m.range.first - 1500).coerceAtLeast(if (i > 0) ms[i - 1].range.last else 0)
            val to = (if (i + 1 < ms.size) ms[i + 1].range.first else m.range.last + 1500).coerceAtMost(text.length)
            val win = text.substring(from, to)
            val at = m.range.first - from
            val title = nearest(win, at, RE_XH_TITLE)?.let { jsonUnescape(it) } ?: slugTitle(url)
            val dur = nearest(win, at, RE_XH_DUR)?.toIntOrNull() ?: 0
            val thumb = nearest(win, at, RE_XH_THUMB) ?: ""
            out += SiteHit(def, unescape(title), url, thumb, dur)
            if (out.size >= 40) break
        }
        return out
    }

    private val RE_XH_PAGE = Regex(""""pageURL"\s*:\s*"(https://[^"]*xhamster[0-9]*\.[a-z]+/videos/[^"]+)"""")
    private val RE_XH_TITLE = Regex(""""title"\s*:\s*"((?:[^"\\]|\\.){4,200})"""")
    private val RE_XH_DUR = Regex(""""duration"\s*:\s*(\d{1,5})""")
    private val RE_XH_THUMB = Regex(""""thumbURL"\s*:\s*"(https://[^"]+)"""")
    private val RE_TITLE_ATTR = Regex("""title="([^"]{6,250})"""")
    private val RE_ALT_ATTR = Regex("""alt="([^"]{6,250})"""")
    private val RE_THUMB = Regex("""(?:data-src|data-original|data-thumb_url|data-mediumthumb|data-poster|data-thumbnail|poster|src)="((?:https?:)?//[^"]+\.(?:jpe?g|webp|png)[^"]*)"""")
    private val linkRx = java.util.concurrent.ConcurrentHashMap<String, Regex>()

    /** Group 1 of the match closest to [at] (a JSON object's fields sit around its "pageURL"). */
    private fun nearest(win: String, at: Int, rx: Regex): String? =
        rx.findAll(win).minByOrNull { kotlin.math.abs(it.range.first - at) }?.groupValues?.get(1)

    /**
     * Video links matched by the site's URL pattern. Each result's details are read only from the markup between
     * the previous link and the next one, so a title or thumbnail never leaks from the neighbouring video.
     */
    internal fun parseHtml(def: SiteDef, body: String): List<SiteHit> {
        val rx = linkRx.getOrPut(def.id + "|" + def.link) { Regex(def.link) }
        val all = rx.findAll(body).toList()
        // first occurrence of every distinct link marks where its block starts
        val starts = ArrayList<MatchResult>()
        val seen = HashSet<String>()
        for (m in all) if (seen.add(m.groupValues[1])) starts += m
        val out = ArrayList<SiteHit>()
        for ((i, m) in starts.withIndex()) {
            val path = m.groupValues[1]
            val url = if (path.startsWith("http")) path else def.base + path
            val prevEnd = if (i > 0) starts[i - 1].range.last + 1 else 0
            val nextStart = if (i + 1 < starts.size) starts[i + 1].range.first else body.length
            // the block runs from this link to the next video's link; a little markup before it is used for the
            // thumbnail only (the previous video's title and duration sit there too)
            val to = (m.range.last + 1800).coerceAtMost(nextStart).coerceAtLeast(m.range.last + 1).coerceAtMost(body.length)
            val block = body.substring(m.range.first, to)
            val before = body.substring((m.range.first - 400).coerceAtLeast(prevEnd).coerceAtMost(m.range.first), m.range.first)
            val tag = run {
                val s = body.lastIndexOf('<', m.range.first).coerceAtLeast(0)
                val e = body.indexOf('>', m.range.last).let { if (it < 0) body.length else it + 1 }
                body.substring(s, e.coerceAtMost(body.length))
            }
            val title = attr(tag, "title") ?: attr(tag, "aria-label")
                ?: RE_TITLE_ATTR.find(block)?.groupValues?.get(1)
                ?: RE_ALT_ATTR.find(block)?.groupValues?.get(1)
                ?: slugTitle(url)
            val thumbRx = RE_THUMB
            val thumb = thumbRx.find(block)?.groupValues?.get(1) ?: thumbRx.findAll(before).lastOrNull()?.groupValues?.get(1) ?: ""
            out += SiteHit(def, unescape(title), url, https(thumb), Match.durationIn(block))
            if (out.size >= 40) break
        }
        return out
    }

    private fun attr(tag: String, name: String): String? =
        Regex("""\s$name="([^"]{6,250})"""").find(tag)?.groupValues?.get(1)

    private fun slugTitle(url: String): String =
        url.trimEnd('/').substringAfterLast('/').removeSuffix(".html")
            .replace(Regex("^[0-9]+-"), "").replace(Regex("-xh[A-Za-z0-9]{4,}$"), "")
            .replace('-', ' ').replace('_', ' ').replace('+', ' ').trim()
            .replaceFirstChar { it.uppercase() }

    internal fun unescape(s: String): String {
        var t = s.replace("&amp;", "&").replace("&quot;", "\"").replace("&#39;", "'").replace("&#039;", "'")
            .replace("&apos;", "'").replace("&lt;", "<").replace("&gt;", ">").replace("&nbsp;", " ")
        t = Regex("&#(\\d{2,6});").replace(t) { m -> m.groupValues[1].toIntOrNull()?.let { runCatching { String(Character.toChars(it)) }.getOrNull() } ?: "" }
        t = Regex("&#x([0-9a-fA-F]{2,6});").replace(t) { m -> m.groupValues[1].toIntOrNull(16)?.let { runCatching { String(Character.toChars(it)) }.getOrNull() } ?: "" }
        return t.replace(Regex("\\s+"), " ").trim()
    }

    /** A JSON string body (without quotes) → text. */
    internal fun jsonUnescape(s: String): String =
        runCatching { (AddonClient.jsonFmt.parseToJsonElement("\"$s\"") as JsonPrimitive).content }.getOrDefault(s)

    internal fun https(u: String) = if (u.startsWith("http://")) "https://" + u.removePrefix("http://") else if (u.startsWith("//")) "https:$u" else u

    internal fun baseDomain(host: String): String {
        val parts = host.lowercase().removePrefix("www.").split('.')
        return if (parts.size >= 2) parts.takeLast(2).joinToString(".") else host
    }
}

/** Pure matching helpers (unit-tested). */
object Match {
    private val stop = setOf("the", "a", "an", "and", "with", "in", "on", "of", "to", "for", "her", "his", "is", "at", "scene", "video",
        "hd", "4k", "1080p", "720p", "full", "porn", "xxx", "new", "sex", "by", "from", "my", "me", "it", "you", "s")
    private val compilation = setOf("compilation", "pmv", "trailer", "preview", "teaser", "highlights", "cumpilation", "recap", "promo")

    fun words(s: String): List<String> =
        Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(Regex("\\p{Mn}+"), "")
            .replace("'s ", " ").replace("’s ", " ")
            .split(Regex("[^\\p{L}\\p{Nd}]+")).filter { it.length > 1 && it !in stop }

    /** Drops what sites never have in their titles: "Scene 2", "(2024)", "[4K]", "Part 1" stays. */
    fun cleanTitle(s: String): String = s
        .replace(Regex("""\[[^\]]*]"""), " ")
        .replace(Regex("""\((?:19|20)\d{2}\)"""), " ")
        .replace(Regex("""(?i)\bscene\s*\d+\b"""), " ")
        .replace(Regex("""(?i)\b(?:4k|2160p|1080p|720p|uhd|hd)\b"""), " ")
        .replace(Regex("\\s+"), " ").trim()

    /** "12:34" / "1:02:03" / "754" (seconds) → seconds. */
    fun clock(s: String): Int {
        val t = s.trim()
        if (t.isEmpty()) return 0
        if (t.all { it.isDigit() }) return t.toIntOrNull() ?: 0
        val parts = t.split(':').map { it.toIntOrNull() ?: return 0 }
        return parts.fold(0) { acc, v -> acc * 60 + v }
    }

    /** First duration in a result's markup: "12:34", "1:02:03", "12 min", "12m", "25m 12s", "1h 2m", "1 h 5 min", "38 sec". */
    fun durationIn(block: String): Int {
        Regex(""">\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*<""").find(block)?.let { return clock(it.groupValues[1]) }
        Regex(""">\s*(?:(\d{1,2})\s*h(?:ours?)?\s*)?(?:(\d{1,3})\s*m(?:in(?:utes?)?)?\s*)?(?:(\d{1,2})\s*s(?:ec)?)?\s*<""").findAll(block).forEach { m ->
            val h = m.groupValues[1].toIntOrNull() ?: 0
            val mi = m.groupValues[2].toIntOrNull() ?: 0
            val s = m.groupValues[3].toIntOrNull() ?: 0
            val total = h * 3600 + mi * 60 + s
            if (total > 0) return total
        }
        Regex(""""(?:duration|length)"\s*:\s*"?(\d{2,5})"?""").find(block)?.let { return it.groupValues[1].toIntOrNull() ?: 0 }
        return 0
    }

    /** House rule: no Japanese content/sources. */
    fun isExcluded(title: String): Boolean {
        if (title.any { Character.UnicodeBlock.of(it).let { b -> b == Character.UnicodeBlock.HIRAGANA || b == Character.UnicodeBlock.KATAKANA } }) return true
        val w = words(title)
        return w.any { it == "jav" || it == "japanese" || it == "japan" || it == "uncensored" && "jav" in w }
    }

    private fun compact(s: String) = words(s).joinToString("")

    /**
     * 0..1: how likely the hit is this work.
     * Title: share of the work's title words found (recall), checked against extra words in the hit's title (precision);
     * the whole title in order counts as a full match. Performers: share of the cast found in the title or the site's
     * cast list. Studio and duration add or remove a little. Compilations/trailers lose points unless asked for.
     */
    fun score(q: SiteQuery, h: SiteHit): Double {
        val hitTitle = words(h.title)
        val hw = (hitTitle + words(h.names.joinToString(" "))).toSet()
        val names = q.performers.filter { it.isNotBlank() }
        val nameWords = names.flatMap { words(it) }.toSet()
        val studioWords = words(q.studio).toSet()
        val tw = words(cleanTitle(q.title)).distinct()

        var titlePart = -1.0
        if (tw.isNotEmpty()) {
            val recall = tw.count { it in hw }.toDouble() / tw.size
            val extra = hitTitle.count { it !in tw && it !in nameWords && it !in studioWords }
            val precision = if (hitTitle.isEmpty()) 0.0 else 1.0 - extra.toDouble() / hitTitle.size
            titlePart = if (recall == 0.0) 0.0 else 0.75 * recall + 0.25 * precision
            val tc = compact(cleanTitle(q.title))
            if (tc.length >= 8 && compact(h.title).contains(tc)) titlePart = maxOf(titlePart, 0.97)
        }
        var namePart = -1.0
        if (names.isNotEmpty()) {
            namePart = names.sumOf { n ->
                val nw = words(n)
                when {
                    nw.isEmpty() -> 0.0
                    nw.all { it in hw } -> 1.0
                    nw.size > 1 && nw.first() in hw && h.names.isEmpty() -> 0.35   // first name only, in a title
                    else -> 0.0
                }
            } / names.size
        }
        var base = when {
            titlePart >= 0 && namePart >= 0 -> 0.62 * titlePart + 0.38 * namePart
            titlePart >= 0 -> titlePart
            namePart >= 0 -> namePart
            else -> 0.0
        }
        if (studioWords.isNotEmpty()) {
            val sc = compact(q.studio)
            if (studioWords.all { it in hw } || (sc.length >= 5 && compact(h.title).contains(sc))) base += 0.08
        }
        if (q.durSec > 0 && h.durSec > 0) {
            val d = kotlin.math.abs(q.durSec - h.durSec).toDouble() / q.durSec
            base += when { d < 0.05 -> 0.12; d < 0.15 -> 0.06; d < 0.35 -> 0.0; else -> -0.12 }
        }
        val qw = words(q.title).toSet()
        if (hitTitle.any { it in compilation } && qw.none { it in compilation }) base -= 0.15
        return base.coerceIn(0.0, 1.0)
    }

    /**
     * Best first; among close scores the sites alternate so one site can't fill the whole first row,
     * and longer (full) videos go before short clips.
     */
    fun rank(hits: List<SiteHit>): List<SiteHit> {
        val sorted = hits.sortedWith(compareByDescending<SiteHit> { (it.score * 20).toInt() }.thenByDescending { it.durSec >= 300 }.thenByDescending { it.score })
        val out = ArrayList<SiteHit>(sorted.size)
        var i = 0
        while (i < sorted.size) {
            val band = (sorted[i].score * 20).toInt()
            var j = i
            while (j < sorted.size && (sorted[j].score * 20).toInt() == band) j++
            val group = sorted.subList(i, j).groupBy { it.site.id }.values.map { it.toMutableList() }
            var any = true
            while (any) {
                any = false
                for (g in group) if (g.isNotEmpty()) { out += g.removeAt(0); any = true }
            }
            i = j
        }
        return out
    }

    fun label(score: Double): String = when {
        score >= 0.6 -> "تطابق قوي"
        score >= 0.35 -> "ممكن يكون هو"
        else -> ""
    }
}
