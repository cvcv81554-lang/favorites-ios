package com.favlib.tv.sites

import android.content.Context
import android.util.Log
import com.favlib.tv.diag.Diag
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
    /**
     * HTML only: other forms of the site's search URL ({q}, {qd}), tried in order when [search] answers 404 / an error /
     * a page without one result link (KVS sites change theirs between themes and mirrors). The form that worked is
     * remembered for the session.
     */
    val alt: List<String> = emptyList(),
    /** The site answers a search without results with HTTP 404 and its own page (XVideos, XNXX): that is «nothing», not an error. */
    val notFoundEmpty: Boolean = false,
) {
    fun browseUrl(text: String): String {
        val enc = URLEncoder.encode(text, "UTF-8")
        val dashed = URLEncoder.encode(Match.words(text).joinToString("-"), "UTF-8")
        return browse.ifEmpty { search }.replace("{q}", enc).replace("{qd}", dashed).replace("{p}", "1")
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
    val others: List<SiteHit> = emptyList(),
    /** Best height the site shows for it (card badge, its page, or what played), 0 = not known. */
    val q: Int = 0,
    /** Uploader's tags that look like names (Eporner keywords): often advertising other performers, never a cast. */
    val weak: List<String> = emptyList(),
    /** Found on the asked performer's page of the site (which also lists suggested videos). */
    val credited: Boolean = false,
    /** false = found for her, not proven to be hers ([HitRules]). */
    val sure: Boolean = true,
    /** Key of the library work it is, when recognised. */
    val work: String? = null,
    /** The site's short silent clip of it, and still pictures its API lists ([Peek]). */
    val clip: String = "",
    val stills: List<String> = emptyList(),
    /** What the site's own tags say it is about ([SiteTags] ids). */
    val tags: List<String> = emptyList(),
)

/** What we are looking for: built from a library work or a watch item. */
@kotlinx.serialization.Serializable
data class SiteQuery(
    val title: String,
    val performers: List<String> = emptyList(),
    val studio: String = "",
    val durSec: Int = 0,
    val aliases: String = "",
    /** The work's own page (StashDB scene), read once to learn the names used in it. */
    val source: String = "",
    /** The name each of [performers] has in this work, "" when it is her usual one ([SceneCredits]). */
    val credits: List<String> = emptyList(),
) {
    /** The names in this work: the credited one where it differs. */
    fun credited(): List<String> = performers.mapIndexed { i, n -> credits.getOrNull(i)?.ifBlank { null } ?: n }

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
        // the name written on this work first, then her usual one
        val used = credited().map { it.trim() }.filter { it.isNotEmpty() }
        val renamed = used != names
        if (renamed) used.firstOrNull()?.let { out += "$it $t".take(120) }
        names.firstOrNull()?.let { out += "$it $t".take(120) }
        if (Match.words(t).size >= 2 || names.isEmpty()) out += t
        if (renamed) out += used.take(2).joinToString(" ")
        if (names.isNotEmpty()) out += names.take(2).joinToString(" ")
        return out.distinct()
    }
}

/** How one site answered (chips on the results screen, health for the home rows). */
enum class SiteState { OK, EMPTY, BLOCKED, OFFLINE, TIMEOUT, ERROR }

data class SiteResult(
    val state: SiteState,
    val count: Int = 0,
    val at: Long = System.currentTimeMillis(),
    /** Short reason of a failure for the chip («404», «مهلة»…), "" = none. */
    val why: String = "",
) {
    val failed: Boolean get() = state == SiteState.BLOCKED || state == SiteState.OFFLINE || state == SiteState.TIMEOUT || state == SiteState.ERROR
}

/** A site said no (bot check, geo block, captcha): different from "can't reach it". */
class SiteBlocked(msg: String) : IOException(msg)

object Sites {
    private const val TAG = "FavSites"

