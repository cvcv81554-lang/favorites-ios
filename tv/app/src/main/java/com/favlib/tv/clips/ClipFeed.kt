package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.watch.isMinorBirth
import java.time.LocalDate
import java.time.Period
import java.time.temporal.ChronoUnit
import kotlin.random.Random

/** Feed tabs of the clips section. */
object ClipTab {
    const val ALL = 0
    const val FAVS = 1
    const val SOCIAL = 2
    const val SAVED = 3
    /** Its own page with its own rules (ui/sites/GlimpseScreen.kt). */
    const val LOOKS = 4
    const val WEEK = 5
    /** The switch over the clips, in this order; the numbers above are kept in the settings. */
    val order = listOf(ALL, SOCIAL, LOOKS, FAVS, SAVED)
    fun label(tab: Int): String = when (tab) {
        ALL -> "الكل"; FAVS -> "مفضلاتي"; SOCIAL -> "الحسابات"; SAVED -> "المحفوظة"; LOOKS -> "لمحات"; else -> "خلاصة الأسبوع"
    }
}

/** Everything the feed is built from (pure data, so the ranking is testable on the JVM). */
data class FeedInput(
    val performers: List<Performer>,
    val works: List<Work>,
    val phone: List<Clip>,
    val marks: Map<String, ClipMark>,
    val tab: Int = ClipTab.ALL,
    val failed: Set<String> = emptySet(),
    val seed: Long = 0L,
    val today: LocalDate = LocalDate.now(),
    val limit: Int = 300,
    /** «جلسة»: only these. */
    val focus: ClipFocus? = null,
    /** Performers he said not to suggest («لا تقترح لي هذا»); their saved clips stay his. */
    val ignored: Set<String> = emptySet(),
    /** What the clips he saw said ([ClipTaste]), and his ratings of works ([OneTaste.works]), by performer. */
    val signs: Map<String, Double> = emptyMap(),
    val rated: Map<String, Double> = emptyMap(),
    /** The kept fingerprint of a picture. */
    val pics: (String) -> Long? = { null },
)

/**
 * The clips feed: trailers built from library works (`Work.tr`) mixed with clips sent by the phone,
 * ranked by taste (favourite / highly rated performers, performers of liked and saved clips, work rating,
 * recency), unseen first, with a light per-session shuffle and no performer twice in a row when avoidable.
 * Clips of performers who are (or were, at the clip's date) under 18, Japanese sources and anything that
 * failed to play are never shown.
 */
object ClipFeed {
    const val TRAILER = "trailer"
    const val STASH = "stash"
    /** A look at a site's video («لمحات») and one of his moments: made on the TV, never sent or marked. */
    const val GLIMPSE = "glimpse"
    const val MOMENT = "moment"

    // ---------- sources ----------

    /** The CI's own test server passes in demo mode (an emulator, never a TV). */
    fun isHttps(url: String): Boolean = url.trim().startsWith("https://", ignoreCase = true) || (com.favlib.tv.data.DemoLaunch.active && url.startsWith("http://127.0.0.1:8000/"))

    /** One trailer clip per work with an https `tr`. */
    fun trailers(works: List<Work>): List<Clip> {
        val out = ArrayList<Clip>()
        for (w in works) {
            if (!isHttps(w.tr)) continue
            out.add(
                Clip(
                    id = "tr:${w.key}",
                    url = w.tr.trim(),
                    thumb = w.p,
                    title = w.t,
                    src = TRAILER,
                    who = w.who,
                    workKey = w.key,
                    date = w.date,
                ),
            )
        }
        return out
    }

    /** Phone clips first (they carry headers / sizes), then trailers; no duplicate id or url. */
    fun merged(works: List<Work>, phone: List<Clip>): List<Clip> {
        val ids = HashSet<String>()
        val urls = HashSet<String>()
        val out = ArrayList<Clip>(phone.size + works.size / 4)
        for (c in phone + trailers(works)) {
            if (c.id.isEmpty() || c.url.isEmpty()) continue
            val u = c.url.trim()
            if (!ids.add(c.id) || !urls.add(u)) continue
            out.add(c)
        }
        return out
    }

