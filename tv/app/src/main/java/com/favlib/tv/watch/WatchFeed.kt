package com.favlib.tv.watch

import android.content.Context
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.WMeta
import com.favlib.tv.data.WatchFix
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.ListSerializer
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.cancellation.CancellationException

// «المشاهدة» data layer (port of App/WatchCore.swift WatchSnapshot + WatchFeed).
// Heavy work runs on two Default threads at most (keeps the UI smooth on a weak TV).

/** Library snapshot prepared for matching add-on results (built off the main thread). */
class WatchSnapshot(val lib: LibrarySnapshot, val fixes: Map<String, WatchFix>) {
    val works: Map<String, Work>
    val worksBy: Map<String, List<Work>>
    val perf: Map<String, Performer>
    val matcher: PerformerMatcher

    init {
        val w = HashMap<String, Work>()
        val by = HashMap<String, MutableList<Work>>()
        for (g in lib.works) {
            w[g.key] = g
            for (pid in g.who) by.getOrPut(pid) { ArrayList() }.add(g)
        }
        works = w
        worksBy = by
        val p = HashMap<String, Performer>()
        for (x in lib.performers) if (!p.containsKey(x.id)) p[x.id] = x
        perf = p
        // 18+ gate: performers whose birth date says minor (or is invalid) never match
        matcher = PerformerMatcher(lib.performers.filter { !isMinorBirth(it.birth) })
    }

    private class Row(val m: AddonMeta, val ids: List<String>, val date: String, val studio: String, val g: Work?, val base: String)

    /**
     * Turns add-on results into works: only those with one of your performers (unless [all]), duplicates merged.
     * [target]: a library work searched by name — a result with the same title (tolerant but strict) is linked to it and
     * its performers even when the title does not name her (most add-ons write «Studio - Title» only).
     */
    fun items(metas: List<AddonMeta>, all: Boolean = false, target: Work? = null): List<WatchItem> {
        // pass 1: performers, date, studio and library link per result
        val rows = ArrayList<Row>()
        val studiosByBase = HashMap<String, MutableSet<String>>()
        val targetIds = target?.who?.filter { id -> perf[id]?.let { !isMinorBirth(it.birth) } == true } ?: emptyList()
        val targetNames = targetIds.mapNotNull { perf[it]?.name }
        for (m in dedupMetas(metas)) {
            // an empty fix (cleared on the phone or TV) means "no fix"
            val fix = fixes[m.id]?.takeUnless { it.add.isEmpty() && it.exclude.isEmpty() && it.work == null && !it.hidden }
            if (fix?.hidden == true) continue
            val ids = matcher.match(m.name, m.cast).toMutableList()
            var hitTarget = false
            if (target != null && targetIds.isNotEmpty() && fix?.work == null && watchTitlesMatch(target.t, m.name, target.s, targetNames)) {
                // a cast list without any of her = not this work
                val castIds = if (m.cast.isEmpty()) targetIds else ids
                if (castIds.any { it in targetIds }) {
                    hitTarget = true
                    for (a in targetIds) if (a !in ids) ids.add(a)
                }
            }
            if (fix != null) {
                ids.removeAll { it in fix.exclude }
                for (a in fix.add) if (a !in ids) ids.add(a)
            }
            if (ids.isEmpty() && !all) continue
            val date = watchDate(m.name, m.releaseInfo)
            var guessed = guessStudio(m.name)
            // «Eva - …»: the performer's first name is not a studio
            val firstNames = ids.mapNotNull { id -> perf[id]?.let { normTitle(it.name).split(' ').firstOrNull() ?: "" } }.toSet()
            if (normTitle(guessed) in firstNames) guessed = ""
            var g: Work? = fix?.work?.let { works[it] }
            if (g == null && hitTarget && target != null) g = works[target.key] ?: target
            if (g == null) {
                val cands = ArrayList<Work>()
                val seen = HashSet<String>()
                for (id in ids) for (x in worksBy[id].orEmpty()) if (seen.add(x.key)) cands.add(x)
                g = matchLibraryWork(m.name, date, ids, cands, guessed) { id -> perf[id]?.name }
            }
            val base = watchDedupKey(m.name, date, ids)
            if (g == null && guessed.isNotEmpty()) studiosByBase.getOrPut(base) { HashSet() }.add(norm(guessed))
            rows.add(Row(m, ids, date, guessed, g, base))
        }
        // pass 2: the key does not depend on result order — the studio is added only when two studios share day + performers
        val order = ArrayList<String>()
        val byKey = HashMap<String, WatchItem>()
        for (r in rows) {
            val g = r.g
            val conflict = (studiosByBase[r.base]?.size ?: 0) > 1
            val key = if (g != null) "w:" + g.key else if (conflict && r.studio.isNotEmpty()) r.base + "|" + norm(r.studio) else r.base
            val poster = httpsRef(r.m.poster.ifEmpty { r.m.background })
            val cur = byKey[key]
            if (cur != null) {
                val metasNow = if (cur.metas.none { it.id == r.m.id }) cur.metas + r.m.toWMeta() else cur.metas
                val title = if (g == null && !cur.title.contains(' ') && r.m.name.contains(' ')) watchCleanTitle(r.m.name) else cur.title
                byKey[key] = cur.copy(
                    metas = metasNow,
                    poster = cur.poster.ifEmpty { poster },
                    date = cur.date.ifEmpty { r.date },
                    studio = cur.studio.ifEmpty { r.studio },
                    title = title,
                )
            } else {
                val lp = g?.p ?: ""
                byKey[key] = WatchItem(
                    key = key,
                    title = g?.t?.takeIf { it.isNotEmpty() } ?: watchCleanTitle(r.m.name),
                    date = r.date.ifEmpty { g?.d ?: "" },
                    poster = if (lp.startsWith("https://")) lp else poster,
                    performerIds = r.ids,
                    metas = listOf(r.m.toWMeta()),
                    workKey = g?.key,
                    studio = g?.s ?: r.studio,
                )
                order.add(key)
            }
        }
        return sortedByDate(order.mapNotNull { byKey[it] })
    }
}

