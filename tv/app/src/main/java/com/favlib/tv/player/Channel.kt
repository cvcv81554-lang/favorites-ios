package com.favlib.tv.player

import android.os.SystemClock
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.StopCircle
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.Graph
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.Moments
import com.favlib.tv.data.SmartLists
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.sites.Extract
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.Match
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.sites.SiteNews
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SitePrep
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.sites.Taste
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.sites.SiteFeed
import com.favlib.tv.watch.DayRhythm
import com.favlib.tv.watch.Ignored
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File
import kotlin.random.Random

/** Something the channel can play. [id]: the page of a site video or the key of a watch item; [same]: the work it is, so its copies count as one. */
internal class ChannelVideo(val id: String, val same: String, val title: String, val who: List<String>, val score: Double, val words: Set<String> = emptySet(),
                            val hit: SiteHit? = null, val item: WatchItem? = null)

/** What the channel plays next. Pure (ChannelTest). */
internal object ChannelRules {
    /** A video the channel has played rests this long. */
    const val REST = 10 * 24 * 3600_000L

    /**
     * The best for his taste with a little chance in it, away from the performers of the last few videos and from what he just
     * turned down. [log]: when each was played by the channel. Only when everything rests: the one resting longest, not from today.
     */
    fun pick(pool: List<ChannelVideo>, log: Map<String, Long>, recent: List<ChannelVideo>, turned: List<ChannelVideo>, now: Long, chance: () -> Double): ChannelVideo? {
        val done = recent.mapTo(HashSet()) { it.same }
        val open = pool.filter { it.same !in done }
        val rested = open.filter { now - (log[it.same] ?: 0) > REST }
        if (rested.isEmpty()) return open.filter { now - (log[it.same] ?: 0) > 24 * 3600_000L }.minByOrNull { log[it.same] ?: 0 }
        val last = recent.takeLast(2).flatMapTo(HashSet()) { it.who }
        val before = recent.takeLast(6).flatMapTo(HashSet()) { it.who }
        return rested.maxByOrNull { v ->
            var s = v.score + chance() * 0.4
            if (v.who.any { it in last }) s -= 0.7 else if (v.who.any { it in before }) s -= 0.3
            for (t in turned) { if (v.who.any { it in t.who }) s -= 0.5; s -= 0.12 * v.words.count { it in t.words }.coerceAtMost(4) }
            s
        }
    }
}

/**
 * «قناتك»: videos of his taste one after the other without a question. Everything it plays has a source already: found copies of
 * library works, prepared site videos, what he saved, his cloud, links known to be ready. One at a time for the whole app.
 */
object Channel {
    const val MINE = "mine"
    const val LIST = "list"
    const val PERSON = "person"

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var kind = ""
    private var ref = ""
    /** "" = no channel is on. */
    var title by mutableStateOf(""); private set
    private var now: ChannelVideo? = null
    private var upNext: ChannelVideo? = null
    // replaced, never changed: read on another thread while a choice is made
    @Volatile private var recent: List<ChannelVideo> = emptyList()
    @Volatile private var turned: List<ChannelVideo> = emptyList()
    /** Site videos of his favourites looked up while the channel plays. */
    private val more = LinkedHashMap<String, Pair<SiteHit, List<String>>>()
    private val asked: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
    private var media: Triple<String, SiteMedia, Long>? = null
    private var job: Job? = null
    /** Its start was noted already. */
    private var begun = ""
    /** Videos in a row that didn't play. */
    private var failed = 0
    private var log: Map<String, Long> = emptyMap()
    private var saver: DebouncedSaver? = null

    fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "channel_log.json"), MapSerializer(String.serializer(), Long.serializer()))
        f.read()?.let { log = it }
        saver = DebouncedSaver(CoroutineScope(SupervisorJob() + Dispatchers.IO), 1_000, "channel_log.json") { f.write(log) }
    }

    /** Is this video ([id] = page or item key) the channel's? */
    fun playing(id: String): Boolean = title.isNotEmpty() && now?.id == id

    fun stop() { job?.cancel(); job = null; title = ""; kind = ""; ref = ""; now = null; upNext = null; recent = emptyList(); turned = emptyList(); synchronized(more) { more.clear() }; asked.clear(); media = null; failed = 0 }

    internal suspend fun start(kind: String, ref: String): ChannelVideo? {
        stop()
        this.kind = kind; this.ref = ref
        val lib = Graph.library.snapshot.value
        val name = when (kind) { PERSON -> Graph.library.performer(ref)?.name; LIST -> SmartLists.find(lib, ref)?.name; else -> "" } ?: return null
        val first = withContext(Dispatchers.Default) {
            // her own channel asks the sites once first: little may be prepared for her
            if (kind == PERSON) ask(ref)
            choose() ?: run { if (kind == MINE) { for (id in people().take(3)) ask(id) }; choose() }
        } ?: run { stop(); return null }
        title = if (name.isEmpty()) "قناتك" else "قناة $name"
        return take(first)
    }

    /** The next one, prepared or chosen now. null = nothing is left. */
    internal suspend fun next(): ChannelVideo? {
        if (title.isEmpty()) return null   // stopped meanwhile
        job?.cancel()
        val n = upNext ?: withContext(Dispatchers.Default) { choose() } ?: return null
        return take(n)
    }

    private fun take(v: ChannelVideo): ChannelVideo {
        upNext = null; now = v; begun = ""
        recent = (recent + v).takeLast(40)
        v.hit?.let { SitePlay.note(listOf(it)); SitePlay.setWho(it.page, v.who) }
        v.item?.let { WatchCache.put(it) }
        return v
    }

    /** «مو ذوقي الحين»: for this sitting; it says nothing about his ratings. */
    fun turnDown() { now?.let { turned = turned + it }; upNext = null }

    /** The video really plays: it rests from now on, and the next one is looked for. */
    fun started(id: String) {
        if (!playing(id)) return
        failed = 0
        if (begun == id) return
        begun = id
        val v = now ?: return
        val t = System.currentTimeMillis()
        log = (log + (v.same to t)).let { m -> if (m.size <= 800) m else m.entries.sortedByDescending { it.value }.take(800).associate { it.key to it.value } }
        saver?.schedule()
        job?.cancel()
        job = scope.launch {
            delay(15_000)
            if (kind == MINE) people().firstOrNull { it !in asked }?.let { ask(it) }
            val n = choose() ?: return@launch
            upNext = n
            val h = n.hit ?: return@launch
            if (!SitePrep.routeOk() || !Extract.supports(h.page)) return@launch
            val m = try { Extract.quick(h.page, 12_000).media } catch (e: CancellationException) { throw e } catch (e: Exception) { null } ?: return@launch
            media = Triple(h.page, m, SystemClock.elapsedRealtime())
        }
    }
    /** The link of the next video, read while the last one played. */
    internal fun link(page: String): SiteMedia? = media?.takeIf { it.first == page && SystemClock.elapsedRealtime() - it.third < 30 * 60_000L }?.second.also { if (it != null) media = null }

    /** One that doesn't play: true = go on to the next, false = three in a row, he should see why. */
    fun failed(): Boolean = ++failed < 3

    private fun choose(): ChannelVideo? = ChannelRules.pick(pool(), log, recent, turned, System.currentTimeMillis()) { Random.nextDouble() }

    /** Favourites and best rated in a chance order. */
    private fun people(): List<String> {
        val off = SiteMarks.state.value.ignored
        return Graph.library.snapshot.value.performers.filter { (it.fav || it.rating >= 4.0) && Ignored.performerKey(it.id) !in off }.shuffled().map { it.id }
    }

    /** A quick look at one performer's videos on the sites (kept answers first). */
    private suspend fun ask(id: String) {
        asked += id
        val p = Graph.library.performer(id) ?: return
        if (com.favlib.tv.data.DemoLaunch.active || !Moments.adult(listOf(id)) || !SitePrep.routeOk()) return
        val hits = try { withTimeoutOrNull(12_000) { SiteFeed.forPerformer(p.name, limit = 60, aliases = p.aliases, first = true) } } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
        synchronized(more) {
            for (h in hits.orEmpty()) if (h.sure && h.durSec >= HitRules.FULL_SEC && !HitRules.mix(h.title) && SourceChoice.quality(h).let { it == 0 || it >= 720 }) more[h.page] = h to listOf(id)
            while (more.size > 400) more.remove(more.keys.first())
        }
    }

    /** Everything that could play now, each with how well it fits him. */
    private fun pool(): List<ChannelVideo> {
        // CI's made-up library: some of its names are real people's, and its screenshots are public
        if (com.favlib.tv.data.DemoLaunch.active) return emptyList()
        val lib = Graph.library.snapshot.value
        val marks = SiteMarks.state.value
        val works = lib.works.associateBy { it.key }
        val list = if (kind == LIST) SmartLists.find(lib, ref) else null
        val keys = list?.takeIf { !it.people }?.ids?.toHashSet()
        val only = when { kind == PERSON -> setOf(ref); list?.people == true -> list.ids.toSet(); else -> null }
        val taste = Taste.of(lib, marks, com.favlib.tv.clips.ClipTaste.forWatch(lib))
        val mood = if (kind == MINE) DayRhythm.now() else null
        val out = LinkedHashMap<String, ChannelVideo>()

        fun wanted(who: List<String>, work: Work?): Boolean = who.isNotEmpty() && Moments.adult(who) && (only == null || who.any { it in only }) && (keys == null || work?.key in keys) &&
            (kind != MINE || (work == null || (!work.seen && !Ignored.work(work, marks.ignored))) && !Ignored.people(who, marks.ignored))
        fun add(v: ChannelVideo) { if (out[v.same].let { it == null || it.score < v.score }) out[v.same] = v }
        fun site(h: SiteHit, who: List<String>, work: Work?) {
            if (h.site.id !in Sites.enabled.value || h.page in marks.hidden || who.any { "$it|${h.page}" in marks.notHer } || Match.isExcluded(h.title) || !wanted(who, work)) return
            if (kind == MINE && h.page in marks.seen) return
            var s = taste.of(h, who, work?.tg.orEmpty()).first + rated(work)
            if (mood != null && mood.length != DayRhythm.Length.ANY && DayRhythm.fits(h.durSec / 60, mood.length)) s += 0.25
            add(ChannelVideo(h.page, work?.key ?: h.page, work?.t?.ifBlank { null } ?: HitRules.display(h.title), who, s, Taste.tokens(h.title, emptySet()), hit = h))
        }
        fun ready(i: WatchItem, w: Work?) {
            val who = w?.who ?: i.performerIds
            if (!wanted(who, w)) return
            var s = rated(w) + 0.2
            if (mood != null && w != null && mood.length != DayRhythm.Length.ANY && DayRhythm.fits(w.minutes, mood.length)) s += 0.25
            add(ChannelVideo(i.key, i.workKey ?: i.key, i.title, who, s, Taste.tokens(i.title, emptySet()), item = i))
        }
        val news = SiteNews.state.value
        for ((k, v) in news.found) { val w = works[k] ?: continue; v.hit()?.let { site(it.copy(work = k), w.who, w) } }
        for (n in news.items) n.hit.hit()?.let { h -> site(h, n.hit.who, h.work?.let { works[it] }) }
        for (k in marks.saved) k.hit()?.let { site(it, k.who, null) }
        synchronized(more) { more.values.toList() }.forEach { (h, who) -> val w = h.work?.let { works[it] }; site(h, w?.who ?: who, w) }
        for (k in Cloud.state.value.works.keys) { val w = works[k] ?: continue; ready(WatchItem("local:" + w.key, w.t, w.date, w.p, w.who, workKey = w.key, studio = w.s), w) }
        for (i in WatchFeed.items.value) if (WatchFeed.cachedStreamFlags(i.key)?.second == true) ready(i, i.workKey?.let { works[it] })
        return out.values.toList()
    }
    private fun rated(w: Work?): Double = if (w == null) 0.0 else (if (w.q) 0.3 else 0.0) + (if (w.fav) 0.2 else 0.0) + (if (w.r > 0) (w.r - 3) * 0.12 else 0.0)
}

/** The first rows of either panel while the channel is on. */
internal fun LazyListScope.channelSection(first: Modifier, next: () -> Unit, turnDown: () -> Unit, stop: () -> Unit) {
    if (Channel.title.isEmpty()) return
    item(key = "h-channel") { PanelHeader(Channel.title) }
    item(key = "ch-next") { PanelRow("التالي", false, next, first, icon = Icons.Filled.SkipNext) }
    item(key = "ch-no") { PanelRow("مو ذوقي الحين", false, turnDown, icon = Icons.Filled.ThumbDown, sub = "يبعد عن اللي مثله هالجلسة، وتقييماتك ما تتغير") }
    item(key = "ch-stop") { PanelRow("خلّه لحاله ووقّف القناة", false, stop, icon = Icons.Filled.StopCircle, sub = "الفيديو يكمل وما يشتغل بعده شي") }
}
