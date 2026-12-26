package com.favlib.tv.ui.sites

import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.bringIntoViewOnFocus
import com.favlib.tv.ui.components.CardRow
import com.favlib.tv.ui.components.SectionHeader
import android.util.Log
import com.favlib.tv.data.Performer
import com.favlib.tv.sites.SiteDef
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SourceChoice
import com.favlib.tv.sites.SiteState
import com.favlib.tv.watch.PerformerMatcher
import com.favlib.tv.watch.normTitle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.util.concurrent.ConcurrentHashMap
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Language
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.sites.Match
import com.favlib.tv.sites.SiteFacts
import com.favlib.tv.sites.AliasGuard
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit

/**
 * Per-performer site results (watch rows, «ممثلاتي», the «من المواقع» tab).
 *
 * Work is split in small slices — one name (her name or an alias) × one site × one step ([Sites.steps]: her performer
 * page, then result pages) — so results stream in as each site answers, every slice is cached (memory + a small disk
 * file per performer, [TTL]) and the same request is never sent twice at once. Only her works are kept: the site's
 * performer list or the title must have her name / alias as whole words ([herMatcher]).
 * All requests go through the app-wide slots in [Sites.guarded]; no extra threads.
 */
object SiteFeed {
    private const val TAG = "FavSiteFeed"
    internal const val TTL = 6 * 3_600_000L
    /** A result page this full probably has a next one. */
    private const val FULL_PAGE = 20
    private const val FAST_MS = 12_000L
    private const val DEEP_MS = 20_000L
    /** Results of a second name change slowly: asked once a day (her main name every [TTL]). */
    private const val TTL_ALIAS = 24 * 3_600_000L
    /** How long an answer is kept to be shown while a new one is fetched. */
    private const val KEEP = 5 * 24 * 3_600_000L
    /** Video pages read per pass to prove, date or grade a result (kept in [SiteFacts], so each pass gets further). */
    private const val CHECKS_WIDE = 60
    private const val CHECKS_HOME = 10

    @Serializable
    internal data class CHit(val s: String, val t: String, val p: String, val th: String = "", val d: Int = 0,
                             val n: List<String> = emptyList(), val sc: Double = 0.0, val q: Int = 0,
                             /** 1 = only maybe hers ([HitRules.Claim.CHECK]) */ val ck: Int = 0,
                             /** [SiteHit.clip], [SiteHit.stills] */ val pv: String = "", val st: List<String> = emptyList(),
                             /** uploader tags ([SiteHit.weak]): the age rule reads them too */ val w: List<String> = emptyList(),
                             /** [SiteHit.tags] */ val g: List<String> = emptyList())

    /** One slice: when it was fetched, how many results the site gave (before filtering), and the ones that are hers. */
    @Serializable
    internal data class Slice(val at: Long, val raw: Int, val hits: List<CHit>)