/** Newest first; items without a date keep their order after them. */
fun sortedByDate(l: List<WatchItem>): List<WatchItem> =
    l.withIndex().sortedWith(Comparator { a, b ->
        val da = a.value.date
        val db = b.value.date
        if (da != db) db.compareTo(da) else a.index.compareTo(b.index)
    }).map { it.value }

object WatchFeed {
    private const val FEED_TTL = 20 * 60_000L
    private const val SEARCH_TTL = 30 * 60_000L
    private const val STREAM_TTL = 5 * 60_000L
    /** A partial stream list (fetch cut short) is reused this long, while a new fetch completes it. */
    private const val PARTIAL_TTL = 90_000L

    // memory limits for a ~2 GB TV
    private const val MAX_SEARCHES = 40
    private const val MAX_PERFORMERS = 40
    private const val MAX_STREAMS = 30

    /** Matching / list building: at most 2 threads (network calls are async and do not hold them). */
    private val cpu = Dispatchers.Default.limitedParallelism(2)
    private val scope = CoroutineScope(SupervisorJob() + cpu)

    private val _items = MutableStateFlow<List<WatchItem>>(emptyList())
    /** Feed of add-on catalogs matched to your library (newest first). */
    val items: StateFlow<List<WatchItem>> = _items.asStateFlow()

    private val _loading = MutableStateFlow(false)
    val loading: StateFlow<Boolean> = _loading.asStateFlow()

    private val _message = MutableStateFlow("")
    /** Short Arabic status after a failed load ("" when fine). */
    val message: StateFlow<String> = _message.asStateFlow()

