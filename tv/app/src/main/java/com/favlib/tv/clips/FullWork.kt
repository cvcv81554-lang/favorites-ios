package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.sites.HitRules
import com.favlib.tv.sites.PicHash
import com.favlib.tv.sites.SiteGate
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteQuery
import com.favlib.tv.sites.Sites
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs

/** «العمل كامل»: from a clip to the work it is of. His library first, then the sites with one search ([ClipMatch] decides). */
object FullWork {
    sealed interface Found { val title: String; val thumb: String; val who: List<String> }
    class InLibrary(val work: Work) : Found { override val title get() = work.t; override val thumb get() = work.p; override val who get() = work.who }
    class OnSite(val hit: SiteHit, override val who: List<String>) : Found { override val title get() = HitRules.display(hit.title); override val thumb get() = hit.thumb }

    /** [sure] opens at once; else he chooses among [near] (three at most, maybe none). */
    class Answer(val sure: Found?, val near: List<Found> = emptyList())

    private const val COVERS = 24

    suspend fun find(c: Clip): Answer = withContext(Dispatchers.Default) {
        val lib = Graph.library.snapshot.value
        val byId = lib.performers.associateBy { it.id }
        if (!ClipFeed.fine(c, byId, ClipDeck.today())) return@withContext Answer(null)
        c.workKey?.let { k -> lib.works.firstOrNull { it.key == k }?.let { return@withContext Answer(InLibrary(it)) } }
        if (c.page.isNotEmpty()) com.favlib.tv.sites.SitePlay.hit(c.page)?.let { return@withContext Answer(OnSite(it, c.who)) }

        val names = ClipDeck.names(c.who, byId)
        val hers = candidates(c, lib.works)
        var facts = ClipDeck.facts(c)
        var v = ClipMatch.judge(facts, hers.map { ClipMatch.target(it, PicHash.get(it.p)) }, names)
        if (v.sure == null && hers.isNotEmpty() && c.thumb.isNotEmpty()) {
            // the pictures of the works that came out nearest to it
            withTimeoutOrNull(9_000) { PicHash.fill((listOf(c.thumb) + hers.take(COVERS).map { it.p }).filter { it.startsWith("https://") }) }
            facts = ClipDeck.facts(c)
            v = ClipMatch.judge(facts, hers.map { ClipMatch.target(it, PicHash.get(it.p)) }, names)
        }
        val works = hers.associateBy { it.key }
        v.sure?.let { k -> return@withContext Answer(InLibrary(works.getValue(k))) }
        val near = v.near.mapNotNull { works[it] }.map { InLibrary(it) }

        val onSites = search(c, lib.performers, byId)
        val sv = ClipMatch.judge(facts, onSites.map { ClipMatch.target(it.hit, it.who).copy(hash = PicHash.get(it.hit.thumb)) }, names)
        val pages = onSites.associateBy { it.hit.page }
        sv.sure?.let { p -> return@withContext Answer(pages.getValue(p)) }
        // the library's before the sites': two of the first at most when there is something of the other
        val far = sv.near.mapNotNull { pages[it] }
        Answer(null, (near.take(if (far.isEmpty()) 3 else 2) + far).take(3))
    }

    /** Works with one of its performers, the nearest release first. */
    internal fun candidates(c: Clip, works: List<Work>): List<Work> {
        val day = ClipFeed.parseDate(c.date)?.toEpochDay()
        return works.filter { w -> w.t.isNotBlank() && w.who.any { it in c.who } }.sortedBy { w ->
            val d = ClipFeed.parseDate(w.d)?.toEpochDay()
            if (day == null || d == null) 100_000L else abs(d - day)
        }
    }

    private suspend fun search(c: Clip, library: List<Performer>, byId: Map<String, Performer>): List<OnSite> {
        val people = c.who.mapNotNull { byId[it] }
        val text = ClipText.query(c.title, ClipDeck.names(c.who, byId))
        if (text.isEmpty() || people.isEmpty() || Sites.enabled.value.isEmpty()) return emptyList()
        val partial = AtomicReference<List<SiteHit>>(emptyList())
        val hits = try {
            withTimeoutOrNull(20_000) { Sites.searchAll(SiteQuery(text, people.map { it.name }), onPartial = { partial.set(it) }) }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { null } ?: partial.get()
        val gate = SiteGate(library)
        val marks = SiteMarks.state.value
        return hits.asSequence().filter { HitRules.full(it.durSec, 0) && !HitRules.mix(it.title) && it.page !in marks.hidden }.mapNotNull { h ->
            val who = gate.who(h) ?: return@mapNotNull null
            if (who.any { "$it|${h.page}" in marks.notHer }) null else OnSite(h, who)
        }.filter { o -> o.who.any { it in c.who } }.take(40).toList()
    }
}