    /** The sites that come with the app. */
    internal val builtin: List<SiteDef> = listOf(
        SiteDef("eporner", "Eporner", SiteKind.EPORNER_API,
            "https://www.eporner.com/api/v2/video/search/?query={q}&per_page=40&page={p}&thumbsize=big&order=most-popular&gay=0&lq=0&format=json",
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
            performer = "https://www.porntrex.com/models/{slug}/", media = SiteMediaKind.KVS, domains = listOf("porntrex.com"),
            alt = listOf("https://www.porntrex.com/search/?q={q}")),
        SiteDef("xvideos", "XVideos", SiteKind.HTML, "https://www.xvideos.com/?k={q}",
            link = """href="((?:https://www\.xvideos\.com)?/video\.?[a-z0-9]+/[^"?#]+)"""", base = "https://www.xvideos.com",
            media = SiteMediaKind.XVIDEOS, domains = listOf("xvideos.com", "xvideos-cdn.com"), notFoundEmpty = true,
            alt = listOf("https://www.xvideos.com/?k={qd}", "https://www.xvideos.com/search/{qd}")),
        SiteDef("xhamster", "xHamster", SiteKind.HTML, "https://xhamster.com/search/{q}",
            link = """href="((?:https://(?:[a-z]{2}\.)?xhamster[0-9]*\.[a-z]+)?/videos/[^"?#]+)"""", base = "https://xhamster.com",
            performer = "https://xhamster.com/pornstars/{slug}", media = SiteMediaKind.XHAMSTER,
            domains = listOf("xhamster.com", "xhamster.desi", "xhamster2.com", "xhamster3.com", "xhamster19.com", "xhcdn.com")),
        SiteDef("xnxx", "XNXX", SiteKind.HTML, "https://www.xnxx.com/search/{q}",
            link = """href="((?:https://www\.xnxx\.com)?/video-[a-z0-9]+/[^"?#]+)"""", base = "https://www.xnxx.com",
            media = SiteMediaKind.XVIDEOS, domains = listOf("xnxx.com", "xnxx-cdn.com"), notFoundEmpty = true,
            alt = listOf("https://www.xnxx.com/search/{qd}/", "https://www.xnxx.com/search/{q}/0")),
        SiteDef("youporn", "YouPorn", SiteKind.HTML, "https://www.youporn.com/search/?query={q}",
            link = """href="((?:https://www\.youporn\.com)?/watch/[0-9]+/[^"?#]*)"""", base = "https://www.youporn.com",
            performer = "https://www.youporn.com/pornstar/{slug}/", media = SiteMediaKind.PH_NETWORK,
            domains = listOf("youporn.com", "ypncdn.com")),
        SiteDef("4tube", "4tube", SiteKind.HTML, "https://www.4tube.com/search?q={q}",
            link = """href="((?:https://www\.4tube\.com)?/videos/[0-9]+/[^"?#]+)"""", base = "https://www.4tube.com",
            media = SiteMediaKind.FOURTUBE, domains = listOf("4tube.com")),
        SiteDef("tnaflix", "TNAFlix", SiteKind.HTML, "https://www.tnaflix.com/search?what={q}",
            link = """href="((?:https://www\.tnaflix\.com)?/(?:[^/"?#]+/){0,3}video[0-9]+)"""", base = "https://www.tnaflix.com",
            domains = listOf("tnaflix.com")),
        // KVS: the search form differs between themes / mirrors, so every known form is tried (see [SiteDef.alt]); video
        // links may be /video/, /videos/ or /v/, on the site or a mirror it redirects to ([parseHtml] keeps the site's own)
        SiteDef("pornhat", "PornHat", SiteKind.HTML, "https://www.pornhat.com/search/{qd}/",
            link = KVS_LINK, base = "https://www.pornhat.com", performer = "https://www.pornhat.com/models/{slug}/",
            media = SiteMediaKind.KVS, domains = listOf("pornhat.com"),
            alt = listOf(
                "https://www.pornhat.com/search/?q={q}",
                "https://www.pornhat.com/search/{q}/",
                "https://www.pornhat.com/search/{qd}/?mode=async&function=get_block&block_id=list_videos_videos_list_search_result&q={q}&from_videos=1",
                "https://www.pornhat.com/?q={q}&from_videos=1",
            )),
        SiteDef("porntube", "PornTube", SiteKind.HTML, "https://www.porntube.com/search?q={q}",
            link = """href="((?:https?://(?:www\.)?porntube\.com)?/videos?/[^"?#]+)"""", base = "https://www.porntube.com",
            domains = listOf("porntube.com"), alt = listOf("https://www.porntube.com/search/{qd}")),
        SiteDef("drtuber", "DrTuber", SiteKind.HTML, "https://www.drtuber.com/search/videos/{qd}",
            link = """href="((?:https?://(?:www\.)?drtuber\.com)?/video/[0-9]+(?:/[^"?#]*)?)"""", base = "https://www.drtuber.com", performer = "https://www.drtuber.com/pornstar/{slug}",
            domains = listOf("drtuber.com"), alt = listOf("https://www.drtuber.com/search/videos?search={q}")),
        SiteDef("sunporno", "SunPorno", SiteKind.HTML, "https://www.sunporno.com/s/?q={q}",
            link = """href="((?:https?://(?:www\.)?sunporno\.com)?/(?:v|videos)/[0-9]+(?:/[^"?#]*)?)"""", base = "https://www.sunporno.com", performer = "https://www.sunporno.com/pornstars/{slug}/",
            domains = listOf("sunporno.com"), alt = listOf("https://www.sunporno.com/search/{qd}/", "https://www.sunporno.com/search?q={q}")),
        SiteDef("pornflip", "PornFlip", SiteKind.HTML, "https://www.pornflip.com/videos?qry={q}",
            link = """href="((?:https?://(?:www\.)?pornflip\.com)?/[A-Za-z0-9_-]{11}/(?:[a-z]{2}/)?[^"?#/]{6,})"""", base = "https://www.pornflip.com",
            domains = listOf("pornflip.com"), alt = listOf("https://www.pornflip.com/sq?q={q}")),
        SiteDef("thumbzilla", "Thumbzilla", SiteKind.HTML, "https://www.thumbzilla.com/search/?query={q}",
            link = """href="((?:https?://(?:www\.)?thumbzilla\.com)?/(?:video|watch)/[^"?#]+)"""", base = "https://www.thumbzilla.com",
            media = SiteMediaKind.PH_NETWORK, domains = listOf("thumbzilla.com"), alt = listOf("https://www.thumbzilla.com/search/{qd}/")),
        SiteDef("pornotube", "PornoTube", SiteKind.HTML, "https://www.pornotube.com/search/{qd}",
            link = """href="((?:https?://(?:www\.)?pornotube\.com)?/(?:[^/"?#]+/){0,3}video/[0-9]+(?:/[^"?#]*)?)"""",
            base = "https://www.pornotube.com", domains = listOf("pornotube.com"), alt = listOf("https://www.pornotube.com/search?q={q}")),
        SiteDef("goodporn", "GoodPorn", SiteKind.HTML, "https://goodporn.to/search/{qd}/",
            link = KVS_LINK, base = "https://goodporn.to", media = SiteMediaKind.KVS,
            domains = listOf("goodporn.to"), alt = listOf("https://goodporn.to/search/?q={q}")),
        SiteDef("pornhits", "PornHits", SiteKind.HTML, "https://www.pornhits.com/search/{qd}/",
            link = KVS_LINK, base = "https://www.pornhits.com", media = SiteMediaKind.KVS,
            domains = listOf("pornhits.com"), alt = listOf("https://www.pornhits.com/search/?q={q}")),
        SiteDef("youjizz", "YouJizz", SiteKind.HTML, "https://www.youjizz.com/search/{qd}-{p}.html",
            link = """href="((?:https?://(?:www\.)?youjizz\.com)?/videos/[^"/?#]*-[0-9]+\.html)"""",
            base = "https://www.youjizz.com", domains = listOf("youjizz.com")),
        SiteDef("nuvid", "Nuvid", SiteKind.HTML, "https://www.nuvid.com/search/{qd}",
            link = """href="((?:https?://(?:www\.)?nuvid\.com)?/video/[0-9]+(?:/[^"?#]*)?)"""",
            base = "https://www.nuvid.com", performer = "https://www.nuvid.com/pornstar/{slug}", domains = listOf("nuvid.com"),
            alt = listOf("https://www.nuvid.com/search?keyword={q}", "https://www.nuvid.com/search/videos/{qd}", "https://www.nuvid.com/search?q={q}")),
        // more optional sites (URL shapes from yt-dlp's extractors and the sites' search forms; not checked live)
        SiteDef("tube8", "Tube8", SiteKind.HTML, "https://www.tube8.com/searches.html?q={q}",
            link = """href="((?:https://www\.tube8\.com)?/(?:porn-video/[0-9]{4,}|[a-z0-9-]+/[a-z0-9-]+/[0-9]{5,})/?)"""", base = "https://www.tube8.com", performer = "https://www.tube8.com/pornstar/{slug}/",
            media = SiteMediaKind.PH_NETWORK, domains = listOf("tube8.com", "t8cdn.com"), alt = listOf("https://www.tube8.com/search/?query={q}")),
        SiteDef("pornerbros", "PornerBros", SiteKind.HTML, "https://www.pornerbros.com/search?q={q}",
            link = """href="((?:https://www\.pornerbros\.com)?/videos/[^"?#/]+_[0-9]+)"""", base = "https://www.pornerbros.com",
            domains = listOf("pornerbros.com")),
        SiteDef("fux", "Fux", SiteKind.HTML, "https://www.fux.com/search?q={q}",
            link = """href="((?:https://www\.fux\.com)?/video/[0-9]+/[^"?#]+)"""", base = "https://www.fux.com",
            domains = listOf("fux.com")),
        SiteDef("empflix", "EMPFlix", SiteKind.HTML, "https://www.empflix.com/search?what={q}",
            link = """href="((?:https://www\.empflix\.com)?/(?:[A-Za-z0-9._-]+/[^"/?#]+/video[0-9]+|videos/[^"/?#]+-[0-9]+\.html))"""",
            base = "https://www.empflix.com", domains = listOf("empflix.com")),
        SiteDef("analdin", "Analdin", SiteKind.HTML, "https://www.analdin.com/search/{qd}/",
            link = KVS_LINK, base = "https://www.analdin.com", media = SiteMediaKind.KVS, domains = listOf("analdin.com"),
            alt = listOf("https://www.analdin.com/search/?q={q}")),
        SiteDef("xozilla", "Xozilla", SiteKind.HTML, "https://www.xozilla.com/search/{qd}/",
            link = KVS_LINK, base = "https://www.xozilla.com", media = SiteMediaKind.KVS, domains = listOf("xozilla.com"),
            alt = listOf("https://www.xozilla.com/search/?q={q}")),
    )

    /** Added later and unverified live: off until the owner turns them on («إدارة المواقع»); a saved choice is kept as is. */
    val optional = setOf("porntube", "drtuber", "sunporno", "pornflip", "thumbzilla", "pornotube", "goodporn", "pornhits", "youjizz", "nuvid",
        "tube8", "pornerbros", "fux", "empflix", "analdin", "xozilla")
    /** Gone for good (checked 2026-12-23: no such name any more, sent to another site, no search left): listed, never asked. */
    val dead = setOf("goodporn", "pornhits", "pornotube")
    /** The everyday set: «الأساسية» in the site manager. */
    val basic: Set<String> get() = builtinIds - optional
    private val builtinIds = builtin.map { it.id }.toSet()

