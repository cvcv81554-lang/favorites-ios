package com.favlib.tv.watch

import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import java.time.LocalDate
import java.time.Period

/**
 * A sentence as filters: «شقراء أطول من نص ساعة ما شفتها». The words for performers are the phone's (FavCore NLQuery.swift: change both
 * together); lengths, years, quality, studios, tags and names are the TV's. Pure (AskTest). What wasn't understood stays in [text].
 */
data class Ask(
    val hair: Set<String> = emptySet(), val eth: Set<String> = emptySet(), val eyes: Set<String> = emptySet(), val countries: Set<String> = emptySet(),
    val minAge: Int? = null, val maxAge: Int? = null, /** «وقت التصوير»: her age then, not today. */ val ageThen: Boolean = false,
    val minRating: Double? = null, val minHeight: Int? = null, val maxHeight: Int? = null,
    val fav: Boolean = false, val tattoos: Boolean? = null, val breast: String? = null,
    /** Library ids; [anyOf]: one of them is enough («أو»). */
    val who: List<String> = emptyList(), val anyOf: Boolean = false,
    val studios: List<String> = emptyList(), val tags: List<String> = emptyList(),
    val minMin: Int? = null, val maxMin: Int? = null, val quality: Int = 0,
    val seen: Boolean? = null, val queued: Boolean = false,
    val fromYear: Int? = null, val toYear: Int? = null, /** Out in the last so many days. */ val days: Int? = null,
    val sort: String? = null, val text: String = "",
) {
    data class Chip(val key: String, val label: String)

    val isEmpty: Boolean get() = copy(text = "") == Ask()
    /** Describes what he wants, not only a name, a studio or a word: those are searched the way they always were. */
    val sentence: Boolean get() = aboutHer || minRating != null || fav || minMin != null || maxMin != null || quality > 0 || seen != null || queued ||
        fromYear != null || toYear != null || days != null || (who.size > 1) || listOf(who.isNotEmpty(), studios.isNotEmpty(), tags.isNotEmpty()).count { it } > 1 || (sort != null && text.isEmpty())
    /** What the add-ons and the sites can be asked: names and the words that are no filter. */
    fun plain(name: (String) -> String?): String = (who.mapNotNull(name) + text).filter { it.isNotBlank() }.joinToString(" ")
    /** A result of the add-ons or the sites, by what is known of it there. */
    fun fits(e: BrowseEntry): Boolean = (minMin == null || e.durSec >= minMin * 60) && (maxMin == null || (e.durSec > 0 && e.durSec <= maxMin * 60)) &&
        (quality == 0 || e.quality >= quality) && (seen == null || e.seen == seen)
    /** Something about her (not only about a work). */
    val aboutHer: Boolean get() = hair.isNotEmpty() || eth.isNotEmpty() || eyes.isNotEmpty() || countries.isNotEmpty() || minAge != null || maxAge != null ||
        minHeight != null || maxHeight != null || tattoos != null || breast != null
    /** Something only a work has. */
    val aboutWork: Boolean get() = studios.isNotEmpty() || tags.isNotEmpty() || minMin != null || maxMin != null || quality > 0 || queued || fromYear != null || toYear != null || days != null

    /** What was understood, each removable with [without]. [name]: performer id → name. */
    fun chips(name: (String) -> String?): List<Chip> {
        val l = ArrayList<Chip>()
        for (h in hair.sorted()) l += Chip("hair:$h", HAIR[h] ?: h)
        for (e in eth.sorted()) l += Chip("eth:$e", ETH[e] ?: e)
        for (e in eyes.sorted()) l += Chip("eyes:$e", "عيون ${EYES[e] ?: e}")
        for (c in countries.sorted()) l += Chip("country:$c", COUNTRY[c] ?: c)
        range(minAge, maxAge)?.let { l += Chip("age", "العمر $it" + if (ageThen) " وقت التصوير" else "") }
        minRating?.let { l += Chip("rating", "التقييم ${if (it == it.toInt().toDouble()) it.toInt().toString() else it.toString()}+") }
        range(minHeight, maxHeight)?.let { l += Chip("height", "الطول $it سم") }
        if (fav) l += Chip("fav", "المفضلة")
        tattoos?.let { l += Chip("tattoos", if (it) "بوشوم" else "بلا وشوم") }
        breast?.let { l += Chip("breast", if (it == "NATURAL") "صدر طبيعي" else "صدر مُعزَّز") }
        for (w in who) l += Chip("who:$w", name(w) ?: "ممثلة")
        for (s in studios) l += Chip("studio:$s", "استديو $s")
        for (t in tags) l += Chip("tag:$t", "#$t")
        range(minMin, maxMin)?.let { l += Chip("length", if (minMin != null && maxMin == null) "$minMin د وفوق" else "المدة $it د") }
        if (quality > 0) l += Chip("quality", if (quality >= 2160) "4K" else "${quality}p وفوق")
        seen?.let { l += Chip("seen", if (it) "شفتها" else "ما شفتها") }
        if (queued) l += Chip("queued", "للمشاهدة")
        if (fromYear != null || toYear != null) l += Chip("year", if (fromYear == toYear) "سنة $fromYear" else if (toYear == null) "من $fromYear" else if (fromYear == null) "لين $toYear" else "$fromYear–$toYear")
        days?.let { l += Chip("days", if (it <= 7) "آخر أسبوع" else if (it <= 31) "آخر شهر" else "آخر $it يوم") }
        sort?.let { l += Chip("sort", SORTS[it] ?: it) }
        return l
    }

    fun without(key: String): Ask {
        val v = key.substringAfter(':')
        return when (key.substringBefore(':')) {
            "hair" -> copy(hair = hair - v); "eth" -> copy(eth = eth - v); "eyes" -> copy(eyes = eyes - v); "country" -> copy(countries = countries - v)
            "age" -> copy(minAge = null, maxAge = null, ageThen = false); "rating" -> copy(minRating = null); "height" -> copy(minHeight = null, maxHeight = null)
            "fav" -> copy(fav = false); "tattoos" -> copy(tattoos = null); "breast" -> copy(breast = null)
            "who" -> copy(who = who - v); "studio" -> copy(studios = studios - v); "tag" -> copy(tags = tags - v)
            "length" -> copy(minMin = null, maxMin = null); "quality" -> copy(quality = 0); "seen" -> copy(seen = null); "queued" -> copy(queued = false)
            "year" -> copy(fromYear = null, toYear = null); "days" -> copy(days = null); "sort" -> copy(sort = null)
            else -> this
        }
    }
    fun without(keys: Collection<String>): Ask = keys.fold(this) { a, k -> a.without(k) }

    companion object {
        private fun range(a: Int?, b: Int?): String? = when { a != null && b != null -> if (a == b) "$a" else "\u2066$a–$b\u2069"; a != null -> "$a وفوق"; b != null -> "حتى $b"; else -> null }

        val HAIR = mapOf("BLONDE" to "شقراء", "BRUNETTE" to "شعر بني", "BLACK" to "شعر أسود", "RED" to "صهباء", "AUBURN" to "كستنائية", "GREY" to "شعر رمادي")
        val ETH = mapOf("CAUCASIAN" to "بيضاء", "BLACK" to "سمراء البشرة", "ASIAN" to "آسيوية", "INDIAN" to "هندية", "LATIN" to "لاتينية", "MIDDLE_EASTERN" to "شرق أوسطية", "MIXED" to "مختلطة")
        val EYES = mapOf("BLUE" to "زرقاء", "BROWN" to "بنية", "GREEN" to "خضراء", "HAZEL" to "عسلية", "GREY" to "رمادية")
        val COUNTRY = mapOf("BR" to "البرازيل", "US" to "أمريكا", "RU" to "روسيا", "UA" to "أوكرانيا", "CZ" to "التشيك", "HU" to "المجر", "FR" to "فرنسا", "DE" to "ألمانيا", "ES" to "إسبانيا",
            "IT" to "إيطاليا", "GB" to "بريطانيا", "CA" to "كندا", "CO" to "كولومبيا", "RO" to "رومانيا", "LV" to "لاتفيا", "PL" to "بولندا", "AU" to "أستراليا", "VE" to "فنزويلا", "AR" to "الأرجنتين",
            "MX" to "المكسيك", "SE" to "السويد", "NL" to "هولندا", "SK" to "سلوفاكيا", "BY" to "بيلاروسيا", "TH" to "تايلاند", "PH" to "الفلبين", "CU" to "كوبا", "PT" to "البرتغال", "GR" to "اليونان")
        val SORTS = mapOf("rating" to "الأعلى تقييمًا", "young" to "الأصغر", "old" to "الأكبر", "new" to "الأحدث", "long" to "الأطول", "short" to "الأقصر")
    }
}