    /** Everything cached for one performer (her name + aliases), saved as one small file. */
    private class Perf(val key: String) {
        val slices = object : LinkedHashMap<String, Slice>(32, 0.75f, true) {
            // names × sites × steps, all of her names: most slices are empty
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Slice>?) = size > 4_000
        }
        @Volatile var dirty = false
        @Synchronized fun get(k: String, now: Long, ttl: Long = TTL): Slice? = slices[k]?.takeIf { now - it.at < ttl }
        @Synchronized fun put(k: String, v: Slice) { slices[k] = v; dirty = true }
        @Synchronized fun snapshot(): Map<String, Slice> = HashMap(slices)
    }

    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    private val mapSer = MapSerializer(String.serializer(), Slice.serializer())
    private val mem = object : LinkedHashMap<String, Perf>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Perf>?) = size > 3
    }
    private val gate = Mutex()
    private val inflight = ConcurrentHashMap<String, CompletableDeferred<Slice?>>()
    /** One performer at a time on the app-wide site request slots. */
    private val running = Semaphore(1)

    /** Memory guard (diag/DiagMonitor): drops the in-memory slices; the disk cache stays, so nothing is fetched again. */
    fun clearMemory() {
        if (gate.tryLock()) try { mem.clear() } finally { gate.unlock() }
    }

    /**
     * Her works on the sites. [wide]: every enabled site (the «من المواقع» tab), else the light home set.
     * [deep]: after the first pages, the next result pages too (only for [wide]). [onUpdate] gets the growing list
     * every time a site answers. [first]: a quick look with her two main names (the «من المواقع» tab opens with it and
     * goes on to all of them; the daily row needs no more) (called from background threads; see [stream]).
     */
    suspend fun forPerformer(
        name: String,
        wide: Boolean = false,
        limit: Int = 20,
        aliases: String = "",
        deep: Boolean = false,
        first: Boolean = false,
        onUpdate: ((List<SiteHit>) -> Unit)? = null,
    ): List<SiteHit> {
        if (DemoSites.waves) kotlinx.coroutines.delay(1_500)   // what putting a big library's kept results together takes on a real TV
        if (DemoSites.on && !DemoSites.waves) return DemoSites.hits(name).let { l -> if (wide) l else l.filter { it.sure } }.also { onUpdate?.invoke(it) }
        val library = com.favlib.tv.data.Graph.library.snapshot.value.performers
        // the age rule first: a name in the library more than once is searched only when every one of them is a confirmed adult
        if (safeSiteNames(name, "", library).isEmpty()) return emptyList()
        val owner = library.first { PerformerMatcher.tokens(it.name) == PerformerMatcher.tokens(name) }
        // every name of hers is searched, the main one first; names other women share need the video's page to agree
        val her = AliasGuard.of(owner.copy(name = name, aliases = aliases), library, com.favlib.tv.sites.SiteMarks.state.value.wrong[owner.id].orEmpty())
        val names = if (first) her.firm.take(2) else her.all
        val works = HitRules.Works(com.favlib.tv.data.Graph.library.snapshot.value.works.filter { owner.id in it.who }, her.all)
        val today = java.time.LocalDate.now()
        val blocked = library.filter { com.favlib.tv.watch.isMinorBirth(it.birth, today) }
        val blockedMatcher = if (blocked.isEmpty()) null else PerformerMatcher(blocked)
        // one cache per performer whichever list asked (slices are per name, so the home rows reuse the tab's)
        val key = "v5|" + her.firm.joinToString("|") { normTitle(it) } + "||" + her.loose.joinToString("|") { normTitle(it) }
        val selected = Sites.enabled.value
        val pool = SourceChoice.ordered().filter { it.id in selected && (wide || selected.size <= 7 || it.id in Sites.homeSet || Sites.isOptional(it.id)) }
            .let { if (wide) it else it.take(12) }   // a row asks the first dozen sites; the sites tab asks them all
        if (pool.isEmpty()) return emptyList()
        val perf = perf(key)
        val acc = LinkedHashMap<String, SiteHit>()
        val origins = HashMap<String, String>()
        var lastEmit = 0L
        var quiet = true   // what is already kept is shown at once, never piece by piece (the list on screen would shrink first)
        val marks = com.favlib.tv.sites.SiteMarks.state.value
        val wrong = marks.wrong[owner.id].orEmpty()
        val good = if (wrong.isEmpty()) emptyList() else (marks.saved.filter { owner.id in it.who }.map { it.title } + marks.played.filter { owner.id in it.who && it.watched > 300 }.map { it.title })
        val own = her.all.flatMap { Match.words(it) }.toSet()
        // like the ones he said are not her: only under «غير مؤكدة», unless the video's own page names her
        fun doubted(h: SiteHit) = wrong.isNotEmpty() && h.sure && h.work == null && h.names.none { her.firm("", listOf(it)) } && com.favlib.tv.sites.Taste.rejected(h.title, wrong, good, own)
        fun mine(h: SiteHit): SiteHit? = if (h.page in marks.hidden || owner.id + "|" + h.page in marks.notHer) null else known(h, her, works)
            ?.takeIf { x -> blockedMatcher == null || blockedMatcher.matchSite(x.title, x.names + x.weak).isEmpty() }?.let { if (doubted(it)) it.copy(sure = false) else it }
        fun assemble(): List<SiteHit> = synchronized(acc) {
            // Alternate the matching queries too: a large first page should not hide later aliases.
            rotateQueries(if (wide) acc.values else acc.values.filter { it.sure }) { origins[it.page] }
        }.let { order(SourceChoice.group(it), wide, limit) }.also { SitePlay.note(it) }
        fun add(sl: Slice?, query: String) {
            if (sl == null || sl.hits.isEmpty()) return
            var fresh = 0
            synchronized(acc) {
                for (c in sl.hits) {
                    if (acc[c.p]?.sure == true || c.s !in Sites.enabled.value) continue
                    val h = mine(toHit(c) ?: continue) ?: continue
                    if (c.p in acc && !h.sure) continue
                    acc[c.p] = h
                    origins[c.p] = query
                    fresh++
                }
            }
            if (fresh > 0 && onUpdate != null && !quiet) {
                val emit = synchronized(acc) {
                    val now = System.nanoTime()
                    (lastEmit == 0L || now - lastEmit >= 1_500_000_000L).also { if (it) lastEmit = now }
                }
                if (emit) onUpdate(assemble())
            }
        }
        val now = System.currentTimeMillis()
        // everything found in the last days is on screen at once, whatever its age; the sites are asked again behind it
        withContext(Dispatchers.Default) { for ((k, sl) in perf.snapshot()) if (now - sl.at < KEEP) add(sl, k.substringAfterLast('|')) }
        if (onUpdate != null && synchronized(acc) { acc.isNotEmpty() }) onUpdate(assemble())
        /** A site with a page for her files all her videos there, whatever name the title uses: names others share add nothing. */
        fun skip(def: SiteDef, n: String) = def.performer.isNotEmpty() && n in her.loose && (perf.get(sliceKey(def, 0, her.all.first()), now, TTL_ALIAS)?.raw ?: 0) >= 8
        // everything already cached (Back, another row of the same performer): no waiting for a turn behind the
        // searches that are running (the «من المواقع» tab can keep both turns busy for minutes)
        val allCached = withContext(Dispatchers.Default) {
            var ok = true
            for (n in names) for (def in pool) if (!skip(def, n) && !cachedPass(perf, def, n, deep && wide, now, ttl(her.all.first(), n)) { add(it, n) }) ok = false
            ok
        }
        quiet = false
        /** Reads the pages of results that are not proven, or lack their length / quality; the first ones shown first. */
        suspend fun verify() {
            val todo = synchronized(acc) { acc.values.filter { h -> SiteFacts.get(h.page) == null && (!h.sure || h.q == 0 || h.durSec == 0) } }
                .sortedWith(compareBy<SiteHit> { it.sure }.thenByDescending { it.durSec >= HitRules.FULL_SEC }).take(if (deep) CHECKS_WIDE * 2 else if (wide) CHECKS_WIDE else CHECKS_HOME)
            val next = java.util.concurrent.atomic.AtomicInteger()
            coroutineScope {
                repeat(2) {
                    launch(Dispatchers.IO) {
                        while (true) {
                            val h = todo.getOrNull(next.getAndIncrement()) ?: break
                            if (h.site.id !in Sites.enabled.value || Sites.recentlyFailed(h.site.id)) continue
                            Sites.readPage(h) ?: continue
                            synchronized(acc) { mine(h).let { if (it == null) acc.remove(h.page) else acc[h.page] = it } }
                            if (onUpdate != null && synchronized(acc) { val t = System.nanoTime(); (t - lastEmit >= 2_500_000_000L).also { if (it) lastEmit = t } }) onUpdate(assemble())
                        }
                    }
                }
            }
            SiteFacts.save()
            // results the titles leave open: their covers are compared (each read once)
            if (wide && com.favlib.tv.diag.Perf.prepare) {
                val open = synchronized(acc) { acc.values.toList() }.let { HitRules.doubtful(it) }
                if (com.favlib.tv.sites.PicHash.fill(open) && onUpdate != null) onUpdate(assemble())
            }
        }
        if (allCached) {
            if (onUpdate != null) onUpdate(assemble())
            running.withPermit { verify() }
            com.favlib.tv.sites.SiteNews.found(synchronized(acc) { acc.values.toList() }, owner.id)
            return assemble()
        }
        if (onUpdate != null && synchronized(acc) { acc.isNotEmpty() }) onUpdate(assemble())
        try {
            running.withPermit {
                // Bounded workers, not one IO task for every (alias, site) combination. Her main name on every site and its
                // proofs come before the other names, so the first screen is right early.
                for (part in listOf(names.take(1), names.drop(1))) if (part.isNotEmpty()) { coroutineScope {
                    val next = java.util.concurrent.atomic.AtomicInteger()
                    repeat(3) {
                        launch(Dispatchers.IO) {
                            while (true) {
                                val i = next.getAndIncrement()
                                val n = part.getOrNull(i / pool.size) ?: break
                                val def = pool[i % pool.size]
                                if (def.id !in Sites.enabled.value || skip(def, n)) continue
                                try { pass(perf, def, n, her, deep && wide, now) { add(it, n) } }
                                catch (e: CancellationException) { throw e }
                                catch (e: Exception) { Log.w(TAG, "slice failed site=${def.id} cause=${e.javaClass.simpleName}") }
                            }
                        }
                    }
                }
                verify() }
            }
        } finally {
            save(perf)   // what arrived is kept even when the screen was left
        }
        com.favlib.tv.sites.SiteNews.found(synchronized(acc) { acc.values.toList() }, owner.id)
        return assemble()
    }

    /**
     * [pass] from the cache only: adds what is there and says whether nothing more would be asked. A site that failed
     * recently counts as done ([Sites.guarded] would skip it anyway).
     */
    private fun cachedPass(perf: Perf, def: SiteDef, n: String, deep: Boolean, now: Long, ttl: Long, add: (Slice?) -> Unit): Boolean {
        val skip = Sites.recentlyFailed(def.id)
        val steps = Sites.steps(def)
        val first = perf.get(sliceKey(def, steps[0], n), now, ttl) ?: return skip
        add(first)
        if (steps[0] == 0 && steps.size > 1 && first.raw < 8) add(perf.get(sliceKey(def, 1, n), now, ttl) ?: return skip)
        if (!deep) return true
        var prev: Slice? = null
        for (st in steps) {
            if (st >= 2 && (prev == null || prev.raw < FULL_PAGE)) break
            val sl = perf.get(sliceKey(def, st, n), now, ttl) ?: return skip
            add(sl)
            if (st >= 1) prev = sl
        }
        return true
    }

    /** One name on one site: the first pass, then (deep) the following result pages while they come back full. */
    private suspend fun pass(perf: Perf, def: SiteDef, n: String, her: HitRules.Her, deep: Boolean, now: Long, add: (Slice?) -> Unit) {
        val steps = Sites.steps(def)
        // first pass: her page, and the first result page when her page gave little
        val first = slice(perf, def, steps[0], n, her, FAST_MS, now)
        add(first)
        if (steps[0] == 0 && steps.size > 1 && (first?.raw ?: 0) < 8) add(slice(perf, def, 1, n, her, FAST_MS, now))
        if (!deep) return
        // «كل الأعمال»: the following pages while the site keeps returning full pages
        var prev: Slice? = null
        for (st in steps) {
            if (st >= 2 && (prev == null || prev.raw < FULL_PAGE)) break
            val sl = slice(perf, def, st, n, her, DEEP_MS, now)
            add(sl)
            if (st >= 1) prev = sl
        }
    }

    /** [forPerformer] as a flow: the growing list (conflated — a slow collector only gets the newest), then the final one. */
    fun stream(name: String, wide: Boolean = false, limit: Int = 20, aliases: String = "", deep: Boolean = false, first: Boolean = false): Flow<List<SiteHit>> =
        channelFlow {
            val last = forPerformer(name, wide, limit, aliases, deep, first) { trySend(it) }
            send(last)
        }.flowOn(Dispatchers.Default).conflate()

    /** Full videos first; in the wide list sites take turns so one site doesn't fill the screen. */
    internal fun order(hits: List<SiteHit>, wide: Boolean, limit: Int): List<SiteHit> =
        hits.sortedByDescending { grade(it) }.let { l -> if (wide) l.groupBy { grade(it) }.values.flatMap { interleave(it) } else l }.take(limit)

    /** Proven and whole first, then by picture: 1080 and up, 720 or not known, less. */
    internal fun grade(h: SiteHit): Int {
        val q = SourceChoice.quality(h)
        return (if (h.sure) 100 else 0) + (if (h.durSec >= HitRules.FULL_SEC && !HitRules.mix(h.title)) 40 else if (h.durSec >= 300) 20 else 0) + (if (q >= 1080) 9 else if (q >= 720) 6 else if (q == 0) (if ((SourceChoice.stats.value[h.site.id]?.height ?: 0) in 1..719) 3 else 5) else 0)
    }

    /** Her own matcher: her name and usable aliases (one-word aliases only when forced with «=»). */
    internal fun herMatcher(name: String, aliases: String) =
        PerformerMatcher(listOf(Performer(id = HER, name = name, aliases = aliases)), strictAliases = true)

    internal const val HER = "her"

    /** True when [h] is really hers: her name / alias as whole words in the site's performer list or the title. */
    internal fun isHers(her: PerformerMatcher, h: SiteHit): Boolean = HER in her.matchSite(h.title, h.names)

    private fun sliceKey(def: SiteDef, step: Int, name: String) = def.id + "|" + step + "|" + normTitle(name)

    private suspend fun slice(perf: Perf, def: SiteDef, step: Int, name: String, her: HitRules.Her, timeout: Long, now: Long): Slice? {
        val k = sliceKey(def, step, name)
        perf.get(k, now, ttl(her.all.first(), name))?.let { return it }
        val fk = perf.key + "#" + k
        val mine = CompletableDeferred<Slice?>()
        inflight.putIfAbsent(fk, mine)?.let { return it.await() }   // the same request is already on its way
        try {
            val (raw, state) = Sites.guarded(def, timeout, skipFailed = true) { Sites.performerStep(def, name, step) }
            val q = SiteQuery(title = "", performers = listOf(name))
            val sl = if (state == SiteState.OK || state == SiteState.EMPTY)
                Slice(System.currentTimeMillis(), raw.size, raw.mapNotNull { h ->
                    when (HitRules.claim(her, h)) {
                        HitRules.Claim.YES -> chit(h, Match.score(q, h), 0)
                        HitRules.Claim.CHECK -> chit(h, Match.score(q, h), 1)
                        HitRules.Claim.NO -> null
                    }
                }.let { l -> if (name in her.loose) l.filter { it.ck == 0 } + l.filter { it.ck == 1 }.take(12) else l }.take(200))
            else null   // failures and skipped sites are not cached
            if (sl != null) perf.put(k, if (raw.isEmpty() && name == her.all.first()) sl.copy(at = sl.at - TTL + 180_000L) else sl)
            mine.complete(sl)
            return sl
        } catch (e: Throwable) {
            mine.complete(null)
            throw e
        } finally {
            inflight.remove(fk, mine)
        }
    }

    private fun ttl(main: String, name: String) = if (name == main) TTL else TTL_ALIAS

    private fun chit(h: SiteHit, score: Double, check: Int) = CHit(h.site.id, h.title, h.page, h.thumb, h.durSec, h.names, score, h.q, check, h.clip, h.stills, h.weak, h.tags)

    /** [h] with what its page said (when it was read) and the library work it is; null = not hers after all, or gone. */
    private fun known(h: SiteHit, her: HitRules.Her, works: HitRules.Works): SiteHit? {
        // a cached «yes» is asked again: the rules and her names may have changed since
        val claim = if (h.sure) HitRules.claim(her, h) else HitRules.Claim.CHECK
        if (claim == HitRules.Claim.NO) return null
        var x = if (claim == HitRules.Claim.YES) h else h.copy(sure = false)
        SiteFacts.get(h.page)?.let { f ->
            if (f.d < 0) return null
            x = x.copy(q = maxOf(x.q, f.h), durSec = if (f.d > 0) f.d else x.durSec, names = (x.names + f.cast).distinct(), tags = if (f.tags.isEmpty()) x.tags else (x.tags + f.tags).distinct())
            if (!x.sure) when (HitRules.settle(her, x, f)) {
                HitRules.Claim.YES -> x = x.copy(sure = true)
                HitRules.Claim.NO -> return null
                HitRules.Claim.CHECK -> Unit
            }
        }
        // a title that is one of her works, whole, is proof too
        val w = works.find(x)
        return if (w == null) x else x.copy(work = w.key, sure = true)
    }

    private fun toHit(c: CHit): SiteHit? {
        // the disk cache outlives rule updates: the house rule is checked again on the way out
        if (Match.isExcluded(c.t) || HitRules.offTopic(c.t)) return null
        val def = Sites.all.firstOrNull { it.id == c.s } ?: return null
        return SiteHit(def, Sites.unescape(c.t), c.p, c.th, c.d, c.n, c.sc, q = c.q, sure = c.ck == 0, weak = c.w, clip = c.pv, stills = c.st, tags = c.g)
    }

    // ── memory + disk ──────────────────────────────────────────────────────────────────────────────

    private suspend fun perf(key: String): Perf {
        gate.withLock { mem[key]?.let { return it } }
        val loaded = withContext(Dispatchers.IO) { load(key) }
        return gate.withLock { mem.getOrPut(key) { loaded } }
    }

    private fun file(key: String): java.io.File? = Sites.cacheDir?.let { java.io.File(it, sha1(key) + ".json") }

    private fun load(key: String): Perf {
        val p = Perf(key)
        val f = file(key) ?: return p
        if (!f.isFile) return p
        try {
            val now = System.currentTimeMillis()
            val m = json.decodeFromString(mapSer, f.readText())
            synchronized(p) { for ((k, v) in m) if (now - v.at < KEEP) p.slices[k] = v }
        } catch (e: Exception) {
            Log.w(TAG, "cache read failed: ${e.javaClass.simpleName}")
            f.delete()
        }
        return p
    }

    private suspend fun save(p: Perf) {
        if (!p.dirty) return
        p.dirty = false
        withContext(Dispatchers.IO + NonCancellable) {
            try {
                val dir = Sites.cacheDir ?: return@withContext
                dir.mkdirs()
                val f = file(p.key) ?: return@withContext
                val now = System.currentTimeMillis()
                val tmp = java.io.File(dir, f.name + ".tmp")
                tmp.writeText(json.encodeToString(mapSer, p.snapshot().filterValues { now - it.at < KEEP }))
                if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
                // keep the folder small: the 60 newest performers
                dir.listFiles()?.filter { it.name.endsWith(".json") }?.sortedByDescending { it.lastModified() }?.drop(60)?.forEach { it.delete() }
            } catch (e: Exception) {
                Log.w(TAG, "cache write failed: ${e.javaClass.simpleName}")
            }
        }
    }

    private fun sha1(s: String): String =
        java.security.MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }.take(24)
}

