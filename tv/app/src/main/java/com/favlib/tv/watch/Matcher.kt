package com.favlib.tv.watch

import com.favlib.tv.sites.scan
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import java.text.Normalizer
import java.util.Locale

// Port of FavCore/WatchMatch.swift + guessStudio (App/WatchCore.swift).
// Strict performer matching: a wrong link is worse than a missing one.

/**
 * [strictAliases] (site results): a one-word alias counts only when forced with «=» — titles on video sites are noisy
 * and a lone nickname matches far too many strangers.
 */
class PerformerMatcher(ps: List<Performer>, strictAliases: Boolean = false) {
    data class Pat(val id: String, val tokens: List<String>, val letters: Int)
    internal data class Hit(val start: Int, val end: Int, val pat: Pat)
    private class Cand(val pat: Pat, val primary: Boolean, val strong: Boolean)

    private val byFirst: Map<String, List<Pat>>
    private val byGlued: Map<String, Pat>
    /** Short/common primary names: only accepted when they appear verbatim in the cast list. */
    private val castOnly: Map<String, Pat>
    val isEmpty: Boolean

    init {
        val cands = LinkedHashMap<String, MutableList<Cand>>()
        for (p in ps) {
            if (p.id.isEmpty()) continue
            val names = listOf(p.name) + p.aliases.split(ALIAS_SEP)
            for ((i, raw) in names.withIndex()) {
                val s = raw.trim()
                val toks = tokens(s)
                if (toks.isEmpty()) continue
                if (strictAliases && i > 0 && toks.size == 1 && !s.startsWith("=")) continue
                val strong = s.startsWith("=") || acceptable(toks, primary = i == 0)
                // the primary name is kept even when weak (for exact cast matches)
                if (!(strong || (i == 0 && toks.joinToString("").length >= 3))) continue
                val key = toks.joinToString(" ")
                val list = cands.getOrPut(key) { ArrayList() }
                if (list.any { it.pat.id == p.id }) continue
                list.add(Cand(Pat(p.id, toks, toks.sumOf { it.length }), i == 0, strong))
            }
        }
        val first = HashMap<String, MutableList<Pat>>()
        val glued = HashMap<String, Pat>()
        val clash = HashSet<String>()
        val weak = HashMap<String, Pat>()
        for ((key, l) in cands) {
            val prim = l.filter { it.primary }
            val w: Cand = when {
                prim.size == 1 -> prim[0]
                l.size == 1 -> l[0]
                else -> null
            } ?: continue
            if (!w.strong) { weak[key] = w.pat; continue }
            first.getOrPut(w.pat.tokens[0]) { ArrayList() }.add(w.pat)
            if (w.pat.tokens.size < 2 || w.pat.letters < 8) continue
            val g = w.pat.tokens.joinToString("")
            val o = glued[g]
            if (o != null && o.id != w.pat.id) clash.add(g) else glued[g] = w.pat
        }
        for (g in clash) glued.remove(g)
        byFirst = first.mapValues { (_, v) -> v.sortedByDescending { it.letters } }
        byGlued = glued
        castOnly = weak
        isEmpty = first.isEmpty() && weak.isEmpty()
    }

    /** Ids in order of appearance in [text]. */
    fun match(text: String): List<String> {
        val ids = ArrayList<String>()
        val rt = rich(text)
        for (h in hits(rt.map { it.low })) if (h.pat.id !in ids && plausible(h, rt)) ids.add(h.pat.id)
        return ids
    }

    /** Preferred: when the add-on gives a cast list it is the reference (name by name, exact) and the title is not scanned. */
    fun match(title: String, cast: List<String>): List<String> {
        val castToks = cast.map { tokens(it) }.filter { it.isNotEmpty() }
        val ids = ArrayList<String>()
        val rt = if (castToks.isEmpty()) rich(title) else emptyList()
        for (h in hits(rt.map { it.low })) {
            if (castToks.isNotEmpty()) break
            if (h.pat.id in ids || !plausible(h, rt)) continue
            // a name that is part of a longer cast name ("Anna Bell" inside "Anna Bell Peaks") is not her
            if (castToks.any { it.size > h.pat.tokens.size && containsRun(it, h.pat.tokens) }) continue
            ids.add(h.pat.id)
        }
        for (c in castToks) {
            val key = c.joinToString(" ")
            val pat = byFirst[c[0]]?.firstOrNull { it.tokens == c }
                ?: (if (c.size == 1) byGlued[c[0]] else null)
                ?: castOnly[key]
            if (pat != null && pat.id !in ids) ids.add(pat.id)
        }
        return ids
    }

