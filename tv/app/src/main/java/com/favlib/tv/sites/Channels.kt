package com.favlib.tv.sites

/** A channel, studio or uploader of a site: its page and its name. */
data class SiteChannel(val url: String, val title: String)

/** Finds them in a video's page and in a pasted address. Pure (ChannelsTest); FavCore `SiteChannels` is the same. */
object Channels {
    /** Kinds of pages, the best first: a studio's page says more than the account that uploaded it. */
    private val KINDS = listOf("channels", "channel", "studios", "studio", "paysites", "paysite", "sites", "site", "networks", "network", "producers", "producer", "sponsors", "sponsor", "series",
        "creators", "creator", "model", "pornstar-channels", "profiles", "profile", "users", "user", "members", "member", "uploader", "uploaders")
    private val PATH = Regex("""^/(?:[a-z]{2}/)?(${KINDS.joinToString("|")})/([A-Za-z0-9%._~+-]{2,80})(?:/([A-Za-z0-9%._~+-]{2,80}))?/?$""", RegexOption.IGNORE_CASE)
    private val LINK = Regex("""(?is)<a\b[^>]{0,400}?href\s*=\s*["']([^"'\s]{4,300})["'][^>]{0,400}>(.{0,400}?)</a>""")
    private val TAGS = Regex("(?s)<[^>]*>")
    private val NOT_ONE = setOf("all", "top", "new", "popular", "top-rated", "most-viewed", "most-popular", "most-subscribed", "newest", "latest", "trending", "login", "signup", "sign-up", "register",
        "videos", "search", "upload", "a-z", "recent", "rating", "alphabetical", "categories", "country", "male", "female", "me", "home", "settings", "subscriptions", "favorites", "playlists", "history", "watch-history")
    /** Single-segment addresses: SpankBang «/ab1/channel/name/», XVideos «/channels/…» are covered by [PATH]; XVideos also has «/name» for its big channels. */
    private val SPANK = Regex("""^/[a-z0-9]{2,6}/(channel|creator)/([A-Za-z0-9%._~+-]{2,80})/?$""", RegexOption.IGNORE_CASE)

    private fun kind(path: String): Int? {
        SPANK.find(path)?.let { return if (it.groupValues[1].equals("channel", true)) 0 else KINDS.indexOf("creator") }
        val m = PATH.find(path) ?: return null
        if (m.groupValues[2].lowercase() in NOT_ONE) return null
        if (m.groupValues[3].isNotEmpty() && m.groupValues[3].lowercase() != "videos" && !m.groupValues[2].all { it.isDigit() }) return null
        return KINDS.indexOf(m.groupValues[1].lowercase())
    }

    private fun path(url: String) = "/" + url.substringAfter("://").substringAfter('/', "").substringBefore('?').substringBefore('#')

    /** The address without its query and «/videos» ending: one key per channel. null = not a channel's page of a known site. */
    fun clean(url: String, own: (String) -> Boolean): String? {
        val u = url.trim().let { if (it.startsWith("http://")) "https://" + it.removePrefix("http://") else if ("://" !in it) "https://$it" else it }
        if (!u.startsWith("https://") || u.length > 300 || !own(Capture.host(u))) return null
        val p = path(u)
        if (kind(p) == null) return null
        return "https://" + Capture.host(u).lowercase() + p.trimEnd('/').removeSuffix("/videos")
    }

    /** The video's channel, studio or uploader, as its page links it; null = the page names none. */
    fun read(html: String, page: String, own: (String) -> Boolean): SiteChannel? {
        var best: SiteChannel? = null; var rank = Int.MAX_VALUE
        val base = "https://" + Capture.host(page)
        for (m in LINK.scan(HitRules.about(html, before = 4_000))) {
            val u = SiteFinder.absolute(m.groupValues[1], base)?.let { clean(it, own) } ?: continue
            val k = kind(path(u)) ?: continue
            if (k >= rank) continue
            val text = Sites.unescape(TAGS.replace(m.groupValues[2], " ")).trim()
            val name = text.takeIf { t -> t.length in 2..50 && t.any { it.isLetter() } && !Regex("(?i)^(?:subscribe|follow|join|more|view all|visit|videos?|channel|studio|download|watch|full video|history)\\b").containsMatchIn(t) }
                ?: slug(u)
            best = SiteChannel(u, name); rank = k
        }
        return best
    }

    fun slug(url: String): String = path(url).trim('/').split('/').last { it.isNotEmpty() }.let { runCatching { java.net.URLDecoder.decode(it, "UTF-8") }.getOrDefault(it) }
        .replace(Regex("[-_+]"), " ").trim().split(' ').joinToString(" ") { w -> w.replaceFirstChar { it.uppercase() } }

    /** The addresses its newest videos may be at, in order. */
    fun lists(url: String): List<String> {
        val host = Sites.baseDomain(Capture.host(url))
        return when (host) {
            "pornhub.com", "pornhub.org" -> listOf("$url/videos?o=da", "$url/videos", url)
            "redtube.com" -> listOf(url, "$url/videos")
            "xvideos.com", "xnxx.com" -> listOf("$url/videos/new/0", url)
            else -> listOf("$url/", url)
        }
    }
}
