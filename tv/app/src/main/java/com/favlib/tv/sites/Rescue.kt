package com.favlib.tv.sites

import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchProgress
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File
import kotlin.math.abs

/** What is known about one kept page: last look, when it was first found gone, and since when it is given up (no other copy). */
@Serializable
data class RescueMark(val at: Long = 0, val dead: Long = 0, val lost: Long = 0)

/** When a kept video is looked at, when it counts as gone, and what may replace it. Pure (RescueTest); FavCore `RescueRules` is the same. */
object RescueRules {
    private const val DAY = 24 * 3600_000L
    const val PER_DAY = 6

    /** The page still opens, the site says the video is gone, or it couldn't be asked now. */
    enum class Look { ALIVE, GONE, UNKNOWN }

    fun due(m: RescueMark?, now: Long): Boolean = when {
        m == null -> true
        m.lost > 0 -> now - m.at > 14 * DAY          // given up: another copy may turn up one day
        m.dead > 0 -> now / DAY != m.at / DAY        // the second look, on another day
        else -> now - m.at > 12 * DAY
    }

    /** [pages] that are due, first the ones that were gone the last time, then those never looked at, then the oldest look. */
    fun next(pages: List<String>, marks: Map<String, RescueMark>, now: Long): String? {
        if (marks.values.count { it.at / DAY == now / DAY } >= PER_DAY) return null
        return pages.filter { due(marks[it], now) }.minWithOrNull(compareBy({ p -> marks[p]?.let { it.dead > 0 && it.lost == 0L } != true }, { p -> marks[p]?.at ?: 0L }))
    }

    /** After a look: the new mark, and whether another copy is to be looked for now (gone twice, on different days). */
    fun seen(m: RescueMark?, look: Look, now: Long): Pair<RescueMark, Boolean> {
        val o = m ?: RescueMark()
        return when (look) {
            Look.ALIVE -> RescueMark(now) to false
            Look.UNKNOWN -> o.copy(at = if (o.dead > 0) now else now - 11 * DAY) to false   // asked again tomorrow
            Look.GONE -> if (o.dead > 0 && o.dead / DAY != now / DAY) o.copy(at = now) to true else o.copy(at = now, dead = if (o.dead > 0) o.dead else now) to false
        }
    }

    private val GONE = Regex("""(?i)\b(?:video|content|page|movie|clip)\b[^.<]{0,60}\b(?:has been|was|is|been)\b[^.<]{0,30}\b(?:removed|deleted|disabled|no longer available|unavailable|not available|not found|inactive|taken down)\b|\b(?:video|page) not found\b|\bthis video (?:does not|doesn.t) exist\b|\berror 404\b|\b404 not found\b""")
    private val ELSEWHERE = Regex("""(?i)not available in your (?:country|region|location)|verify your age|log ?in to|sign ?in to|premium|members only|private video""")
    private val TITLE = Regex("""(?is)<title[^>]*>(.*?)</title>""")
    private val HIDDEN = Regex("(?is)<script\\b.*?</script>|<style\\b.*?</style>|<!--.*?-->|<[^>]+>")

    /**
     * A page that opened but whose video is gone ([html] has no media link): it says so, or the site sent us to its home page.
     * A wall (country, age, account) is not «gone».
     */
    fun removed(asked: String, final: String, html: String): Boolean {
        val rest = final.substringAfter("://", "").substringAfter('/', "").substringBefore('?').trim('/')
        val had = asked.substringAfter("://", "").substringAfter('/', "").substringBefore('?').trim('/')
        val title = TITLE.find(html)?.groupValues?.get(1).orEmpty()
        val text = HIDDEN.replace(html.take(400_000), " ").replace(Regex("\\s+"), " ").let { it.take(4_000) }
        if (ELSEWHERE.containsMatchIn(title) || ELSEWHERE.containsMatchIn(text.take(1_500))) return false
        if (had.isNotEmpty() && rest.isEmpty() && final.isNotEmpty() && Sites.baseDomain(Capture.host(asked)) == Sites.baseDomain(Capture.host(final))) return true
        return GONE.containsMatchIn(title) || GONE.containsMatchIn(text)
    }

