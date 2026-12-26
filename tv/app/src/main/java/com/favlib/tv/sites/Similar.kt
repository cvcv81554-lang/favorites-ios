package com.favlib.tv.sites

import com.favlib.tv.data.Graph
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.sites.SiteFeed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Where a candidate for «مثل هذا» came from. */
enum class SimilarFrom { HERS, CHANNEL, RELATED, SEARCH }

/** What «مثل هذا» starts from: a site video or a library work. */
data class SimilarSeed(val title: String, val page: String = "", val who: List<String> = emptyList(), val names: List<String> = emptyList(), val tags: List<String> = emptyList(),
                       val channel: String = "", val channelName: String = "", val studio: String = "", val durSec: Int = 0, /** Cover, for the same video elsewhere. */ val hit: SiteHit? = null)

data class SimilarHit(val hit: SiteHit, val who: List<String>, val why: String)

/** The order of «مثل هذا» and its reasons. Pure (SimilarTest); FavCore `SimilarRules` is the same. */
object SimilarRules {
    class Cand(val hit: SiteHit, val who: List<String>, val from: SimilarFrom)

    /** Free searches for a video like it: its main tags together, then the words that make its title its own. */
    fun queries(s: SimilarSeed): List<String> {
        val own = s.names.flatMap { Match.words(it) }.toSet()
        val tags = s.tags.take(2).map { SiteTags.query(it) }.filter { it.isNotEmpty() }.joinToString(" ")
        val words = Taste.tokens(HitRules.display(s.title), own).filter { it.length >= 4 }.take(3)
        return listOf(tags, if (words.size >= 2) words.joinToString(" ") else "", s.studio.trim()).filter { it.isNotBlank() }.distinct().take(3)
    }

    /**
     * Best first: the same performer, the same channel or studio, shared tags and title words, what the site itself suggests, his
     * taste, a whole video in a good picture. The video itself and its copies are never in it. One performer fills at most two of
     * any three places while there are others.
     */
    fun rank(s: SimilarSeed, cands: List<Cand>, taste: (SiteHit, List<String>) -> Double = { _, _ -> 0.0 }, max: Int = 60, pics: (String) -> Long? = PicHash::get): List<SimilarHit> {
        val own = s.names.flatMap { Match.words(it) }.toSet()
        val words = Taste.tokens(s.title, own)
        val studio = Match.words(s.studio).joinToString("")
        val from = HashMap<String, MutableSet<SimilarFrom>>()
        for (c in cands) from.getOrPut(c.hit.page) { HashSet() } += c.from
        val self = s.hit?.let { HitRules.Key(it, own) }
        val scored = cands.distinctBy { it.hit.page }.filter { c ->
            c.hit.page != s.page && !HitRules.mix(c.hit.title) && (c.hit.durSec == 0 || c.hit.durSec >= 300) &&
                (self == null || HitRules.Key(c.hit, own).let { !HitRules.sameVideo(self, it) && !HitRules.samePicture(self, it, pics) })
        }.map { c ->
            val h = c.hit
            val tags = SiteTags.of(h)
            val shared = s.tags.filter { it in tags }
            val same = c.who.filter { it in s.who }
            val where = from.getValue(h.page)
            val sameWords = Taste.tokens(h.title, own).count { it in words }
            val sameStudio = studio.length >= 4 && studio in Match.words(h.title).joinToString("")
            val q = SourceChoice.quality(h)
            var p = 0.0
            if (same.isNotEmpty()) p += 2.2 + 0.6 * (same.size - 1)
            if (SimilarFrom.CHANNEL in where || sameStudio) p += 1.6
            if (SimilarFrom.RELATED in where) p += 1.0
            if (s.tags.isNotEmpty()) p += 2.4 * shared.size / s.tags.size.coerceAtMost(4).coerceAtLeast(2)
            p += minOf(3, sameWords) * 0.45
            p += taste(h, c.who) * 1.2
            if (HitRules.full(h.durSec, 0)) p += 0.8
            p += if (q >= 1080) 0.5 else if (q >= 720) 0.35 else if (q in 1..719) -0.4 else 0.0
            val why = when {
                shared.isNotEmpty() && same.isNotEmpty() -> "نفس الممثلة · " + SiteTags.title(shared.first())
                same.isNotEmpty() -> "نفس الممثلة"
                SimilarFrom.CHANNEL in where -> if (s.channelName.isNotEmpty()) "من «${s.channelName}»" else "نفس القناة"
                sameStudio -> "من «${s.studio}»"
                shared.isNotEmpty() -> shared.take(2).joinToString(" · ") { SiteTags.title(it) }
                SimilarFrom.RELATED in where -> "الموقع يقترحه معه"
                else -> "قريب منه"
            }
            Triple(p, SimilarHit(h, c.who, why), same.isNotEmpty())
        }.sortedByDescending { it.first }
        val groups = HitRules.groups(scored.map { it.second.hit }, pics).map { it.first().page to it }
        val by = scored.associateBy { it.second.hit.page }
        val one = groups.map { (p, g) -> by.getValue(p).let { t -> Triple(t.first, t.second.copy(hit = t.second.hit.copy(others = g.drop(1).take(6))), t.third) } }
        return mix(one.filter { it.third }.map { it.second }, one.filterNot { it.third }.map { it.second }).take(max)
    }

