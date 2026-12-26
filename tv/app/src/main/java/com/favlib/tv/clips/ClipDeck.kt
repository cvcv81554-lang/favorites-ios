package com.favlib.tv.clips

import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.sites.GlimpseRules
import com.favlib.tv.sites.PicHash
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.Sites
import com.favlib.tv.sites.SourceChoice
import java.time.LocalDate
import java.time.LocalDateTime

/** The app's clips as [ClipRules] sees them. Pure but for the kept fingerprints. */
object ClipDeck {
    fun facts(c: Clip, work: Work? = null, pics: (String) -> Long? = PicHash::get): ClipFacts = ClipFacts(
        key = c.id, text = c.title, who = c.who, studio = work?.s.orEmpty(), tags = work?.tg.orEmpty(), dur = c.dur,
        ts = ClipFeed.parseDate(c.date)?.let { it.toEpochDay() * 86_400.0 + 43_200 } ?: 0.0,
        hash = if (c.thumb.isEmpty()) null else pics(c.thumb), height = if (c.w > 0 && c.h > 0) minOf(c.w, c.h) else 0,
    )

    fun lane(c: Clip): ClipLane = when (c.src) {
        ClipFeed.TRAILER, ClipFeed.STASH -> ClipLane.LIBRARY
        ClipFeed.GLIMPSE -> ClipLane.GLIMPSE
        ClipFeed.MOMENT -> ClipLane.MOMENT
        else -> ClipLane.ACCOUNTS
    }

    /** Its names on the screen and in the search, aliases too. */
    fun names(who: List<String>, byId: Map<String, Performer>): List<String> =
        who.mapNotNull { byId[it] }.flatMap { p -> listOf(p.name) + p.aliases.split(',').map { it.trim().removePrefix("=") } }.filter { it.isNotBlank() }.distinct()

    /** [clips] with every video once, and the other copies of each under the id of the one that is kept. Only the accounts repeat each other. */
    class Once(val clips: List<Clip>, val copies: Map<String, List<Clip>>)
    fun once(clips: List<Clip>, pics: (String) -> Long? = PicHash::get): Once {
        val mine = clips.filter { lane(it) == ClipLane.ACCOUNTS }
        val groups = ClipDupes.groups(mine.map { ClipDupes.Copy(facts(it, pics = pics), it.url, inLibrary = it.who.isNotEmpty()) }).filter { it.size > 1 }
        if (groups.isEmpty()) return Once(clips, emptyMap())
        val byId = mine.associateBy { it.id }
        val gone = groups.flatMapTo(HashSet()) { g -> g.drop(1).map { it.facts.key } }
        return Once(clips.filter { it.id !in gone }, groups.associate { g -> g[0].facts.key to g.drop(1).mapNotNull { byId[it.facts.key] } })
    }

    /** A mark of one copy is a mark of all of them, for the order of the feed. */
    fun together(marks: Map<String, ClipMark>, copies: Map<String, List<Clip>>): Map<String, ClipMark> {
        if (copies.isEmpty()) return marks
        val out = HashMap(marks)
        for ((id, l) in copies) {
            val all = (l.map { it.id } + id).mapNotNull { marks[it] }
            if (all.isNotEmpty()) out[id] = ClipMark(all.any { it.like }, all.any { it.save }, all.maxOf { it.seen }, all.maxOf { it.updated })
        }
        return out
    }

    /** A look of «لمحات» as a clip of the feed: only one with a short clip of its own and performers of the library. The feed's own gate still asks. */
    fun look(i: GlimpseRules.Item): Clip? = if (i.hit.clip.isEmpty() || i.who.isEmpty()) null else Clip(
        id = "gl:" + i.hit.page, url = i.hit.clip, thumb = i.hit.thumb, title = com.favlib.tv.sites.HitRules.display(i.hit.title), src = ClipFeed.GLIMPSE, who = i.who,
        handle = "", page = i.hit.page, headers = mapOf("Referer" to i.hit.site.base + "/", "User-Agent" to Sites.DESKTOP_UA),
    )
    fun lookFacts(h: SiteHit): String = SourceChoice.quality(h).let { q -> h.site.name + (if (q >= 720) " " + com.favlib.tv.watch.Browse.qualityLabel(q) else "") }

