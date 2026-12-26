package com.favlib.tv.sites

import java.text.Normalizer

/**
 * What a site video is about, as a short list of known tags: from the site's own tags (API, card, the video's page) and the
 * plain words of its title. Pure (SiteTagsTest); the same list as FavCore `SiteTags`: change both.
 * Tags about age or family are left out on purpose.
 */
object SiteTags {
    class Tag(val id: String, val title: String, vararg words: String) {
        internal val phrases = words.map { it.split(' ') }
        /** What a site is searched with. */
        val query: String = words.first()
    }

    val ALL = listOf(
        Tag("lesbian", "سحاق", "lesbian", "lesbians", "girl on girl", "girl girl", "scissoring", "tribbing"),
        Tag("threesome", "ثلاثي", "threesome", "threesomes", "ffm", "mmf", "three way", "3some"),
        Tag("group", "جماعي", "gangbang", "gang bang", "orgy", "group sex", "foursome", "group"),
        Tag("anal", "شرجي", "anal", "anal sex", "double anal"),
        Tag("oral", "فموي", "blowjob", "blowjobs", "bj", "deepthroat", "deep throat", "oral", "oral sex", "cunnilingus", "pussy licking", "face sitting", "facesitting"),
        Tag("solo", "لحالها", "solo", "masturbation", "masturbating", "fingering", "solo girl", "solo female"),
        Tag("pov", "من عينه", "pov", "point of view"),
        Tag("massage", "تدليك", "massage", "masseuse", "oil massage"),
        Tag("romantic", "رومانسي", "romantic", "sensual", "passionate", "erotic", "erotica", "for women", "female friendly"),
        Tag("rough", "عنيف", "rough", "rough sex", "hard rough"),
        Tag("bdsm", "تقييد", "bdsm", "bondage", "femdom", "domination", "submissive", "tied up"),
        Tag("creampie", "إنزال داخل", "creampie", "creampies", "internal cumshot"),
        Tag("cumshot", "إنزال برا", "cumshot", "cumshots", "facial", "facials", "cum on tits", "cum in mouth"),
        Tag("squirt", "قذفها", "squirt", "squirting", "squirts"),
        Tag("toys", "ألعاب", "toys", "sex toys", "toy", "dildo", "vibrator", "strapon", "strap on"),
        Tag("milf", "ناضجة", "milf", "milfs", "mature", "cougar", "cougars"),
        Tag("blonde", "شقراء", "blonde", "blondes", "blond"),
        Tag("brunette", "شعرها غامق", "brunette", "brunettes", "black hair", "dark hair"),
        Tag("redhead", "شعرها أحمر", "redhead", "redheads", "red head", "ginger"),
        Tag("latina", "لاتينية", "latina", "latinas", "latin"),
        Tag("ebony", "سمراء", "ebony", "black girl", "black woman"),
        Tag("asian", "آسيوية", "asian", "asians", "thai", "korean", "filipina"),
        Tag("indian", "هندية", "indian", "desi"),
        Tag("arab", "عربية", "arab", "arabic", "arabian"),
        Tag("euro", "أوروبية", "european", "euro", "czech", "russian", "german", "french", "italian", "spanish", "british", "hungarian", "ukrainian"),
        Tag("interracial", "أعراق مختلفة", "interracial", "bbc", "blacked"),
        Tag("bigtits", "صدر كبير", "big tits", "big boobs", "busty", "huge tits", "big natural tits", "big breasts", "huge boobs", "big fake tits"),
        Tag("smalltits", "صدر صغير", "small tits", "small boobs", "tiny tits", "flat chested"),
        Tag("natural", "طبيعي", "natural tits", "natural boobs", "all natural", "natural", "real tits"),
        Tag("bigass", "مؤخرة كبيرة", "big ass", "big butt", "big booty", "pawg", "bubble butt", "huge ass", "booty", "round ass"),
        Tag("curvy", "ممتلئة", "curvy", "bbw", "chubby", "thick", "voluptuous"),
        Tag("tattoo", "وشم", "tattoo", "tattoos", "tattooed", "inked"),
        Tag("glasses", "نظارة", "glasses"),
        Tag("lingerie", "لانجري", "lingerie", "panties", "corset"),
        Tag("stockings", "جوارب", "stockings", "pantyhose", "nylons", "nylon", "fishnet"),
        Tag("outdoor", "برا البيت", "outdoor", "outdoors", "outside", "beach", "pool", "poolside", "public", "nature"),
        Tag("shower", "في الحمّام", "shower", "bathroom", "bath", "bathtub"),
        Tag("office", "في المكتب", "office", "secretary", "boss", "workplace"),
        Tag("uniform", "زي رسمي", "uniform", "nurse", "maid", "police", "stewardess"),
        Tag("cosplay", "تنكّر", "cosplay", "costume"),
        Tag("feet", "أقدام", "feet", "foot fetish", "footjob"),
        Tag("casting", "تجربة أداء", "casting", "audition"),
        Tag("story", "فيه قصة", "story", "storyline", "parody", "feature film", "full movie", "vintage", "retro", "classic"),
        Tag("amateur", "هواة", "amateur", "amateurs", "homemade", "home made"),
    )
    private val byId = ALL.associateBy { it.id }
    fun title(id: String): String = byId[id]?.title ?: id
    fun query(id: String): String = byId[id]?.query.orEmpty()
    fun query(id: String): String = byId[id]?.query.orEmpty()