    /**
     * Site results: every library performer in the video, from the site's own performer list (exact names) AND the title.
     * A title name that is part of a longer listed name («Lily» in «Lily Rader») is not her, and in a title without
     * capitals a one-word name followed by an unknown word is treated as the first half of someone else's name.
     */
    fun matchSite(title: String, cast: List<String>): List<String> {
        val castToks = cast.map { tokens(it) }.filter { it.isNotEmpty() }
        val ids = ArrayList<String>()
        for (c in castToks) {
            if (castToks.any { o -> o.size > c.size && containsRun(o, c) }) continue
            val pat = byFirst[c[0]]?.firstOrNull { it.tokens == c }
                ?: (if (c.size == 1) byGlued[c[0]] else null)
                ?: castOnly[c.joinToString(" ")]
            if (pat != null && pat.id !in ids) ids.add(pat.id)
        }
        val rt = rich(title)
        val noCase = rt.count { it.cap } <= 1
        for (h in hits(rt.map { it.low })) {
            if (h.pat.id in ids || !plausible(h, rt, noCase)) continue
            if (castToks.any { it.size > h.pat.tokens.size && containsRun(it, h.pat.tokens) }) continue
            ids.add(h.pat.id)
        }
        return ids
    }

    internal fun hits(t: List<String>): List<Hit> {
        if (t.isEmpty() || (byFirst.isEmpty() && byGlued.isEmpty())) return emptyList()
        val found = ArrayList<Hit>()
        if (t.size == 1) {
            // unit = character
            val s = t[0]
            val n = s.length
            byFirst[s]?.forEach { p -> if (p.tokens.size == 1) found.add(Hit(0, n, p)) }
            if (n >= 12) {
                for ((g, p) in byGlued) {
                    var from = 0
                    while (from < n) {
                        val idx = s.indexOf(g, from)
                        if (idx < 0) break
                        found.add(Hit(idx, idx + g.length, p))
                        from = idx + g.length
                    }
                }
            } else {
                byGlued[s]?.let { found.add(Hit(0, n, it)) }
            }
        } else {
            // unit = word
            for (i in t.indices) {
                byFirst[t[i]]?.forEach { p ->
                    val k = p.tokens.size
                    if (i + k <= t.size && t.subList(i, i + k) == p.tokens) found.add(Hit(i, i + k, p))
                }
                byGlued[t[i]]?.let { found.add(Hit(i, i + 1, it)) }
            }
        }
        val taken = HashSet<Int>()
        val out = ArrayList<Hit>()
        val ordered = found.sortedWith(compareByDescending<Hit> { it.pat.letters }.thenBy { it.start })
        for (h in ordered) {
            if (h.end <= h.start) continue
            if ((h.start until h.end).any { it in taken }) continue
            out.add(h)
            for (x in h.start until h.end) taken.add(x)
        }
        return out.sortedBy { it.start }
    }

