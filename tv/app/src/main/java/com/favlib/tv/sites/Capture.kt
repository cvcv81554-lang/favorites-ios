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

/**
 * Why a page gave no video. AGE_WALL = an ID / age-verification wall (the VPN server's country has such a law).
 * MEMORY = the TV's memory was too full to open the page safely (the capture WebView was not started).
 */
enum class CaptureFail { BLOCKED, CHALLENGE, NO_VIDEO, PLAYER, AGE_WALL, MEMORY }

/** How the app's own HTTP fetch of the page went (the quick extractor), before/while the WebView loads it. */
enum class NetFail {
    DNS, CONNECT, TLS, RESET, TIMEOUT, HTTP_BLOCK, CHALLENGE, OFF_SITE, OTHER;

    /** The site can't be reached on this network at all (the WebView would fail the same way: same app, same route). */
    val unreachable: Boolean get() = this == DNS || this == CONNECT || this == TLS || this == RESET || this == OFF_SITE
}

/**
 * What the capture WebView saw of the page itself, for [Capture.verdict]. requests = sub-resources the page asked for
 * (0 = its HTML never arrived), committed = the document arrived and started drawing.
 */
data class CapSignals(
    val mainErr: Int = 0,
    val mainErrDesc: String = "",
    val ssl: Boolean = false,
    val blockRedirect: Boolean = false,
    val httpCode: Int = 0,
    val pageFail: CaptureFail? = null,
    val committed: Boolean = false,
    val requests: Int = 0,
    val probe: NetFail? = null,
    val safeBrowsing: Boolean = false,
    /** What the app's own fetch read in the page's text (an age / ID wall, a block page), when the page itself didn't say. */
    val probePage: CaptureFail? = null,
)

/** The choices on the failure screen, in the order shown (the first one gets focus). */
enum class FailAction { CONNECT_VPN, RETRY, OTHER_SITE, VPN_SETTINGS, OPEN_PAGE, BACK }

object Capture {
    /** Whole capture (load + age gate + play click + settle). */
    const val TIMEOUT_MS = 20_000L
    /**
     * Head start of the per-site extractor (the app's own fetch of the page, no WebView): the capture WebView only opens
     * when the extractor hasn't answered by then (both then race), found nothing, or was refused (challenge / HTTP block).
     */
    const val QUICK_MS = 4_500L
    /** A page whose HTML hasn't arrived by now (no sub-resource requested) counts as dropped by the network. */
    const val NO_ANSWER_MS = 20_000L
    /** After a good link turns up, wait this long for a better variant (master playlist, 1080p). */
    const val SETTLE_MS = 1_800L
    /** Results tried in a row when one fails (the one picked + 2 more). */
    const val MAX_TRIES = 3

    /** Short technical summary of the last failed capture (hosts and counts only) — shown small on the failure screen. */
    @Volatile var lastDiag: String = ""

    /** The reason and what to do, in one line (the note chip while the next result is tried). */
    fun message(f: CaptureFail, vpnOn: Boolean = false): String = reason(f, vpnOn) + " — " + advice(f, vpnOn)

    /** The reason alone, short (the failure screen's title). */
    fun reason(f: CaptureFail, vpnOn: Boolean = false): String = when (f) {
        CaptureFail.BLOCKED -> if (vpnOn) "الموقع ما فتح حتى مع الـVPN" else "الموقع محجوب على شبكتك"
        CaptureFail.CHALLENGE -> "الموقع طلب تحقق"
        CaptureFail.NO_VIDEO -> "ما لقيت فيديو في الصفحة"
        CaptureFail.PLAYER -> "الفيديو ما اشتغل بمشغّل التطبيق"
        CaptureFail.AGE_WALL -> "الموقع يطلب توثيق العمر بالهوية"
        CaptureFail.MEMORY -> "ذاكرة التلفزيون ممتلية"
    }