/** The name plus her usable aliases (no one-word nicknames unless forced with «=»), deduplicated in library order. */
internal fun siteNames(name: String, aliases: String): List<String> {
    val out = LinkedHashMap<String, String>()
    fun add(v: String) { val t = v.trim(); if (t.isNotEmpty()) out.putIfAbsent(com.favlib.tv.watch.normTitle(t), t) }
    add(name)
    for (raw in aliases.split(Regex("[,،;/|\\n]"))) {
        val a = raw.trim(); val forced = a.startsWith("="); val v = if (forced) a.drop(1).trim() else a
        val toks = com.favlib.tv.watch.PerformerMatcher.tokens(v)
        // one-word aliases only when forced: a lone nickname finds mostly other women
        if (toks.isNotEmpty() && (forced || (toks.size >= 2 && com.favlib.tv.watch.PerformerMatcher.acceptable(toks, primary = false)))) add(v)
    }
    return out.values.toList()
}

/** Do not send an ambiguous alias to a source, even if it was explicitly added to a profile. */
internal fun safeSiteNames(name: String, aliases: String, library: List<Performer>): List<String> {
    val primary = PerformerMatcher.tokens(name)
    // the same name twice in the library (a duplicate entry): searched only when every one of them is a confirmed adult
    val same = library.filter { PerformerMatcher.tokens(it.name) == primary }
    val today = java.time.LocalDate.now()
    if (same.isEmpty() || same.any { com.favlib.tv.watch.isMinorBirth(it.birth, today) }) return emptyList()
    val owner = same.first()
    val candidates = siteNames(name, aliases)
    if (candidates.size < 2) return candidates
    val other = HashSet<List<String>>()
    for (p in library) if (p.id != owner.id && PerformerMatcher.tokens(p.name) != primary) {
        other.add(PerformerMatcher.tokens(p.name))
        if (p.aliases.isNotBlank()) for (a in p.aliases.split(Regex("[,،;/|\n]"))) other.add(PerformerMatcher.tokens(a))
    }
    return candidates.filterIndexed { index, alias -> index == 0 || PerformerMatcher.tokens(alias) !in other }
}

