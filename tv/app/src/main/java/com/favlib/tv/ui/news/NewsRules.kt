package com.favlib.tv.ui.news

import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.watch.isMinorBirth
import java.net.URLEncoder
import java.text.Normalizer
import java.time.LocalDate
import java.time.ZoneOffset

/**
 * «الأخبار»: نفس قواعد الجوال (FavCore/Press.swift) — حدّث الاثنين معًا.
 * - التصنيف: نبقي الأخبار الحقيقية (مقابلة، جوائز، اعتزال/عودة، عقد، انتقال، مشروع خاص، فعالية، إعلان)
 *   ونحذف إعلانات الأعمال الجديدة والكتالوج (مكانها «الأعمال»).
 * - المطابقة: الاسم الكامل أو اسم فني كامل (كلمتان، 6 أحرف فأكثر)، كلمات كاملة، اسم مشترك لا يُستخدم،
 *   والاسم القصير داخل اسم أطول لممثلة ثانية لا يُحسب. القاصر/بلا تاريخ ميلاد لا تُطابق أبدًا.
 * - القصة: نفس الخبر من أكثر من مصدر يندمج.
 */
object NewsRules {
    // يجب أن تُعرَّف قبل القوائم (تُستخدم أثناء بنائها).
    private val MARKS = Regex("\\p{Mn}+")
    private val AR_PREFIX = listOf("", "و", "ف", "ب", "ل", "ال", "وال", "بال", "لل", "فال", "وب", "ول")
    private val KANA = Regex("[\\u3040-\\u30ff]")
    private const val DAY_MS = 86_400_000L

    /** كلمات مطبّعة (بلا تشكيل، أحرف صغيرة) مفصولة بمسافة، محاطة بمسافتين — مثل wordsPadded في الجوال. */
    fun padded(s: String): String {
        val d = MARKS.replace(Normalizer.normalize(s, Normalizer.Form.NFD), "").lowercase()
        val sb = StringBuilder(d.length + 2).append(' ')
        var space = true
        for (c in d) {
            if (c.isLetterOrDigit()) { sb.append(c); space = false } else if (!space) { sb.append(' '); space = true }
        }
        if (!space) sb.append(' ')
        return sb.toString()
    }

    /** كلمة بنجمة = بداية كلمة. العربي يُطابق مع السوابق الشائعة وأي لاحقة. */
    class Words(en: List<String>, ar: List<String> = emptyList()) {
        private val en: List<Pair<String, Boolean>> = en.map { w ->
            val star = w.endsWith("*")
            padded(if (star) w.dropLast(1) else w).trim() to star
        }.filter { it.first.isNotEmpty() }
        private val ar: List<String> = ar.map { padded(it).trim() }.filter { it.isNotEmpty() }

        fun hit(t: String): Boolean {
            for ((w, star) in en) if (t.contains(if (star) " $w" else " $w ")) return true
            for (w in ar) for (p in AR_PREFIX) if (t.contains(" $p$w")) return true
            return false
        }
    }

    private val joins: List<Pair<String, String>> = listOf(
        "multi award winning" to "awardwinning",
        "award winning" to "awardwinning",
        "award nominated" to "awardnominated",
        "contract star" to "contractstar",
        "feature dancing" to "featuredancing",
        "feature dance" to "featuredancing",
        "premiere party" to "premiereparty",
        "signing session" to "signingsession",
        "autograph signing" to "signingsession",
        "q a" to "qanda",
        "q and a" to "qanda",
    )

