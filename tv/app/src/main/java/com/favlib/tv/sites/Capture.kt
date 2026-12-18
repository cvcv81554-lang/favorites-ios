package com.favlib.tv.sites

/**
 * Headless capture, the pure part (unit-tested; no Android types).
 *
 * When a site result is played, its page loads in an invisible WebView (ui/sites/HeadlessCapture.kt). Every media link
 * the page touches is reported here as a [Captured]: network requests the WebView makes, the <video>'s own source,
 * player config objects (jwplayer, video.js, flowplayer, KVS flashvars, mediaDefinitions, stream_data, initials …) and
 * the per-site parsers run over the live page HTML. [Capture.rank] chooses what the app's own player plays.
 */
enum class CapSrc { NET, VIDEO, CONFIG, HTML, EXTRACTOR }

enum class CapKind { HLS, DASH, FILE }

data class Captured(
    val url: String,
    val src: CapSrc,
    val kind: CapKind,
    val quality: Int = 0,
    /** The Referer the page itself sent with this request (an iframe player's page), "" = the page. */
    val referer: String = "",
    /** Seen with a Range header (a progressive video the player is reading). */
    val range: Boolean = false,
    /** Duration (s) of the page's <video> that plays this link; 0 = unknown. */
    val dur: Double = 0.0,
    /** Order seen (the first HLS playlist a player loads is its master). */
    val seq: Int = 0,
)

/** Why a page gave no video. */
enum class CaptureFail { BLOCKED, CHALLENGE, NO_VIDEO, PLAYER }

object Capture {
    /** Whole capture (load + age gate + play click + settle). */
    const val TIMEOUT_MS = 20_000L
    /** The per-site extractor is only used when it answers this fast. */
    const val QUICK_MS = 3_000L
    /** After a good link turns up, wait this long for a better variant (master playlist, 1080p). */
    const val SETTLE_MS = 1_800L
    /** Results tried in a row when one fails (the one picked + 2 more). */
    const val MAX_TRIES = 3

    /** Short technical summary of the last failed capture (hosts and counts only) — shown small on the failure screen. */
    @Volatile var lastDiag: String = ""

    fun message(f: CaptureFail): String = when (f) {
        CaptureFail.BLOCKED -> "محجوب على شبكتك — شغّل الـ VPN وجرّب مرة ثانية"
        CaptureFail.CHALLENGE -> "الموقع طلب تحقق — افتح صفحة الموقع وكمّل التحقق"
        CaptureFail.NO_VIDEO -> "ما لقيت فيديو في الصفحة"
        CaptureFail.PLAYER -> "الفيديو ما اشتغل بمشغّل التطبيق"
    }

    // ── what a link is ───────────────────────────────────────────────────────────

    private val adHosts = listOf(
        "doubleclick", "googlesyndication", "googleads", "exoclick", "exosrv", "trafficjunky", "trafficstars", "tsyndicate",
        "juicyads", "magsrv", "realsrv", "adnxs", "popads", "propeller", "adsterra", "adspyglass", "a-ads", "adtng",
        "clickadu", "hilltopads", "ero-advertising", "plugrush", "adxpremium", "imasdk", "vast.", "adserver", "adsco.re",
    )
    private val adWords = listOf(
        "preview", "thumb", "/tn/", "sprite", "teaser", "trailer", "/ads/", "/ad/", "advert", "vast", "vpaid", "preroll",
        "pre-roll", "midroll", "banner", "promo", "creative", "_small.mp4", "/previews/", "videopreview", "intro.mp4",
        "loading.mp4", "blank.mp4", "silence", "/sample", "storyboard",
    )

    fun host(u: String): String = u.substringAfter("://", "").substringBefore('/').substringBefore('?').substringBefore(':')
        .substringAfter('@').lowercase()

    fun isAd(u: String): Boolean {
        val l = u.lowercase()
        val h = host(l)
        if (adHosts.any { h.contains(it) }) return true
        val path = l.substringAfter(h).substringBefore('?')
        return adWords.any { path.contains(it) }
    }

    /** Media kind from the link alone, or null when it isn't one. [range] = the request asked for a byte range. */
    fun kindOf(u: String, range: Boolean = false, accept: String = ""): CapKind? {
        val l = u.lowercase().substringBefore('#')
        if (!l.startsWith("http")) return null
        val path = l.substringBefore('?')
        val q = l.substringAfter('?', "")
        return when {
            path.endsWith(".m3u8") || path.contains(".m3u8/") || q.contains("format=m3u8") -> CapKind.HLS
            path.endsWith(".mpd") -> CapKind.DASH
            Regex("""\.(mp4|m4v|webm|mov)(/|$)""").containsMatchIn(path) || path.contains("/get_file/") -> CapKind.FILE
            path.matches(Regex(""".*\.(ts|m4s|aac|m4a|vtt|srt|js|css|json|jpe?g|png|gif|webp|svg|woff2?|ico|html?)$""")) -> null
            accept.startsWith("video/") -> CapKind.FILE
            range && !path.endsWith("/") -> CapKind.FILE
            else -> null
        }
    }

