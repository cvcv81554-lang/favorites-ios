package com.favlib.tv.ui.sites

import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.async
import com.favlib.tv.sites.SitePlay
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

/** Per-performer site results for the watch home, cached 30 min (a TV visit opens many rows). */
object SiteFeed {
    private class Entry(val at: Long, val hits: List<SiteHit>)
    private val cache = LinkedHashMap<String, Entry>()
    private val gate = Mutex()
    private val running = kotlinx.coroutines.sync.Semaphore(1)   // one performer searched at a time

    /**
     * [wide]: all enabled sites (the «من المواقع» tab), up to [limit], sites interleaved so one site doesn't fill the list;
     * otherwise the light home set (performer rows).
     */
    suspend fun forPerformer(name: String, wide: Boolean = false, limit: Int = 20, aliases: String = ""): List<SiteHit> {
        // her name and every usable alias, searched together (each site lists her under different names)
        val names = siteNames(name, aliases)
        val key = (if (wide) "w|" else "") + names.joinToString("|") { it.lowercase() }
        if (names.isEmpty()) return emptyList()
        gate.withLock { cache[key]?.let { if (System.currentTimeMillis() - it.at < 30 * 60_000) return it.hits } }
        val nameWords = names.map { Match.words(it) }.filter { it.isNotEmpty() }
        val pool = if (wide) Sites.all.map { it.id }.filter { it in Sites.enabled.value } else Sites.homeSet.toList()
        val found = running.withPermit {
            // names one after another (not all at once): the TV has little memory and few threads
            val acc = ArrayList<SiteHit>()
            for (n in names) {
                // a site that just failed (blocked / unreachable) isn't asked again for every row
                val only = pool.filterNot { Sites.recentlyFailed(it) }.toSet()
                if (only.isEmpty()) break
                acc += runCatching { Sites.searchAll(SiteQuery(title = "", performers = listOf(n)), only = only, deep = wide) }.getOrDefault(emptyList())
            }
            acc
        }
        val hits = found.distinctBy { it.page }.filter { h ->
            // only her works: every word of one of her names in the title or the site's performer list
            val w = Match.words(h.title + " " + h.names.joinToString(" ")).toSet()
            nameWords.any { ws -> ws.all { it in w } }
        }.sortedByDescending { it.durSec >= 300 }.let { if (wide) interleave(it) else it }.take(limit).also { SitePlay.note(it) }
        gate.withLock {
            cache[key] = Entry(System.currentTimeMillis(), hits)
            while (cache.size > 40) cache.remove(cache.keys.first())
        }
        return hits
    }
}

/** The name plus her usable aliases (no one-word nicknames unless forced with «=»), at most 5. */
internal fun siteNames(name: String, aliases: String): List<String> {
    val out = LinkedHashMap<String, String>()
    fun add(v: String) { val t = v.trim(); if (t.isNotEmpty()) out.putIfAbsent(com.favlib.tv.watch.normTitle(t), t) }
    add(name)
    for (raw in aliases.split(Regex("[,،;/|\\n]"))) {
        val a = raw.trim(); val forced = a.startsWith("="); val v = if (forced) a.drop(1).trim() else a
        val toks = com.favlib.tv.watch.PerformerMatcher.tokens(v)
        if (toks.isNotEmpty() && (forced || com.favlib.tv.watch.PerformerMatcher.acceptable(toks, primary = false))) add(v)
        if (out.size >= 5) break
    }
    return out.values.toList()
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
fun SitePerformerRow(name: String, nav: AppNav, mem: FocusMemory?, aliases: String = "") {
    var hits by remember(name) { mutableStateOf<List<SiteHit>?>(null) }
    LaunchedEffect(name, aliases) { hits = SiteFeed.forPerformer(name, aliases = aliases) }
    val list = hits ?: return
    if (list.size < 3) return
    Column {
        Text("$name من المواقع", style = MaterialTheme.typography.titleLarge, color = Fav.text,
            modifier = Modifier.padding(horizontal = Dims.padH))
        Spacer(Modifier.height(12.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = Dims.padH, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(Dims.gap)) {
            items(list, key = { it.page }) { h ->
                HitCard(h, { nav.web(h.page, h.title) }, Modifier.focusKey(mem, "site|$name|${h.page}"))
            }
            item(key = "all") {
                FavButton("كل نتايجها", { nav.sites(SiteQuery(title = "", performers = listOf(name))) },
                    Modifier.focusKey(mem, "site|$name|all"), icon = Icons.Filled.Language)
            }
        }
    }
}