    /** first word → the phrases that start with it */
    private val index: Map<String, List<Pair<List<String>, String>>> =
        ALL.flatMap { t -> t.phrases.map { it to t.id } }.groupBy { it.first.first() }

    private val MARKS = Regex("\\p{Mn}+")
    private val SPLIT = Regex("[^\\p{L}\\p{Nd}]+")
    private fun words(s: String) = Normalizer.normalize(s.lowercase(), Normalizer.Form.NFD).replace(MARKS, "").split(SPLIT).filter { it.isNotEmpty() }

    /** A word that says little in a title («thick plot», «public opinion»): counts only as a site's tag. */
    private val ONLY_TAG = setOf("group", "natural", "feature", "classic", "story", "nature", "toy", "toys", "thick", "public", "boss", "bath", "costume", "latin", "outside", "ginger", "erotic", "pool", "glasses", "french")

    private fun find(text: String, tag: Boolean, out: MutableSet<String>) {
        val w = words(text)
        for (i in w.indices) for ((p, id) in index[w[i]].orEmpty()) {
            if (i + p.size > w.size || (1 until p.size).any { w[i + it] != p[it] }) continue
            if (!tag && p.size == 1 && p[0] in ONLY_TAG) continue
            out += id
        }
    }

    /** The known tags in the site's own [tags] and in the [title]; [names] (the cast) are not words about it. */
    fun of(title: String, tags: Collection<String> = emptyList(), names: Collection<String> = emptyList()): List<String> {
        val out = LinkedHashSet<String>()
        for (t in tags) if (t.length <= 40) find(t, true, out)
        var plain = title
        for (n in names) if (n.length >= 4) plain = plain.replace(n, " | ", ignoreCase = true)
        find(plain, false, out)
        return out.toList()
    }

    /** Everything known about [h]: its site's tags and its title. */
    fun of(h: SiteHit): List<String> = (h.tags + of(h.title, emptyList(), h.names)).distinct()

    // ── read from a video's page ────────────────────────────────────────────────

    private val LINK = Regex("""(?is)<a\b[^>]{0,400}?href=["'][^"']*/(?:tags?|categor(?:y|ies)|cats?|c|keywords?|k|channels/category)/([a-z0-9%+_.-]{2,60})/?["'][^>]{0,400}>(.{0,200}?)</a>""")
    private val META = Regex("""(?i)<meta\b[^>]{0,80}(?:video:tag|article:tag)["'][^>]{0,40}content=["']([^"']{2,400})["']""")
    private val TAG = Regex("(?s)<[^>]*>")
    private val LD = Regex(""""keywords"\s*:\s*(?:"([^"]{3,1500})"|\[([^\]]{3,1500})])""")
    private val WORDS = Regex("""(?i)<meta\b[^>]{0,40}name=["']keywords["'][^>]{0,40}content=["']([^"']{3,1500})["']""")

    /**
     * The tags a video's page gives it: its structured data and the tag links around its title, else the keywords of its head
     * (not a site's general ones). More than 60 is a menu, not its tags.
     */
    fun read(html: String): List<String> {
        val out = LinkedHashSet<String>()
        for (m in META.scan(html).take(60)) m.groupValues[1].split(',').forEach { out += Sites.unescape(it).trim() }
        LD.find(html)?.let { m -> (m.groupValues[1] + m.groupValues[2]).split(',').take(60).forEach { out += Sites.unescape(it.trim(' ', '"', '\n')) } }
        if (out.size >= 3) return out.filter { it.isNotEmpty() }
        for (m in LINK.scan(HitRules.about(html))) {
            val t = Sites.unescape(TAG.replace(m.groupValues[2], " ")).trim()
            out += t.takeIf { it.length in 2..40 } ?: m.groupValues[1].replace(Regex("[-_+]|%20"), " ")
        }
        if (out.size in 1..60) return out.filter { it.isNotEmpty() }
        val head = WORDS.find(html)?.groupValues?.get(1).orEmpty()
        return if (Regex("(?i)free porn|porn ?tube|free sex|xxx videos").containsMatchIn(head)) emptyList() else head.split(',').map { Sites.unescape(it).trim() }.filter { it.isNotEmpty() }.take(60)
    }

    // ── the filter ──────────────────────────────────────────────────────────────

    /** All of [want] and none of [without]. */
    fun fits(have: Collection<String>, want: Collection<String>, without: Collection<String>): Boolean =
        (want.isEmpty() || have.containsAll(want)) && (without.isEmpty() || have.none { it in without })

    /** Tag → how many of [lists] have it, most first; what he chose stays in the list even at 0. */
    fun counts(lists: List<Collection<String>>, chosen: Collection<String> = emptyList()): List<Pair<String, Int>> {
        val n = LinkedHashMap<String, Int>()
        for (c in chosen) n[c] = 0
        for (l in lists) for (t in l.toSet()) if (t in byId) n[t] = (n[t] ?: 0) + 1
        return n.toList().sortedByDescending { it.second }
    }
}