    private val heights = setOf(144, 240, 360, 480, 540, 576, 720, 1080, 1440, 2160)

    /** Height in the link ("720p", "_1080.mp4", "/480/", "hd720"), 0 = unknown. */
    fun height(u: String, label: String = ""): Int {
        for (s in listOf(label, u.substringBefore('?'))) {
            if (s.isEmpty()) continue
            Regex("""(?i)(\d{3,4})p""").findAll(s).map { it.groupValues[1].toInt() }.firstOrNull { it in heights }?.let { return it }
            if (Regex("""(?i)\b4k\b""").containsMatchIn(s)) return 2160
            Regex("""(?i)(?:^|[/_\-.=x]|hd)(\d{3,4})(?=[/_\-.]|$)""").findAll(s).map { it.groupValues[1].toInt() }
                .lastOrNull { it in heights }?.let { return it }
        }
        return 0
    }

    /** A link seen by the WebView → candidate, or null (ads, previews, thumbnails, segments, non-media). */
    fun candidate(
        url: String, src: CapSrc, seq: Int = 0, referer: String = "", range: Boolean = false, accept: String = "", label: String = "",
    ): Captured? {
        val u = url.trim().replace("\\/", "/").replace("&amp;", "&")
        if (u.length > 4000 || isAd(u)) return null
        val k = kindOf(u, range, accept) ?: return null
        return Captured(u, src, k, height(u, label), referer, range, 0.0, seq)
    }

    // ── which one plays ──────────────────────────────────────────────────────────

    /** Higher = better. ≤ 1080p preferred; adaptive masters rank like ~800p; the page's own playing source wins. */
    fun score(c: Captured, all: List<Captured> = emptyList()): Int {
        var s = when {
            c.quality in 1..Extract.MAX_HEIGHT -> c.quality + (if (c.kind == CapKind.FILE) 1 else 0)
            c.quality > Extract.MAX_HEIGHT -> 200                       // 4K only when nothing else
            c.kind != CapKind.FILE -> 800                               // master: the player picks ≤ 1080p
            else -> 420                                                 // unknown mp4 (≈ 480p)
        }
        if (c.kind == CapKind.HLS && c.quality == 0) {
            val l = c.url.lowercase()
            if (l.contains("master") || l.contains("playlist") || l.contains("index.m3u8")) s += 40
            val firstHls = all.filter { it.kind == CapKind.HLS }.minByOrNull { it.seq }
            if (firstHls != null && firstHls.url == c.url) s += 30
        }
        when (c.src) {
            CapSrc.VIDEO -> s += 60
            CapSrc.CONFIG, CapSrc.HTML, CapSrc.EXTRACTOR -> s += 25
            CapSrc.NET -> if (c.range) s += 10
        }
        if (c.dur in 0.5..45.0) s -= 2_000                               // a short clip playing = an ad / preview
        else if (c.dur > 120) s += if (c.src == CapSrc.VIDEO) 300 else 150   // the page's own player plays it: proven
        return s
    }

    /** Distinct, ranked, best first. */
    fun rank(list: List<Captured>): List<Captured> {
        val merged = LinkedHashMap<String, Captured>()
        for (c in list) {
            val key = c.url.substringBefore('#')
            val old = merged[key]
            merged[key] = if (old == null) c else old.copy(
                src = if (score(c) > score(old)) c.src else old.src,
                quality = maxOf(old.quality, c.quality), referer = old.referer.ifEmpty { c.referer },
                range = old.range || c.range, dur = maxOf(old.dur, c.dur), seq = minOf(old.seq, c.seq),
            )
        }
        val all = merged.values.toList()
        return all.sortedByDescending { score(it, all) }
    }

    /** True when it is worth stopping now: the page plays a real-length video, or a good link waited [SETTLE_MS]. */
    fun ready(list: List<Captured>, msSinceFirstGood: Long, elapsedMs: Long): Boolean {
        if (list.any { it.dur > 60 && it.src == CapSrc.VIDEO }) return true
        val good = list.any { it.kind != CapKind.FILE || it.quality > 0 || it.src != CapSrc.NET || it.dur > 60 }
        if (good) return msSinceFirstGood >= SETTLE_MS
        // only an unknown mp4 from the network: give the page a few more seconds to show its real player
        return list.isNotEmpty() && elapsedMs >= 9_000
    }

    /** Page text → why there is no video (Cloudflare / captcha / a national block page). */
    fun classifyPage(title: String, text: String): CaptureFail? {
        val t = (title + " " + text.take(3000)).lowercase()
        if (listOf("just a moment", "cf-chl", "challenge-platform", "verify you are human", "are you a robot", "captcha",
                "checking your browser", "attention required", "ddos-guard").any { t.contains(it) }) return CaptureFail.CHALLENGE
        if (listOf("محجوب", "تم حجب", "غير متاح في بلدك", "الموقع المطلوب غير متاح", "access denied", "not available in your country",
                "blocked in your country", "unavailable in your region", "legal reasons").any { t.contains(it) }) return CaptureFail.BLOCKED
        return null
    }