    /** Surely the same video: as long, hers, and the same title or the same cover. The best picture first. */
    fun replacement(lost: SiteHit, hits: List<SiteHit>, hers: (SiteHit) -> Boolean, pics: (String) -> Long? = PicHash::get, dead: (String) -> Boolean = { false }): SiteHit? {
        if (lost.durSec < 60) return null
        val all = hits.flatMap { listOf(it.copy(others = emptyList())) + it.others }.distinctBy { it.page }
        val noise = HitRules.noise(all)
        val key = HitRules.Key(lost, noise)
        return all.filter { h ->
            h.page != lost.page && !dead(h.page) && h.durSec > 0 && abs(h.durSec - lost.durSec) <= maxOf(3, lost.durSec / 100) && !HitRules.mix(h.title) && hers(h) &&
                HitRules.Key(h, noise).let { k -> sameTitle(key, k) || HitRules.samePicture(key, k, pics) }
        }.maxWithOrNull(compareBy({ SourceChoice.quality(it) }, { it.score }))
    }

    /** Stricter than [HitRules.sameVideo]: at least two words of its own and three quarters of them. */
    internal fun sameTitle(a: HitRules.Key, b: HitRules.Key): Boolean {
        val least = minOf(a.words.size, b.words.size)
        val shared = a.words.count { it in b.words }
        return a.numbers == b.numbers && least >= 2 && shared * 4 >= least * 3
    }
}

/**
 * «الإنقاذ»: the site videos he kept or stopped in the middle of are opened now and then while nobody uses the TV ([SitePrep]).
 * One that is gone twice, on different days, is replaced by a sure copy of the same video from another page; without one it is
 * marked «انحذف من الموقع».
 */