    /** A site of the app whose search changed, with what was read from the site itself ([UserSites.repair]); the old address stays as a second try. */
    internal fun fixed(d: SiteDef, r: UserSite?): SiteDef = if (r == null || !r.test.searchable || r.search.isEmpty() || r.link.isEmpty()) d else d.copy(
        kind = SiteKind.HTML, search = r.search, link = r.link, base = r.base.ifEmpty { d.base }, performer = r.performer.ifEmpty { d.performer },
        media = if (r.kvs) SiteMediaKind.KVS else d.media, domains = (d.domains + r.domains).distinct(), browse = "", alt = if (d.kind == SiteKind.HTML) listOf(d.search) + d.alt else emptyList())
    @Volatile private var mine: List<SiteDef> = builtin
    @Synchronized internal fun setFixed(m: Map<String, UserSite>) {
        mine = builtin.map { fixed(it, m[it.id]) }
        setExtra(all.filter { it.id.startsWith("u.") })
    }

    /** [builtin], then the owner's own sites that passed their test ([UserSites]). */
    @Volatile var all: List<SiteDef> = builtin
        private set
    private val ids: Set<String> get() = all.mapTo(HashSet()) { it.id }
    fun isOptional(id: String): Boolean = id in optional || id.startsWith("u.")

    @Synchronized internal fun setExtra(extra: List<SiteDef>) {
        all = mine + extra
        linkRx.clear()
        refresh()   // the saved choice stays: a stopped site comes back as it was
    }
    internal fun dropExtra(id: String) { if (id in _chosen.value) select(_chosen.value - id) }
    internal fun selection(saved: Set<String>?, off: Set<String>): Set<String> =
        (saved?.intersect(ids) ?: (builtinIds - optional - off)) - dead

    /** Light set used for the watch-home performer rows (official APIs + the big sites), to keep the TV fast. */
    val homeSet = setOf("eporner", "pornhub", "redtube", "xvideos", "xnxx", "xhamster", "youporn")

    fun byId(id: String): SiteDef? = all.firstOrNull { it.id == id }

    fun byHost(host: String): SiteDef? {
        val d = baseDomain(host)
        return all.firstOrNull { s -> s.domains.any { it == d } || baseDomain(s.base.substringAfter("://")) == d }
            ?: mirrors[d]?.let { id -> all.firstOrNull { it.id == id } }
    }

    /** KVS video links: /video/, /videos/ or /v/ + a numeric id (and slug) or a dashed slug, on any host ([parseHtml] filters). */
    internal const val KVS_LINK =
        """href="((?:https?://[^/"]+)?/(?:videos?|v)/(?:[0-9]{2,}(?:/[^"?#/]+)?|[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+)+)/?)""""

    /** «/pornstar/a-name/»: never a video, whatever a broad link pattern says. */
    private val MENU = setOf("pornstar", "pornstars", "model", "models", "channel", "channels", "category", "categories", "tag", "tags", "search", "user", "users", "member", "members", "profile", "profiles")
    private fun path(u: String) = (if ("://" in u) u.substringAfter("://").substringAfter('/', "") else u.trimStart('/')).substringBefore('?')

    /** Listing pages a broad link pattern also matches (/videos/most-popular/): never a video. */
    private val LISTING = setOf("most-popular", "top-rated", "most-viewed", "most-commented", "most-favourited", "most-favorited",
        "being-watched", "latest-updates", "new-videos", "longest-videos", "random-videos", "hd-videos", "top-videos")

    /**
     * Mirror domains learned this session: a site's own search request was redirected there by its server (not a filter
     * page, and the name carries the site's brand, e.g. pornhat.com → pornhat.one). At most 20, memory only.
     */
    private val mirrors = java.util.concurrent.ConcurrentHashMap<String, String>()

    internal fun noteMirror(def: SiteDef, finalUrl: String): Boolean {
        val h = Capture.host(finalUrl)
        if (h.isEmpty() || Capture.looksLikeBlockHost(h)) return false
        val d = baseDomain(h)
        val own = baseDomain(Capture.host(def.base))
        if (d == own || d in def.domains || mirrors[d] == def.id) return false
        val brand = own.substringBefore('.')
        if (brand.length < 4 || !d.startsWith(brand) || mirrors.size >= 20) return false
        mirrors[d] = def.id
        return true
    }