/** The names a sentence can hold: performers (id by name), studios and tags of the library. */
class AskWords(lib: LibrarySnapshot) {
    /** (words, id / name), the longest first. */
    internal val people: List<Pair<String, String>>
    internal val studios: List<Pair<String, String>>
    internal val tags: List<Pair<String, String>>
    init {
        fun sorted(l: List<Pair<String, String>>) = l.filter { it.first.length >= 3 }.distinctBy { it.first }.sortedByDescending { it.first.length }
        // one-word names only when she is the only one with it and it isn't a word of the language of filters
        people = sorted(lib.performers.filter { it.name.isNotBlank() }.map { normTitle(it.name) to it.id })
        studios = sorted(lib.works.map { it.s.trim() }.filter { it.isNotEmpty() }.distinct().map { normTitle(it) to it })
        tags = sorted(lib.works.flatMap { it.tg }.map { it.trim() }.filter { it.isNotEmpty() }.distinctBy { it.lowercase() }.map { normTitle(it) to it })
    }
    fun tag(word: String): String? = normTitle(word).let { w -> tags.firstOrNull { it.first == w }?.second ?: tags.filter { " $w " in " ${it.first} " }.minByOrNull { it.first.length }?.second }

    companion object {
        @Volatile private var last: Pair<LibrarySnapshot, AskWords>? = null
        fun of(lib: LibrarySnapshot): AskWords = last?.takeIf { it.first === lib }?.second ?: AskWords(lib).also { last = lib to it }
    }
}

object AskParser {
    /** Arabic for matching: no marks, أ/إ/آ → ا, ة → ه, ى → ي, Arabic digits → Latin (arNorm on the phone). */
    fun fold(s: String): String {
        val b = StringBuilder(s.length)
        for (c in s.lowercase()) when (c) {
            in '\u064B'..'\u0652', '\u0640' -> Unit
            'أ', 'إ', 'آ' -> b.append('ا'); 'ة' -> b.append('ه'); 'ى' -> b.append('ي'); '٫' -> b.append('.')
            in '٠'..'٩' -> b.append('0' + (c - '٠'))
            '،', ',', '؟', '?', '!', '؛', ';', '"', '«', '»', '\n', '\t' -> b.append(' ')
            else -> b.append(c)
        }
        return b.toString()
    }