    /** Main-frame redirect off the site: to a filtering page → blocked. */
    fun looksLikeBlockHost(host: String): Boolean {
        val h = host.lowercase()
        return h.endsWith(".gov.sa") || h.endsWith(".sa") && (h.contains("block") || h.contains("filter")) ||
            listOf("blocked", "block.", "filter", "netsweeper", "fortiguard", "websense").any { h.contains(it) }
    }

    /** Merges cookie headers, later wins per name (WebView cookies over the app's jar). */
    fun mergeCookies(vararg headers: String?): String {
        val m = LinkedHashMap<String, String>()
        for (h in headers) {
            if (h.isNullOrBlank()) continue
            for (part in h.split(';')) {
                val p = part.trim()
                val i = p.indexOf('=')
                if (i <= 0) continue
                m[p.substring(0, i)] = p.substring(i + 1)
            }
        }
        return m.entries.joinToString("; ") { it.key + "=" + it.value }
    }

    /** Headers for the native player: the WebView's UA, the page (or the iframe that asked) as Referer/Origin, its cookies. */
    fun headers(c: Captured, page: String, ua: String, cookie: String): Map<String, String> {
        val ref = c.referer.ifEmpty { page }
        val scheme = ref.substringBefore("://", "https")
        val h = linkedMapOf("User-Agent" to ua, "Referer" to ref, "Origin" to "$scheme://${host(ref)}")
        if (cookie.isNotBlank()) h["Cookie"] = cookie
        return h
    }

    // ── which pages are videos ──────────────────────────────────────────────────

    /** A site's search page («تصفّح بنفسك») — it opens as a page, never captured. */
    fun isBrowsePage(url: String): Boolean {
        val u = url.lowercase().replace("://www.", "://")
        for (d in Sites.all) {
            for (t in listOf(d.browse, d.search)) {
                if (t.isEmpty() || t.contains("/api") || t.contains("webmasters")) continue
                val prefix = t.lowercase().replace("://www.", "://").substringBefore('{')
                if (prefix.length > 12 && u.startsWith(prefix)) return true
            }
        }
        return false
    }

    // ── next results when one fails ─────────────────────────────────────────────

    /**
     * Up to [max] other results that are most likely the same work: close in score (≥ «ممكن يكون هو»), similar length,
     * other sites first (a blocked site would fail again).
     */
    fun alternatives(h: SiteHit, list: List<SiteHit>, max: Int = MAX_TRIES - 1): List<SiteHit> {
        val floor = maxOf(0.35, h.score - 0.2)
        val ok = list.filter { it.page != h.page && it.score >= floor }.filter { o ->
            h.durSec <= 0 || o.durSec <= 0 || kotlin.math.abs(o.durSec - h.durSec).toDouble() / h.durSec < 0.35
        }
        val out = ArrayList<SiteHit>()
        val sites = hashSetOf(h.site.id)
        for (o in ok) if (out.size < max && sites.add(o.site.id)) out += o
        for (o in ok) if (out.size < max && o !in out) out += o
        return out
    }
}

/** The result lists the screens showed, so a failed result can move to the next one (process memory only). */
object SitePlay {
    private val lists = ArrayList<List<SiteHit>>()

    /** Called by a results screen for a work search (performer rows are different videos, so they aren't offered). */
    @Synchronized fun offer(q: SiteQuery, hits: List<SiteHit>) {
        note(hits)
        if (q.title.isBlank() || hits.size < 2) return
        lists.removeAll { l -> l.firstOrNull()?.page == hits.first().page }
        lists.add(0, hits.take(60))
        while (lists.size > 6) lists.removeAt(lists.size - 1)
    }

    /** Watch-history key for a site page; `site:` items open the site player instead of the add-on player. */
    fun historyKey(page: String) = "site:" + page
    fun pageOf(key: String): String? = if (key.startsWith("site:")) key.removePrefix("site:").takeIf { it.startsWith("http") } else null

    /** Every hit shown anywhere (performer rows, the sites tab…), so the player knows its thumbnail for «كمّل المشاهدة». */
    private val seen = object : LinkedHashMap<String, SiteHit>(256, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, SiteHit>?) = size > 800
    }
    @Synchronized fun note(hits: List<SiteHit>) { for (h in hits) if (h.page.isNotEmpty()) seen[h.page] = h }

    /** The hit for [page] from the last result lists (for its thumbnail / title), or null. */
    @Synchronized fun hit(page: String): SiteHit? {
        for (l in lists.asReversed()) l.firstOrNull { it.page == page }?.let { return it }
        return seen[page]
    }

    @Synchronized fun alternatives(page: String): List<SiteHit> {
        for (l in lists) {
            val h = l.firstOrNull { it.page == page } ?: continue
            return Capture.alternatives(h, l)
        }
        return emptyList()
    }
}
