package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.ui.sites.SiteFeed
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

/**
 * «جديد مفضلاتك في المواقع»: each favourite is looked up about once a day (her main names, a dozen sites) while the watch
 * section is open; whole videos in good quality that were not there before go to the row. On this TV only.
 */
object SiteNews {
    @Serializable
    data class Item(val hit: KeptHit, val fresh: Boolean)
    @Serializable
    data class State(val items: List<Item> = emptyList(), /** performer → last look */ val at: Map<String, Long> = emptyMap(),
                     /** performer → hashes of the pages already met */ val known: Map<String, Set<Int>> = emptyMap())

    private const val DAY = 22 * 3600_000L
    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_news.json")
        file = f
        if (f.isFile) runCatching { _state.value = json.decodeFromString(State.serializer(), f.readText()) }
    }

    /** One look at one performer's results: her first look only fills the row (nothing can be called new yet). */
    internal fun step(s: State, pid: String, hits: List<SiteHit>, now: Long): State {
        val old = s.known[pid].orEmpty()
        val good = hits.filter { it.sure && it.durSec >= HitRules.FULL_SEC && !HitRules.mix(it.title) && SourceChoice.quality(it).let { q -> q == 0 || q >= 720 } }
        val first = pid !in s.known
        val add = (if (first) good.take(2) else good.filter { h -> (listOf(h) + h.others).none { it.page.hashCode() in old } }.take(4))
            .map { Item(it.keep(listOf(pid)).copy(at = now), !first) }
        val kept = s.items.filter { now - it.hit.at < (if (it.fresh) 10 else 3) * 24 * 3600_000L }
        val met = (old + hits.flatMap { listOf(it) + it.others }.map { it.page.hashCode() }).let { if (it.size > 1500) it.drop(it.size - 1500).toSet() else it }
        return State((add + kept).distinctBy { it.hit.page }.sortedByDescending { it.fresh }.take(60), s.at + (pid to now), s.known + (pid to met))
    }

    /** Looks up those whose turn has come, longest ago first, one at a time. Cancelled when the screen goes. */
    suspend fun run(favs: List<Performer>) {
        if (Sites.enabled.value.isEmpty()) return
        val now = System.currentTimeMillis()
        val due = favs.filter { now - (_state.value.at[it.id] ?: 0) > DAY }.sortedBy { _state.value.at[it.id] ?: 0 }.take(12)
        for (p in due) {
            val hits = try { SiteFeed.forPerformer(p.name, limit = Int.MAX_VALUE, aliases = p.aliases, first = true) }
                catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
            val t = System.currentTimeMillis()
            // nothing at all: the network was down or she has nothing; asked again in two hours
            save(if (hits.isEmpty()) _state.value.let { it.copy(at = it.at + (p.id to t - DAY + 2 * 3600_000L)) } else step(_state.value, p.id, hits, t))
        }
    }

    private suspend fun save(s: State) = withContext(Dispatchers.IO) {
        _state.value = s
        val f = file ?: return@withContext
        runCatching {
            val tmp = File(f.path + ".tmp")
            tmp.writeText(json.encodeToString(State.serializer(), s))
            if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
        }
        Unit
    }
}