    // ---------- 18+ and source rules ----------

    fun parseDate(s: String): LocalDate? =
        if (s.length < 10) null else runCatching { LocalDate.parse(s.substring(0, 10)) }.getOrNull()

    /**
     * Birth date from "yyyy-mm-dd", "yyyy-mm" or "yyyy". A partial date is read as the LATEST possible day
     * (the youngest the performer could be), so the 18+ check stays strict.
     */
    fun birthDate(birth: String): LocalDate? {
        val b = birth.trim()
        parseDate(b)?.let { return it }
        val y = b.take(4).toIntOrNull() ?: return null
        if (y < 1900 || y > 2100) return null
        val m = if (b.length >= 7 && b[4] == '-') b.substring(5, 7).toIntOrNull() else null
        return runCatching {
            if (m != null && m in 1..12) LocalDate.of(y, m, 1).plusMonths(1).minusDays(1) else LocalDate.of(y, 12, 31)
        }.getOrNull()
    }

    /** Whole years on [on]; null when the birth date is unknown. */
    fun ageOn(birth: String, on: LocalDate): Int? {
        val b = birthDate(birth) ?: return null
        return Period.between(b, on).years
    }

    /**
     * Under 18 on [on]. Same rule as the library gate (`isMinorBirth`, as strict or stricter): no birth date
     * = blocked, and so is a date that cannot be read (or lies after [on]).
     */
    fun isMinorOn(p: Performer, on: LocalDate): Boolean {
        if (p.birth.isBlank()) return true
        if (isMinorBirth(p.birth, on)) return true
        val a = ageOn(p.birth, on) ?: return true
        return a < 18
    }

    private val japaneseHosts = listOf(
        "fanza", "r18.com", "javhd", "javlibrary", "caribbeancom", "1pondo", "heyzo", "tokyo-hot", "pacopacomama",
        "10musume", "muramura", "s-cute", "dmm.com", "jable", "missav", "supjav",
    )
    private val javWord = Regex("(^|[^a-z])jav([^a-z]|$)")

    fun hostOf(url: String): String =
        url.trim().substringAfter("://", "").substringBefore('/').substringBefore('?').substringBefore(':').lowercase()

    /** Japanese sources are excluded by the owner's rule. */
    fun isJapaneseSource(c: Clip): Boolean {
        val host = hostOf(c.url)
        val thumbHost = hostOf(c.thumb)
        for (h in listOf(host, thumbHost)) {
            if (h.isEmpty()) continue
            if (h.endsWith(".jp")) return true
            if (japaneseHosts.any { h.contains(it) }) return true
            if (javWord.containsMatchIn(h)) return true
        }
        return javWord.containsMatchIn(c.src.lowercase())
    }

    /** Playable and allowed: https, not a Japanese source, no performer under 18 (today or at the clip's date). */
    fun allowed(c: Clip, byId: Map<String, Performer>, today: LocalDate): Boolean = isHttps(c.url) && fine(c, byId, today)

    /** The same without the look at the address: for what this TV puts together itself. */
    fun fine(c: Clip, byId: Map<String, Performer>, today: LocalDate): Boolean {
        if (c.who.isEmpty() || isJapaneseSource(c) || com.favlib.tv.sites.SiteGate.minor(c.title)) return false
        val clipDay = parseDate(c.date)
        for (id in c.who) {
            val p = byId[id] ?: return false
            if (p.country.trim().equals("JP", ignoreCase = true)) return false
            if (isMinorOn(p, today)) return false
            if (clipDay != null && isMinorOn(p, clipDay)) return false
        }
        return true
    }

    // ---------- taste ----------

    /** Learned performer affinity from liked (+0.6 each) and saved (+0.3 each) clips, capped at 1.8. */
    fun affinity(all: List<Clip>, marks: Map<String, ClipMark>): Map<String, Double> {
        val aff = HashMap<String, Double>()
        for (c in all) {
            val m = marks[c.id] ?: continue
            val w = (if (m.like) 0.6 else 0.0) + (if (m.save) 0.3 else 0.0)
            if (w <= 0.0) continue
            for (id in c.who) aff[id] = minOf(1.8, (aff[id] ?: 0.0) + w)
        }
        return aff
    }