    companion object {
        private val ALIAS_SEP = Regex("[,،;/|\\n]")

        /** A word of the text with its original shape (to judge the context). */
        class Tok(val low: String, val cap: Boolean, val gapAfter: String)

        private val RE_WORD = Regex("[\\p{L}\\p{N}]+")
        private val RE_FILE_SEP = Regex("[._]+")

        /** Words: without diacritics (Zoë = Zoe), dots/underscores split file names, apostrophes glue (D'Angelo = DAngelo). */
        fun rich(s: String): List<Tok> {
            var f = watchFold(s)
            if (!f.contains(' ')) f = f.replace(RE_FILE_SEP, " ")
            val allCaps = f.none { it.isLowerCase() }
            val ms = RE_WORD.scan(f).toList()   // one native matcher per text, not one per word
            val out = ArrayList<Tok>(ms.size)
            for ((i, m) in ms.withIndex()) {
                val w = m.value
                val end = m.range.last + 1
                val next = if (i + 1 < ms.size) ms[i + 1].range.first else f.length
                val gap = if (next > end) f.substring(end, next) else ""
                val first = w.first()
                val cap = w.length >= 2 && !w.all { it.isDigit() } && (allCaps || (first.isUpperCase() && w.any { it.isLowerCase() }))
                out.add(Tok(w.lowercase(), cap, gap))
            }
            return out
        }

        fun tokens(s: String): List<String> = rich(s).map { it.low }

        /**
         * A one-word name («Jessa») inside a longer name of another performer («Jessa Rhodes», «Anna Jessa») is not her:
         * rejected when a common first name stands right before it, or a capitalised non-common word right after (space only).
         */
        internal fun plausible(h: Hit, rt: List<Tok>, noCase: Boolean = false): Boolean {
            if (h.pat.tokens.size != 1 || h.end - h.start != 1 || rt.size < 2 || h.start >= rt.size) return true
            fun spaceOnly(g: String) = g.isNotEmpty() && g.all { it == ' ' || it == '\u00A0' }
            val i = h.start
            if (i > 0 && spaceOnly(rt[i - 1].gapAfter) && rt[i - 1].low in firstNames) return false
            if (i + 1 < rt.size && spaceOnly(rt[i].gapAfter)) {
                val n = rt[i + 1]
                if ((n.cap || noCase) && n.low.any { it.isLetter() } && n.low !in commonWords && n.low !in titleWords) return false
            }
            return true
        }

        /** Words written capitalised in Title Case titles that are not names. */
        val titleWords: Set<String> = words(
            """
            in at on of is it to by from vs feat ft featuring gets takes loves fucks has have does wants needs tries likes makes plays shows
            rides sucks enjoys finds meets goes comes returns xxx hd uhd fhd full
            """
        )

        private fun containsRun(a: List<String>, r: List<String>): Boolean {
            if (r.isEmpty() || r.size > a.size) return false
            for (i in 0..(a.size - r.size)) if (a.subList(i, i + r.size) == r) return true
            return false
        }

        fun acceptable(t: List<String>, primary: Boolean): Boolean {
            if (t.any { tok -> tok.isNotEmpty() && tok.all { it.isDigit() } }) return false
            val letters = t.sumOf { it.length }
            if (t.size >= 2) {
                return letters >= 6 && (primary || !t.all { it in commonWords || it in firstNames })
            }
            return letters >= 5 && t[0] !in commonWords && t[0] !in firstNames
        }

        internal fun words(s: String): Set<String> = s.split(Regex("\\s+")).filter { it.isNotEmpty() }.toHashSet()

        val commonWords: Set<String> = words(
            """
            the and with her his for you she new hot sex sexy cute sweet baby babe babes girl girls lady teen teens young little petite busty blonde blond
            brunette redhead latina ebony asian milf mom mommy step sister daddy family friend friends angel angels honey candy sugar kitty bunny cherry peach
            summer autumn winter spring april august star stars storm crystal diamond amber daisy violet jasmine hazel pearl silver golden gold ruby jade rose
            lily ivy sky rain sunny sunshine morning night evening party school college office hotel beach house home garden kitchen shower bedroom secret
            dream dreams fantasy passion lover lovers love sensual desire bride nurse teacher student model models beauty beautiful pretty princess queen
            goddess heaven paradise velvet satin venus magic lucky happy juicy creamy spicy foxy naughty dirty kinky wild tease solo lingerie erotic glamour
            first again finally perfect double vacation holiday christmas exclusive compilation scene scenes video part episode volume special premium natural
            fitness yoga workout massage casting audition private outdoor romantic intimate fresh debut
            """
        )

        val firstNames: Set<String> = words(
            """
            anna emma olivia sophia sophie mia ava emily ella chloe lily grace jessica jennifer ashley amanda sarah samantha nicole stephanie elizabeth rachel
            megan lauren hannah victoria natalie alexa alexis alexandra alice amy angela ariana ariel bella bianca brooke candice carmen carla caroline
            christina claire daniela diana elena elisa erica eve gabriela gina hailey heather isabella jenna jessie julia julie kate katie katerina kayla
            kelly kira kristina lana laura leah lena lexi linda lisa lola lucy luna maria marie marina mary maya melissa michelle mila monica nadia naomi
            natasha nikki nina paige rebecca riley sabrina sandra sara selena sienna sofia stella tanya tiffany tina valentina vanessa veronica zoe abigail
            adriana aria camila carolina cindy eliza gloria harley holly irina jane jenny joanna karina katya kristen kylie lacey layla lilly lindsey mandy
            melanie molly nancy olga penny sally scarlett serena skylar sydney tara taylor valerie wendy
            """
        )
    }
}

