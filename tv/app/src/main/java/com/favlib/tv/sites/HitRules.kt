package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import com.favlib.tv.watch.PerformerMatcher
import java.util.TreeMap
import kotlin.math.abs

/**
 * What a site result really is: whose video, how good, how complete, and which results are the same video.
 * Pure (HitRulesTest). The page of a video ([SiteFacts]) is read only where the result list leaves one of these open.
 */
object HitRules {
    enum class Claim { YES, CHECK, NO }

    /**
     * Her names. [firm]: hers alone, enough on their own. [loose]: also used by other women (StashDB / the library) or a
     * single word: searched like the others, but a result needs one of the firm names on the video's own page.
     */
    class Her(val firm: List<String>, val loose: List<String> = emptyList()) {
        private fun matcher(l: List<String>) = PerformerMatcher(
            listOf(Performer(id = ID, name = l.first(), aliases = l.drop(1).joinToString(",") { "=" + it.replace(',', ' ') })), strictAliases = true)
        private val sure = matcher(firm)
        private val any = if (loose.isEmpty()) sure else matcher(firm + loose)
        fun firm(title: String, cast: List<String>) = ID in sure.matchSite(title, cast)
        fun any(title: String, cast: List<String>) = ID in any.matchSite(title, cast)
        val all: List<String> get() = firm + loose
        val oneWord: Boolean = firm.all { PerformerMatcher.tokens(it).size < 2 }
        private companion object { const val ID = "her" }
    }

    /** Her name used to sell someone else. */
    private val BAIT = Regex("""(?i)\b(?:look[- ]?a?likes?|looks? (?:just )?like|resembl\w+|similar to|deep ?fakes?|face ?swap|ai[- ]generated|cosplay(?:ing)? as)\b""")

    /** Not a sex scene at all: some performers also upload their gaming and talk videos. */
    private val GAME = Regex("""(?i)\b(?:minecraft|roblox|fortnite|among us|call of duty|warzone|elden ring|pok[eé]mon|skyrim|valorant|overwatch|league of legends|world of warcraft|stardew|gta ?(?:v|5|online)|the sims|sims 4|resident evil|dark souls|zelda|mario kart|phasmophobia|baldur'?s gate|genshin|undertale|terraria|subnautica|game ?play|play ?through|walk ?through|speed ?run|unboxing|twitch (?:stream|vod)|(?:video )?game review)\b""")
    private val LETS_PLAY = Regex("""(?i)\blet.?s play\b.{0,60}\b(?:part|episode|ep|game|gaming|stream)\b|\b(?:part|episode|ep)\b.{0,60}\blet.?s play\b""")
    fun offTopic(title: String) = GAME.containsMatchIn(title) || LETS_PLAY.containsMatchIn(title)

    /**
     * Is this result hers? Her firm name in the title or in the site's own cast list says yes. A tag, her page on the site
     * (it also lists suggested videos) or a loose name only says maybe.
     */
    fun claim(her: Her, h: SiteHit): Claim = when {
        BAIT.containsMatchIn(h.title) || offTopic(h.title) -> Claim.NO
        // a name of one word in a title is often someone else's («Alina» of another surname not written): the cast list must have it
        her.oneWord && !her.firm("", h.names) && her.any(h.title, h.names + h.weak) -> Claim.CHECK
        her.firm(h.title, h.names) -> Claim.YES
        h.credited || her.any(h.title, h.names + h.weak) -> Claim.CHECK
        else -> Claim.NO
    }

    /** The same with the video's own page read: its cast decides; no cast on the page leaves it open. */
    fun settle(her: Her, h: SiteHit, f: SiteFact): Claim = when {
        f.cast.isEmpty() -> Claim.CHECK
        her.firm("", f.cast) -> Claim.YES
        her.any("", f.cast) -> Claim.CHECK
        else -> Claim.NO
    }

    // ── read from the markup ────────────────────────────────────────────────────

    private val Q_BADGE = Regex("""(?i)>\s*(?:full\s*)?(4k|2160p?|1440p?|1080p?|720p?|480p?|360p?|240p?|uhd|fhd|qhd|hd)(?:\s*(?:hd|60\s*fps|\+))?\s*<""")
    private val Q_CLASS = Regex("""(?i)qlt_(?:full_?)?hd|class=["'][^"']*\b(?:is-hd|hd-icon|icon-hd|video-hd|thumb-hd|ico-hd|flag-hd)\b""")
    private val Q_4K = Regex("""(?i)qlt_4k|class=["'][^"']*\b(?:is-4k|icon-4k|video-4k|ico-4k|flag-4k)\b""")