    @Volatile private var metas: List<AddonMeta> = emptyList()
    @Volatile private var loadedAt = 0L
    @Volatile private var snap: WatchSnapshot? = null
    @Volatile private var dir: File? = null

    private val loadMutex = Mutex()
    private val searchGate = Semaphore(2)
    private val started = AtomicBoolean(false)
    private val searches = ConcurrentHashMap<String, Pair<Long, List<AddonMeta>>>()
    private val perfMetas = ConcurrentHashMap<String, Pair<Long, List<AddonMeta>>>()
    private val streamCache = ConcurrentHashMap<String, Pair<Long, List<AddonStream>>>()
    /** Item keys whose cached stream list is partial (the fetch was cancelled or is still running). */
    private val partialStreams: MutableSet<String> = ConcurrentHashMap.newKeySet()

    private fun now() = System.currentTimeMillis()

    /** Drops expired entries, then the oldest ones until there is room for one more. */
    private fun <V> prune(m: ConcurrentHashMap<String, Pair<Long, V>>, ttl: Long, max: Int) {
        val t = now()
        val iter = m.entries.iterator()
        while (iter.hasNext()) if (t - iter.next().value.first >= ttl) iter.remove()
        if (m.size < max) return
        val oldest = m.entries.sortedBy { it.value.first }.take(m.size - max + 1).map { it.key }
        for (k in oldest) m.remove(k)
    }

    /** Call once with any context: enables the small disk cache of the feed (fast start on a weak TV). */
    fun attach(ctx: Context) {
        // which video codecs this TV decodes (links it cannot play go last)
        scope.launch { DeviceCodecs.detect() }
        LinkMemory.attach(ctx)
        Prefetch.attach(ctx)
        WatchLocalPrefs.attach(ctx)
        if (dir != null) { start(); return }
        val d = File(ctx.applicationContext.filesDir, "watch")
        val first = synchronized(this) {
            if (dir == null) { dir = d; true } else false
        }
        start()
        if (first) scope.launch(Dispatchers.IO) { restore() }
    }

    private fun start() {
        if (!started.compareAndSet(false, true)) return
        // rebuild when the library or your link fixes change
        scope.launch {
            combine(Graph.library.snapshot, Graph.watch.fixes) { a, b -> Pair(a, b) }.collectLatest { rebuildNow() }
        }
    }

    private fun restore() {
        if (metas.isNotEmpty()) return
        val d = dir ?: return
        val f = File(d, "feed.json")
        if (!f.exists()) return
        val l = try {
            AddonClient.jsonFmt.decodeFromString(ListSerializer(WMeta.serializer()), f.readText())
        } catch (e: Exception) { return }
        if (metas.isEmpty() && l.isNotEmpty()) {
            metas = l.map { AddonMeta.from(it) }
            rebuildNow()
        }
    }

    private fun persist(all: List<AddonMeta>) {
        val d = dir ?: return
        scope.launch(Dispatchers.IO) {
            try {
                d.mkdirs()
                val tmp = File(d, "feed.json.tmp")
                tmp.writeText(AddonClient.jsonFmt.encodeToString(ListSerializer(WMeta.serializer()), all.take(1500).map { it.toWMeta() }))
                tmp.renameTo(File(d, "feed.json"))
            } catch (e: Exception) { }
        }
    }

    /** Current snapshot (rebuilt only when the library or fixes object changed). Call off the main thread. */
    fun snapshot(): WatchSnapshot {
        val lib = Graph.library.snapshot.value
        val fx = Graph.watch.fixes.value
        val s = snap
        if (s != null && s.lib === lib && s.fixes === fx) return s
        return WatchSnapshot(lib, fx).also { snap = it }
    }

    private fun rebuildNow() {
        val l = snapshot().items(metas)
        _items.value = l
        WatchCache.putAll(l)
    }

