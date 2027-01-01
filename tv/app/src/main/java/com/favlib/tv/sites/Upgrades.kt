package com.favlib.tv.sites

import com.favlib.tv.data.Graph
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.Moments
import com.favlib.tv.watch.UpgradeMark
import com.favlib.tv.watch.UpgradeRules
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/**
 * What he kept, rated or stopped in the middle of in less than 1080 is looked for in a better picture now and then while nobody uses the TV
 * ([SitePrep]). Only the same video for certain, and only when its own page says its height, takes the place: place, stars, marks and moments
 * stay, «رجّع النسخة القديمة» is in the card's menu for a day. A phone that knows this TV leaves the asking to it and learns it by `also`.
 * The rules are [UpgradeRules]; App/SiteUpgrade.swift is the phone's.
 */
object Upgrades {
    private var file: JsonFile<Map<String, UpgradeMark>>? = null
    private var marks: Map<String, UpgradeMark> = emptyMap()

    @Synchronized fun init(dir: File) {
        if (file != null) return
        val f = JsonFile(File(dir, "site_upgrade.json"), MapSerializer(String.serializer(), UpgradeMark.serializer()))
        file = f
        marks = f.read().orEmpty()
    }

    /** «صار 1080» on the card for two weeks. */
    fun note(page: String, now: Long = System.currentTimeMillis()): String =
        SiteMarks.state.value.upgraded[page]?.takeIf { now - it.at < UpgradeRules.NOTE }?.let { "صار " + if (it.q >= 2160) "4K" else it.q.toString() }.orEmpty()
    fun canUndo(page: String?, now: Long = System.currentTimeMillis()): Boolean = page != null && SiteMarks.state.value.upgraded[page]?.let { now - it.at < UpgradeRules.UNDO } == true

    fun undo(page: String) {
        val u = SiteMarks.state.value.upgraded[page] ?: return
        SiteMarks.undoUpgrade(page)
        // what he watched of the better copy counts for the old one too
        Sites.position(page).takeIf { it > 0 }?.let { Sites.savePosition(u.was, it) }
        val d = SiteMarks.data
        val m = d.works[u.was]
        val v = d.saved[u.was]
        val def = Sites.byId(m?.site ?: v?.site.orEmpty()) ?: Sites.byHost(Capture.host(u.was)) ?: return
        move(page, SiteHit(def, m?.title ?: v?.title.orEmpty(), u.was, m?.thumb ?: v?.thumb.orEmpty(), m?.dur ?: v?.dur ?: 0, q = v?.q ?: 0), m?.who ?: v?.who.orEmpty())
    }

    private fun move(old: String, new: SiteHit, who: List<String>) {
        SitePlay.note(listOf(new)); SitePlay.setWho(new.page, who)
        Rescue.moveProgress(old, new)
        Moments.move(SitePlay.historyKey(old), SitePlay.historyKey(new.page), new.thumb)
    }

    /** Each candidate once: kept, then in the middle, then rated. */
    private fun waiting(): Map<String, SiteHit> {
        val d = SiteMarks.data
        val s = SiteMarks.state.value
        val out = LinkedHashMap<String, SiteHit>()
        fun add(page: String, h: SiteHit?) {
            if (h == null || page in out || page in s.hidden || h.site.id !in Sites.enabled.value || SiteMerge.keepsOld(d, page)) return
            val f = SiteFacts.get(page)
            val x = h.copy(q = f?.h?.takeIf { it > 0 } ?: h.q, durSec = f?.d?.takeIf { it > 0 } ?: h.durSec)
            if (x.q == 0 || UpgradeRules.low(x.q)) out[page] = x
        }
        for (k in s.saved) add(k.page, k.hit())
        for (p in runCatching { Graph.watch.history.value.values.sortedByDescending { it.updated } }.getOrDefault(emptyList())) {
            val page = SitePlay.pageOf(p.item.key) ?: continue
            if (p.done || p.pos < 20 || p.len - p.pos <= 60) continue
            add(page, Sites.byHost(Capture.host(page))?.let { SiteHit(it, p.item.title, page, p.item.poster, p.len.toInt()) })
        }
        for ((page, r) in d.rated.entries.sortedByDescending { it.value.ts }) {
            val m = d.works[page]?.takeIf { it.on && r.on } ?: continue
            add(page, Sites.byId(m.site)?.let { SiteHit(it, m.title, page, m.thumb, m.dur) })
        }
        return out
    }

    /** Looks for one. false = nothing is due. */
    internal suspend fun step(): Boolean {
        if (file == null) return false
        val now = System.currentTimeMillis()
        val all = waiting()
        val page = UpgradeRules.next(all.filter { !Sites.recentlyFailed(it.value.site.id) }.keys.toList(), marks, now) ?: return false
        marks = marks.filter { (k, m) -> k in all || now - m.at < 86_400_000L } + (page to UpgradeMark(now, (marks[page]?.tries ?: 0) + 1))   // today's count stays whole when one is replaced
        withContext(Dispatchers.IO) { file?.keep { marks } }
        look(all.getValue(page))
        return true
    }

    private suspend fun look(had: SiteHit) {
        // its own page first: the height it has today, and whether it is still there (a gone one is [Rescue]'s)
        val f = Sites.openPage(had)?.takeIf { !it.gone }?.fact ?: return
        if (f.d < 0) return
        val have = had.copy(q = if (f.h > 0) f.h else had.q, durSec = if (f.d > 0) f.d else had.durSec)
        if (!UpgradeRules.low(have.q)) return
        val people = Rescue.people(have) ?: return
        val lib = Graph.library.snapshot.value
        val hers = people.map { AliasGuard.of(it, lib.performers) }
        val hits = withTimeoutOrNull(70_000) { Sites.searchAll(SiteQuery(HitRules.display(have.title), people.take(2).map { it.name }, durSec = have.durSec)) } ?: return
        val s = SiteMarks.state.value
        val gate = withContext(Dispatchers.Default) { SiteGate(lib.performers) }
        val work = SiteMarks.data.works[have.page]?.wk?.let { Graph.library.work(it) }?.let { w -> w to w.who.mapNotNull { Graph.library.performer(it)?.name } }
        val best = UpgradeRules.better(have, hits, work, hers = { x -> hers.any { it.firm(x.title, x.names) } && gate.who(x) != null },
            dead = { p -> p in s.hidden || people.any { "${it.id}|$p" in s.notHer } })
        for (b in best) {
            val g = Sites.openPage(b)?.takeIf { !it.gone }?.fact ?: continue
            if (!UpgradeRules.proven(have, g) { cast -> hers.any { it.firm("", cast) } }) continue
            // he has just been in it, here or on the phone
            if (Graph.watch.history.value[SitePlay.historyKey(have.page)]?.let { now() / 1000.0 - it.updated < 300 } == true) return
            val new = b.copy(q = g.h, durSec = if (g.d > 0) g.d else b.durSec)
            SiteMarks.upgrade(have, people.map { it.id }, new, g.h)
            move(have.page, new, people.map { it.id })
            return
        }
    }
    private fun now() = System.currentTimeMillis()
}