object Rescue {
    @Serializable
    internal data class State(val marks: Map<String, RescueMark> = emptyMap(), /** new page → when it replaced a dead one */ val fresh: Map<String, Long> = emptyMap())

    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(State())
    internal val state: StateFlow<State> = _state
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_rescue.json")
        file = f
        if (f.isFile) runCatching { _state.value = json.decodeFromString(State.serializer(), f.readText()) }
    }

    /** «انحذف من الموقع» / «لقيت له نسخة ثانية» for a card, "" = nothing to say. */
    fun note(page: String, now: Long = System.currentTimeMillis()): String = when {
        (_state.value.marks[page]?.lost ?: 0) > 0 -> GONE
        (_state.value.fresh[page]?.let { now - it < 30 * 24 * 3600_000L } == true) -> FOUND
        else -> Upgrades.note(page, now)
    }
    fun lost(page: String): Boolean = (_state.value.marks[page]?.lost ?: 0) > 0
    const val GONE = "انحذف من الموقع"
    const val FOUND = "لقيت له نسخة ثانية"

    private fun waiting(): Map<String, SiteHit> {
        val out = LinkedHashMap<String, SiteHit>()
        for (k in SiteMarks.state.value.saved) k.hit()?.let { out[k.page] = it }
        for (p in runCatching { Graph.watch.history.value.values.toList() }.getOrDefault(emptyList())) {
            val page = SitePlay.pageOf(p.item.key) ?: continue
            // under 20 s = taken off «كمّل» (also the old entry of a video already replaced): not his to rescue
            if (p.done || p.pos < 20 || page in out) continue
            val def = Sites.byHost(Capture.host(page)) ?: continue
            out[page] = SiteHit(def, p.item.title, page, p.item.poster, p.len.toInt(), names = emptyList())
        }
        return out
    }

    /** Looks without an answer aren't counted by [RescueRules.next]: a dead network must not turn into hundreds of requests. */
    private const val TRIES = 15
    private var triedDay = 0L
    private var tries = 0

    /** One look. false = nothing is due. */
    internal suspend fun step(): Boolean {
        val now = System.currentTimeMillis()
        val today = now / (24 * 3600_000L)
        if (triedDay != today) { triedDay = today; tries = 0 }
        if (tries >= TRIES) return false
        val all = waiting()
        // replaced on the phone and synced: said here too
        val told = SiteMarks.state.value.saved.filter { it.was.isNotEmpty() && it.page !in _state.value.fresh && it.page !in SiteMarks.state.value.upgraded }
        if (told.isNotEmpty()) save(_state.value.let { s -> s.copy(fresh = s.fresh + told.associate { it.page to now }) })
        val page = RescueRules.next(all.filter { it.value.site.id in Sites.enabled.value && !Sites.recentlyFailed(it.value.site.id) }.keys.toList(), _state.value.marks, now) ?: return false
        val h = all.getValue(page)
        tries++
        val p = Sites.openPage(h)
        val look = if (p?.gone == true) RescueRules.Look.GONE else if (p?.fact != null) RescueRules.Look.ALIVE else RescueRules.Look.UNKNOWN
        val (m, search) = RescueRules.seen(_state.value.marks[page], look, now)
        mark(page, m, all.keys)
        if (search) search(h)
        return true
    }

    /** Looks for another copy now («دوّر له نسخة»). null = none that is surely the same video. */
    suspend fun search(h: SiteHit): SiteHit? {
        val lib = Graph.library.snapshot.value
        val people = people(h) ?: return give(h, null)
        val hers = people.map { AliasGuard.of(it, lib.performers) }
        val hits = withTimeoutOrNull(70_000) { Sites.searchAll(SiteQuery(HitRules.display(h.title), people.take(2).map { it.name }, durSec = h.durSec)) } ?: return null
        // no site answered: the network is down, that says nothing about the video
        if (hits.isEmpty() && Sites.health.value.values.none { !it.failed && System.currentTimeMillis() - it.at < 120_000 }) return null
        val open = hits.filter { x -> abs(x.durSec - h.durSec) <= maxOf(3, h.durSec / 100) }
        PicHash.fill((listOf(h.thumb) + open.flatMap { o -> listOf(o.thumb) + o.others.map { it.thumb } }).filter { it.startsWith("https://") }.distinct().take(40))
        val marks = _state.value.marks
        val hidden = SiteMarks.state.value.hidden
        val gate = withContext(Dispatchers.Default) { SiteGate(lib.performers) }
        var best = RescueRules.replacement(h, hits, { x -> hers.any { it.firm(x.title, x.names) } && gate.who(x) != null }, dead = { it in hidden || (marks[it]?.dead ?: 0) > 0 })
        // the copy must open today
        if (best != null) { val f = Sites.openPage(best); if (f == null || f.gone || f.fact == null) best = null }
        return give(h, best)
    }

    /** His performers in it. null = not known, or one is not a confirmed adult: nothing is looked for then. */
    internal suspend fun people(h: SiteHit): List<com.favlib.tv.data.Performer>? {
        val lib = Graph.library.snapshot.value
        val ids = SiteMarks.state.value.saved.firstOrNull { it.page == h.page }?.who.orEmpty().ifEmpty { SitePlay.who(h.page) }.ifEmpty { SiteMarks.data.works[h.page]?.who.orEmpty() }
            .ifEmpty { withContext(Dispatchers.Default) { SiteGate(lib.performers).who(h) }.orEmpty() }
        val people = ids.mapNotNull { id -> lib.performers.firstOrNull { it.id == id } }
        return people.takeIf { it.isNotEmpty() && it.size == ids.size && it.none { p -> isMinorBirth(p.birth) } }
    }

    private suspend fun give(h: SiteHit, best: SiteHit?): SiteHit? {
        val now = System.currentTimeMillis()
        if (best == null) { mark(h.page, (_state.value.marks[h.page] ?: RescueMark()).copy(at = now, lost = now, dead = _state.value.marks[h.page]?.dead?.takeIf { it > 0 } ?: now)); return null }
        SiteMarks.replace(h.page, best)
        moveProgress(h.page, best)
        save(_state.value.let { it.copy(marks = it.marks - h.page + (best.page to RescueMark(now)), fresh = (it.fresh + (best.page to now)).entries.sortedByDescending { e -> e.value }.take(600).associate { e -> e.key to e.value }) })
        return best
    }

    /** «كمّل»: the new copy goes on from the same second, in the same place. */
    internal fun moveProgress(old: String, new: SiteHit) {
        Sites.position(old).takeIf { it > 0 && Sites.position(new.page) <= 0 }?.let { Sites.savePosition(new.page, it) }
        runCatching {
            val p = Graph.watch.history.value[SitePlay.historyKey(old)] ?: return
            // «رجّع القديمة»: the entry it goes back to was turned off later than this one was written
            val had = Graph.watch.history.value[SitePlay.historyKey(new.page)]?.takeIf { !it.done && it.pos < 20 }?.updated ?: 0.0
            Graph.watch.moveProgress(SitePlay.historyKey(old), p.copy(updated = maxOf(p.updated, had + 1), item = p.item.copy(key = SitePlay.historyKey(new.page), poster = new.thumb.ifBlank { p.item.poster }, studio = new.site.name),
                len = if (new.durSec > 0) new.durSec.toDouble() else p.len))
        }
    }

    private suspend fun mark(page: String, m: RescueMark, keep: Set<String>? = null) =
        save(_state.value.let { it.copy(marks = (if (keep == null) it.marks else it.marks.filterKeys { k -> k in keep }) + (page to m)) })

    private suspend fun save(s: State) = withContext(Dispatchers.IO) {
        _state.value = s
        val f = file ?: return@withContext
        try {
            val tmp = File(f.path + ".tmp")
            tmp.writeText(json.encodeToString(State.serializer(), s))
            if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { }
    }
}