    private class Scan(var s: String) {
        fun first(p: String): List<String?>? = re(p).find(s)?.let { m ->
            s = s.replaceRange(m.range, " ")
            m.groups.map { it?.value }
        }
        fun take(p: String): Boolean { val r = re(p); if (!r.containsMatchIn(s)) return false; s = r.replace(s, " "); return true }
        companion object {
            private val made = java.util.concurrent.ConcurrentHashMap<String, Regex>()
            fun re(p: String): Regex = made.getOrPut(p) { Regex(p, RegexOption.IGNORE_CASE) }
        }
    }

    private const val MORE = "(?:اطول من|اكثر من|ازيد من|فوق|مو اقل من|على الاقل|علي الاقل|longer than|more than|over|at least|above)"
    private const val LESS = "(?:اقصر من|اقل من|تحت|ما يزيد عن|ما تزيد عن|shorter than|less than|under|below)"
    private const val WORK = "(?:ال)?(?:اعمال|عمل|فيديوهات|فيديو|افلام|فيلم|فلم|مشاهد|مشهد|مقاطع|مقطع|scenes?|videos?|movies?)"

    private val COUNTRY_STEMS = listOf("برازيل" to "BR", "brazil" to "BR", "امريك" to "US", "american" to "US", "usa" to "US", "روس" to "RU", "russia" to "RU", "اوكران" to "UA", "ukrain" to "UA",
        "تشيك" to "CZ", "czech" to "CZ", "مجر" to "HU", "هنغار" to "HU", "hungar" to "HU", "فرنس" to "FR", "french" to "FR", "france" to "FR", "الماني" to "DE", "المانيا" to "DE", "german" to "DE",
        "اسبان" to "ES", "spani" to "ES", "spain" to "ES", "ايطال" to "IT", "ital" to "IT", "بريطان" to "GB", "انجليز" to "GB", "british" to "GB", "english" to "GB", "كندي" to "CA", "كندا" to "CA",
        "canad" to "CA", "كولومب" to "CO", "colombia" to "CO", "رومان" to "RO", "romania" to "RO", "لاتفي" to "LV", "latvia" to "LV", "بولند" to "PL", "polish" to "PL", "poland" to "PL",
        "استرال" to "AU", "australia" to "AU", "فنزويل" to "VE", "venezuela" to "VE", "ارجنتين" to "AR", "argentin" to "AR", "مكسيك" to "MX", "mexic" to "MX", "سويد" to "SE", "swed" to "SE",
        "هولند" to "NL", "dutch" to "NL", "netherland" to "NL", "سلوفاك" to "SK", "slovak" to "SK", "بيلاروس" to "BY", "belarus" to "BY", "تايلند" to "TH", "تايلاند" to "TH", "thai" to "TH",
        "فلبين" to "PH", "filip" to "PH", "philipp" to "PH", "كوب" to "CU", "cuba" to "CU", "برتغال" to "PT", "portug" to "PT", "يونان" to "GR", "greek" to "GR", "greece" to "GR")

    /** Arabic for tags that libraries have in English; used only when the library has such a tag. */
    private val TAG_WORDS = listOf("مساج|تدليك" to "massage", "مسبح" to "pool", "شاطي|بحر" to "beach", "مكتب" to "office", "مطبخ" to "kitchen", "حمام|دش|شاور" to "shower", "نظاره|نظارات" to "glasses",
        "نادي|جيم" to "gym", "سياره" to "car", "جوارب" to "stockings", "كعب" to "heels", "يوغا" to "yoga", "ممرضه" to "nurse", "فندق" to "hotel", "قصه" to "story", "رومانسي" to "romantic",
        "خارجي" to "outdoor", "زيت" to "oil", "لانجري" to "lingerie", "قديم" to "vintage")

    private val FILLER = ("ب|ال|ابي|ابغى|ابغي|ابحث|عن|اعرض|ورني|وريني|هات|عطني|شغل|ممثل\\S*|بنت|وحده|التي|اللي|الي|و|من|في|مع|ذات|لها|فيها|عندها|عمرها|سن|سنها|عمر|سنه|سنوات|مده\\S*|مدتها|و?بين|او|تكون|يكون|" +
        "استديو|استوديو|وسم|show|me|find|with|and|or|the|a|an|by|from|in|years?|old|girls?|women|performers?|studio|tag|$WORK")

    fun parse(input: String, words: AskWords, today: LocalDate = LocalDate.now()): Ask {
        val sc = Scan(" ${fold(input).replace(Regex("\\s+"), " ").trim()} ")
        var q = names(Ask(), sc, words)
        q = lengths(q, sc)
        q = picture(q, sc)
        q = years(q, sc, today)
        q = marks(q, sc)
        q = body(q, sc)
        q = looks(q, sc)
        q = order(q, sc)
        // what the library calls its studios and tags, after the words above took theirs
        var s = fits(sc, words.studios) { v -> q = q.copy(studios = q.studios + v) }
        s = fits(s, words.tags) { v -> q = q.copy(tags = (q.tags + v).distinct()) }
        for ((ar, en) in TAG_WORDS) { val t = words.tag(en) ?: continue; if (s.take("\\s(?:ال)?(?:$ar)\\S*(?=\\s)")) q = q.copy(tags = (q.tags + t).distinct()) }
        var left = s.s
        repeat(2) { left = left.replace(Scan.re("\\s(?:$FILLER)(?=\\s)"), " ") }
        return q.copy(text = left.replace(Regex("[#@+]"), " ").replace(Regex("\\s+"), " ").trim())
    }