    private fun mix(hers: List<SimilarHit>, rest: List<SimilarHit>): List<SimilarHit> {
        val out = ArrayList<SimilarHit>(hers.size + rest.size)
        var i = 0; var j = 0
        while (i < hers.size || j < rest.size) if (i < hers.size && (out.size % 3 != 2 || j >= rest.size)) out += hers[i++] else if (j < rest.size) out += rest[j++] else out += hers[i++]
        return out
    }
}

/** «مثل هذا»: videos like a site video or a library work, from her results, its channel, the site's own list and two searches. */
object Similar {
    /** [why]: said when the list is empty. */
    class Answer(val hits: List<SimilarHit>, val why: String = "", val done: Boolean = true)

    private val kept = object : LinkedHashMap<String, Pair<Long, Answer>>(8, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Pair<Long, Answer>>?) = size > 6
    }
    @Synchronized private fun cached(k: String) = kept[k]?.takeIf { System.currentTimeMillis() - it.first < 30 * 60_000L }?.second
    @Synchronized private fun keep(k: String, a: Answer) { kept[k] = System.currentTimeMillis() to a }

    private fun people(ids: List<String>) = Graph.library.snapshot.value.performers.filter { it.id in ids }

    fun seed(h: SiteHit, who: List<String> = SitePlay.who(h.page)): SimilarSeed {
        val f = SiteFacts.get(h.page)
        return SimilarSeed(h.title, h.page, who, people(who).map { it.name }, (SiteTags.of(h) + f?.tags.orEmpty()).distinct(), f?.chan.orEmpty(), f?.chanName.orEmpty(), "", h.durSec, h)
    }
    fun seed(w: Work): SimilarSeed = SimilarSeed(w.t, "", w.who, people(w.who).map { it.name }, SiteTags.of(w.t, w.tg), studio = w.s, durSec = w.minutes * 60)

    /** [onUpdate] gets the growing answer. The result is never empty without a reason. */
    suspend fun find(asked: SimilarSeed, onUpdate: (Answer) -> Unit = {}): Answer = withContext(Dispatchers.Default) {
        val key = asked.page.ifEmpty { "w:" + asked.title + asked.who }
        cached(key)?.let { return@withContext it }
        val lib = Graph.library.snapshot.value
        val gate = SiteGate(lib.performers)
        if (asked.who.any { !gate.adult(it) } || asked.hit?.let { gate.who(it) == null } == true) return@withContext Answer(emptyList(), "ما أدوّر لفيديو ممثلته مو مؤكد عمرها")
        val sites = SourceChoice.ordered().filter { it.id in Sites.enabled.value }
        if (sites.isEmpty()) return@withContext Answer(emptyList(), "المواقع كلها مقفّلة. شغّلها من «إدارة المواقع»")
        var s = asked
        val marks = SiteMarks.state.value
        val taste = Taste.of(lib, marks, com.favlib.tv.clips.ClipTaste.forWatch(lib))
        val cands = ArrayList<SimilarRules.Cand>()
        var answered = 0; var failed = 0
        fun answer(done: Boolean): Answer {
            val l = SimilarRules.rank(s, synchronized(cands) { cands.toList() }, { h, w -> taste.of(h, w).first })
            val why = when {
                l.isNotEmpty() -> ""
                answered == 0 && failed > 0 -> "المواقع ما ردت. جرّب بعد شوي أو شغّل الـVPN"
                else -> "ما لقيت شي يشبهه في مواقعك الحين"
            }
            return Answer(l, why, done)
        }
        fun add(hits: List<SiteHit>?, from: SimilarFrom) {
            synchronized(cands) {
                if (hits == null) { failed++; return }
                answered++
                for (h in hits) {
                    if (h.page in marks.hidden || h.site.id !in Sites.enabled.value) continue
                    val who = gate.who(h) ?: continue
                    if (who.any { "p:$it" in marks.ignored || "$it|${h.page}" in marks.notHer }) continue
                    cands += SimilarRules.Cand(h, if (from == SimilarFrom.HERS && who.isEmpty()) s.who.take(1) else who, from)
                }
            }
            if (!hits.isNullOrEmpty()) onUpdate(answer(false))
        }
        coroutineScope {
            for (p in people(s.who).take(2)) launch {
                add(try { SiteFeed.forPerformer(p.name, limit = 60, aliases = p.aliases, first = true) } catch (e: CancellationException) { throw e } catch (e: Exception) { null }, SimilarFrom.HERS)
            }
            if (!com.favlib.tv.data.DemoLaunch.active) launch {
                val h = s.hit
                if (h != null) {
                    val p = Sites.openPage(h)
                    val f = p?.fact
                    if (p == null || f == null) add(null, SimilarFrom.RELATED) else {
                        s = s.copy(tags = (s.tags + f.tags).distinct(), channel = f.chan, channelName = f.chanName)
                        add(Sites.parsePage(h.site, p.html, p.url).filter { it.page != h.page }, SimilarFrom.RELATED)
                        if (f.chan.isNotEmpty()) add(Sites.channelLimited(h.site, f.chan)?.first, SimilarFrom.CHANNEL)
                    }
                }
                val where = (sites.filter { it.id == h?.site?.id } + sites.filter { it.id in Sites.homeSet }).distinct().take(3)
                for (q in SimilarRules.queries(s)) for (d in where) launch(Dispatchers.IO) {
                    val (hits, state) = Sites.guarded(d, 15_000, skipFailed = true) { Sites.search(d, q) }
                    add(if (state == SiteState.OK || state == SiteState.EMPTY) hits.take(30) else null, SimilarFrom.SEARCH)
                }
            }
        }
        answer(true).also { a -> if (a.hits.isNotEmpty()) keep(key, a); SitePlay.note(a.hits.map { it.hit }); for (x in a.hits) SitePlay.setWho(x.hit.page, x.who) }
    }

    /** For the players' «what next»: the best one like [page] he has not seen; null = nothing like it. */
    suspend fun next(page: String): SiteHit? {
        val h = SitePlay.hit(page) ?: return null
        val m = SiteMarks.state.value
        val played = m.played.mapTo(HashSet()) { it.page }
        return find(seed(h)).hits.firstOrNull { x -> x.hit.page !in m.seen && x.hit.page !in played && HitRules.full(x.hit.durSec, 0) }?.hit
    }
}