    /** The quality badge on a result card, 0 = none. «HD» alone means 720 at least. */
    fun cardQuality(card: String): Int {
        val m = Q_BADGE.find(card)?.groupValues?.get(1)?.lowercase()?.removeSuffix("p")
        return when (m) {
            "4k", "2160", "uhd" -> 2160
            "1440", "qhd" -> 1440
            "1080", "fhd" -> 1080
            "720", "hd" -> 720
            "480" -> 480
            "360" -> 360
            "240" -> 240
            else -> if (Q_4K.containsMatchIn(card)) 2160 else if (Q_CLASS.containsMatchIn(card)) 720 else 0
        }
    }

    private val CAST_LINK = Regex("""(?is)<a\b[^>]{0,400}?href=["'][^"']*/(?:models?|pornstars?|porn-stars?|pornostars?|actress(?:es)?|stars?|performers?|cast|babes?|girls?)/([a-z0-9%._+-]{3,60})/?["'][^>]{0,400}>(.{0,300}?)</a>""")
    private val LD_ACTOR = Regex("""(?s)"actors?"\s*:\s*(\[.{0,2000}?]|\{.{0,300}?\})""")
    private val LD_NAME = Regex(""""name"\s*:\s*"([^"]{3,60})"""")
    private val RELATED = Regex("""(?i)(?:id|class)=["'][^"']*(?:related|recommended|suggested|suggestions(?!row)|similar|more-videos|also-like)[^"']*["']|>\s*(?:related|recommended|similar) (?:videos|porn)|you may also like""")
    private val TAG = Regex("(?s)<[^>]*>")
    private val NOT_A_NAME = setOf("all", "top", "new", "popular", "top-rated", "most-viewed", "most-popular", "list", "a-z", "female", "male", "newest", "latest", "trending", "random")

    /** The part of a video's page that is about the video itself: from its title ([before] characters earlier) to the related videos. */
    internal fun about(html: String, before: Int = 0): String {
        val h1 = html.indexOf("<h1", ignoreCase = true).let { if (it < 0) titlePlace(html) else it }
        val end = RELATED.find(html, h1)?.range?.first ?: html.length
        val from = (h1 - before).coerceAtLeast(0)
        return html.substring(from, end.coerceAtMost(h1 + 60_000).coerceAtLeast(from))
    }

    private val HEAD_TITLE = Regex("""(?is)<title[^>]*>\s*([^<]{12,300})""")
    /** Pages without an <h1>: where the start of the page's title is written again in its body. */
    private fun titlePlace(html: String): Int {
        val body = html.indexOf("<body", ignoreCase = true).coerceAtLeast(0)
        val t = HEAD_TITLE.find(html)?.groupValues?.get(1)?.trim()?.take(18) ?: return 0
        return html.indexOf(">$t", body, ignoreCase = true).coerceAtLeast(0)
    }

    /** The performers a video's page names: its structured data, else the model links around its title. Empty = not said. */
    fun cast(html: String): List<String> {
        LD_ACTOR.find(html)?.let { m ->
            val l = LD_NAME.scan(m.groupValues[1]).map { Sites.unescape(Sites.jsonUnescape(it.groupValues[1])) }.toList().distinct()
            if (l.isNotEmpty() && l.size <= 12) return l
        }
        val region = about(html)
        val out = LinkedHashSet<String>()
        for (m in CAST_LINK.scan(region)) {
            val slug = m.groupValues[1].lowercase()
            if (slug in NOT_A_NAME || slug.all { it.isDigit() }) continue
            val text = Sites.unescape(TAG.replace(m.groupValues[2], " ")).trim()
            val name = text.takeIf { it.length in 3..40 && it.count { c -> c == ' ' } <= 4 && it.any { c -> c.isLetter() } && it.none { c -> c.isDigit() } }
                ?: slug.replace(Regex("[-_+]|%20"), " ").replace(Regex("\\d+"), "").trim()
            if (name.length >= 3) out += name
        }
        return if (out.size > 12) emptyList() else out.toList()   // a menu of models, not a cast
    }

    private val ISO = Regex("""(?i)"duration"\s*:\s*"P(?:\d+D)?T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)(?:\.\d+)?S)?"|(?:duration)["'][^>]{0,60}content=["']PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?""")
    private val META = Regex("""(?i)(?:video:duration|og:duration|og:video:duration)["'][^>]{0,40}content=["'](\d{2,5})""")

    /** KVS players: «duration: '2089'» in their settings. */
    private val PLAYER_SEC = Regex("""(?i)[\s,{]duration\s*:\s*["'](\d{2,5})["']""")

    fun pageSeconds(html: String): Int {
        META.find(html)?.let { return it.groupValues[1].toInt() }
        val g = ISO.find(html)?.groupValues ?: return PLAYER_SEC.find(html)?.groupValues?.get(1)?.toInt() ?: 0
        val p = if (g.subList(1, 4).any { it.isNotEmpty() }) g.subList(1, 4) else g.subList(4, 7)
        return (p[0].toIntOrNull() ?: 0) * 3600 + (p[1].toIntOrNull() ?: 0) * 60 + (p[2].toIntOrNull() ?: 0)
    }

    // ── complete or a clip ──────────────────────────────────────────────────────

    /** Studios post their scenes cut to 15 or 16 minutes on the free sites; whole ones start a little above that. */
    const val FULL_SEC = 18 * 60

    private val MIX = Regex("""(?i)\b(?:compilations?|compil\w*|cumpilation|[chp]mv|best of|top \d+|highlights?|montage|se(?:l)+ection|mega ?mix|trailers?|teasers?|previews?|promo|podcasts?|vlogs?|behind the scenes|bts|q ?& ?a|bloopers|music video|x?vr|vr ?180|180 ?vr|oculus|side by side|joi countdown)\b""")

    /** Pieces of many videos, a trailer, or made for VR glasses (two pictures side by side on a TV): never counted as a whole work whatever its length. */
    fun mix(title: String) = MIX.containsMatchIn(title)

    /** A whole work: three quarters of the library work it is, else [FULL_SEC] and more. Unknown length = not known to be. */
    fun full(sec: Int, workSec: Int): Boolean = when {
        sec <= 0 -> false
        workSec >= 300 -> sec >= workSec * 3 / 4
        else -> sec >= FULL_SEC
    }

    /**
     * Surely [w], enough to write «شفته» and stars on it (the badge of a card is content with [Works.find]): no compilation, no other part, about
     * the same length; another or an unknown length needs the studio and a title of three words. [names]: her names, they say nothing about the work.
     */
    fun certain(h: SiteHit, w: Work, names: Collection<String>): Boolean {
        val sec = w.minutes * 60
        val a = Key(h, emptySet(), false).numbers; val b = Key(h.copy(title = w.t), emptySet(), false).numbers
        if (!full(h.durSec, sec) || (mix(h.title) && !mix(w.t)) || !b.containsAll(a)) return false
        if (sec > 0 && abs(h.durSec - sec) <= maxOf(90, sec / 10)) return true
        val studio = Match.words(w.s).joinToString("")
        return a == b && (Match.words(Match.cleanTitle(w.t)).toSet() - names.flatMapTo(HashSet()) { Match.words(it) }).size >= 3 &&
            studio.length >= 4 && studio in Match.words(h.title).joinToString("")
    }

    private val NOISE = Regex("""(?i)[\[(]\s*[\])]|\.(?:mp4|mkv|wmv|avi)\b|[\[(]\s*(?:full ?hd|uhd|fhd|hd|4k|2160p?|1440p?|1080p?|720p?|480p?|60 ?fps|new|full|xxx|uncut|\d{4}|[\s,/|]+)+\s*[\])]|#\w+|https?://\S+|\b\S+\.(?:com|net|xxx|org)\b|\s[-|–]\s*(?:porn ?hub|xvideos|xhamster|eporner|spankbang|tnaflix|redtube|youporn)\s*$""")

    /** The title as shown: without tags, addresses and the quality the badge already says. */
    fun display(title: String): String {
        val t = NOISE.replace(title, " ").replace(Regex("\\s+"), " ").trim(' ', '-', '|', ',', '·', '–', '.')
        return if (t.count { it.isLetter() } < 4) title else t
    }

    // ── the same video twice ────────────────────────────────────────────────────

    private val QUALITY = Regex("""(?i)\b(4k|2160p?|1440p?|1080p?|720p?|480p?|360p?|uhd|fhd|hd|60\s*fps)\b""")
    private val NUMBER = Regex("""\d+""")
    private val YEAR = Regex("""\b(?:19|20)\d{2}\b|\b\d{1,2}[./-]\d{1,2}[./-]\d{2,4}\b""")

    internal class Key(val h: SiteHit, noise: Set<String>, val picture: Boolean = h.thumb.isNotEmpty()) {
        private val bare = YEAR.replace(QUALITY.replace(h.title, " "), " ")
        val words: Set<String> = Match.words(bare).filterTo(HashSet()) { it !in noise && !it.all { c -> c.isDigit() } }
        val numbers: Set<String> = HitRules.numbers(h.title)
    }

    /** The numbers of a title that say which part it is (no year, no quality). */
    fun numbers(title: String): Set<String> = NUMBER.scan(YEAR.replace(QUALITY.replace(title, " "), " ")).map { it.value.trimStart('0') }.toSet()

    internal fun sameVideo(a: Key, b: Key): Boolean {
        val x = a.h; val y = b.h
        if (x.page == y.page) return true
        val d = abs(x.durSec - y.durSec)
        val long = maxOf(x.durSec, y.durSec)
        if (x.durSec < 60 || y.durSec < 60) return false
        if (x.work != null && x.work == y.work) return d <= long / 10
        if (a.picture && x.thumb == y.thumb && d <= long / 20) return true
        if (x.names.isNotEmpty() && y.names.isNotEmpty() && x.names.none { n -> y.names.any { it.equals(n, true) } }) return false
        if (a.numbers != b.numbers) return false   // part 1 / part 2
        val shared = a.words.count { it in b.words }
        val least = minOf(a.words.size, b.words.size)
        // trailers and studio promos are often cut to a round length: the same length says little there
        val round = x.durSec % 60 == 0 || x.durSec % 60 == 30 || long < 1000
        return when {
            d <= 1 -> if (least == 0) d == 0 && !round else shared >= 1 && shared * (if (round) 2 else 4) >= least
            d <= maxOf(3, long / 100) -> least >= 1 && (shared >= 2 || shared == least) && shared * 2 >= least
            d <= long / 16 -> shared >= 3 && shared * 10 >= least * 8
            else -> false
        }
    }

    /**
     * The covers' word on two results their titles leave open: the same picture and the same length are the same video, whatever
     * each site called it. Another number in the title (part 1 / part 2) or another cast is still another video.
     */
    internal fun samePicture(a: Key, b: Key, pics: (String) -> Long?): Boolean {
        if (!plausible(a, b)) return false
        val x = pics(a.h.thumb) ?: return false
        val y = pics(b.h.thumb) ?: return false
        val far = PicHash.distance(x, y)
        val d = abs(a.h.durSec - b.h.durSec)
        return (far <= 6 && d <= maxOf(2, maxOf(a.h.durSec, b.h.durSec) / 100)) || (far <= 3 && a.words.any { it in b.words })
    }

    private fun plausible(a: Key, b: Key): Boolean {
        val x = a.h; val y = b.h
        if (!a.picture || !b.picture || x.durSec < 60 || y.durSec < 60 || a.numbers != b.numbers) return false
        if (x.work != null && y.work != null && x.work != y.work) return false
        if (x.names.isNotEmpty() && y.names.isNotEmpty() && x.names.none { n -> y.names.any { it.equals(n, true) } }) return false
        return abs(x.durSec - y.durSec) <= maxOf(x.durSec, y.durSec) / 16
    }

    /** Covers worth reading: of results close in length that the titles neither join nor tell apart. At most [max], the closest lengths first. */
    fun doubtful(hits: List<SiteHit>, max: Int = 60): List<String> {
        val noise = noise(hits)
        val thumbs = hits.groupingBy { it.thumb }.eachCount()
        val keys = hits.filter { it.durSec >= 300 && it.thumb.startsWith("https://") }.map { Key(it, noise, (thumbs[it.thumb] ?: 0) < 4) }.sortedBy { it.h.durSec }
        val pairs = ArrayList<Pair<Int, Pair<String, String>>>()
        for (i in keys.indices) for (j in i + 1 until minOf(keys.size, i + 12)) {
            val a = keys[i]; val b = keys[j]
            val d = b.h.durSec - a.h.durSec
            if (d > maxOf(3, b.h.durSec / 100)) break
            if (a.h.site.id != b.h.site.id && plausible(a, b) && !sameVideo(a, b)) pairs += d to (a.h.thumb to b.h.thumb)
        }
        return pairs.sortedBy { it.first }.flatMap { listOf(it.second.first, it.second.second) }.distinct().take(max)
    }

    /** Words many titles of the list have (her name, studios, the usual words): they say nothing about which video it is. */
    internal fun noise(hits: List<SiteHit>): Set<String> {
        if (hits.size < 6) return emptySet()
        val n = HashMap<String, Int>()
        for (h in hits) for (w in Match.words(h.title).toSet()) n[w] = (n[w] ?: 0) + 1
        return n.filterValues { it >= 4 && it * 14 >= hits.size }.keys
    }

    /** The list as groups of the same video, in the order the first of each came. */
    fun groups(hits: List<SiteHit>, pics: (String) -> Long? = PicHash::get): List<List<SiteHit>> {
        val noise = noise(hits)
        val thumbs = hits.groupingBy { it.thumb }.eachCount()
        val asked = HashMap<String, Long>()
        val look = { u: String -> asked.getOrPut(u) { pics(u) ?: 0L }.takeIf { it != 0L } }
        val groups = ArrayList<MutableList<Key>>()
        val byLength = TreeMap<Int, MutableList<MutableList<Key>>>()
        val pages = HashSet<String>()
        for (h in hits) {
            if (!pages.add(h.page)) continue
            val k = Key(h, noise, h.thumb.isNotEmpty() && (thumbs[h.thumb] ?: 0) < 4)   // a stand-in picture says nothing
            val near = if (h.durSec < 60) null else byLength.subMap(h.durSec * 88 / 100, true, h.durSec * 114 / 100 + 3, true)
                .values.asSequence().flatten().firstOrNull { g -> sameVideo(g.first(), k) || samePicture(g.first(), k, look) }
            if (near != null) near.add(k) else {
                val g = arrayListOf(k)
                groups.add(g)
                if (h.durSec >= 60) byLength.getOrPut(h.durSec) { ArrayList() }.add(g)
            }
        }
        return groups.map { g -> g.map { it.h } }
    }

    // ── which library work it is ────────────────────────────────────────────────

    /** Her library works, looked up by the words of their titles. */
    class Works(works: List<Work>, names: List<String>) {
        private class W(val w: Work, val words: Set<String>, val sec: Int, val studio: String)
        private val own = names.flatMap { Match.words(it) }.toSet()
        private val byWord = HashMap<String, MutableList<W>>()
        init {
            for (w in works) {
                val x = W(w, Match.words(Match.cleanTitle(w.t)).filterTo(HashSet()) { it !in own }, w.minutes * 60, Match.words(w.s).joinToString(""))
                for (t in x.words) byWord.getOrPut(t) { ArrayList() }.add(x)
            }
        }

        /**
         * The work whose whole title is in the result's title, never one much shorter than the video. A title of one word
         * needs its studio in the result too, one of two words the studio or the same length. Two that fit equally well = none.
         */
        fun find(h: SiteHit): Work? {
            val have = Match.words(h.title).toHashSet()
            val glued = Match.words(h.title).joinToString("")
            var best: W? = null; var top = 0.0; var tie = false
            for (x in have.asSequence().flatMap { byWord[it].orEmpty().asSequence() }.distinct()) {
                if (!x.words.all { it in have }) continue
                if (x.sec > 0 && h.durSec > x.sec * 5 / 4 + 120) continue
                val studio = x.studio.length >= 4 && x.studio in glued
                val length = x.sec > 0 && h.durSec > 0 && abs(x.sec - h.durSec) <= maxOf(75, x.sec / 25)
                if (!studio && x.words.size < (if (length) 2 else 3)) continue
                val s = x.words.size + (if (studio) 1.5 else 0.0) + if (length) 1.0 else 0.0
                if (s > top) { best = x; top = s; tie = false } else if (s == top && x.w.key != best?.w?.key) tie = true
            }
            return if (tie) null else best?.w
        }
    }
}