    /** Whole names of [list] in the sentence, taken out as they are found. */
    private fun fits(sc: Scan, list: List<Pair<String, String>>, found: (String) -> Unit): Scan {
        // compared the way titles are: letters and digits only
        var s = " " + sc.s.replace(Regex("[^\\p{L}\\p{N}@.#+\\-–<>]+"), " ").trim() + " "
        for ((w, v) in list) { val i = s.indexOf(" $w "); if (i >= 0) { s = s.replaceRange(i, i + w.length + 2, " "); found(v) } }
        sc.s = s
        return sc
    }

    private fun names(q: Ask, sc: Scan, words: AskWords): Ask {
        val ids = ArrayList<String>()
        fits(sc, words.people) { ids += it }
        return if (ids.isEmpty()) q else q.copy(who = ids.distinct(), anyOf = ids.size > 1 && Scan.re("\\s(?:او|or)\\s").containsMatchIn(sc.s))
    }

    private fun lengths(q0: Ask, sc: Scan): Ask {
        var q = q0
        // every length in minutes first: @30@
        sc.s = Scan.re("(\\d{1,3})\\s*(?:دقيقه|دقايق|دقائق|دقيقتين|د|minutes?|mins?)(?=\\s)").replace(sc.s) { "@${it.groupValues[1]}@" }
        sc.s = Scan.re("(?:نصف?|half)\\s*(?:an\\s*)?(?:ساعه|hour)").replace(sc.s, "@30@")
        sc.s = Scan.re("ربع\\s*ساعه").replace(sc.s, "@15@")
        sc.s = Scan.re("ثلث\\s*ساعه").replace(sc.s, "@20@")
        sc.s = Scan.re("(?:(\\d(?:\\.\\d)?|ثلاث|اربع)\\s*(?:ساعات|ساعه|hours?)|(ساعتين)|\\s(ساعه|(?:an?|one)\\s*hour))(?:\\s*(و\\s*نصف?|و\\s*ربع|الا\\s*ربع))?(?=\\s)").replace(sc.s) { m ->
            val g = m.groupValues
            val h = when { g[1] == "ثلاث" -> 3.0; g[1] == "اربع" -> 4.0; g[1].isNotEmpty() -> g[1].toDouble(); g[2].isNotEmpty() -> 2.0; else -> 1.0 }
            val more = when { g[4].isEmpty() -> 0; g[4].startsWith("ال") -> -15; g[4].endsWith("ربع") -> 15; else -> 30 }
            " @${(h * 60).toInt() + more}@"
        }
        sc.first("(?:بين|من|between)\\s*(?:@(\\d+)@|(\\d{1,3}))\\s*(?:و|الي|لين|ل|to|and|-)\\s*@(\\d+)@")?.let { m ->
            val a = (m[1] ?: m[2])!!.toInt(); val b = m[3]!!.toInt(); q = q.copy(minMin = minOf(a, b), maxMin = maxOf(a, b))
        }
        sc.first("$MORE\\s*@(\\d+)@")?.let { q = q.copy(minMin = it[1]!!.toInt()) }
        sc.first("$LESS\\s*@(\\d+)@")?.let { q = q.copy(maxMin = it[1]!!.toInt()) }
        sc.first("@(\\d+)@\\s*(?:فما فوق|وفوق|فاكثر|واكثر|او اكثر|and up|or more)")?.let { q = q.copy(minMin = it[1]!!.toInt()) }
        // a bare length means «about»
        sc.first("@(\\d+)@")?.let { if (q.minMin == null && q.maxMin == null) { val n = it[1]!!.toInt(); q = q.copy(minMin = n * 8 / 10, maxMin = n * 12 / 10) } }
        if (q.minMin == null && q.maxMin == null) {
            if (sc.take("$WORK\\s*(?:ال)?قصير\\S*|قصير\\S*\\s*المده|short\\s*$WORK")) q = q.copy(maxMin = 25)
            else if (sc.take("$WORK\\s*(?:ال)?طويل\\S*|طويل\\S*\\s*المده|long\\s*$WORK")) q = q.copy(minMin = 40)
        }
        return q
    }

    private fun picture(q: Ask, sc: Scan): Ask = when {
        sc.take("\\s(?:بجوده|جوده)?\\s*(?:4\\s*k|4 ?كي|فور كي|2160p?|uhd)(?=\\s)") -> q.copy(quality = 2160)
        sc.take("\\s(?:بجوده|جوده)?\\s*(?:1080p?|full hd|fhd|فل اتش دي)(?=\\s)|(?:ب|ال)?جوده\\s*(?:ال)?(?:عاليه|زينه|حلوه|ممتازه)|high quality") -> q.copy(quality = 1080)
        sc.take("\\s(?:بجوده|جوده)?\\s*(?:720p?|hd|اتش دي)(?=\\s)") -> q.copy(quality = 720)
        else -> q
    }