    private val strong: List<Pair<String, Words>> = listOf(
        "award" to Words(
            listOf("award", "awards", "nominat*", "nominee*", "wins", "winner*", "honored", "honoured", "hall of fame", "inducted", "inductee*", "trophy", "of the year", "pet of the", "best new starlet"),
            listOf("جائزة", "جائزه", "جوائز", "ترشيح", "ترشيحات", "ترشحت", "رشحت", "فازت", "فوزها", "تكريم", "كرمت"),
        ),
        "career" to Words(
            listOf("retire*", "retiring", "retirement", "comeback", "hiatus", "steps away", "stepping away", "unretire*", "un retire*", "leaves the industry", "leaving the industry", "left the industry", "quits", "final scene", "last scene", "farewell", "returns to the industry", "return to the industry", "back in the industry", "returns to adult", "return to adult", "years in the industry", "year in the industry", "career anniversary"),
            listOf("اعتزال", "اعتزلت", "تعتزل", "عودتها", "عادت للعمل", "رجعت للعمل", "رجعت للمجال", "عودة للمجال", "انسحبت", "وداع", "توقفت عن"),
        ),
        "interview" to Words(
            listOf("interview*", "podcast*", "qanda", "sits down", "sat down", "in conversation", "opens up", "speaks out", "speaks about", "talks about", "chats with", "chats about", "spotlight on"),
            listOf("مقابلة", "مقابله", "حوار", "بودكاست", "لقاء مع", "تحدثت عن", "تتحدث عن"),
        ),
        "signing" to Words(
            listOf("signs", "signed", "inks", "inked", "contract", "contracts", "exclusive deal", "exclusive agreement", "talent agency", "agency", "representation", "management deal", "brand ambassador", "ambassador", "spokesmodel", "spokesperson", "face of"),
            listOf("توقيع عقد", "وقعت", "عقد حصري", "عقدها", "حصريا مع", "سفيرة", "وكالة"),
        ),
        "move" to Words(
            listOf("parts ways", "part ways", "departs", "departure", "exits", "switches to", "moves to", "new home"),
            listOf("انتقلت", "انتقالها", "تركت", "غادرت", "انفصلت عن"),
        ),
        "venture" to Words(
            listOf("directorial", "directs", "directing debut", "own studio", "own company", "own brand", "own site", "own website", "own label", "production company", "clothing line", "fashion line", "toy line", "product line", "signature line", "signature toy", "signature product", "merch", "merchandise", "memoir", "novel", "album", "music video", "mainstream", "skincare", "cosmetics", "beauty brand", "founds", "co founds", "founder", "cofounder", "entrepreneur*", "business", "reality show", "documentary", "tv show", "fan site", "official site", "mobile app", "debut single", "new single", "debut album"),
            listOf("اطلقت", "مشروعها", "شركتها", "علامتها", "علامة تجارية", "ماركتها", "كتابها", "مذكراتها", "اخراج", "مخرجة", "متجرها"),
        ),
        "event" to Words(
            listOf("convention", "expo", "appearance", "appearances", "appears at", "autograph*", "signingsession", "meet and greet", "meet greet", "red carpet", "festival", "ceremony", "gala", "booth", "panel", "panelist*", "keynote", "conference", "summit", "featuredancing", "premiereparty", "exxxotica", "avn show", "xbiz show", "xbiz miami", "avn expo", "in person", "live show", "livestream", "live stream", "cohost*", "co host*", "to host", "will host", "emcee"),
            listOf("معرض", "فعالية", "فعاليه", "حضورها", "ظهورها", "حفل", "مهرجان", "مؤتمر", "بث مباشر", "جولة"),
        ),
    )

    private val weak: List<Pair<String, Words>> = listOf(
        "interview" to Words(
            listOf("talks", "chats", "discusses", "reflects", "shares", "speaks", "conversation"),
            listOf("تتحدث", "تحدثت", "تكشف"),
        ),
        "career" to Words(
            listOf("returns", "return", "anniversary", "milestone"),
            listOf("عودة", "عادت", "رجعت"),
        ),
        "signing" to Words(
            listOf("joins", "joined", "partners", "partnership", "contractstar"),
            listOf("انضمت", "عقد", "شراكة"),
        ),
        "move" to Words(
            listOf("leaves", "moves", "switches"),
            listOf("تنتقل"),
        ),
        "venture" to Words(
            listOf("launch*", "opens", "book", "brand", "company", "store", "shop", "website", "app"),
            listOf("مشروع", "شركة", "متجر", "كتاب"),
        ),
        "event" to Words(
            listOf("event*", "hosts", "host", "party", "tour", "live"),
            listOf("حضور", "ظهور", "حفلة"),
        ),
        "announce" to Words(
            listOf("announce*", "unveil*", "reveal*", "statement", "confirms", "confirmed", "pregnan*", "engaged", "engagement", "married", "wedding", "baby", "birthday", "health", "hospital*", "surgery", "recovery", "lawsuit", "sues", "sued", "court", "responds", "addresses", "apolog*", "banned", "suspended", "hacked", "charity", "fundraiser", "donates"),
            listOf("اعلنت", "اعلان", "كشفت", "بيان", "تصريح", "حامل", "خطوبة", "خطوبتها", "زواج", "تزوجت", "ولادة", "مولود"),
        ),
    )