private val RE_ISO_DATE = Regex("^\\d{4}-\\d{2}-\\d{2}")
private val RE_SHORT_DATE = Regex("(?:^|[^0-9])(\\d{2})[.\\-_ ](\\d{2})[.\\-_ ](\\d{2})(?:[^0-9]|$)")
private val RE_LONG_DATE = Regex("(20\\d{2})[.\\-_ ](\\d{2})[.\\-_ ](\\d{2})")

/** Work date from add-on data: releaseInfo yyyy-mm-dd, or the file-name pattern «Studio.26.11.26.Name». */
fun watchDate(title: String, releaseInfo: String): String {
    val r = releaseInfo.trim()
    if (r.length >= 10 && RE_ISO_DATE.containsMatchIn(r)) return r.substring(0, 10)
    RE_SHORT_DATE.find(title)?.let { m ->
        val y = m.groupValues[1].toIntOrNull() ?: 0
        val mo = m.groupValues[2].toIntOrNull() ?: 0
        val d = m.groupValues[3].toIntOrNull() ?: 0
        if (mo in 1..12 && d in 1..31 && y >= 5) return String.format(Locale.US, "20%02d-%02d-%02d", y, mo, d)
    }
    RE_LONG_DATE.find(title)?.let { m ->
        return m.groupValues[1] + "-" + m.groupValues[2] + "-" + m.groupValues[3]
    }
    return ""
}

private val RE_DOTS = Regex("[._]+")
private val RE_QUALITY_TAIL = Regex(
    "(?i)\\b(2160p|1080p|720p|480p|4k|uhd|hevc|x26[45]|h\\.?26[45]|mp4|mkv|web[- ]?dl|xxx|split[s]?scenes?)\\b.*$"
)
private val RE_EMPTY_BRACKETS = Regex("[\\[(]\\s*[\\])]")
private const val TRIM_CHARS = " -–—·|"

/** Display title: dotted file names get spaces, quality suffixes are removed. */
fun watchCleanTitle(s: String): String {
    var t = s
    if (!t.contains(' ')) t = t.replace(RE_DOTS, " ")
    t = t.replace(RE_QUALITY_TAIL, "")
    t = t.replace(RE_EMPTY_BRACKETS, "")
    return t.trim { it in TRIM_CHARS }
}

/**
 * Which library work is the same as an add-on result? The whole work title as whole words,
 * or the same date with the same studio. Date alone only when the studio is unknown and she has one work that day.
 */
fun matchLibraryWork(
    title: String,
    date: String,
    performerIds: List<String>,
    works: List<Work>,
    studio: String = "",
    /** performer id → name (to drop names from titles before comparing). */
    nameOf: (String) -> String? = { null },
): Work? {
    if (performerIds.isEmpty()) return null
    fun names(g: Work): List<String> = g.who.mapNotNull { nameOf(it) }
    val toks = normTitle(title).split(' ').filter { it.isNotEmpty() }
    val spaced = " " + toks.joinToString(" ") + " "
    val glued = toks.toHashSet()
    val mine = works.filter { g -> g.who.any { it in performerIds } }
    val scene = watchSceneNumber(title)
    val byTitle = mine.filter { g ->
        // «Scene 2» is not «Scene 3»
        val a = watchSceneNumber(g.t)
        if (a != null && scene != null && a != scene) return@filter false
        val gt = normTitle(g.t)
        if (gt.length >= 8 && ((gt.contains(' ') && spaced.contains(" $gt ")) || glued.contains(gt.replace(" ", "")))) true
        else watchTitlesMatch(g.t, title, g.s, names(g))
    }
    byTitle.maxByOrNull { it.t.length }?.let { return it }
    if (date.isEmpty()) return null
    val st = normTitle(studio).replace(" ", "")
    val same = mine.filter { it.d == date }
    val studioHit = same.filter { g ->
        val s = normTitle(g.s)
        if (s.length < 3) false
        else {
            val sc = s.replace(" ", "")
            (st.isNotEmpty() && sc == st) || spaced.contains(" $s ") || glued.contains(sc)
        }
    }
    if (studioHit.size == 1) return studioHit[0]
    if (st.isEmpty() && same.size == 1 && studioHit.isEmpty()) return same[0]
    return null
}