    // ── enabled sites, player choice, health (local prefs) ───────────────────────
    private val _chosen = MutableStateFlow(builtinIds - optional)
    /** The sites he turned on, the ones the app stopped included ([SiteHealth]). */
    val chosen: StateFlow<Set<String>> = _chosen
    private val _enabled = MutableStateFlow(builtinIds - optional)
    /** The sites that are asked: [chosen] without the stopped ones. */
    val enabled: StateFlow<Set<String>> = _enabled
    @Synchronized internal fun refresh() {
        val now = (_chosen.value intersect ids) - SiteHealth.paused
        if (now != _enabled.value) _enabled.value = now
    }
    private val _asked = MutableStateFlow(builtinIds - optional)
    /**
     * [enabled] as the screens follow it. A site the app turned on or stopped by itself ([UserSites], [SiteHealth]) must not start
     * the lists again while he looks through them: it counts from the next opening of the watch section ([adopt]).
     */
    val asked: StateFlow<Set<String>> = _asked
    @Synchronized fun adopt() { refresh(); _asked.value = _enabled.value }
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
        SiteFacts.init(ctx.applicationContext.filesDir)
        SiteMarks.init(ctx.applicationContext.filesDir)
        SiteNews.init(ctx.applicationContext.filesDir)
        Rescue.init(ctx.applicationContext.filesDir)
        Glimpse.init(ctx.applicationContext.filesDir)
        PicHash.init(ctx)
        AliasGuard.init(p)
        prefs = p
        SiteHealth.init(p)
        UserSites.init(p)
        SourceChoice.init(p)
        _chosen.value = selection(p.getStringSet("selected", null), p.getStringSet("off", null).orEmpty())
        adopt()
    }

    /** [his]: he did it himself. */
    @Synchronized fun setEnabled(id: String, on: Boolean, his: Boolean = true) {
        if (on) SiteHealth.revive(id, his)
        select(if (on) _chosen.value + id else _chosen.value - id, his)
    }

    @Synchronized fun select(requested: Set<String>, his: Boolean = true) {
        val chosen = requested.intersect(ids) - dead
        for (id in chosen - _chosen.value) SiteHealth.revive(id, his)   // turned on again
        prefs?.edit()?.putStringSet("selected", chosen)?.putStringSet("off", ids - chosen)?.apply()
        _chosen.value = chosen
        if (his) adopt() else refresh()
    }

    @kotlinx.serialization.Serializable
    private data class Choice(val on: List<String> = emptyList(), val keep: List<String> = emptyList(), val native: Boolean = true)
    private val choiceJson = kotlinx.serialization.json.Json { ignoreUnknownKeys = true; encodeDefaults = true }
    /** For [com.favlib.tv.sync.TvBackup]. */
    internal fun export(): String = choiceJson.encodeToString(Choice.serializer(), Choice(_chosen.value.sorted(), SiteHealth.kept(), preferNative))
    internal fun import(s: String) {
        val c = choiceJson.decodeFromString(Choice.serializer(), s)
        select(c.on.toSet()); preferNative = c.native
        for (id in c.keep) if (byId(id) != null) SiteHealth.setKeep(id, true)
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

    private fun note(id: String, r: SiteResult, whole: Int) {
        _health.value = _health.value + (id to r)
        SiteHealth.searched(id, r, whole)
        UserSites.noted(id, r.failed)
    }

    /** Sites being tested: searched even while they are off. */
    private val probing = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    internal suspend fun searchForTest(def: SiteDef, text: String): List<SiteHit> {
        probing.add(def.id)
        return try { search(def, text) } finally { probing.remove(def.id) }
    }

    /** The last answer noted for a site (with its short reason). */
    fun lastResult(id: String): SiteResult? = _health.value[id]

    // ── why a search failed (diag «الأداء والأعطال» + the chip) ─────────────────

    /** What the last search request of each site got: "code=200 final=host/path bytes=… links=0 …" (no query string). */
    private val lastInfo = java.util.concurrent.ConcurrentHashMap<String, String>()
    /** Sites whose last search read pages but found no result link in any of them (a layout we can't read). */
    private val unreadable = java.util.concurrent.ConcurrentHashMap.newKeySet<String>()
    /** One search diag per site per 10 minutes. */
    private val diagGate = RateGate(10 * 60_000L)

    /** Short reason for the chip: «404», «مهلة», «تحقق»… */
    fun shortWhy(e: Throwable): String {
        val m = e.message.orEmpty()
        Regex("""HTTP (\d{3})""").find(m)?.let { return it.groupValues[1] }
        return when {
            e is SiteBlocked -> when {
                m.contains("challenge") -> "تحقق"
                m.contains("age wall") -> "تحقق العمر"
                m.contains("region") -> "منطقة"
                m.contains("redirect") -> "تحويل"
                else -> "حجب"
            }
            e is UnknownHostException -> "DNS"
            e is ConnectException -> "اتصال"
            e is SSLException -> "شهادة"
            e is SocketTimeoutException -> "مهلة"
            m.contains("Invalid video response") -> "رد غريب"
            m.contains("bad url") -> "رابط"
            e is IOException -> "شبكة"
            else -> "قراءة"
        }
    }

    /** Short state on a site's chip: «12», «ما لقى», «تعذّر · 404»… */
    fun stateLabel(r: SiteResult): String {
        val base = when (r.state) {
            SiteState.OK -> return r.count.toString()
            SiteState.EMPTY -> return "ما لقى"
            SiteState.BLOCKED -> "حاجب البحث"
            SiteState.OFFLINE -> "ما يفتح"
            SiteState.TIMEOUT -> return "تأخّر"
            SiteState.ERROR -> "تعذّر"
        }
        return if (r.why.isEmpty()) base else "$base · ${r.why}"
    }

    /** The diag title's reason, in the owner's words. */
    internal fun searchReason(state: SiteState, why: String): String = when (state) {
        SiteState.BLOCKED -> "الموقع حاجب البحث" + if (why.isNotEmpty()) " ($why)" else ""
        SiteState.OFFLINE -> "ما وصلت للموقع" + if (why.isNotEmpty()) " ($why)" else ""
        SiteState.TIMEOUT -> "الموقع ما رد في وقته"
        SiteState.ERROR -> "رد بخطأ" + if (why.isNotEmpty()) " $why" else ""
        SiteState.EMPTY -> "فتحت الصفحة بس ما قريت منها نتايج"
        SiteState.OK -> "تمام"
    }

    /** "host/path" of a URL without its query string or fragment (safe for logs). */
    internal fun hostPath(url: String): String {
        val h = Capture.host(url)
        val path = url.substringAfter("://", "").substringAfter('/', "").substringBefore('?').substringBefore('#')
        return (h + "/" + path).trimEnd('/').take(90)
    }

    private fun logSearch(def: SiteDef, state: SiteState, why: String) {
        if (!diagGate.allow(def.id, System.currentTimeMillis())) return
        Diag.event("search", "${def.name}: " + searchReason(state, why), lastInfo[def.id].orEmpty())
    }

    /** True when the site failed in the last 15 minutes (the home rows don't ask it again). */
    fun recentlyFailed(id: String): Boolean {
        val r = _health.value[id] ?: return false
        // A 404 for one alias is not evidence the entire site is unavailable.
        if (r.state == SiteState.ERROR) return r.why == "404" && System.currentTimeMillis() - r.at < 20_000
        val cooldown = if (r.state == SiteState.TIMEOUT) 30_000 else 15 * 60_000
        return r.failed && System.currentTimeMillis() - r.at < cooldown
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
            val def = byHost(url.host) ?: return emptyList()
            if (def.id in optional) return emptyList()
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
        val res = fetchRaw(url, referer, accept, maxBytes)
        checkCode(res)
        if (res.code !in 200..299) throw IOException("HTTP ${res.code}")
        return res
    }

    /** The request as it came back (any HTTP code); only network errors are thrown. */
    internal suspend fun fetchRaw(url: String, referer: String? = null, accept: String? = null, maxBytes: Long = 4L * 1024 * 1024): HttpText {
        val b = try { Request.Builder().url(url) } catch (e: IllegalArgumentException) { throw IOException("bad url") }
        b.header("User-Agent", DESKTOP_UA).header("Accept-Language", "en-US,en;q=0.8")
        if (referer != null) b.header("Referer", referer)
        if (accept != null) b.header("Accept", accept)
        return fetchText(http, b.build(), maxBytes)
    }

    /** Throws [SiteBlocked] for a refusal (403/429/451/503, a bot check answered with 200). */
    internal fun checkCode(res: HttpText) {
        if (res.code == 403 || res.code == 429 || res.code == 451 || res.code == 503) throw SiteBlocked("HTTP ${res.code}")
        if (res.code in 200..299 && looksBlocked(res.body)) throw SiteBlocked("challenge")
    }

    /** Bot checks / captchas answered with 200. */
    internal fun looksBlocked(body: String): Boolean {
        val head = body.take(6000)
        return head.contains("cf-chl-") || head.contains("challenge-platform") || head.contains("<title>Just a moment") ||
            head.contains("g-recaptcha") && head.length < 6000 || head.contains("Attention Required! | Cloudflare")
    }

    // ── search ────────────────────────────────────────────────────────────────────

    /** Shared by every search in the app (rows, tabs, works), so a busy screen can't open dozens of requests. */
    private val searchSlots = Semaphore(3)

    /**
     * Searches every enabled site in parallel (2 at a time, 18 s per site): each tries the query [SiteQuery.variants]
     * until a strong match turns up; performer-only queries try the site's performer page first.
     */
    suspend fun searchAll(
        asked: SiteQuery,
        only: Set<String>? = null,
        deep: Boolean = false,
        /** The results so far (ranked, grouped) each time a site answers — from a background thread. */
        onPartial: ((List<SiteHit>) -> Unit)? = null,
        onSite: (String, SiteResult) -> Unit = { _, _ -> },
    ): List<SiteHit> = withContext(Dispatchers.Default) {
        val q = SceneCredits.fill(asked)
        val variants = q.variants()
        if (variants.isEmpty()) return@withContext emptyList()
        val defs = SourceChoice.ordered().filter { it.id in _enabled.value && (only == null || it.id in only) }
        fun finish(l: List<SiteHit>) = l.distinctBy { it.page }.filter { it.site.id in enabled.value }
            .let { Match.rank(it) }.let { SourceChoice.group(it) }
        val acc = ArrayList<SiteHit>()
        defs.map { def ->
            async(Dispatchers.IO) {
                val (hits, state) = guarded(def, if (deep) 30_000 else 18_000) { searchSite(def, q, variants, deep) }
                val r = lastResult(def.id)?.takeIf { it.state == (state ?: SiteState.EMPTY) && it.count == hits.size }
                withContext(Dispatchers.Main) { onSite(def.id, r ?: SiteResult(state ?: SiteState.EMPTY, hits.size)) }
                val mine = hits.take(if (deep) 200 else 60).map { it.copy(score = Match.score(q, it)) }
                if (onPartial != null && mine.isNotEmpty()) onPartial(synchronized(acc) { acc.addAll(mine); finish(acc) })
                mine
            }
        }.awaitAll().flatten()
            .let { finish(it) }
            .also { SitePlay.note(it) }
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
        if (def.id !in enabled.value || (skipFailed && recentlyFailed(def.id))) return@withPermit emptyList<SiteHit>() to null
        var failure: SiteState? = null
        var why = ""
        unreadable.remove(def.id)
        // the official APIs answer slowly through a VPN (Pornhub / RedTube timed out on the owner's TV)
        val found = withTimeoutOrNull(if (def.official) maxOf(timeoutMs, 22_000L) else timeoutMs) {
            try { block() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                failure = classify(e)
                why = shortWhy(e)
                Log.w(TAG, "search failed site=${def.id} cause=${e.javaClass.simpleName} why=$why")
                emptyList()
            }
        } ?: run { failure = SiteState.TIMEOUT; why = "مهلة"; emptyList() }
        if (def.id !in enabled.value) return@withPermit emptyList<SiteHit>() to null
        val hits = found.filterNot { Match.isExcluded(it.title) }.distinctBy { it.page }
        val state = failure ?: if (hits.isEmpty()) SiteState.EMPTY else SiteState.OK
        note(def.id, SiteResult(state, hits.size, why = why), hits.count { HitRules.full(it.durSec, 0) && !HitRules.mix(it.title) })
        if (failure != null) logSearch(def, state, why)
        else if (hits.isEmpty() && def.id in unreadable) logSearch(def, SiteState.EMPTY, "")
        hits to state
    }

    /** One video page through the same slots as the searches, with a timeout ([SiteFacts.read]). */
    internal suspend fun readPage(h: SiteHit): SiteFact? = searchSlots.withPermit { withTimeoutOrNull(12_000) { SiteFacts.read(h) } }

    /** The same with the page itself ([SiteFacts.open]); null = no answer in time. */
    internal suspend fun openPage(h: SiteHit): SiteFacts.Page? = searchSlots.withPermit { withTimeoutOrNull(14_000) { SiteFacts.open(h) } }

    /** A followed channel's newest videos through the app-wide slots. null = the site couldn't be asked now. */
    internal suspend fun channelLimited(def: SiteDef, url: String): Pair<List<SiteHit>, String>? = searchSlots.withPermit {
        if (def.id !in enabled.value || recentlyFailed(def.id)) return@withPermit null
        withTimeoutOrNull(20_000) { try { channel(def, url) } catch (e: CancellationException) { throw e } catch (e: Exception) { null } }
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
            if (i >= (if (q.credits.isEmpty()) 2 else 4)) break
        }
        if (out.isEmpty()) firstError?.let { throw it }
        return out
    }

    /**
     * Her page on the site ("/pornstars/first-last"). Its videos are marked [SiteHit.credited]
     * only when the page really is hers ([isHerPage]); a missing page (404, redirect) is just "nothing here" and does not
     * count as the site failing. Blocks and network errors are thrown.
     */
    internal suspend fun performerPage(def: SiteDef, name: String): List<SiteHit> {
        if (com.favlib.tv.data.DemoLaunch.active) return com.favlib.tv.ui.sites.DemoSites.answer(def.id, name)
        val slug = Match.words(name).joinToString("-")
        if (def.performer.isEmpty() || slug.isEmpty()) return emptyList()
        val res = try { getFinal(def.performer.replace("{slug}", slug)) }
        catch (e: SiteBlocked) { throw e }
        catch (e: IOException) { if (classify(e) == SiteState.OFFLINE || e is SocketTimeoutException) throw e else return emptyList() }
        val hits = parsePage(def, res.body, res.url)
        return if (isHerPage(res.url, res.body, name)) hits.map { it.copy(credited = true) } else hits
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
            try {
                withTimeoutOrNull(timeoutMs) { search(def, text, page) } ?: throw SocketTimeoutException("site search timeout")
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                logSearch(def, classify(e), shortWhy(e))
                throw e
            }
        }

    /** Free search by text (used when the query box is edited). */
    suspend fun search(def: SiteDef, text: String, page: Int = 1): List<SiteHit> {
        if (def.id !in enabled.value && def.id !in probing) return emptyList()
        if (com.favlib.tv.data.DemoLaunch.active) return if (page > 1) emptyList() else com.favlib.tv.ui.sites.DemoSites.answer(def.id, text)
        if (def.kind == SiteKind.HTML) return searchHtml(def, text, page)
        val url = fill(def.search, text, page)
        val res = try { fetchRaw(url, accept = if (def.official) "application/json" else null) } catch (e: IOException) {
            lastInfo[def.id] = "final=${hostPath(url)} net=${e.javaClass.simpleName}"
            throw e
        }
        lastInfo[def.id] = "code=${res.code} final=${hostPath(res.url.ifEmpty { url })} bytes=${res.body.length}"
        checkCode(res)
        if (res.code !in 200..299) throw IOException("HTTP ${res.code}")
        val body = res.body
        if (def.official && json(body).obj()?.get("videos") == null) {
            // the APIs answer "no videos" with an error object; anything else is not the API
            if (body.contains("\"code\"") || body.contains("No Videos", ignoreCase = true) || body.contains("\"count\"")) return emptyList()
            throw IOException("Invalid video response")
        }
        return when (def.kind) {
            SiteKind.EPORNER_API -> parseEporner(def, body)
            SiteKind.PORNHUB_API -> parsePornhub(def, body)
            SiteKind.REDTUBE_API -> parseRedtube(def, body)
            SiteKind.HTML -> parsePage(def, body, res.url)
        }
    }

    internal fun fill(template: String, text: String, page: Int): String {
        val enc = URLEncoder.encode(text, "UTF-8")
        val dashed = Match.words(text).joinToString("-").ifEmpty { enc }
        return template.replace("{q}", enc).replace("{qd}", URLEncoder.encode(dashed, "UTF-8")).replace("{p}", page.toString())
    }

    /** The search URL forms of an HTML site in the order they are tried: the one that worked last first. */
    internal fun searchForms(def: SiteDef, page: Int, working: String? = workingForm[def.id]): List<String> {
        val forms = (listOf(def.search) + def.alt).filter { page == 1 || it.contains("{p}") }
        return if (working != null && working in forms) listOf(working) + (forms - working) else forms
    }

    private val exploreGate = RateGate(30 * 60_000L)

    /** The form of each site's search URL that last gave results (session only). */
    private val workingForm = java.util.concurrent.ConcurrentHashMap<String, String>()

    /**
     * An HTML site's search: its URL forms in turn ([searchForms]) — the next one when a form answers 404 / 5xx or a page
     * without a result link. Once a form worked, the others are only tried on an error. Refusals, network errors and
     * timeouts end it at once (another form won't do better). What each form got goes to [lastInfo].
     */
    private suspend fun searchHtml(def: SiteDef, text: String, page: Int): List<SiteHit> {
        val forms = searchForms(def, page)
        val notes = ArrayList<String>()
        var firstErr: IOException? = null
        var readPages = 0
        var walls = 0
        var wallWhy: String? = null
        var none = 0
        try {
            for ((i, form) in forms.withIndex()) {
                if (def.id !in enabled.value && def.id !in probing) return emptyList()
                val url = fill(form, text, page)
                val tag = if (forms.size > 1) "v${(listOf(def.search) + def.alt).indexOf(form) + 1} " else ""
                val res = try { fetchRaw(url, maxBytes = 1536L * 1024) } catch (e: IOException) {
                    notes += tag + "final=${hostPath(url)} net=${e.javaClass.simpleName}"
                    throw e
                }
                val at = res.url.ifEmpty { url }
                val info = StringBuilder(tag).append("code=").append(res.code).append(" final=").append(hostPath(at))
                    .append(" bytes=").append(res.body.length)
                try { checkCode(res) } catch (e: SiteBlocked) { notes += info.append(" blocked").toString(); throw e }
                // XVideos / XNXX: «no video matches» is a 404 with the site's own page — nothing found, not a failure
                // (the other forms would get the same 404: not asked)
                if (res.code == 404 && def.notFoundEmpty && isOwnPage(def, res.body)) {
                    notes += info.append(" empty").toString()
                    return emptyList()
                }
                if (res.code !in 200..299) {
                    // others do it too (the TV's log: DrTuber, Nuvid, SunPorno), but there the address may also be the wrong one: the next forms are asked
                    if (res.code == 404 && res.body.length > 20_000 && isOwnPage(def, res.body)) none++
                    notes += info.toString()
                    if (firstErr == null) firstErr = IOException("HTTP ${res.code}")
                    continue
                }
                if (noteMirror(def, at)) info.append(" mirror")
                val hits = parsePage(def, res.body, at)
                readPages++
                notes += info.append(" links=").append(hits.size).toString()
                if (hits.isNotEmpty()) {
                    workingForm[def.id] = form
                    return hits
                }
                // sent to the home page / a region or age wall: not a «no results» page (another form may still work)
                wall(url, at, res.body)?.let { w -> notes[notes.size - 1] += " $w"; walls++; wallWhy = w }
                // a real «no results» page and a layout we can't read look the same: ask the next forms — unless already probed
                // in the last 30 minutes (an empty search then costs one request)
                if (i == 0 && !exploreGate.allow(def.id, System.currentTimeMillis())) break
            }
        } finally {
            lastInfo[def.id] = notes.joinToString(" | ")
        }
        if (readPages == 0 && none > 0 && none == notes.size) return emptyList()   // its own «nothing found» page every time
        if (readPages == 0) firstErr?.let { throw it }
        wallWhy?.let { if (walls == readPages) throw SiteBlocked(it) }
        if (readPages > 0 && notes.any { it.contains("links=0") && (Regex("""bytes=(\d+)""").find(it)?.groupValues?.get(1)?.toIntOrNull() ?: 0) > 40_000 })
            unreadable.add(def.id)
        return emptyList()
    }

    /** The body is the site's own page (its name in it, a real page size), not a CDN / proxy error page. */
    internal fun isOwnPage(def: SiteDef, body: String): Boolean {
        val brand = baseDomain(Capture.host(def.base)).substringBefore('.')
        return body.length >= 3_000 && body.contains(brand, ignoreCase = true)
    }

    /**
     * Why a search page with no result link is not a «no results» page: the search was sent to the home page
     * ("redirect"; YouPorn answered every search with its home page on the owner's TV), or the page is a region /
     * age-verification wall. null = a normal page (maybe really empty). Pure.
     */
    internal fun wall(asked: String, final: String, body: String): String? {
        val askedPath = hostPath(asked).substringAfter('/', "")
        val finalPath = hostPath(final).substringAfter('/', "")
        if (askedPath.isNotEmpty() && finalPath.isEmpty() &&
            Capture.host(asked).removePrefix("www.") == Capture.host(final).removePrefix("www.")) return "redirect"
        if (body.length > 150_000) return null
        val t = body.lowercase()
        if (REGION_WALL.any { it in t }) return "region"
        if (AGE_WALL.any { it in t }) return "age wall"
        return null
    }

    private val REGION_WALL = listOf("not available in your country", "not available in your region", "unavailable in your country",
        "unavailable in your region", "blocked due to legislation", "blocked in your country", "access from your country", "is not available in your location")
    private val AGE_WALL = listOf("verify your age to continue", "age verification is required", "you must verify your age",
        "complete age verification", "verify your age with")

    /** An HTML page of the site (search, performer page); [at] = the URL it was read from (relative links, mirrors). */
    internal fun parsePage(def: SiteDef, body: String, at: String = ""): List<SiteHit> = when (def.id) {
        "xhamster" -> parseXhamster(def, body).ifEmpty { parseHtml(def, body, at) }
        in API_LINKS -> parseHtml(def.copy(link = API_LINKS.getValue(def.id)), body, at).map { it.copy(page = embed(it.page)) }.distinctBy { it.page }
        else -> parseHtml(def, body, at)
    }

    /** Video links on the pages (channels, related videos) of the sites that are searched through an API. */
    private val API_LINKS = mapOf(
        "eporner" to """href="((?:https://www\.eporner\.com)?/(?:video-[A-Za-z0-9]+|hd-porn/[A-Za-z0-9]+)/[^"?#]*)"""",
        "pornhub" to """href="((?:https://www\.pornhub\.(?:com|org))?/view_video\.php\?viewkey=[a-z0-9]+)"""",
        "redtube" to """href="((?:https://www\.redtube\.com)?/[0-9]{4,})"""",
    )

    /** A video's own address as its API gives it, so one video has one key wherever it was found. The reverse of [Extract.watchPage]. */
    internal fun embed(page: String): String {
        val path = page.substringAfter("://").substringAfter('/', "")
        return when (baseDomain(Capture.host(page))) {
            "eporner.com" -> Regex("^(?:video-|hd-porn/)([A-Za-z0-9]+)").find(path)?.let { "https://www.eporner.com/embed/${it.groupValues[1]}/" }
            "pornhub.com", "pornhub.org" -> Regex("viewkey=([a-z0-9]+)").find(path)?.let { "https://www.pornhub.com/embed/${it.groupValues[1]}" }
            "redtube.com" -> Regex("^(\\d{4,})/?$").find(path)?.let { "https://embed.redtube.com/?id=${it.groupValues[1]}" }
            else -> null
        } ?: page
    }

    /** The newest videos of a channel's page ([Channels.lists]); empty = none found there. Errors are thrown. */
    internal suspend fun channel(def: SiteDef, url: String): Pair<List<SiteHit>, String> {
        if (com.favlib.tv.data.DemoLaunch.active) return com.favlib.tv.ui.sites.DemoSites.of(def.id, Channels.slug(url)) to Channels.slug(url)
        var error: IOException? = null
        for (u in Channels.lists(url)) {
            val res = try { getFinal(u) } catch (e: SiteBlocked) { throw e } catch (e: IOException) {
                if (classify(e) == SiteState.OFFLINE || e is SocketTimeoutException) throw e
                error = e; continue
            }
            val hits = parsePage(def, res.body, res.url).filterNot { Match.isExcluded(it.title) }
            if (hits.size >= 3) {
                val head = RE_H1.find(res.body.take(400_000))?.groupValues?.get(1)?.replace(RE_TAGS, " ")?.let { unescape(it) }.orEmpty()
                return hits to head.takeIf { it.length in 2..60 }.orEmpty()
            }
        }
        error?.let { throw it }
        return emptyList<SiteHit>() to ""
    }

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
            // keywords carry the cast on Eporner ("Alina Vale, blonde, …") and often names of others too: only a hint
            val words = o.str("keywords").split(',').map { it.trim() }
            val kw = words.filter { it.contains(' ') && it.length in 5..40 }
            SiteHit(def, unescape(o.str("title")), https(page), https(thumb), o.str("length_sec").toIntOrNull() ?: 0, weak = kw.take(20), tags = SiteTags.of("", words))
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
                Match.clock(o.str("duration")), names, stills = stills(o), tags = apiTags(o))
        }
    }

    /** `tags: [{"tag_name"}]` and `categories: [{"category"}]` of the Pornhub network's APIs (or plain texts). */
    private fun apiTags(o: JsonObject): List<String> = SiteTags.of("", listOf("tags", "categories").flatMap { k ->
        o.arr(k)?.mapNotNull { t -> (t as? JsonPrimitive)?.contentOrNull ?: t.obj()?.let { x -> x.str("tag_name").ifEmpty { x.str("category") } } }.orEmpty() })

    /** The API lists 16 pictures of each video: five of them, spread out. */
    private fun stills(o: JsonObject): List<String> = o.arr("thumbs")?.mapNotNull { t -> t.obj()?.str("src")?.ifEmpty { null } }.orEmpty()
        .let { l -> if (l.size < 5) emptyList() else (0 until 5).map { https(l[it * (l.size - 1) / 4]) } }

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
                Match.clock(o.str("duration")), names, stills = stills(o), tags = apiTags(o))
        }
    }

    /**
     * xHamster renders its lists from `window.initials` JSON: each video has "pageURL", "title", "duration" (s) and
     * "thumbURL". Read per object between one pageURL and the next.
     */
    internal fun parseXhamster(def: SiteDef, body: String): List<SiteHit> {
        val text = body.replace("\\/", "/")
        val ms = RE_XH_PAGE.scan(text).toList()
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
            val q = if (RE_XH_UHD.containsMatchIn(win)) 2160 else if (RE_XH_HD.containsMatchIn(win)) 720 else 0
            out += SiteHit(def, unescape(title), url, thumb, dur, q = q, clip = nearest(win, at, RE_XH_CLIP).orEmpty())
            if (out.size >= 40) break
        }
        return out
    }

    private val RE_XH_PAGE = Regex(""""pageURL"\s*:\s*"(https://[^"]*xhamster[0-9]*\.[a-z]+/videos/[^"]+)"""")
    private val RE_XH_TITLE = Regex(""""title"\s*:\s*"((?:[^"\\]|\\.){4,200})"""")
    private val RE_XH_DUR = Regex(""""duration"\s*:\s*(\d{1,5})""")
    private val RE_XH_THUMB = Regex(""""thumbURL"\s*:\s*"(https://[^"]+)"""")
    private val RE_TITLE_TEXT = Regex("""(?i)class=["'][^"']*title[^"']*["'][^>]*>\s*(?:<[^>]*>\s*)?([^<]{4,200})<""")
    private val RE_XH_CLIP = Regex(""""trailerURL"\s*:\s*"(https://[^"]+)"""")
    private val RE_XH_UHD = Regex(""""isUHD"\s*:\s*true""")
    private val RE_XH_HD = Regex(""""isHD"\s*:\s*true""")
    private val RE_TITLE_ATTR = Regex("""title="([^"]{6,250})"""")
    /** The title of a button on the card, not of the video. */
    private val RE_BUTTON = Regex("""(?i)^(?:add to|watch later|remove from|favou?rites?|play(?: video)?|like|dislike|share|report|download|preview)\b.{0,20}$""")
    private val RE_ALT_ATTR = Regex("""alt="([^"]{6,250})"""")
    private val RE_STANDIN = Regex("(?i)placeholder|blank|loading|spinner|pixel|1x1|18plus|no[-_]?image|/icons?/|logo|avatar")
    private val RE_ANY_IMAGE = Regex("""(?:https?:)?//[^"'()\s<>,]{8,400}\.(?:jpe?g|webp)""")
    private val RE_THUMB = Regex("""(?:data-src|data-original|data-thumb_url|data-mediumthumb|data-poster|data-thumbnail|poster|src)="((?:https?:)?//[^"]+\.(?:jpe?g|webp|png)[^"]*)"""")
    private val linkRx = java.util.concurrent.ConcurrentHashMap<String, Regex>()

    /** Group 1 of the match closest to [at] (a JSON object's fields sit around its "pageURL"). */
    private fun nearest(win: String, at: Int, rx: Regex): String? =
        rx.scan(win).minByOrNull { kotlin.math.abs(it.range.first - at) }?.groupValues?.get(1)

    /**
     * Video links matched by the site's URL pattern. Each result's details are read only from the markup between
     * the previous link and the next one, so a title or thumbnail never leaks from the neighbouring video.
     */
    private val alternateHref = Regex("""(?i)\bdata-(?:video-url|href|link)\s*=""")
    internal fun normalizeMarkup(body: String): String {
        var text = body
        if ("\\/" in text) text = text.replace("\\/", "/")
        if ("\\u002F" in text || "\\u002f" in text) text = text.replace("\\u002F", "/", true)
        if ("\\\"" in text) text = text.replace("\\\"", "\"")
        if ("data-" in text) text = alternateHref.replace(text, "href=")
        return text
    }

    internal fun parseHtml(def: SiteDef, body: String, at: String = ""): List<SiteHit> {
        val rx = linkRx.getOrPut(def.id + "|" + def.link) {
            val path = def.link.removePrefix("href=\"").removeSuffix("\"").replace("[^\"", "[^\"'")
            Regex("""\bhref\s*=\s*["']$path["'?#]""", RegexOption.IGNORE_CASE)
        }
        // relative links belong to the page they were read on (a mirror the search was redirected to)
        val origin = Capture.host(at).takeIf { it.isNotEmpty() && byHost(it)?.id == def.id }?.let { "https://$it" } ?: def.base
        val source = normalizeMarkup(body)
        val all = rx.scan(source).filter { m ->
            val u = m.groupValues[1]
            if (u.trimEnd('/').substringAfterLast('/') in LISTING) return@filter false
            if (path(u).trimEnd('/').let { p -> p.count { it == '/' } <= 1 && p.substringBefore('/').lowercase() in MENU }) return@filter false
            if (!u.startsWith("http", true)) return@filter u.startsWith("/") && !u.startsWith("//")
            // an absolute link: only the site's own domains / mirrors (never an ad or a partner site's video)
            val d = baseDomain(Capture.host(u))
            d in def.domains || byHost(Capture.host(u))?.id == def.id
        }.take(800).toList()
        // first occurrence of every distinct link marks where its block starts
        val starts = ArrayList<MatchResult>()
        val seen = HashSet<String>()
        for (m in all) if (seen.add(m.groupValues[1])) starts += m
        val out = ArrayList<SiteHit>()
        for ((i, m) in starts.withIndex()) {
            val path = m.groupValues[1]
            val url = if (path.startsWith("http", true)) path else origin + path
            val prevEnd = if (i > 0) starts[i - 1].range.last + 1 else 0
            val nextStart = if (i + 1 < starts.size) starts[i + 1].range.first else source.length
            // the block runs from this link to the next video's link; a little markup before it is used for the
            // thumbnail only (the previous video's title and duration sit there too)
            val to = (m.range.last + 1800).coerceAtMost(nextStart).coerceAtLeast(m.range.last + 1).coerceAtMost(source.length)
            val block = source.substring(m.range.first, to)
            val before = source.substring((m.range.first - 400).coerceAtLeast(prevEnd).coerceAtMost(m.range.first), m.range.first)
            val tag = run {
                val s = source.lastIndexOf('<', m.range.first).coerceAtLeast(0)
                val e = source.indexOf('>', m.range.last).let { if (it < 0) source.length else it + 1 }
                source.substring(s, e.coerceAtMost(source.length))
            }
            val title = attr(tag, "title") ?: attr(tag, "aria-label")
                ?: RE_TITLE_ATTR.scan(block).map { it.groupValues[1] }.firstOrNull { !RE_BUTTON.containsMatchIn(it) }
                ?: RE_ALT_ATTR.find(block)?.groupValues?.get(1)
                ?: slugTitle(url).takeIf { t -> t.any { it.isLetter() } }
                ?: RE_TITLE_TEXT.find(source.substring(m.range.first, (m.range.last + 5000).coerceAtMost(nextStart).coerceAtLeast(m.range.last + 1).coerceAtMost(source.length)))?.groupValues?.get(1)?.trim()
                ?: slugTitle(url)
            val thumbRx = RE_THUMB
            val thumb = thumbRx.scan(block).map { it.groupValues[1] }.firstOrNull { !RE_STANDIN.containsMatchIn(it) }
                ?: thumbRx.scan(before).map { it.groupValues[1] }.lastOrNull { !RE_STANDIN.containsMatchIn(it) }
                ?: RE_ANY_IMAGE.scan(source.substring(m.range.first, (m.range.last + 9000).coerceAtMost(nextStart).coerceAtLeast(m.range.last + 1).coerceAtMost(source.length)))
                    .map { it.value }.firstOrNull { !RE_STANDIN.containsMatchIn(it) } ?: ""
            // some cards carry a dozen preview pictures or drawings before the length
            val wide = source.substring(m.range.first, (m.range.last + 9000).coerceAtMost(nextStart).coerceAtLeast(m.range.last + 1).coerceAtMost(source.length))
            val dur = Match.durationIn(block).let { if (it > 0) it else Match.durationIn(wide) }
            val q = HitRules.cardQuality(wide).let { if (it == 0 && def.id == "hqporner") 1080 else it }   // that site has nothing less
            out += SiteHit(def, unescape(title), url, https(thumb), dur, q = q, tags = cardTags(block), clip = Peek.clip(wide + before).let { if (it.startsWith("/") && !it.startsWith("//")) origin + it else https(it) })
            if (out.size >= 80) break
        }
        return out
    }

    private val RE_CARD_TAG = Regex("""(?is)<a\b[^>]{0,300}?href=["'][^"']*/(?:tags?|categor(?:y|ies)|cats?)/[^"']{2,80}["'][^>]{0,200}>(.{0,120}?)</a>""")
    /** Some cards list the video's tags or categories. */
    private fun cardTags(block: String): List<String> =
        if ("/tag" !in block && "/cat" !in block) emptyList() else SiteTags.of("", RE_CARD_TAG.scan(block).take(30).map { unescape(it.groupValues[1].replace(RE_TAGS, " ")) }.toList())

    private fun attr(tag: String, name: String): String? =
        Regex("""\s$name="([^"]{6,250})"""").find(tag)?.groupValues?.get(1)

    private fun slugTitle(url: String): String =
        url.trimEnd('/').substringAfterLast('/').removeSuffix(".html").let { s -> runCatching { java.net.URLDecoder.decode(s.replace("+", " "), "UTF-8") }.getOrDefault(s) }
            .replace(Regex("(?<=[A-Za-z])-[0-9]{6,}$"), "")
            .replace(Regex("^[0-9]+-"), "").replace(Regex("-xh[A-Za-z0-9]{4,}$"), "")
            .replace('-', ' ').replace('_', ' ').replace('+', ' ').trim()
            .replaceFirstChar { it.uppercase() }

    private val ENTITIES = mapOf("rsquo" to "'", "lsquo" to "'", "sbquo" to "'", "prime" to "'", "ldquo" to "\"", "rdquo" to "\"", "bdquo" to "\"", "ndash" to "-", "mdash" to "-",
        "hellip" to "…", "eacute" to "é", "egrave" to "è", "aacute" to "á", "iacute" to "í", "oacute" to "ó", "uacute" to "ú", "ntilde" to "ñ", "ccedil" to "ç",
        "auml" to "ä", "ouml" to "ö", "uuml" to "ü", "szlig" to "ß", "bull" to "•", "middot" to "·", "trade" to "", "reg" to "", "copy" to "", "hearts" to "♥", "ampersand" to "&")
    private val RE_NAMED = Regex("&(?!lt;|gt;|nbsp;)([A-Za-z]{3,10});")

    internal fun unescape(s: String): String {
        var t = s.replace("&amp;", "&").replace("&quot;", "\"").replace("&#39;", "'").replace("&#039;", "'")
            .replace("&apos;", "'").replace(RE_NAMED) { ENTITIES[it.groupValues[1].lowercase()] ?: " " }.replace("&lt;", "<").replace("&gt;", ">").replace("&nbsp;", " ")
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

    private val marks = Regex("\\p{Mn}+")
    private val separators = Regex("[^\\p{L}\\p{Nd}]+")
    fun words(s: String): List<String> =
        Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(marks, "")
            .replace("'s ", " ").replace("’s ", " ")
            .split(separators).filter { it.length > 1 && it !in stop }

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
        Regex(""">\s*(?:(\d{1,2})\s*h(?:ours?)?\s*:?\s*)?(?:(\d{1,3})\s*m(?:in(?:utes?)?)?\s*:?\s*)?(?:(\d{1,2})\s*s(?:ec)?)?\s*<""").scan(block).forEach { m ->
            val h = m.groupValues[1].toIntOrNull() ?: 0
            val mi = m.groupValues[2].toIntOrNull() ?: 0
            val s = m.groupValues[3].toIntOrNull() ?: 0
            val total = h * 3600 + mi * 60 + s
            if (total > 0) return total
        }
        Regex(""""(?:duration|length)"\s*:\s*"?(\d{2,5})"?""").find(block)?.let { return it.groupValues[1].toIntOrNull() ?: 0 }
        Regex("""data-(?:duration|length|time)\s*=\s*["'](\d{1,2}:\d{2}(?::\d{2})?|\d{2,5})["']""").find(block)?.let { return clock(it.groupValues[1]) }
        // «Full video 23:10», «23:10 HD»: any clock inside the card's text
        Regex("""(?<![\d:])(\d{1,2}:[0-5]\d(?::[0-5]\d)?)(?![\d:])""").find(block.replace(Regex("<[^>]*>"), " "))?.let { return clock(it.groupValues[1]) }
        return 0
    }

    /** House rule: no Japanese content/sources. */
    fun isExcluded(title: String): Boolean {
        if (title.any { Character.UnicodeBlock.of(it).let { b -> b == Character.UnicodeBlock.HIRAGANA || b == Character.UnicodeBlock.KATAKANA } }) return true
        val w = words(title)
        return w.any { it == "jav" || it == "amwf" || it == "japanese" || it == "japan" || it == "uncensored" && "jav" in w }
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
        val hw = (hitTitle + words((h.names + h.weak).joinToString(" "))).toSet()
        val names = q.performers.filter { it.isNotBlank() }
        val alsoAs = names.map { n -> q.credits.getOrNull(q.performers.indexOf(n)).orEmpty() }
        val nameWords = (names + alsoAs).flatMap { words(it) }.toSet()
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
            namePart = names.withIndex().sumOf { (i, n) ->
                val nw = words(n)
                val cw = words(alsoAs[i])
                when {
                    cw.isNotEmpty() && cw.all { it in hw } -> 1.0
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

/** At most one event per key per [windowMs] (pure; thread-safe). */
class RateGate(private val windowMs: Long) {
    private val last = java.util.concurrent.ConcurrentHashMap<String, Long>()
    fun allow(key: String, now: Long): Boolean {
        val prev = last[key]
        if (prev != null && now - prev < windowMs) return false
        last[key] = now
        return true
    }
}