    private val release = Words(
        listOf("scene", "scenes", "film", "films", "movie", "movies", "feature", "features", "title", "titles", "release*", "series", "episode*", "volume", "vol", "dvd", "vod", "bluray", "blu ray", "trailer*", "teaser*", "bts", "behind the scenes", "stars in", "star in", "starring", "stars alongside", "stars opposite", "co star*", "costar*", "headline*", "debut*", "drops", "dropped", "out now", "now available", "available now", "now streaming", "streets", "street date", "ships", "on sale", "showcase*", "compilation", "sequel", "parody", "pairs", "paired", "pair up", "pairs up", "teams up", "team up", "teamed up", "teams with", "teamed with", "shoots", "shot", "filmed", "latest", "new from", "premiere*", "chart*", "bestseller*", "best seller*", "best selling", "top sellers", "top 10", "top ten", "catalog", "catalogue", "lineup", "slate", "threesome", "anal", "gangbang", "pov", "solo", "lesbian", "girl girl", "boy girl", "interracial", "creampie", "squirt*", "milf", "stepmom", "stepsis*", "stepsister", "step sister", "taboo", "vignette*", "flick", "new video", "new clip", "clip", "clips", "photoset", "gallery", "photo shoot", "photoshoot"),
        listOf("مشهد", "مشاهد", "فيلم", "افلام", "اصدار", "اصدارات", "اصدرت", "عمل جديد", "اعمال جديدة", "نزل لها", "متوفر الان", "متاح الان", "تريلر", "اعلان تشويقي", "مقطع جديد", "فيديو جديد", "تصوير"),
    )

    private fun prepared(s: String): String {
        var t = padded(s)
        for ((a, b) in joins) t = t.replace(" $a ", " $b ")
        return t
    }

    /** النوع، أو null = إعلان عمل/كتالوج (لا يُعرض). [strict] لمنشورات الحسابات: كلمة واضحة في النص فقط. */
    fun classify(title: String, summary: String = "", strict: Boolean = false): String? {
        val t = prepared(title)
        for ((k, w) in strong) if (w.hit(t)) return k
        if (release.hit(t)) return null
        for ((k, w) in weak) if (w.hit(t)) return k
        if (strict) return null
        val s = prepared(summary)
        if (s.isNotBlank()) {
            for ((k, w) in strong) if (w.hit(s)) return k
            if (release.hit(s)) return null
        }
        return "news"
    }

    val categoryNames: Map<String, String> = mapOf(
        "interview" to "مقابلة", "award" to "جوائز وترشيحات", "career" to "اعتزال أو عودة", "signing" to "عقد جديد",
        "move" to "انتقال", "venture" to "مشروع خاص", "event" to "فعالية وظهور", "announce" to "إعلان", "news" to "خبر",
    )

    /** سطر عربي قصير بالخليجي يوضح نوع الخبر — بالقواعد، بلا ذكاء خارجي. */
    fun lineAr(category: String, names: List<String>): String {
        val who = names.take(2).joinToString(" و")
        val n = who.ifEmpty { "ممثلتك" }
        return when (category) {
            "interview" -> "مقابلة أو حوار مع $n"
            "award" -> "$n في الجوائز والترشيحات"
            "career" -> "خبر عن مسيرة $n: اعتزال أو رجعة"
            "signing" -> "$n وقّعت عقد أو شراكة جديدة"
            "move" -> "$n انتقلت أو تركت جهة كانت معها"
            "venture" -> "$n عندها مشروع خاص جديد"
            "event" -> "$n بتحضر فعالية أو ظهور"
            "announce" -> "إعلان جديد من $n أو عنها"
            else -> "خبر عن $n"
        }
    }

    fun followed(p: Performer): Boolean = p.fav || p.rating >= 3.5

    fun matchableNames(p: Performer): List<String> =
        (listOf(p.name) + p.aliases.split(',', '،', ';'))
            .map { padded(it).trim() }
            .filter { it.length >= 6 && it.contains(' ') }
            .distinct()