    /** One short line of what to do. [hasConf] = VPN settings exist on the TV. */
    fun advice(f: CaptureFail, vpnOn: Boolean = false, hasConf: Boolean = true): String = when (f) {
        CaptureFail.BLOCKED -> when {
            vpnOn -> "جرّب سيرفر VPN ثاني، أو جرّب بعدين"
            !hasConf -> "ما فيه إعدادات VPN في التلفزيون — أرسلها من الجوال من «إعدادات الـVPN»"
            else -> "شغّل VPN التطبيق وأعيد المحاولة"
        }
        CaptureFail.CHALLENGE -> "افتح صفحة الموقع وكمّل التحقق، بعدين ارجع وجرّب"
        CaptureFail.NO_VIDEO -> "الصفحة فتحت بس مشغّلها ما طلّع الفيديو — جرّب مرة ثانية أو موقع ثاني"
        CaptureFail.PLAYER -> "الرابط وصل بس ما اشتغل — جرّب مرة ثانية أو افتح صفحة الموقع"
        CaptureFail.AGE_WALL -> "هذا قانون بلد سيرفر الـVPN — غيّر السيرفر لبلد ثاني"
        CaptureFail.MEMORY -> "ما فتحت الصفحة عشان التطبيق ما يطيح — انتظر شوي وجرّب، أو سكّر التطبيق وافتحه من جديد"
    }

    /**
     * The failure screen's buttons: [main] = the action that fits the case (when there is one) + «جرّب مرة ثانية», the
     * first focused; [more] = what «خيارات أكثر» opens. At most three buttons show at once.
     */
    class FailLayout(val main: List<FailAction>, val more: List<FailAction>)

    fun failLayout(f: CaptureFail, vpnOn: Boolean, vpnBusy: Boolean, canConnect: Boolean, hasOther: Boolean): FailLayout {
        // full memory: never offer the site's page (another WebView); a retry runs after the app freed what it holds
        if (f == CaptureFail.MEMORY) return FailLayout(listOf(FailAction.RETRY), listOfNotNull(if (hasOther) FailAction.OTHER_SITE else null, FailAction.BACK))
        val net = f == CaptureFail.BLOCKED || f == CaptureFail.AGE_WALL
        val case = when {
            f == CaptureFail.BLOCKED && canConnect && !vpnOn && !vpnBusy -> FailAction.CONNECT_VPN
            f == CaptureFail.CHALLENGE -> FailAction.OPEN_PAGE
            hasOther -> FailAction.OTHER_SITE
            else -> null
        }
        val main = listOfNotNull(case, FailAction.RETRY)
        val more = buildList {
            if (hasOther) add(FailAction.OTHER_SITE)
            if (net) add(FailAction.VPN_SETTINGS)
            add(FailAction.OPEN_PAGE)
            if (!net) add(FailAction.VPN_SETTINGS)
            add(FailAction.BACK)
        }.filter { it !in main }
        return FailLayout(main, more)
    }

    fun actionLabel(a: FailAction): String = when (a) {
        FailAction.CONNECT_VPN -> "شغّل VPN التطبيق"
        FailAction.RETRY -> "جرّب مرة ثانية"
        FailAction.OTHER_SITE -> "جرّب موقع ثاني"
        FailAction.VPN_SETTINGS -> "إعدادات الـVPN"
        FailAction.OPEN_PAGE -> "افتح صفحة الموقع"
        FailAction.BACK -> "رجوع"
    }

    /** Diag event title: "RedTube: ما لقيت فيديو في الصفحة". */
    fun failTitle(site: String, f: CaptureFail, vpnOn: Boolean = false): String = "$site: " + reason(f, vpnOn)

    /**
     * The diag line ("a=1 · b=2 · …") as short lines for the support box: whole key=value parts, at most [width] characters
     * a line (a part longer than that gets a line of its own), at most [maxLines] lines (the rest joins the last one).
     */
    fun diagLines(diag: String, width: Int = 64, maxLines: Int = 4): List<String> {
        val parts = diag.split(" · ").map { it.trim() }.filter { it.isNotEmpty() }
        val lines = ArrayList<String>()
        var cur = StringBuilder()
        for (p in parts) {
            if (cur.isNotEmpty() && cur.length + 3 + p.length > width) { lines += cur.toString(); cur = StringBuilder() }
            if (cur.isNotEmpty()) cur.append("  ")
            cur.append(p)
        }
        if (cur.isNotEmpty()) lines += cur.toString()
        if (lines.size <= maxLines) return lines
        return lines.take(maxLines - 1) + lines.drop(maxLines - 1).joinToString("  ")
    }

    // ── why the page itself failed (WebView callbacks / the app's fetch → a reason) ──