    private fun years(q0: Ask, sc: Scan, today: LocalDate): Ask {
        var q = q0
        val y = "((?:19|20)\\d{2})"
        sc.first("(?:بين|من|between|from)\\s*(?:سنه|عام)?\\s*$y\\s*(?:و|الي|لين|to|and|-)\\s*$y")?.let { m -> val a = m[1]!!.toInt(); val b = m[2]!!.toInt(); return q.copy(fromYear = minOf(a, b), toYear = maxOf(a, b)) }
        sc.first("(?:بعد|after)\\s*(?:سنه|عام)?\\s*$y")?.let { q = q.copy(fromYear = it[1]!!.toInt() + 1) }
        sc.first("(?:قبل|before)\\s*(?:سنه|عام)?\\s*$y")?.let { q = q.copy(toYear = it[1]!!.toInt() - 1) }
        sc.first("(?:من|since)\\s*(?:سنه|عام)?\\s*$y\\s*(?:وفوق|وبعد|فما فوق)?")?.let { m -> if (q.fromYear == null) q = q.copy(fromYear = m[1]!!.toInt(), toYear = if (Scan.re("since|وفوق|وبعد|فما").containsMatchIn(m[0]!!)) q.toYear else m[1]!!.toInt()) }
        sc.first("(?:سنه|عام|في|year|in)?\\s*(?<!\\d)$y(?!\\d)")?.let { m -> if (q.fromYear == null && q.toYear == null) q = q.copy(fromYear = m[1]!!.toInt(), toYear = m[1]!!.toInt()) }
        if (sc.take("هال?\\s?سنه|هذي السنه|هذه السنه|السنه ذي|this year")) q = q.copy(fromYear = today.year, toYear = today.year)
        if (sc.take("السنه (?:اللي فاتت|الماضيه)|last year")) q = q.copy(fromYear = today.year - 1, toYear = today.year - 1)
        if (sc.take("هال?\\s?اسبوع|اخر اسبوع|الاسبوع (?:هذا|ذا)|this week|last week")) q = q.copy(days = 7)
        else if (sc.take("هال?\\s?شهر|اخر شهر|الشهر (?:هذا|ذا)|this month|last month")) q = q.copy(days = 31)
        else if (sc.take("اخر شهرين")) q = q.copy(days = 62)
        return q
    }

    private fun marks(q0: Ask, sc: Scan): Ask {
        var q = q0
        if (sc.take("(?:ما|لم|مو)\\s*(?:قد\\s*)?(?:شاهدت|اشاهد|شفت|شايف)\\s*(?:لها)?\\S*|unwatched|unseen|not watched|haven.?t (?:seen|watched)")) q = q.copy(seen = false)
        else if (sc.take("\\s(?:قد\\s*)?(?:شفت|شاهدت|شايف)\\S*(?=\\s)|\\s(?:watched|seen)(?=\\s)")) q = q.copy(seen = true)
        if (sc.take("للمشاهده|من قايمتي|من قائمتي|قايمه المشاهده|watch ?list")) q = q.copy(queued = true)
        // the numbers of a rating before those of an age
        sc.first("(?:تقييم\\S*|مقيم\\S*|نجوم|نجمات|نجمه|rating|rated|stars?)\\D{0,14}?(\\d(?:\\.\\d)?)(?!\\d)|(\\d(?:\\.\\d)?)\\s*(?:نجوم|نجمات|نجمه|stars?|\\+\\s*نجوم)")?.let { m ->
            q = q.copy(minRating = (m[1] ?: m[2])!!.toDouble().coerceIn(0.0, 5.0))
            sc.take("فما فوق|فاكثر|او اكثر|وفوق|and up|or more")
        }
        if (sc.take("(?:من\\s*)?(?:ال)?مفضل\\S*|favou?rites?|\\sfavs?(?=\\s)")) q = q.copy(fav = true)
        return q
    }

    private fun body(q0: Ask, sc: Scan): Ask {
        var q = q0
        sc.first("طول\\S*\\s*(?:فوق|اكثر من|over|>)\\s*(\\d{3})|(?:taller than|over)\\s*(\\d{3})(?:\\s*cm)?|(?:اطول من|فوق)\\s*(\\d{3})")?.let { m -> q = q.copy(minHeight = (m[1] ?: m[2] ?: m[3])!!.toInt()) }
        sc.first("طول\\S*\\s*(?:تحت|اقل من|under|<)\\s*(\\d{3})|(?:shorter than|under)\\s*(\\d{3})(?:\\s*cm)?|(?:اقصر من)\\s*(\\d{3})")?.let { m -> q = q.copy(maxHeight = (m[1] ?: m[2] ?: m[3])!!.toInt()) }
        sc.take("\\s(?:سم|cm)(?=\\s)")
        if (q.minHeight == null && sc.take("\\s(?:ال)?(?:طويل\\S*|tall)(?=\\s)")) q = q.copy(minHeight = 170)
        if (q.maxHeight == null && sc.take("\\s(?:ال)?(?:قصير\\S*|petite|short)(?=\\s)")) q = q.copy(maxHeight = 160)
        if (sc.take("وقت التصوير|وقتها|وقت العمل|at the time|when filmed")) q = q.copy(ageThen = true)
        val a2 = "(\\d{2})(?!\\d)"
        val m = Scan.re("(?:بين|من|between|aged?)\\s*$a2\\s*(?:و|الي|لين|to|and|-)\\s*$a2|(?<!\\d)$a2\\s*[-–]\\s*$a2").find(sc.s)
        if (m != null) {
            val a = (m.groups[1] ?: m.groups[3])!!.value.toInt(); val b = (m.groups[2] ?: m.groups[4])!!.value.toInt()
            if (a >= 18 && b >= 18) { q = q.copy(minAge = minOf(a, b), maxAge = maxOf(a, b)); sc.s = sc.s.replaceRange(m.range, " ") }
        }
        sc.first("(?:عمرها\\s*)?(?:اقل من|تحت|اصغر من|دون|under|below|younger than)\\s*$a2")?.let { q = q.copy(maxAge = it[1]!!.toInt()) }
        sc.first("(?:عمرها\\s*)?(?:اكبر من|فوق|اكثر من|over|above|older than)\\s*$a2")?.let { q = q.copy(minAge = it[1]!!.toInt()) }
        sc.first("(?:عمرها|سنها|عمر|\\sage)\\s*$a2")?.let { val a = it[1]!!.toInt(); q = q.copy(minAge = q.minAge ?: a, maxAge = q.maxAge ?: a) }
        if (q.minAge == null && q.maxAge == null && sc.take("في العشرين\\S*|بالعشرين\\S*|in her twenties")) q = q.copy(minAge = 20, maxAge = 29)
        if (q.minAge == null && q.maxAge == null && sc.take("في الثلاثين\\S*|بالثلاثين\\S*|in her thirties")) q = q.copy(minAge = 30, maxAge = 39)
        if (q.minAge == null && q.maxAge == null && sc.take("\\s(?:ال)?(?:صغير\\S*|شاب\\S*|young)(?=\\s)")) q = q.copy(maxAge = 25)
        if (q.minAge == null && sc.take("\\s(?:ال)?(?:ناضج\\S*|milf|mature)(?=\\s)")) q = q.copy(minAge = 35)
        // never under 18, whatever was typed
        return q.copy(minAge = q.minAge?.coerceIn(18, 99), maxAge = q.maxAge?.coerceIn(18, 99))
    }