    // ---------- «خلاصة الأسبوع» ----------

    class Digest(val week: String, val clips: List<Clip>) { val seconds: Int get() = clips.sumOf { ClipDigest.length(ClipFacts("", dur = it.dur)) }.toInt() }

    /** This week's best of his performers that he missed; null on other days or when there is too little. */
    fun digest(input: FeedInput, now: LocalDateTime): Digest? {
        val week = ClipDigest.week(now) ?: return null
        val byId = input.performers.associateBy { it.id }
        val hers = input.performers.filter { it.fav || it.rating >= 4 }.mapTo(HashSet()) { it.id }
        val once = once(input.phone.filter { ClipFeed.allowed(it, byId, input.today) && it.id !in input.failed && lane(it) == ClipLane.ACCOUNTS && it.who.none(input.ignored::contains) }, input.pics)
        val marks = together(input.marks, once.copies)
        val aff = ClipTaste.sum(ClipFeed.affinity(input.phone, input.marks), input.signs)
        val items = once.clips.map { ClipDigest.Item(facts(it, pics = input.pics), ClipFeed.score(it, byId, marks, aff, emptyMap(), input.today, input.rated)) }
        val zone = java.time.ZoneId.systemDefault()
        // a clip carries a day, not an hour: the noon of today may still be ahead
        val keys = ClipDigest.pick(items, hers, marks.filterValues { it.seen > 0 }.keys, maxOf(now.atZone(zone).toEpochSecond().toDouble(), now.toLocalDate().toEpochDay() * 86_400.0 + 43_200))
        val at = once.clips.associateBy { it.id }
        return if (keys.isEmpty()) null else Digest(week, keys.mapNotNull { at[it] })
    }

    // ---------- «محفوظاتي» ----------

    class Shelf(val id: String, val title: String, val clips: List<Clip>)
    fun saved(input: FeedInput, by: ClipGroups.By): List<Shelf> {
        val works = input.works.associateBy { it.key }
        val byId = input.performers.associateBy { it.id }
        val l = ClipFeed.build(input.copy(tab = ClipTab.SAVED, focus = null, limit = 1_000))
        val at = l.associateBy { it.id }
        return ClipGroups.make(l.map { facts(it, it.workKey?.let(works::get), input.pics) }, by, names = names(l.flatMap { it.who }.distinct(), byId)).map { g ->
            Shelf(g.id, when {
                g.id.isEmpty() -> if (by == ClipGroups.By.WHO) "غيرها" else "بدون ${by.title}"
                by == ClipGroups.By.WHO -> byId[g.id]?.name ?: "غيرها"
                by == ClipGroups.By.TAG -> com.favlib.tv.sites.SiteTags.title(g.id)
                else -> ClipGroups.moodTitle(g.id)
            }, g.keys.mapNotNull { at[it] })
        }
    }

    // ---------- the work page ----------

    /** Clips of its performers that name it or are from around its release, and the trailers of her other works of that time. */
    fun around(w: Work, input: FeedInput, limit: Int = 20): List<Clip> {
        val byId = input.performers.associateBy { it.id }
        val works = input.works.associateBy { it.key }
        val l = once(ClipFeed.merged(input.works.filter { x -> x.key != w.key && x.who.any { it in w.who } }, input.phone.filter { c -> c.who.any { it in w.who } })
            .filter { it.id !in input.failed && ClipFeed.allowed(it, byId, input.today) }, input.pics).clips
        val at = l.associateBy { it.id }
        return ClipsAround.shelf(ClipMatch.target(w, w.p.ifEmpty { null }?.let(input.pics)), l.map { facts(it, it.workKey?.let(works::get), input.pics) }, names(w.who, byId), limit).mapNotNull { at[it] }
    }

    fun today(): LocalDate = LocalDate.now()
}
