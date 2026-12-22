package com.favlib.tv.sites

import java.net.URLEncoder

/**
 * «أضف أي موقع»: works out how a video site is searched from its own pages. Pure (SiteFinderTest); [UserSites] does the
 * requests. Nothing here is specific to one site: the search address comes from the site's form / OpenSearch / JSON-LD
 * or from the few shapes most of these sites share, and the video links from the shape most result cards have.
 */
internal object SiteFinder {
    private val HOST = Regex("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,24}$")
    private val SHARED = setOf("co", "com", "net", "org", "gov", "edu", "ac")

    /** "https://www.Example.com/x?y" → "example.com"; null when it is not a public web address. */
    fun host(input: String): String? {
        val h = input.trim().lowercase().substringAfter("://").substringBefore('/').substringBefore('?').substringBefore('#')
            .substringAfterLast('@').substringBefore(':').removePrefix("www.").trimEnd('.')
        if (!HOST.matches(h) || h.length > 100 || h.endsWith(".local") || h.endsWith(".lan") || h.endsWith(".internal")) return null
        val parts = h.split('.')
        // «example.co.uk»: the app tells sites apart by their last two labels, which would be «co.uk» here
        if (parts.size >= 3 && parts[parts.size - 2] in SHARED && parts.last().length == 2) return null
        return h
    }

    /** Every address in a pasted text (new lines, spaces, commas), at most 20. */
    fun hosts(text: String): List<String> = text.split(Regex("[\\s,;،]+")).filter { it.isNotBlank() }.mapNotNull { host(it) }.distinct().take(20)

    private val REFUSED = listOf("preteen", "underage", "jailbait", "lolita", "shota", "deepfake", "leaked", "leaks", "hiddencam", "hidden cam",
        "voyeur", "torrent", "incest")

    /** The house rules, for the address and the page title: no Japanese content, no illegal / non-consensual kinds, no torrents. */
    fun refused(host: String, title: String): Boolean {
        val h = host.lowercase()
        val t = title.lowercase()
        if (Match.isExcluded(title) || Regex("(^|[.-])jav|jav([.-]|$)").containsMatchIn(h) || "japan" in h) return true
        return REFUSED.any { it.replace(" ", "") in h || it in t }
    }

    // ── search address ──────────────────────────────────────────────────────────