    /** Loads browse catalogs of every enabled add-on (first 3 each, 6 at a time). Cached 20 min unless [force]. */
    suspend fun load(force: Boolean = false) {
        start()
        withContext(cpu) {
            if (!loadMutex.tryLock()) return@withContext
            try {
                if (_items.value.isEmpty() && metas.isNotEmpty()) rebuildNow()
                if (!force && metas.isNotEmpty() && now() - loadedAt < FEED_TTL) return@withContext
                val enabled = Addons.enabled()
                if (enabled.isEmpty()) { _message.value = ""; return@withContext }
                _loading.value = true
                Addons.refresh(enabled)
                val jobs = ArrayList<Triple<String, String, String>>()
                for (e in enabled) {
                    val m = Addons.manifest(e.url) ?: continue
                    // browse catalogs only (those that require genre / search answer an error without it)
                    for (c in m.catalogs.filter { it.browsable }.take(12)) jobs.add(Triple(e.url, addonCatalogURL(addonBase(e.url), c), c.type))
                }
                val res = boundedMap(jobs.take(48), 6) { AddonClient.timedMetas(it.first, it.second, it.third) }
                for (r in res) AddonHealth.record(r.addon, r.ok, r.ms)
                val all = dedupMetas(res.flatMap { it.metas })
                if (all.isEmpty()) {
                    _message.value = if (res.none { it.ok }) "إضافاتك ما ردت — تأكد من النت وجرّب «حدّث»" else ""
                    return@withContext
                }
                metas = all
                loadedAt = now()
                _message.value = ""
                persist(all)
                rebuildNow()
            } finally {
                _loading.value = false
                loadMutex.unlock()
            }
        }
    }

    /**
     * Raw search in every search catalog of every add-on (all types), with the second page when the catalog
     * supports skip (cached 30 min). [onPartial]: results as they arrive (never waits for the slowest add-on).
     */
    suspend fun searchMetas(q: String, onPartial: (suspend (List<AddonMeta>) -> Unit)? = null): List<AddonMeta> = withContext(cpu) {
        val enabled = Addons.enabled()
        val term = norm(q)
        if (term.isEmpty()) return@withContext emptyList()
        val k = searchKey(term, enabled)
        searches[k]?.let { if (now() - it.first < SEARCH_TTL) { onPartial?.invoke(it.second); return@withContext it.second } }
        if (enabled.isEmpty()) return@withContext emptyList()
        Addons.refresh(enabled)
        val jobs = ArrayList<Pair<String, AddonCatalog>>()
        for (e in enabled) {
            val m = Addons.manifest(e.url) ?: continue
            for (c in m.catalogs) if (c.searchUsable) jobs.add(e.url to c)
        }
        val acc = ArrayList<AddonMeta>()
        val accLock = Mutex()
        val res = boundedMap(jobs.take(48), 6) { (url, catalog) ->
            val base = addonBase(url)
            val first = AddonClient.timedMetas(url, addonCatalogURL(base, catalog, search = q.trim()), catalog.type)
            val r = if (!first.ok || !catalog.supportsSkip || first.metas.size < 20) first else {
                val next = AddonClient.timedMetas(url, addonCatalogURL(base, catalog, search = q.trim(), skip = first.metas.size), catalog.type)
                AddonClient.Timed(url, true, first.ms + next.ms, (first.metas + next.metas).distinctBy { it.id })
            }
            if (onPartial != null && r.metas.isNotEmpty()) {
                val sofar = accLock.withLock { acc.addAll(r.metas); dedupMetas(acc) }
                onPartial.invoke(sofar)
            }
            r
        }
        for (r in res) AddonHealth.record(r.addon, r.ok, r.ms)
        val all = dedupMetas(res.flatMap { it.metas })
        // an empty answer from add-ons that did answer is cached too (no new search on every visit); a dead network is not
        if (all.isNotEmpty() || res.any { it.ok }) {
            prune(searches, SEARCH_TTL, MAX_SEARCHES)
            searches[k] = Pair(now(), all)
        }
        all
    }