    /** android.webkit.WebViewClient.ERROR_* values (kept as numbers so this stays pure). */
    private val networkErrors = setOf(-2, -5, -6, -7, -8, -9, -11)   // host lookup, proxy, connect, io, timeout, redirect loop, ssl
    private val netDescs = listOf("err_connection", "err_name", "err_address", "err_ssl", "err_cert", "err_empty_response",
        "err_timed_out", "err_network", "err_internet", "err_http2", "err_quic", "err_tunnel", "err_proxy", "err_socket",
        "err_bad_ssl", "err_dns")

    /** A main-frame WebView error → the reason (network trouble = the site is blocked/unreachable on this route). */
    fun mainError(code: Int, desc: String): CaptureFail {
        if (code in networkErrors) return CaptureFail.BLOCKED
        val d = desc.lowercase()
        return if (netDescs.any { d.contains(it) }) CaptureFail.BLOCKED else CaptureFail.NO_VIDEO
    }

    /** Exception of the app's own fetch → what it says about the route to the site (pure: java exceptions only). */
    fun netFail(e: Throwable): NetFail {
        val m = (e.message ?: "").lowercase()
        return when (e) {
            is SiteBlocked -> if (m.contains("challenge")) NetFail.CHALLENGE else NetFail.HTTP_BLOCK
            is java.net.UnknownHostException -> NetFail.DNS
            is java.net.ConnectException, is java.net.NoRouteToHostException, is java.net.PortUnreachableException -> NetFail.CONNECT
            is javax.net.ssl.SSLException -> NetFail.TLS
            is java.net.SocketTimeoutException, is java.io.InterruptedIOException -> NetFail.TIMEOUT
            is java.net.SocketException -> if (m.contains("reset") || m.contains("abort") || m.contains("broken pipe")) NetFail.RESET else NetFail.OTHER
            else -> if (m.contains("connection reset") || m.contains("unexpected end of stream")) NetFail.RESET else NetFail.OTHER
        }
    }