    /** رابط الخبر ⇒ ممثلاته من المكتبة. [followOnly] = المفضلة أو 3.5+ فقط. */
    fun match(items: List<NewsItem>, performers: List<Performer>, followOnly: Boolean = false): Map<String, List<Performer>> {
        val adults = performers.filter { !isMinorBirth(it.birth) }.map { it to matchableNames(it) }
        val owners = HashMap<String, MutableSet<String>>()
        for ((p, ns) in adults) for (n in ns) owners.getOrPut(n) { HashSet() }.add(p.id)
        val pool = if (followOnly) adults.filter { followed(it.first) } else adults
        val names = pool.map { (p, ns) -> p to ns.filter { owners[it]?.size == 1 } }.filter { it.second.isNotEmpty() }
        val out = HashMap<String, List<Performer>>()
        for (item in items) {
            val text = padded(item.title + " " + item.summary)
            val hits = ArrayList<Performer>()
            for ((p, ns) in names) {
                val n = ns.firstOrNull { text.contains(" $it ") } ?: continue
                // اسم أطول لممثلة ثانية يحتوي هذا الاسم وموجود في النص ⇒ الخبر عنها
                val shadowed = owners.any { (long, ids) ->
                    long.length > n.length && p.id !in ids && " $long ".contains(" $n ") && text.contains(" $long ")
                }
                if (!shadowed && hits.none { it.id == p.id }) hits += p
            }
            if (hits.isNotEmpty()) out[item.link] = hits
        }
        return out
    }

    // ---- Google News: بحث RSS عام باسم الممثلة (بالإنجليزي) ----

    fun hasKana(s: String): Boolean = KANA.containsMatchIn(s)

    fun googleNewsUrl(p: Performer): String? {
        if (isMinorBirth(p.birth)) return null
        val main = padded(p.name).trim()
        if (main !in matchableNames(p)) return null
        val q = URLEncoder.encode("\"${p.name.trim()}\" (porn OR adult OR AVN OR XBIZ OR OnlyFans)", "UTF-8")
        return "https://news.google.com/rss/search?q=$q&hl=en-US&gl=US&ceid=US:en"
    }

    /** « - اسم الموقع» في آخر العنوان يصير المصدر، والملخص (تكرار للعنوان) يُحذف. أي حروف يابانية ⇒ الخبر يُحذف. */
    fun cleanGoogleNews(items: List<NewsItem>): List<NewsItem> = items.mapNotNull { it ->
        if (KANA.containsMatchIn(it.title)) return@mapNotNull null
        val i = it.title.lastIndexOf(" - ")
        if (i > 0 && it.title.length - (i + 3) in 1..40) {
            it.copy(title = it.title.substring(0, i).trim(), source = it.title.substring(i + 3).trim(), summary = "")
        } else it.copy(summary = "", source = it.source.ifEmpty { "Google News" })
    }

    /** المتابَعات الأقدم فحصًا، كل وحدة كل [everyMs]، [max] في المرة. */
    fun googleTargets(
        performers: List<Performer>, checked: Map<String, Long>, now: Long = System.currentTimeMillis(),
        everyMs: Long = 12 * 3_600_000L, max: Int = 8,
    ): List<Performer> = performers
        .filter { p -> followed(p) && googleNewsUrl(p) != null && (checked[p.id]?.let { now - it >= everyMs } ?: true) }
        .sortedWith(compareBy<Performer> { checked[it.id] ?: 0L }.thenByDescending { it.rating })
        .take(max)

    // ---- القصص ----

    data class Story(
        val title: String,
        val summary: String,
        val date: Long,
        val category: String,
        val links: List<String>,
        val sources: List<String>,
        val performers: List<Performer>,
        val social: Boolean = false,
        val image: String = "",
    ) {
        val id: String get() = links.firstOrNull() ?: title
    }

    /** A feed's attachment that is a picture we can show. */
    fun isPicture(url: String?, type: String?): Boolean =
        url != null && url.startsWith("https://") && (type.orEmpty().startsWith("image") || type.isNullOrEmpty() && url.substringBefore('?').substringAfterLast('.').lowercase() in setOf("jpg", "jpeg", "png", "webp"))