internal fun <T> rotateQueries(values: Collection<T>, query: (T) -> String?): List<T> {
    val lists = values.groupBy(query).values
    if (lists.size < 2) return values.toList()
    val merged = ArrayList<T>(values.size)
    val iterators = lists.map { it.iterator() }.toMutableList()
    while (iterators.isNotEmpty()) {
        for (iterator in iterators) merged.add(iterator.next())
        iterators.removeAll { !it.hasNext() }
    }
    return merged
}

/** Round-robin by site (keeps each site's own order), so the first screen shows several sites. */
internal fun interleave(hits: List<SiteHit>): List<SiteHit> {
    val bySite = LinkedHashMap<String, ArrayDeque<SiteHit>>()
    for (h in hits) bySite.getOrPut(h.site.id) { ArrayDeque() }.addLast(h)
    val out = ArrayList<SiteHit>(hits.size)
    while (bySite.values.any { it.isNotEmpty() }) for (q in bySite.values) q.removeFirstOrNull()?.let { out.add(it) }
    return out
}

/** «<name> من المواقع»: her works found on the video sites; hidden when nothing is found. */
@Composable
fun SitePerformerRow(name: String, nav: AppNav, mem: FocusMemory?, aliases: String = "", /** The only thing under its tab: no title, and it says so when there is nothing. */ alone: Boolean = false) {
    val enabled by Sites.asked.collectAsState()
    var hits by remember(name, aliases) { mutableStateOf<List<SiteHit>?>(null) }
    // the cards on screen keep their places: what comes later goes after them
    LaunchedEffect(name, aliases, enabled) { SiteFeed.stream(name, aliases = aliases).collect { l -> hits = com.favlib.tv.watch.Steady.order(hits.orEmpty(), l) { it.page } } }
    val list = hits.orEmpty()
    if (enabled.isEmpty() || list.isEmpty()) {
        if (alone) Text(
            if (enabled.isEmpty()) "كل المواقع مقفّلة. تفتحها من المشاهدة، ثم «من المواقع»." else if (hits == null) "أدوّر عليها في المواقع…" else "ما لقيت لها شي في المواقع للحين.",
            style = FavType.meta, color = Fav.muted, modifier = Modifier.padding(start = Dims.start, top = 16.dp))
        return
    }
    Column(Modifier.bringIntoViewOnFocus()) {
        if (!alone) SectionHeader("$name من المواقع", Modifier.padding(top = 22.dp))
        CardRow {
            items(list, key = { it.page }) { h ->
                HitCard(h, { SitePlay.line(hits.orEmpty()); nav.web(h.page, h.title) }, Modifier.focusKey(mem, "site|$name|${h.page}"), similar = { nav.similar(h.page) }) { nav.web(it.page, it.title) }
            }
            item(key = "all") {
                FavButton("كل نتايجها", { nav.sites(SiteQuery(title = "", performers = listOf(name), aliases = aliases)) },
                    Modifier.focusKey(mem, "site|$name|all"), icon = Icons.Filled.Language)
            }
        }
    }
}

/**
 * Changes only when what the site searches depend on changes (names, aliases, birth dates of the library performers),
 * not on every library update (a rating, a work marked seen): site results are kept across those.
 */
internal fun siteNamesKey(ps: List<Performer>): Int {
    var h = ps.size
    for (p in ps) h = 31 * (31 * (31 * (31 * h + p.id.hashCode()) + p.name.hashCode()) + p.aliases.hashCode()) + p.birth.hashCode()
    return h
}