    private fun searchKey(term: String, enabled: List<com.favlib.tv.data.AddonEntry>): String =
        term + "|" + enabled.map { it.url }.hashCode()

    /** At least one of [queries] got a real answer (cached, maybe empty) from the add-ons. */
    private fun answered(queries: List<String>): Boolean {
        val enabled = Addons.enabled()
        return queries.any { q -> norm(q).let { t -> t.isNotEmpty() && searches.containsKey(searchKey(t, enabled)) } }
    }

    class SearchResult(
        /** Results with one of your performers that match the query. */
        val mine: List<WatchItem>,
        /** Everything the add-ons returned. */
        val all: List<WatchItem>,
    )

    private fun shapeSearch(found: List<AddonMeta>, q: String): SearchResult {
        val s = snapshot()
        val everything = s.items(found, all = true)
        val nq = normTitle(watchFold(q))
        val mine = if (nq.isEmpty()) emptyList() else s.items(found + metas, all = false).filter { x ->
            normTitle(watchFold(x.title + " " + x.metas.joinToString(" ") { m -> m.name })).contains(nq) ||
                x.performerIds.any { id ->
                    val pn = s.perf[id]?.let { p -> normTitle(watchFold(p.name)) } ?: ""
                    pn.isNotEmpty() && (pn.contains(nq) || nq.contains(pn))
                }
        }
        return SearchResult(mine, everything)
    }

    /** Text search across add-ons. [onPartial]: results so far (at most every ~0.8 s) while slower add-ons answer. */
    suspend fun search(q: String, onPartial: (suspend (SearchResult) -> Unit)? = null): SearchResult = withContext(cpu) {
        var lastAt = 0L
        val found = if (onPartial == null) searchMetas(q) else searchMetas(q) { part ->
            val t = now()
            if (t - lastAt > 800L) {
                lastAt = t
                onPartial(shapeSearch(part, q))
            }
        }
        val r = shapeSearch(found, q)
        WatchCache.putAll(r.all)
        WatchCache.putAll(r.mine)
        r
    }

    /** Add-on results for one performer (newest first). Searches her name (and first alias). */
    suspend fun forPerformer(performerId: String): List<WatchItem> = withContext(cpu) {
        start()
        val p = Graph.library.performer(performerId) ?: return@withContext emptyList()
        if (isMinorBirth(p.birth)) return@withContext emptyList()
        if (Addons.enabled().isEmpty()) return@withContext emptyList()
        val hit = perfMetas[performerId]
        val found: List<AddonMeta> = if (hit != null && now() - hit.first < FEED_TTL) hit.second else {
            val queries = watchPerformerQueries(p.name, p.aliases)
            val l = searchGate.withPermit {
                val acc = ArrayList<AddonMeta>()
                for (q in queries) acc.addAll(searchMetas(q))
                // results that name nobody: ask the add-on for their cast (more exact than the title)
                val m = snapshot().matcher
                val unknown = acc.filter { it.cast.isEmpty() && m.match(it.name, emptyList()).isEmpty() }
                if (unknown.isEmpty()) dedupMetas(acc) else {
                    val filled = withCast(unknown).associateBy { it.type + "|" + it.id }
                    dedupMetas(acc.map { filled[it.type + "|" + it.id] ?: it })
                }
            }
            // an empty answer is cached too (no re-search on every visit), but not one from a dead network
            // (the old check looked for a search key without its add-on suffix, so empty answers were never kept)
            if (l.isNotEmpty() || answered(queries)) {
                prune(perfMetas, FEED_TTL, MAX_PERFORMERS)
                perfMetas[performerId] = Pair(now(), l)
            }
            l
        }
        val items = snapshot().items(found + metas).filter { performerId in it.performerIds }
        WatchCache.putAll(items)
        items
    }