    private fun looks(q0: Ask, sc: Scan): Ask {
        val eyes = LinkedHashSet<String>(); val hair = LinkedHashSet<String>(); val eth = LinkedHashSet<String>(); val from = LinkedHashSet<String>()
        fun t(p: String, set: MutableSet<String>, v: String) { if (sc.take(p)) set += v }
        t("عيون\\S*\\s*(?:ال)?زرق\\S*|زرقاء العيون|blue[ -]eye[sd]\\S*", eyes, "BLUE")
        t("عيون\\S*\\s*(?:ال)?خضر\\S*|خضراء العيون|green[ -]eye[sd]\\S*", eyes, "GREEN")
        t("عيون\\S*\\s*(?:ال)?عسلي\\S*|hazel(?: eyes)?", eyes, "HAZEL")
        t("عيون\\S*\\s*(?:ال)?بني\\S*|brown[ -]eye[sd]\\S*", eyes, "BROWN")
        t("عيون\\S*\\s*(?:ال)?رمادي\\S*|gr[ae]y eyes", eyes, "GREY")
        t("شعر\\S*\\s*(?:ال)?بني\\S*|بنيه الشعر|brunettes?|brown hair", hair, "BRUNETTE")
        t("شعر\\S*\\s*(?:ال)?اسود|سوداء الشعر|black hair", hair, "BLACK")
        t("صهباء|صهب\\S*|شعر\\S*\\s*(?:ال)?احمر|حمراء الشعر|redheads?|ginger|red hair", hair, "RED")
        t("كستنا\\S*|auburn", hair, "AUBURN")
        t("\\s(?:ال)?شقر\\S*(?=\\s)|\\sblonde?s?(?: hair)?(?=\\s)", hair, "BLONDE")
        t("\\s(?:ال)?سمر\\S*(?=\\s)|سوداء البشره|ebony|black women|\\sblack(?=\\s)", eth, "BLACK")
        t("لاتيني\\S*|\\slatina?s?(?=\\s)", eth, "LATIN")
        t("اسيوي\\S*|\\sasians?(?=\\s)", eth, "ASIAN")
        t("\\s(?:ال)?هندي\\S*|\\sindian(?=\\s)", eth, "INDIAN")
        t("شرق اوسطي\\S*|\\s(?:ال)?عربي\\S*|\\sarab\\S*|middle eastern", eth, "MIDDLE_EASTERN")
        t("\\s(?:ال)?(?:بيضاء|بيضا|بيض|caucasian|white)(?=\\s)", eth, "CAUCASIAN")
        for ((stem, code) in COUNTRY_STEMS) if (sc.take("\\s(?:ال)?$stem\\S*")) from += code
        var q = q0.copy(eyes = eyes, hair = hair, eth = eth, countries = from)
        if (sc.take("(?:بدون|بلا|من غير|ما عندها|\\sno|without)\\s*(?:اي\\s*)?(?:وشو?م\\S*|تاتو\\S*|tattoos?)")) q = q.copy(tattoos = false)
        else if (sc.take("ب?وشو?م\\S*|موشوم\\S*|تاتو\\S*|tattoo\\S*|\\sinked(?=\\s)")) q = q.copy(tattoos = true)
        if (sc.take("صدر\\S*\\s*(?:صناعي|مكبر|معزز|سيليكون)\\S*|سيليكون|\\sfake(?=\\s)|enhanced|implants?")) q = q.copy(breast = "FAKE")
        else if (sc.take("صدر\\S*\\s*(?:ال)?طبيعي\\S*|\\s(?:ال)?طبيعي\\S*|\\snaturals?(?=\\s)")) q = q.copy(breast = "NATURAL")
        return q
    }