    /** Nothing was captured: the most likely reason, from what the WebView (and the app's own fetch) saw. */
    fun verdict(s: CapSignals): CaptureFail = when {
        s.blockRedirect -> CaptureFail.BLOCKED
        s.pageFail != null -> s.pageFail
        s.mainErr != 0 && mainError(s.mainErr, s.mainErrDesc) == CaptureFail.BLOCKED -> CaptureFail.BLOCKED
        s.ssl && !s.committed -> CaptureFail.BLOCKED
        s.httpCode == 403 || s.httpCode == 451 -> CaptureFail.BLOCKED
        s.httpCode == 429 || s.httpCode == 503 -> CaptureFail.CHALLENGE
        s.probe == NetFail.CHALLENGE && s.requests < 5 -> CaptureFail.CHALLENGE
        s.probe == NetFail.HTTP_BLOCK && s.requests < 5 -> CaptureFail.BLOCKED
        s.safeBrowsing -> CaptureFail.NO_VIDEO
        // the page's HTML never arrived (no sub-resource at all): silent drop / reset by the network, or the fetch failed too
        !s.committed && s.requests == 0 -> CaptureFail.BLOCKED
        s.probe?.unreachable == true && s.requests == 0 -> CaptureFail.BLOCKED
        // the WebView's page said nothing, but the page the app read is an ID / age wall or a block page
        s.probePage != null -> s.probePage
        else -> CaptureFail.NO_VIDEO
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
            fileExt.containsMatchIn(path) || path.contains("/get_file/") -> CapKind.FILE
            notMedia.matches(path) -> null
            accept.startsWith("video/") -> CapKind.FILE
            range && !path.endsWith("/") -> CapKind.FILE
            else -> null
        }
    }

    private val heights = setOf(144, 240, 360, 480, 540, 576, 720, 1080, 1440, 2160)
    // compiled once: these run for every request the capture WebView makes
    private val fileExt = Regex("""\.(mp4|m4v|webm|mov)(/|$)""")
    private val notMedia = Regex(""".*\.(ts|m4s|aac|m4a|vtt|srt|js|css|json|jpe?g|png|gif|webp|svg|woff2?|ico|html?)$""")
    private val hP = Regex("""(?i)(\d{3,4})p""")
    private val h4k = Regex("""(?i)\b4k\b""")
    private val hNum = Regex("""(?i)(?:^|[/_\-.=x]|hd)(\d{3,4})(?=[/_\-.]|$)""")

    /** Height in the link ("720p", "_1080.mp4", "/480/", "hd720"), 0 = unknown. */
    fun height(u: String, label: String = ""): Int {
        for (s in listOf(label, u.substringBefore('?'))) {
            if (s.isEmpty()) continue
            hP.scan(s).map { it.groupValues[1].toInt() }.firstOrNull { it in heights }?.let { return it }
            if (h4k.containsMatchIn(s)) return 2160
            hNum.scan(s).map { it.groupValues[1].toInt() }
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
        // ID / age-verification laws (UK, France, some US states …) where the VPN server is: no video without an ID check
        if (listOf("verify your age with", "age verification is required", "government-issued", "government issued id",
                "facial age estimation", "yoti", "verifymy", "allpasstrust", "go.cam", "not available in your state",
                "your state has", "age assurance", "elected officials", "verify your age before", "made the difficult decision",
                "suspend access", "age verification law").any { t.contains(it) }) return CaptureFail.AGE_WALL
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
        // a followed channel is a list of videos: its page is opened, not searched for one link
        if (SiteMarks.state.value.follows.any { it.page == url }) return true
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
        if (max <= 0) return emptyList()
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
    @Synchronized fun note(hits: List<SiteHit>) {
        val grouped = hits.filter { it.others.isNotEmpty() }
        SourceChoice.count(hits)
        for (h in grouped) SourceChoice.count(h.others)
        for (h in hits) if (h.page.isNotEmpty()) seen[h.page] = h
    }

    /** Shown lately and not proven to be hers, the newest first ([Recognize.idle]). */
    @Synchronized internal fun unproven(): List<SiteHit> = seen.values.filter { !it.sure && it.durSec >= HitRules.FULL_SEC && it.site.id in Sites.enabled.value }.reversed()

    @Synchronized fun options(page: String): List<SiteHit> {
        val h = seen[page] ?: hit(page) ?: return emptyList()
        return (listOf(h) + h.others).filter { it.site.id in Sites.enabled.value }
    }

    /** Register only the explicitly chosen work, not the full performer feed. */
    @Synchronized fun select(h: SiteHit, choice: SiteHit) {
        val group = (listOf(h) + h.others).distinctBy { it.page }
        seen[choice.page] = choice.copy(others = group.filter { it.page != choice.page }.map { it.copy(others = emptyList()) })
    }

    private var line: List<SiteHit> = emptyList()
    private val people = object : LinkedHashMap<String, List<String>>(64, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, List<String>>?) = size > 300
    }
    /** Library performers of a video, told by the card it was opened from. */
    @Synchronized fun who(page: String): List<String> = people[page].orEmpty()
    @Synchronized fun setWho(page: String, ids: List<String>) { people[page] = ids }

    /** The list a video was started from (one performer's results, a shelf): «التالي» comes from it. */
    @Synchronized fun line(l: List<SiteHit>) { line = l.take(400) }
    @Synchronized fun next(page: String): SiteHit? {
        val i = line.indexOfFirst { h -> h.page == page || h.others.any { it.page == page } }
        if (i < 0) return null
        return line.drop(i + 1).firstOrNull { it.site.id in Sites.enabled.value && it.page !in SiteMarks.state.value.seen && it.page !in SiteMarks.state.value.hidden }?.also { seen[it.page] = it }
    }

    /** The hit for [page] from the last result lists (for its thumbnail / title), or null. */
    @Synchronized fun hit(page: String): SiteHit? {
        seen[page]?.let { return it }
        for (l in lists) l.firstOrNull { it.page == page }?.let { return it }
        return seen[page]
    }

    @Synchronized fun alternatives(page: String, max: Int = Capture.MAX_TRIES - 1): List<SiteHit> {
        val group = options(page).filter { it.page != page }
        if (group.isNotEmpty()) return group.take(max.coerceAtLeast(0))
        for (l in lists) {
            val h = l.firstOrNull { it.page == page } ?: continue
            return Capture.alternatives(h, l.filter { it.site.id in Sites.enabled.value }, max)
        }
        return emptyList()
    }
}