    fun score(
        c: Clip,
        byId: Map<String, Performer>,
        marks: Map<String, ClipMark>,
        aff: Map<String, Double>,
        workRating: Map<String, Int>,
        today: LocalDate,
        rated: Map<String, Double> = emptyMap(),
    ): Double {
        // Best performer counts fully, the others a quarter (a group clip should not win only by size).
        var best = 0.0
        var sum = 0.0
        for (id in c.who) {
            val p = byId[id]
            var s = aff[id] ?: 0.0
            if (p != null) {
                if (p.fav) s += 1.2
                s += p.rating.coerceIn(0.0, 5.0) * 0.25
            }
            sum += s
            if (s > best) best = s
        }
        var score = best + (sum - best) * 0.25
        // his stars for this very work, else what his stars for her works say: never both
        val own = c.workKey?.let { workRating[it] } ?: 0
        if (own > 0) score += own.coerceAtMost(5) * 0.15 else c.who.mapNotNull { rated[it] }.maxOrNull()?.let { score += it }
        val d = parseDate(c.date)
        if (d != null) {
            val days = ChronoUnit.DAYS.between(d, today)
            score += when {
                days < 0 -> 0.2          // upcoming work: its preview is news
                days <= 14 -> 0.6
                days <= 60 -> 0.35
                days <= 365 -> 0.1
                else -> 0.0
            }
        }
        val m = marks[c.id]
        if (m != null) {
            if (m.like) score += 0.3
            if (m.save) score += 0.2
        }
        return score
    }

    /** Deterministic per-session jitter in [0, 0.8): a light shuffle that stays stable while the session lasts. */
    fun jitter(seed: Long, id: String): Double = Random(seed * 1_000_003L + id.hashCode()).nextDouble() * 0.8

    /** What should not repeat back to back: the performers and, for social clips, the account. */
    internal fun varietyKeys(c: Clip): List<String> {
        val h = c.handle.trim().removePrefix("@").lowercase()
        return if (h.isEmpty()) c.who else c.who + "@${c.src.lowercase()}:$h"
    }

    /**
     * Greedy reorder so the same performer (or social account) does not come back within the last [gap]
     * clips, looking at most [window] places ahead (keeps the ranking mostly intact).
     */
    fun diversify(list: List<Clip>, gap: Int = 2, window: Int = 6): List<Clip> {
        if (list.size < 3) return list
        val rest = list.toMutableList()
        val out = ArrayList<Clip>(list.size)
        val recent = ArrayDeque<List<String>>()
        while (rest.isNotEmpty()) {
            val blocked = HashSet<String>()
            for (r in recent) blocked.addAll(r)
            var pick = 0
            val n = minOf(window, rest.size)
            for (i in 0 until n) {
                if (varietyKeys(rest[i]).none { it in blocked }) { pick = i; break }
            }
            val c = rest.removeAt(pick)
            out.add(c)
            recent.addLast(varietyKeys(c))
            while (recent.size > gap) recent.removeFirst()
        }
        return out
    }

    /** The accounts and the library take turns ([ClipMix]). */
    private fun inTurns(l: List<Clip>): List<Clip> {
        val at = l.associateBy { it.id }
        return ClipMix.order(l.groupBy({ ClipDeck.lane(it) }) { ClipMix.Card(it.id, ClipDeck.lane(it), varietyKeys(it)) }).mapNotNull { at[it.key] }
    }

    // ---------- the feed ----------

    /** The other copies of the clips of the feed ([ClipDeck.once]), for «نسخة ثانية». */
    fun copies(input: FeedInput): Map<String, List<Clip>> {
        val byId = input.performers.associateBy { it.id }
        return ClipDeck.once(input.phone.filter { it.id !in input.failed && allowed(it, byId, input.today) }, input.pics).copies
    }