    /** A playable add-on result for a library work, or null. */
    suspend fun findForWork(work: Work): WatchItem? = withContext(cpu) {
        start()
        if (work.who.isEmpty() || Addons.enabled().isEmpty()) return@withContext null
        snapshot().items(metas).firstOrNull { it.workKey == work.key }?.let { return@withContext it }
        for (pid in work.who.take(2)) {
            forPerformer(pid).firstOrNull { it.workKey == work.key }?.let { return@withContext it }
        }
        if (normTitle(work.t).length >= 4) {
            val s = snapshot()
            val names = work.who.mapNotNull { id -> s.perf[id]?.takeIf { !isMinorBirth(it.birth) }?.name }
            val found = ArrayList<AddonMeta>()
            for (q in watchWorkQueries(work.t, work.s, names)) {
                found.addAll(searchMetas(q))
                s.items(found, target = work).firstOrNull { it.workKey == work.key }?.let { WatchCache.put(it); return@withContext it }
            }
        }
        null
    }

    private val castMemo = ConcurrentHashMap<String, List<String>>()

    /** Full meta (/meta) — the cast above all — for results without a cast list (at most [limit], memo per session). */
    suspend fun withCast(metas: List<AddonMeta>, limit: Int = 12): List<AddonMeta> = withContext(cpu) {
        val enabled = Addons.enabled()
        val need = metas.filter { it.cast.isEmpty() && !castMemo.containsKey(it.type + "|" + it.id) }.take(limit)
        boundedMap(need, 4) { m ->
            val e = enabled.firstOrNull { Addons.manifest(it.url)?.supports("meta", m.type, m.id) == true } ?: return@boundedMap
            val c = try {
                AddonMeta.parse(AddonClient.json(addonMetaURL(addonBase(e.url), m.type, m.id)).obj()?.get("meta"))?.cast ?: emptyList()
            } catch (ce: CancellationException) { throw ce } catch (ex: Exception) { emptyList() }
            castMemo[m.type + "|" + m.id] = c
        }
        if (castMemo.size > 600) castMemo.clear()
        metas.map { m ->
            val c = if (m.cast.isEmpty()) castMemo[m.type + "|" + m.id] else null
            if (c.isNullOrEmpty()) m else m.copy(cast = c)
        }
    }

    /** Ordered copies of cached lists (the browse grid asks for every card on each rebuild): raw list → order, ~3 s. */
    private class Ordered(val raw: List<AddonStream>, val at: Long, val list: List<AddonStream>)
    private val orderedMemo = ConcurrentHashMap<String, Ordered>()

    /** Streams cached for this item (ordered), or null. */
    fun cachedStreams(key: String): List<AddonStream>? {
        val hit = streamCache[key] ?: return null
        val t = now()
        if (t - hit.first >= STREAM_TTL) return null
        val m = orderedMemo[key]
        if (m != null && m.raw === hit.second && t - m.at < 3_000L) return m.list
        val l = orderStreams(hit.second)
        if (orderedMemo.size > 2 * MAX_STREAMS) orderedMemo.clear()
        orderedMemo[key] = Ordered(hit.second, t, l)
        return l
    }

    /** (any playable link, any link ready on the debrid) for a cached list, without ordering it; null = nothing cached. */
    fun cachedStreamFlags(key: String): Pair<Boolean, Boolean>? {
        val hit = streamCache[key] ?: return null
        if (now() - hit.first >= STREAM_TTL) return null
        val ok = hit.second.filter { canPlay(it) }
        return Pair(ok.isNotEmpty(), ok.any { it.cached })
    }

