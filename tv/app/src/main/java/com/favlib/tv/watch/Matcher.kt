package com.favlib.tv.watch

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import java.util.Locale

// Port of FavCore/WatchMatch.swift + guessStudio (App/WatchCore.swift).
// Strict performer matching: a wrong link is worse than a missing one.

class PerformerMatcher(ps: List<Performer>) {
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
        for (h in hits(tokens(text))) if (h.pat.id !in ids) ids.add(h.pat.id)
        return ids
    }

    /** Preferred: the title is scanned, the cast list is compared name by name (exact). */
    fun match(title: String, cast: List<String>): List<String> {
        val castToks = cast.map { tokens(it) }.filter { it.isNotEmpty() }
        val ids = ArrayList<String>()
        for (h in hits(tokens(title))) {
            if (castToks.isNotEmpty()) break
            if (h.pat.id in ids) continue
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

        fun tokens(s: String): List<String> = normTitle(s).split(' ').filter { it.isNotEmpty() }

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

        private fun words(s: String): Set<String> = s.split(Regex("\\s+")).filter { it.isNotEmpty() }.toHashSet()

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
fun matchLibraryWork(title: String, date: String, performerIds: List<String>, works: List<Work>, studio: String = ""): Work? {
    if (performerIds.isEmpty()) return null
    val toks = normTitle(title).split(' ').filter { it.isNotEmpty() }
    val spaced = " " + toks.joinToString(" ") + " "
    val glued = toks.toHashSet()
    val mine = works.filter { g -> g.who.any { it in performerIds } }
    val byTitle = mine.filter { g ->
        val gt = normTitle(g.t)
        if (gt.length < 8) false
        else (gt.contains(' ') && spaced.contains(" $gt ")) || glued.contains(gt.replace(" ", ""))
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