    private fun order(q: Ask, sc: Scan): Ask = when {
        sc.take("الاعلي تقييما?|اعلي تقييم|top rated|best rated") -> q.copy(sort = "rating")
        sc.take("الاطول|longest") -> q.copy(sort = "long")
        sc.take("الاقصر|shortest") -> q.copy(sort = "short")
        sc.take("الاصغر\\S*|youngest") -> q.copy(sort = "young")
        sc.take("الاكبر سنا|الاكبر\\S*|oldest") -> q.copy(sort = "old")
        sc.take("الاحدث اضافه|المضافه حديثا|\\s(?:ال)?احدث\\S*|\\s(?:ال)?جديد\\S*(?=\\s)|newest|recent|\\snew(?=\\s)") -> q.copy(sort = "new")
        else -> q
    }
}

/** What is known of a performer's looks: what the phone sent of her record, else her own tags, else the tags of the works she is alone in. */
class Traits(val hair: String? = null, val eyes: String? = null, val eth: String? = null, val breast: String? = null, val tattoos: Boolean? = null) {
    companion object {
        private val HAIR = mapOf("blonde" to "BLONDE", "blond" to "BLONDE", "blonde hair" to "BLONDE", "brunette" to "BRUNETTE", "brown hair" to "BRUNETTE", "black hair" to "BLACK",
            "redhead" to "RED", "red hair" to "RED", "ginger" to "RED", "auburn hair" to "AUBURN", "auburn" to "AUBURN", "grey hair" to "GREY", "gray hair" to "GREY")
        private val EYES = mapOf("blue eyes" to "BLUE", "green eyes" to "GREEN", "brown eyes" to "BROWN", "hazel eyes" to "HAZEL", "grey eyes" to "GREY", "gray eyes" to "GREY")
        private val ETH = mapOf("ebony" to "BLACK", "black woman" to "BLACK", "asian" to "ASIAN", "asian woman" to "ASIAN", "latina" to "LATIN", "latina woman" to "LATIN", "indian" to "INDIAN",
            "arab" to "MIDDLE_EASTERN", "middle eastern" to "MIDDLE_EASTERN", "white woman" to "CAUCASIAN", "caucasian" to "CAUCASIAN")
        private val NATURAL = Regex("(?:^| )natural(?: |$)")
        private val FAKE = Regex("(?:^| )(?:fake|enhanced|implants?|silicone)(?: |$)")

        fun of(p: Performer, works: List<Work>): Traits {
            val own = p.tags.map(::normTitle)
            val alone = works.filter { it.who.size == 1 }
            val seen = alone.flatMap { w -> w.tg.map(::normTitle).distinct() }.groupingBy { it }.eachCount()
            /** Her own tag decides; else what at least two of her works say, twice as often as anything against it. */
            fun pick(m: Map<String, String>, fact: String): String? {
                p.facts[fact]?.trim()?.uppercase()?.takeIf { it.isNotEmpty() }?.let { return it }
                own.firstNotNullOfOrNull { m[it] }?.let { return it }
                val n = HashMap<String, Int>()
                for ((t, c) in seen) m[t]?.let { n[it] = (n[it] ?: 0) + c }
                val best = n.maxByOrNull { it.value } ?: return null
                return best.key.takeIf { best.value >= 2 && best.value >= 2 * (n.filterKeys { it != best.key }.values.maxOrNull() ?: 0) }
            }
            fun says(r: Regex) = own.any { r.containsMatchIn(it) }
            fun often(r: Regex) = seen.filterKeys { r.containsMatchIn(it) }.values.sum()
            val breast = p.facts["breast_type"]?.uppercase()?.takeIf { it == "NATURAL" || it == "FAKE" } ?: when {
                says(FAKE) -> "FAKE"; says(NATURAL) -> "NATURAL"
                often(NATURAL) >= 2 && often(NATURAL) >= 2 * often(FAKE) -> "NATURAL"; often(FAKE) >= 2 && often(FAKE) >= 2 * often(NATURAL) -> "FAKE"
                else -> null
            }
            val ink = Regex("tattoo|(?:^| )inked")
            val tattoos = when (p.facts["tattoos"]?.lowercase()) { "yes" -> true; "no" -> false; else -> when { own.any { it == "no tattoos" } -> false; says(ink) || often(ink) >= 2 -> true; else -> null } }
            return Traits(pick(HAIR, "hair_color"), pick(EYES, "eye_color"), pick(ETH, "ethnicity"), breast, tattoos)
        }
    }
}