    /**
     * Links for an item from all its sources, ordered by your prefs. Emits progressively (like Nuvio) and
     * completes after all add-ons answered or ~12 s. Cached 20 min unless [force].
     * A partial list (an earlier fetch was cut short) is emitted at once, and the fetch goes on to complete it.
     */
    fun streams(item: WatchItem, force: Boolean = false): Flow<List<AddonStream>> = channelFlow {
        val hit = streamCache[item.key]
        val fresh = !force && hit != null && now() - hit.first < STREAM_TTL
        val partialHit = fresh && item.key in partialStreams
        if (fresh && hit != null) {
            send(orderStreams(hit.second))
            if (!partialHit) return@channelFlow
        }
        val enabled = Addons.enabled()
        Addons.refresh(enabled)
        val jobs = LinkedHashSet<Pair<String, String>>()
        for (m in item.metas) for (e in enabled) {
            if (Addons.manifest(e.url)?.supports("stream", m.type, m.id) == true) jobs.add(Pair(e.url, addonStreamURL(addonBase(e.url), m.type, m.id)))
        }
        val all = ArrayList<AddonStream>()
        val seen = HashSet<String>()
        // continue from the partial list: later emissions only grow
        if (partialHit && hit != null) for (s in hit.second) if (seen.add(s.url.ifEmpty { s.id })) all.add(s)
        val lock = Mutex()
        if (jobs.isNotEmpty()) {
            val sem = Semaphore(6)
            withTimeoutOrNull(12_000L) {
                coroutineScope {
                    for (j in jobs) launch {
                        val r = sem.withPermit { AddonClient.streams(j.first, j.second) }
                        AddonHealth.record(j.first, r.isNotEmpty(), 0.0)
                        if (r.isNotEmpty()) lock.withLock {
                            for (s in r) if (seen.add(s.url.ifEmpty { s.id })) all.add(s)
                            val partial = ArrayList(all)
                            // partial lists stay valid ~90 s (the player opens right after the item screen closes)
                            if (!streamCache.containsKey(item.key)) prune(streamCache, STREAM_TTL, MAX_STREAMS)
                            partialStreams.add(item.key)
                            streamCache[item.key] = Pair(now() - STREAM_TTL + PARTIAL_TTL, partial)
                            send(orderStreams(partial))
                        }
                    }
                }
            }
        }
        val final = lock.withLock { ArrayList(all) }
        // «no links» from a dead network is not cached
        if (final.isNotEmpty()) {
            prune(streamCache, STREAM_TTL, MAX_STREAMS)
            streamCache[item.key] = Pair(now(), final)
            partialStreams.remove(item.key)
            partialStreams.retainAll(streamCache.keys)
        }
        send(orderStreams(final))
    }.flowOn(cpu)

    /** Full meta (description, cast) from the first add-on that serves it. */
    suspend fun details(item: WatchItem): AddonMeta? = withContext(cpu) {
        val m = item.metas.firstOrNull() ?: return@withContext null
        val enabled = Addons.enabled()
        Addons.refresh(enabled)
        val e = enabled.firstOrNull { Addons.manifest(it.url)?.supports("meta", m.type, m.id) == true } ?: return@withContext null
        try {
            AddonMeta.parse(AddonClient.json(addonMetaURL(addonBase(e.url), m.type, m.id)).obj()?.get("meta"))
        } catch (ce: CancellationException) {
            throw ce
        } catch (ex: Exception) {
            null
        }
    }

    /** What to play after [after]: next in your queue, else another unseen work with the same performer. */
    suspend fun pickNext(after: WatchItem): WatchItem? = withContext(cpu) {
        val q = Graph.watch.queue.value.items
        val hist = Graph.watch.history.value
        val s = snapshot()
        val pool = ArrayList(_items.value)
        for (pid in after.performerIds) {
            val pm = perfMetas[pid]?.second ?: continue
            pool.addAll(s.items(pm + metas).filter { pid in it.performerIds })
        }
        val next = chooseNext(after, q, sortedByDate(pool.distinctBy { it.key })) { x ->
            hist[x.key]?.done == true || (x.workKey?.let { k -> s.works[k]?.seen } == true)
        }
        if (next != null) WatchCache.put(next)
        next
    }
}