/** Merge key for the same result from several add-ons: date + performers, else the normalised title. */
fun watchDedupKey(title: String, date: String, performerIds: List<String>): String {
    if (date.isNotEmpty() && performerIds.isNotEmpty()) return date + "|" + performerIds.sorted().joinToString(",")
    return normTitle(watchCleanTitle(title))
}

private val RE_STUDIO = Regex("^\\s*([A-Za-z][A-Za-z0-9]{2,24})\\s*(?:[-–—,:]|\\d{2} \\d{2} \\d{2})")
private val RE_STUDIO_TAIL = Regex("[^A-Za-z0-9].*$")

/** Studio from the start of a file name («WowGirls.26.11.26…» or «WOWGIRLS – …»). */
fun guessStudio(name: String): String {
    val t = name.replace(RE_DOTS, " ")
    val m = RE_STUDIO.find(t) ?: return ""
    val s = m.value.replace(RE_STUDIO_TAIL, "")
    return if (s.length >= 3) s else ""
}

// ---------- tolerant (but correct) title matching — port of FavCore/WatchMatch.swift ----------

private val RE_MARKS = Regex("\\p{Mn}+")
private val RE_APOS = Regex("(?<=\\p{L})['’`´](?=\\p{L})")

/** Without diacritics or width variants: «Zoë» = «Zoe»; apostrophes inside words glue. */
fun watchFold(s: String): String {
    val d = Normalizer.normalize(s, Normalizer.Form.NFKD).replace(RE_MARKS, "")
    return d.replace(RE_APOS, "")
}

private val RE_SCENE = Regex("(?i)(?:\\b(?:scene|sc|part|pt|ep|episode|chapter)\\s*\\.?\\s*#?\\s*|#)(\\d{1,3})\\b")

/** Scene / part number in a title: «Scene 3», «Part 2», «Ep.4», «#5». */
fun watchSceneNumber(s: String): Int? {
    val t = watchFold(s).replace(RE_DOTS, " ")
    return RE_SCENE.find(t)?.groupValues?.get(1)?.toIntOrNull()
}

private val CORE_NOISE = setOf(
    "xxx", "hd", "uhd", "fhd", "4k", "1080p", "720p", "2160p", "480p", "mp4", "mkv", "web", "dl", "hevc", "x264", "x265", "h264", "h265",
    "and", "with", "feat", "ft", "featuring", "x", "vs", "the", "a", "an", "starring", "new", "full", "video", "movie", "scene", "sc", "part", "pt",
    "ep", "episode", "chapter",
)
private val SCENE_WORDS = setOf("scene", "sc", "part", "pt", "ep", "episode", "chapter")

private fun isNum(w: String) = w.isNotEmpty() && w.all { it.isDigit() }

/** Core title words: no leading studio, no date, no performer names, no «Scene 3» or quality tails. */
fun watchCoreTokens(s: String, studio: String = "", names: List<String> = emptyList()): List<String> {
    val t = PerformerMatcher.tokens(watchCleanTitle(s.replace("&", " and "))).toMutableList()
    var i = 0
    while (i + 2 < t.size) {
        val a = t[i]; val b = t[i + 1]; val c = t[i + 2]
        val mo = b.toIntOrNull()
        if (isNum(a) && isNum(b) && isNum(c) && (a.length == 2 || a.length == 4) && b.length <= 2 && (c.length == 2 || c.length == 4) && mo != null && mo in 1..12) {
            repeat(3) { t.removeAt(i) }
            continue
        }
        i++
    }
    t.removeAll { it.length == 4 && isNum(it) && (it.startsWith("19") || it.startsWith("20")) }
    val st = PerformerMatcher.tokens(studio)
    if (st.isNotEmpty()) {
        if (t.size > st.size && t.subList(0, st.size) == st) repeat(st.size) { t.removeAt(0) }
        else if (t.size > 1 && t[0] == st.joinToString("")) t.removeAt(0)
    }
    for (n in names) {
        val nt = PerformerMatcher.tokens(n)
        if (nt.isEmpty()) continue
        var j = 0
        while (j + nt.size <= t.size) {
            if (t.subList(j, j + nt.size) == nt) repeat(nt.size) { t.removeAt(j) } else j++
        }
        val g = nt.joinToString("")
        if (nt.size >= 2) t.removeAll { it == g }
    }
    val out = ArrayList<String>()
    var k = 0
    while (k < t.size) {
        val w = t[k]
        if (w in SCENE_WORDS && k + 1 < t.size && isNum(t[k + 1])) { k += 2; continue }
        if (w !in CORE_NOISE) out.add(w)
        k++
    }
    return out
}