    private val IMG = Regex("<img[^>]+src=[\"'](https://[^\"']+)", RegexOption.IGNORE_CASE)
    /** The first picture inside a feed's text; "" = none (Google News sends none). */
    fun firstPicture(html: String): String = IMG.find(html)?.groupValues?.get(1)?.replace("&amp;", "&").orEmpty()

    private val STOP = setOf(
        "the", "and", "for", "with", "from", "her", "his", "new", "into", "that", "this", "has", "have", "are", "was", "will",
        "its", "about", "after", "over", "out", "how", "why", "who", "what", "xbiz", "avn",
    )

    private fun tokens(t: String): Set<String> = padded(t).split(' ').filter { it.length > 2 && it !in STOP }.toSet()

    private fun key(t: String): String = padded(t).trim().take(60)

    fun sameStory(a: Story, b: Story): Boolean {
        if (a.links.any { it in b.links }) return true
        if (key(a.title) == key(b.title)) return true
        val ta = tokens(a.title)
        val tb = tokens(b.title)
        if (ta.isEmpty() || tb.isEmpty()) return false
        val j = ta.intersect(tb).size.toDouble() / ta.union(tb).size
        if (j >= 0.6) return true
        val near = a.date == 0L || b.date == 0L || kotlin.math.abs(a.date - b.date) <= 3 * DAY_MS
        val ids = a.performers.map { it.id }.toSet()
        return j >= 0.35 && near && a.category == b.category && b.performers.any { it.id in ids }
    }

    /** يدمج المكرر (الأحدث أولًا): الروابط والمصادر والممثلات تتجمع في قصة واحدة. */
    fun dedupe(list: List<Story>): List<Story> {
        val out = ArrayList<Story>()
        for (s in list.sortedByDescending { it.date }) {
            val i = out.indexOfFirst { sameStory(it, s) }
            if (i < 0) { out += s; continue }
            val m = out[i]
            out[i] = m.copy(
                links = (m.links + s.links).distinct(),
                sources = (m.sources + s.sources).distinct(),
                performers = (m.performers + s.performers).distinctBy { it.id },
                summary = if (s.summary.length > m.summary.length) s.summary else m.summary,
                category = if (m.category == "news") s.category else m.category,
            )
        }
        return out
    }

    /** مقالات ⇒ قصص مصنفة ومطابقة (المكتبة كلها) بلا تكرار؛ إعلانات الأعمال تُحذف. */
    fun stories(items: List<NewsItem>, performers: List<Performer>): List<Story> {
        val who = match(items, performers)
        val raw = items.distinctBy { it.link }.mapNotNull { it ->
            val cat = classify(it.title, it.summary) ?: return@mapNotNull null
            Story(it.title, it.summary, it.date, cat, listOf(it.link), listOf(it.source), who[it.link] ?: emptyList(), image = it.image)
        }
        return dedupe(raw)
    }

    private fun profileUrl(src: String, handle: String): String? = when {
        handle.isBlank() -> null
        src == "x" -> "https://x.com/$handle"
        src == "instagram" -> "https://www.instagram.com/$handle/"
        src == "bluesky" -> "https://bsky.app/profile/$handle"
        else -> null
    }

    private fun srcLabel(src: String): String = when (src) {
        "x" -> "X"; "instagram" -> "Instagram"; "bluesky" -> "Bluesky"; else -> src
    }

    /** منشورات حساباتها (المرسلة من الجوال مع المقاطع) بتصنيف صارم. RedGIFs (وسوم فقط) وStash لا. */
    fun socialStories(clips: List<Clip>, performers: List<Performer>, sinceMs: Long): List<Story> {
        val byId = performers.filter { !isMinorBirth(it.birth) }.associateBy { it.id }
        return clips.mapNotNull { c ->
            val url = profileUrl(c.src, c.handle) ?: return@mapNotNull null
            val p = c.who.firstNotNullOfOrNull { byId[it] } ?: return@mapNotNull null
            if (c.title.length < 12) return@mapNotNull null
            val date = runCatching { LocalDate.parse(c.date).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli() }.getOrDefault(0L)
            if (date in 1 until sinceMs) return@mapNotNull null
            val cat = classify(c.title, strict = true) ?: return@mapNotNull null
            Story(c.title, "", date, cat, listOf(url), listOf("${srcLabel(c.src)} @${c.handle}"), listOf(p), social = true, image = c.thumb)
        }.distinctBy { it.title }
    }
}