    fun build(input: FeedInput): List<Clip> {
        val byId = input.performers.associateBy { it.id }
        val all = merged(input.works, input.phone)
        val fine = all.filter { it.id !in input.failed && allowed(it, byId, input.today) }
        val once = if (input.tab == ClipTab.SAVED) ClipDeck.Once(fine, emptyMap()) else ClipDeck.once(fine, input.pics)
        val marks = ClipDeck.together(input.marks, once.copies)
        val works = input.works.associateBy { it.key }
        val ok = input.focus.let { f ->
            val open = if (input.ignored.isEmpty() || input.tab == ClipTab.SAVED) once.clips else once.clips.filter { ClipGate.allows(ClipFacts(it.id, who = it.who), input.ignored, f?.value) }
            if (f == null) open else open.filter { f.fits(ClipDeck.facts(it, it.workKey?.let(works::get), input.pics), ClipDeck.names(it.who, byId)) }
        }

        if (input.tab == ClipTab.SAVED) {
            return ok.filter { marks[it.id]?.save == true }
                .sortedByDescending { marks[it.id]?.updated ?: 0L }
                .take(input.limit)
        }
        val inTab = when (input.tab) {
            ClipTab.FAVS -> ok.filter { c -> c.who.any { byId[it]?.fav == true } }
            ClipTab.SOCIAL -> ok.filter { it.src != TRAILER && it.src != STASH && it.src.isNotEmpty() }
            else -> ok
        }
        if (inTab.isEmpty()) return emptyList()

        val aff = ClipTaste.sum(affinity(all, input.marks), input.signs)
        val workRating = HashMap<String, Int>()
        for (w in input.works) if (w.r > 0) workRating[w.key] = w.r
        val scored = inTab.map { c ->
            c to (score(c, byId, marks, aff, workRating, input.today, input.rated) + jitter(input.seed, c.id))
        }
        val unseen = scored.filter { (marks[it.first.id]?.seen ?: 0L) <= 0L }.sortedByDescending { it.second }.map { it.first }
        // Seen clips come after, least recently seen first.
        val seen = scored.filter { (marks[it.first.id]?.seen ?: 0L) > 0L }
            .sortedWith(compareBy<Pair<Clip, Double>> { marks[it.first.id]?.seen ?: 0L }.thenByDescending { it.second })
            .map { it.first }
        val first = if (input.tab == ClipTab.ALL) inTurns(unseen) else diversify(unseen)
        return (first + diversify(seen)).take(input.limit)
    }

    /**
     * Puts the requested clip first: [extra] (e.g. sent from the phone) is inserted when allowed;
     * otherwise [startId] is moved to the front when it is in the feed.
     */
    fun withStart(
        feed: List<Clip>,
        startId: String?,
        extra: Clip?,
        performers: List<Performer>,
        today: LocalDate = LocalDate.now(),
        /** What the phone had after [extra]: comes right behind it, through the same 18+ gate. */
        line: List<Clip> = emptyList(),
    ): List<Clip> {
        if (extra != null) {
            val byId = performers.associateBy { it.id }
            if (extra.id.isNotEmpty() && allowed(extra, byId, today)) {
                val head = (listOf(extra) + line.filter { allowed(it, byId, today) }).distinctBy { it.id }.distinctBy { it.url }
                val ids = head.mapTo(HashSet()) { it.id }
                val urls = head.mapTo(HashSet()) { it.url }
                return head + feed.filter { it.id !in ids && it.url !in urls }
            }
        }
        if (startId.isNullOrEmpty()) return feed
        val i = feed.indexOfFirst { it.id == startId }
        if (i <= 0) return feed
        val first = feed[i]
        return listOf(first) + feed.filterIndexed { j, _ -> j != i }
    }

    /** Short Arabic label for a clip source. */
    fun sourceLabel(src: String): String = when (src.lowercase()) {
        TRAILER -> "إعلان"
        GLIMPSE -> "لمحة"
        MOMENT -> "من لحظاتك"
        STASH -> "Stash"
        "x", "twitter" -> "X"
        "instagram" -> "إنستقرام"
        "redgifs" -> "RedGifs"
        "bluesky" -> "Bluesky"
        "reddit" -> "Reddit"
        "onlyfans" -> "OnlyFans"
        "" -> ""
        else -> src
    }
}