private val ROMAN_NEXT = setOf("ii", "iii", "iv", "v", "vi", "two", "three", "2", "3", "4", "5")

/**
 * Same work by title? Tolerant of studio, date, names, numbering and diacritics; strict otherwise:
 * the whole core title as whole words (≥ 6 letters), a different scene number = no, a number right after («Slow Burn 2») = a sequel = no.
 */
fun watchTitlesMatch(library: String, result: String, studio: String = "", names: List<String> = emptyList()): Boolean {
    val sa = watchSceneNumber(library)
    val sb = watchSceneNumber(result)
    if (sa != null && sb != null && sa != sb) return false
    val a = watchCoreTokens(library, studio, names)
    val b = watchCoreTokens(result, studio, names)
    val letters = a.sumOf { it.length }
    if (a.isEmpty() || b.isEmpty() || letters < 6) return false
    if (a == b) return true
    if (a.size < 2 || letters < 8 || a.size > b.size) return false
    for (s in 0..(b.size - a.size)) {
        if (b.subList(s, s + a.size) != a) continue
        val after = if (s + a.size < b.size) b[s + a.size] else ""
        if (after.isNotEmpty() && (isNum(after) || after in ROMAN_NEXT)) return false
        val before = if (s > 0) b[s - 1] else ""
        if (before.isNotEmpty() && isNum(before)) return false
        return true
    }
    return false
}

/** Add-on search phrases for a library work: title, studio + title, performer + title (no repeats). */
fun watchWorkQueries(title: String, studio: String, names: List<String>): List<String> {
    val clean = watchCleanTitle(title).trim()
    if (normTitle(clean).length < 4) return names.take(1)
    val out = arrayListOf(clean)
    if (studio.isNotEmpty() && !normTitle(clean).startsWith(normTitle(studio))) out.add("$studio $clean")
    val n = names.firstOrNull()
    if (!n.isNullOrEmpty() && !normTitle(clean).contains(normTitle(n))) out.add("$n $clean")
    val seen = HashSet<String>()
    return out.filter { seen.add(normTitle(it)) }
}

private val ALIAS_SPLIT = Regex("[,،;/|\\n]")

/** Search phrases for a performer: the name, and the first strong alias (≥ 5 letters, «=Name» always). */
fun watchPerformerQueries(name: String, aliases: String): List<String> {
    val out = arrayListOf(name.trim())
    for (raw in aliases.split(ALIAS_SPLIT)) {
        val a = raw.trim()
        val forced = a.startsWith("=")
        val v = if (forced) a.drop(1).trim() else a
        val toks = PerformerMatcher.tokens(v)
        if (toks.isEmpty() || normTitle(v) == normTitle(name)) continue
        if (forced || PerformerMatcher.acceptable(toks, primary = false)) { out.add(v); break }
    }
    return out.filter { it.isNotEmpty() }
}

/** Results from several catalogs / add-ons: the same id and type once (the richer data kept). */
fun dedupMetas(l: List<AddonMeta>): List<AddonMeta> {
    val idx = HashMap<String, Int>()
    val out = ArrayList<AddonMeta>(l.size)
    for (m in l) {
        val k = m.type + "|" + m.id
        val i = idx[k]
        if (i == null) { idx[k] = out.size; out.add(m); continue }
        val cur = out[i]
        out[i] = cur.copy(
            cast = cur.cast.ifEmpty { m.cast },
            poster = cur.poster.ifEmpty { m.poster },
            releaseInfo = cur.releaseInfo.ifEmpty { m.releaseInfo },
            description = cur.description.ifEmpty { m.description },
        )
    }
    return out
}