    private val FORM = Regex("""(?is)<form\b([^>]*)>(.{0,6000}?)</form>""")
    private val INPUT = Regex("""(?is)<input\b([^>]*)>""")
    private val LINK_TAG = Regex("""(?is)<link\b([^>]*)>""")
    private val JSON_LD = Regex(""""(?:target|urlTemplate)"\s*:\s*"(https?:[^"]{5,300}\{[^}"]{2,40}\}[^"]{0,80})"""")
    private fun attr(tag: String, name: String): String? =
        Regex("""(?is)(?:^|\s)$name\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))""").find(tag)?.let { m -> m.groupValues.drop(1).firstOrNull { it.isNotEmpty() } }

    fun absolute(u: String, base: String): String? {
        val x = Sites.unescape(u)
        return when {
            x.startsWith("https://") -> x
            x.startsWith("http://") -> "https://" + x.removePrefix("http://")
            x.startsWith("//") -> "https:$x"
            x.startsWith("/") -> base + x
            x.isEmpty() || x == "#" -> "$base/"
            x.contains(':') -> null
            else -> "$base/$x"
        }
    }

    /** Search addresses the page itself announces ({q} = the text). [base] = "https://host". */
    fun forms(html: String, base: String): List<String> {
        val own = Sites.baseDomain(Capture.host(base))
        val out = LinkedHashSet<String>()
        for (m in FORM.scan(html)) {
            val head = m.groupValues[1]
            val inputs = INPUT.scan(m.groupValues[2]).map { it.groupValues[1] }.toList()
            val text = inputs.firstOrNull { i ->
                val type = (attr(i, "type") ?: "text").lowercase()
                val n = attr(i, "name").orEmpty().lowercase()
                type in setOf("text", "search") && n.isNotEmpty() && !Regex("user|mail|login|pass|code").containsMatchIn(n)
            } ?: continue
            val name = attr(text, "name") ?: continue
            val action = absolute(attr(head, "action").orEmpty(), base) ?: continue
            if (Sites.baseDomain(Capture.host(action)) != own) continue
            val hidden = inputs.filter { (attr(it, "type") ?: "").equals("hidden", true) }.mapNotNull { i ->
                val n = attr(i, "name") ?: return@mapNotNull null
                val v = attr(i, "value").orEmpty()
                if (v.isEmpty() || v.length > 60 || Regex("token|csrf|nonce").containsMatchIn(n.lowercase())) null
                else URLEncoder.encode(n, "UTF-8") + "=" + URLEncoder.encode(v, "UTF-8")
            }
            val path = action.substringBefore('#')
            out += path + (if ('?' in path) "&" else "?") + (hidden + (URLEncoder.encode(name, "UTF-8") + "={q}")).joinToString("&")
            // many of these forms send the text to «/search/the-words/» with a script
            if (path.contains("search") && '?' !in path) out += path.trimEnd('/') + "/{qd}/"
        }
        for (m in JSON_LD.scan(html.replace("\\/", "/"))) {
            val u = m.groupValues[1].replace(Regex("\\{[^}]*\\}"), "{q}")
            absolute(u, base)?.takeIf { Sites.baseDomain(Capture.host(it)) == own }?.let { out += it }
        }
        return out.filter { usable(it) }.take(5)
    }

    /** The OpenSearch description's address, when the page names one. */
    fun openSearchUrl(html: String, base: String): String? = LINK_TAG.scan(html).map { it.groupValues[1] }
        .firstOrNull { attr(it, "type").orEmpty().contains("opensearchdescription") }?.let { attr(it, "href") }?.let { absolute(it, base) }

    fun openSearchForm(xml: String, base: String): String? {
        val t = Regex("""(?is)<(?:\w+:)?Url\b([^>]*)>""").scan(xml).map { it.groupValues[1] }
            .firstOrNull { attr(it, "type").orEmpty().contains("html") && attr(it, "template") != null }?.let { attr(it, "template") } ?: return null
        val u = Sites.unescape(t).replace("{searchTerms}", "{q}").replace(Regex("&?[A-Za-z]+=\\{[^}q]*\\?\\}"), "")
        return absolute(u, base)?.takeIf { usable(it) && Sites.baseDomain(Capture.host(it)) == Sites.baseDomain(Capture.host(base)) }
    }

    /** The shapes most of these sites share, commonest first. */
    fun guesses(base: String): List<String> = listOf(
        "/search/{qd}/", "/search/?q={q}", "/search?q={q}", "/?s={q}", "/search/{q}/", "/search/videos/{qd}", "/search?query={q}", "/search/video/?s={q}",
    ).map { base + it }

    /** One {q}/{qd}, and more than the bare home page before it (the app treats that prefix as «the site's search page»). */
    private fun usable(u: String): Boolean {
        val i = u.indexOf("{q")
        return u.length < 400 && i > 0 && u.substring(0, i).substringAfter("://").substringAfter('/', "").isNotEmpty()
    }

    // ── video links ─────────────────────────────────────────────────────────────

    private val HREF = Regex("""(?i)<a\b[^>]{0,600}?\bhref\s*=\s*["']([^"'#?\s]{2,300})""")
    private val NAV = setOf("search", "categories", "category", "cat", "tags", "tag", "models", "model", "pornstars", "pornstar", "stars", "star",
        "actress", "actor", "actors", "channels", "channel", "sites", "studios", "studio", "login", "signup", "register", "upload", "albums", "album",
        "photos", "gallery", "galleries", "playlists", "playlist", "members", "user", "users", "profile", "profiles", "community", "page", "pages",
        "dmca", "privacy", "terms", "contact", "about", "blog", "live", "cams", "author", "feed", "static", "assets", "images", "wp-content")
    private val THUMB = Regex("""(?i)<img\b|data-(?:src|original|thumb|webp)|background-image""")
    private val TIME = Regex("""\b\d{1,2}:\d{2}(?::\d{2})?\b|\b\d{1,3}\s*(?:min|m)\b""")

    private fun kind(seg: String): Char = when {
        seg.all { it.isDigit() } -> 'N'
        seg.count { it == '-' || it == '_' } >= 2 || seg.contains('-') && seg.any { it.isDigit() } -> 'S'
        seg.length in 6..24 && seg.any { it.isDigit() } && seg.any { it.isLetter() } -> 'I'
        else -> 'L'
    }

    /** What the pages of one kind have in common: "video/#/slug" (null = a menu / listing link). */
    private fun shape(path: String): List<Pair<Char, String>>? {
        val segs = path.trim('/').removeSuffix(".html").removeSuffix(".htm").split('/')
        if (segs.isEmpty() || segs.size > 5 || segs.any { it.isEmpty() }) return null
        if (segs.first().lowercase() in NAV) return null
        val out = segs.map { val k = kind(it); k to if (k == 'L') it else "" }
        if (out.all { it.first == 'L' }) return null
        if (out.size == 1 && (out[0].first == 'S' && segs[0].count { it == '-' } < 3 || out[0].first == 'N')) return null
        return out
    }

    /**
     * The regex (as [SiteDef.link]) for the result cards of a search page: of all link shapes on the page, the one whose links
     * most often carry the searched [words] and a picture or a length. null = no shape has two results with the words.
     */
    fun linkPattern(html: String, words: List<String>, own: (String) -> Boolean): String? {
        val src = Sites.normalizeMarkup(html)
        class G(val ext: String, val slash: Boolean) { var good = 0; var hit = 0 }
        val found = LinkedHashMap<String, Pair<Int, String>>()   // path → where, as written
        for (m in HREF.scan(src)) {
            val u = m.groupValues[1]
            val path = when {
                u.startsWith("http", true) -> if (own(Capture.host(u))) "/" + u.substringAfter("://").substringAfter('/', "") else continue
                u.startsWith("/") && !u.startsWith("//") -> u
                else -> continue
            }
            if (path.length > 2) found.putIfAbsent(path, m.range.last to u)
            if (found.size >= 900) break
        }
        val groups = LinkedHashMap<List<Pair<Char, String>>, G>()
        val starts = found.values.map { it.first }
        for ((i, e) in found.entries.withIndex()) {
            val path = e.key
            val s = shape(path) ?: continue
            val g = groups.getOrPut(s) { G(Regex("\\.html?$").find(path)?.value.orEmpty(), path.endsWith("/")) }
            val from = e.value.first
            val to = minOf(from + 1800, starts.getOrNull(i + 1) ?: src.length, src.length).coerceAtLeast(from)
            val block = src.substring(from, to)
            if (THUMB.containsMatchIn(block) || TIME.containsMatchIn(block)) g.good++
            if (relevant(path.replace('/', ' ') + " " + block.replace(Regex("<[^>]*(?:title|alt)=\"([^\"]*)\"[^>]*>"), " $1 ").replace(Regex("<[^>]*>"), " "), words)) g.hit++
        }
        val best = groups.entries.filter { it.value.hit >= 2 && it.value.good >= 2 }.maxByOrNull { it.value.hit * 3 + it.value.good } ?: return null
        val single = best.key.size == 1
        val path = best.key.joinToString("/") { (k, lit) ->
            when (k) {
                'N' -> "[0-9]+"
                'S' -> if (single) "[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+){3,}" else "[^\"?#/]+"
                'I' -> "[A-Za-z0-9_-]+"
                else -> Regex.escape(lit)
            }
        }
        return "href=\"((?:https?://[^/\"]+)?/" + path + best.value.ext.replace(".", "\\.") + "/?)\""
    }

    /** Every word of the searched text is in [text]. */
    fun relevant(text: String, words: List<String>): Boolean {
        if (words.isEmpty()) return false
        val w = Match.words(text).toHashSet()
        return words.all { it in w }
    }

    private const val PEOPLE = "models?|pornstars?|porn-stars?|pornostars?|actress(?:es)?|stars?|performers?|babes?|girls?"

    /** The address of performers' pages ({slug}), read from a link to [name]'s page anywhere on [html]; null = no such link. */
    fun performerPath(html: String, name: String, base: String, own: (String) -> Boolean): String? {
        val slug = Match.words(name).joinToString("-")
        if (slug.isEmpty()) return null
        val m = Regex("""(?i)href=["']((?:https?:)?//[^/"']+)?(/(?:[a-z]{2}/)?(?:$PEOPLE)/)${Regex.escape(slug)}(/|\.html)?["'?#]""").find(Sites.normalizeMarkup(html)) ?: return null
        val host = m.groupValues[1]
        if (host.isNotEmpty() && !own(Capture.host(if (host.startsWith("//")) "https:$host" else host))) return null
        return base + m.groupValues[2] + "{slug}" + m.groupValues[3]
    }

    /** The commonest addresses of performers' pages, tried when no page links to one. */
    fun performerGuesses(base: String): List<String> = listOf("/models/{slug}/", "/pornstars/{slug}/", "/pornstar/{slug}/").map { base + it }

    /** The page's player is Kernel Video Sharing (one of the few engines the app reads by itself). */
    fun isKvs(html: String): Boolean = "kt_player" in html || "license_code" in html && "video_url" in html
}