/** The library as a sentence is asked of it. A fact that isn't known never counts as a yes; nobody under 18 is ever in it. Pure. */
class AskSearch(private val lib: LibrarySnapshot, private val today: LocalDate, /** Best picture known for a work, 0 = not known. */ private val quality: (Work) -> Int = { 0 },
                private val seen: (Work) -> Boolean = { it.seen }) {
    private val people = lib.performers.filter { !isMinorBirth(it.birth, today) }.associateBy { it.id }
    private val by: Map<String, List<Work>> by lazy { val m = HashMap<String, MutableList<Work>>(); for (w in lib.works) for (id in w.who) m.getOrPut(id) { ArrayList() }.add(w); m }
    private val traits = HashMap<String, Traits>()
    private fun traits(p: Performer) = traits.getOrPut(p.id) { Traits.of(p, by[p.id].orEmpty()) }

    private fun age(p: Performer, on: LocalDate): Int? = runCatching { Period.between(LocalDate.parse(p.birth.take(10)), on).years }.getOrNull()
        ?: p.birth.take(4).toIntOrNull()?.takeIf { p.birth.length < 10 }?.let { on.year - it - 1 }

    /** [on]: the day her age is counted at. */
    fun her(a: Ask, p: Performer, on: LocalDate = today): Boolean {
        if (p.id !in people) return false
        if (a.countries.isNotEmpty() && p.country.trim().uppercase() !in a.countries) return false
        if (a.minAge != null || a.maxAge != null) { val n = age(p, on) ?: return false; if (n < 18 || (a.minAge != null && n < a.minAge) || (a.maxAge != null && n > a.maxAge)) return false }
        if (a.minHeight != null || a.maxHeight != null) { val h = p.height?.takeIf { it > 0 } ?: return false; if ((a.minHeight != null && h < a.minHeight) || (a.maxHeight != null && h > a.maxHeight)) return false }
        if (a.hair.isEmpty() && a.eyes.isEmpty() && a.eth.isEmpty() && a.breast == null && a.tattoos == null) return true
        val t = traits(p)
        return (a.hair.isEmpty() || t.hair in a.hair) && (a.eyes.isEmpty() || t.eyes in a.eyes) && (a.eth.isEmpty() || t.eth in a.eth) &&
            (a.breast == null || t.breast == a.breast) && (a.tattoos == null || t.tattoos == a.tattoos)
    }

    private fun work(a: Ask, w: Work): Boolean {
        if (w.who.isEmpty() || w.who.any { it !in people }) return false
        if (a.who.isNotEmpty() && if (a.anyOf) a.who.none { it in w.who } else !w.who.containsAll(a.who)) return false
        val min = w.minutes
        if (a.minMin != null && min < a.minMin) return false
        if (a.maxMin != null && (min <= 0 || min > a.maxMin)) return false
        if (a.seen != null && seen(w) != a.seen) return false
        if (a.queued && !w.q) return false
        if (a.studios.isNotEmpty() && a.studios.none { normTitle(it) == normTitle(w.s) }) return false
        if (a.tags.isNotEmpty()) { val t = w.tg.map(::normTitle); if (!a.tags.all { normTitle(it) in t }) return false }
        val year = w.date.take(4).toIntOrNull()
        if ((a.fromYear != null || a.toYear != null) && (year == null || year < (a.fromYear ?: 0) || year > (a.toYear ?: 9999))) return false
        if (a.days != null && (w.d.length != 10 || w.d < today.minusDays(a.days.toLong()).toString() || w.d > today.toString())) return false
        if (a.quality > 0 && quality(w) < a.quality) return false
        val cast = w.who.mapNotNull { people[it] }
        if (a.ageThen && cast.any { AgeThen.at(it.birth, w.d).let { n -> n != null && n < 18 } }) return false
        if (a.fav && !w.fav && cast.none { it.fav }) return false
        if (a.minRating != null && w.r < a.minRating && cast.none { it.rating >= a.minRating }) return false
        if (a.aboutHer) {
            val on = if (a.ageThen) runCatching { LocalDate.parse(w.d) }.getOrNull() ?: return false else today
            if (cast.none { her(a, it, on) }) return false
        }
        if (a.text.isNotEmpty()) { val hay = normTitle(w.t + " " + w.s + " " + cast.joinToString(" ") { it.name + " " + it.aliases } + " " + w.tg.joinToString(" ")); if (!normTitle(a.text).split(' ').all { it in hay }) return false }
        return true
    }

    fun works(a: Ask, max: Int = 400): List<Work> {
        val l = lib.works.filter { work(a, it) }
        fun birth(w: Work) = w.who.mapNotNull { people[it]?.birth }.maxOrNull().orEmpty()
        val order: Comparator<Work> = when (a.sort) {
            "rating" -> compareByDescending<Work> { maxOf(it.r.toDouble(), it.who.maxOfOrNull { id -> people[id]?.rating ?: 0.0 } ?: 0.0) }.thenByDescending { it.date }
            "long" -> compareByDescending { it.minutes }
            "short" -> compareBy { it.minutes.let { m -> if (m <= 0) Int.MAX_VALUE else m } }
            "young" -> compareByDescending { birth(it) }
            "old" -> compareBy { birth(it).ifEmpty { "9999" } }
            else -> compareByDescending { it.date }
        }
        return l.sortedWith(order).take(max)
    }

    fun performers(a: Ask): List<Performer> {
        val text = normTitle(a.text).split(' ').filter { it.isNotEmpty() }
        val l = people.values.filter { p ->
            her(a, p) && (!a.fav || p.fav) && (a.minRating == null || p.rating >= a.minRating) && (a.who.isEmpty() || p.id in a.who) &&
                (a.seen == null || by[p.id].orEmpty().any(seen) == a.seen) &&
                (!a.aboutWork || by[p.id].orEmpty().any { work(a.copy(hair = emptySet(), eth = emptySet(), eyes = emptySet(), countries = emptySet(), minAge = null, maxAge = null, minHeight = null, maxHeight = null,
                    tattoos = null, breast = null, minRating = null, fav = false, who = emptyList(), seen = null, text = ""), it) }) &&
                (text.isEmpty() || normTitle(p.name + " " + p.aliases).let { h -> text.all { it in h } })
        }
        return when (a.sort) {
            "rating" -> l.sortedByDescending { it.rating }; "young" -> l.sortedByDescending { it.birth }; "old" -> l.sortedBy { it.birth.ifEmpty { "9999" } }; "new" -> l.sortedByDescending { it.added }
            else -> l.sortedWith(compareByDescending<Performer> { it.fav }.thenByDescending { it.rating })
        }
    }
}
