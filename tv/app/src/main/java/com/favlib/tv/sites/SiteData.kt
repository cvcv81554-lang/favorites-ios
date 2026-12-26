@file:OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)

package com.favlib.tv.sites

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.Serializable

/** One entry of [SiteData]: nothing is ever deleted, only turned off with a newer stamp. */
interface Stamped { val on: Boolean; val ts: Long }

/** «شفته»، «أخفه»، «مو لها»، «لا تقترح لي هذا». */
@Serializable
data class SiteMark(override val on: Boolean = true, override val ts: Long = 0,
                    @EncodeDefault(EncodeDefault.Mode.NEVER) val title: String = "") : Stamped

/** «للمشاهدة» / «المحفوظة» for a site video: enough to show and play it. */
@Serializable
data class SavedMark(override val on: Boolean = true, override val ts: Long = 0, val site: String = "", val title: String = "", val thumb: String = "",
                     val dur: Int = 0, val q: Int = 0, val who: List<String> = emptyList(),
                     /** The dead page this one took the place of ([Rescue]). */ @EncodeDefault(EncodeDefault.Mode.NEVER) val was: String = "",
                     /** The height it got when it took the place of a worse copy that still plays ([Upgrades]); -1 = he took the old one back: never again. */
                     @EncodeDefault(EncodeDefault.Mode.NEVER) val up: Int = 0) : Stamped

/**
 * A site video he watched or rated, as a work ([SiteWorkRules]). [at]: last watched. [also]: the same video on other pages. [wk]: the library
 * work it is, [wkAt]: when the phone gave that work the date and the stars.
 */
@Serializable
data class WorkMark(override val on: Boolean = true, override val ts: Long = 0, val title: String = "", val site: String = "", val thumb: String = "", val dur: Int = 0,
                    val who: List<String> = emptyList(), @EncodeDefault(EncodeDefault.Mode.NEVER) val also: List<String> = emptyList(),
                    @EncodeDefault(EncodeDefault.Mode.NEVER) val at: Long = 0, @EncodeDefault(EncodeDefault.Mode.NEVER) val wk: String = "",
                    @EncodeDefault(EncodeDefault.Mode.NEVER) val wkAt: Long = 0,
                    /** As in [SavedMark]. */ @EncodeDefault(EncodeDefault.Mode.NEVER) val was: String = "", @EncodeDefault(EncodeDefault.Mode.NEVER) val up: Int = 0,
                    /** «شفته من زمان» ("old" or a year) and when he said so: a watch after it has its day, one before it has none. */
                    @EncodeDefault(EncodeDefault.Mode.NEVER) val wo: String = "", @EncodeDefault(EncodeDefault.Mode.NEVER) val woAt: Long = 0) : Stamped {
    /** The stamp of [wo], 0 = he didn't say it. */
    internal val old: Long get() = if (com.favlib.tv.data.OldWatch.clean(wo).isEmpty()) 0 else woAt
}
/** A video that got a better copy: [page] in place of [was], [q] pixels, since [at]. */
data class SiteUpgrade(val page: String, val was: String, val q: Int, val at: Long)
/** His stars for a site video. */
@Serializable
data class RateMark(override val on: Boolean = true, override val ts: Long = 0, @EncodeDefault(EncodeDefault.Mode.NEVER) val r: Double = 0.0) : Stamped

/** A channel or studio of a site he follows. */
@Serializable
data class FollowMark(override val on: Boolean = true, override val ts: Long = 0, val title: String = "", val site: String = "", val thumb: String = "") : Stamped

/**
 * What he did with site videos, on the disk and in `/v1/state` (`siteData`, tv/SYNC.md v3). Keys: the video's page;
 * «performer|page» in [notHer]; `w:<work>`, `p:<performer>`, `s:<suggestion>` in [ignored].
 */
@Serializable
data class SiteData(
    val saved: Map<String, SavedMark> = emptyMap(),
    val seen: Map<String, SiteMark> = emptyMap(),
    val hidden: Map<String, SiteMark> = emptyMap(),
    val notHer: Map<String, SiteMark> = emptyMap(),
    val ignored: Map<String, SiteMark> = emptyMap(),
    val played: List<SitePlayed> = emptyList(),
    /** `<site id>|<channel page>` */ @EncodeDefault(EncodeDefault.Mode.NEVER) val follows: Map<String, FollowMark> = emptyMap(),
    /** Watched site videos as works, and his stars for them. Keys: the page. */
    @EncodeDefault(EncodeDefault.Mode.NEVER) val works: Map<String, WorkMark> = emptyMap(),
    @EncodeDefault(EncodeDefault.Mode.NEVER) val rated: Map<String, RateMark> = emptyMap(),
) {
    val isEmpty: Boolean get() = works.isEmpty() && rated.isEmpty() && follows.isEmpty() && saved.isEmpty() && seen.isEmpty() && hidden.isEmpty() && notHer.isEmpty() && ignored.isEmpty() && played.isEmpty()
}

/** The merge rules of `siteData`: pure, the same on both sides. */
object SiteMerge {
    const val SAVED = 500
    const val SEEN = 6_000
    const val HIDDEN = 2_000
    const val NOT_HER = 2_000
    const val IGNORED = 2_000
    const val PLAYED = 1_000
    const val FOLLOWS = 200
    const val WORKS = 5_000
    private const val DAY = 24 * 3600_000L

    /** Larger `ts` wins, a tie keeps the one that is on. */
    internal fun wins(new: Stamped, old: Stamped?): Boolean = old == null || new.ts > old.ts || (new.ts == old.ts && new.on && !old.on)

    fun <T : Stamped> marks(local: Map<String, T>, remote: Map<String, T>, max: Int): Map<String, T> {
        val out = LinkedHashMap(local)
        for ((k, r) in remote) if (k.isNotBlank() && wins(r, out[k])) out[k] = r
        return cap(out, max)
    }
    /** `works`: what only one side knows of a video is not lost with the older entry. */
    private fun works(local: Map<String, WorkMark>, remote: Map<String, WorkMark>): Map<String, WorkMark> {
        val out = LinkedHashMap(local)
        for ((k, r) in remote) {
            if (k.isBlank()) continue
            val mine = out[k]
            if (mine == null) out[k] = r
            else if (wins(r, mine)) out[k] = SiteWorkRules.join(r, mine, k)
            else if (r.woAt > mine.woAt) out[k] = mine.copy(wo = r.wo, woAt = r.woAt)   // «من زمان» has a stamp of its own
        }
        return cap(out, WORKS)
    }

    /**
     * The kept videos as shown. Both devices may have replaced the same dead page, each by another copy: only one of them stays
     * (the smaller address, so both choose the same one).
     */
    fun kept(m: Map<String, SavedMark>): List<Map.Entry<String, SavedMark>> {
        val on = m.entries.filter { it.value.on }
        val one = on.filter { it.value.was.isNotEmpty() }.groupBy { it.value.was }.mapValues { (_, l) -> l.minOf { it.key } }
        return on.filter { e -> e.value.was.isEmpty() || one[e.value.was] == e.key }.sortedByDescending { it.value.ts }
    }

    /**
     * [old] is gone from its site and [new] is the same video: the old entry is turned off, the new one takes its place in the
     * list (its time) and its history.
     */
    fun replace(d: SiteData, old: String, page: String, new: SavedMark, now: Long): SiteData {
        val o = d.saved[old]
        val seen = d.seen[old]?.takeIf { it.on }
        val already = d.saved.values.any { it.on && it.was == old }
        val saved = if (o?.on != true) d.saved else {
            val ts = d.saved[page]?.let { if (it.ts >= o.ts) it.ts + 1 else null } ?: o.ts
            d.saved + (old to o.copy(on = false, ts = maxOf(now, o.ts + 1))) + if (already) emptyMap() else mapOf(page to new.copy(on = true, ts = ts, who = new.who.ifEmpty { o.who }, was = old))
        }
        val done = d.copy(saved = saved, seen = if (seen == null) d.seen else d.seen + (page to SiteMark(true, maxOf(now, (d.seen[page]?.ts ?: 0) + 1))))
        return SiteWorkRules.replace(done, old, page, new, now)
    }

    // ── a better copy ([com.favlib.tv.watch.UpgradeRules]) ──

    /**
     * [old] still plays and [new] is the same video in a better picture: it takes the place, the stars and the marks; the old page stays one
     * of its pages (`also`), for the other device and for the way back.
     */
    fun upgrade(d: SiteData, old: SiteHit, who: List<String>, new: SiteHit, q: Int, now: Long): SiteData {
        val r = replace(SiteWorkRules.setWork(d, old, who, 0, null, now), old.page, new.page, SavedMark(true, 0, new.site.id, new.title, new.thumb, new.durSec, q), now)
        val saved = r.saved[new.page]?.takeIf { it.on && it.was == old.page }?.let { r.saved + (new.page to it.copy(up = q)) } ?: r.saved
        val works = r.works[new.page]?.takeIf { it.on }?.let { m ->
            // the record was on another page of it: the way back needs one for the old page itself
            val back = if (old.page in r.works) emptyMap() else mapOf(old.page to WorkMark(false, now, old.title, old.site.id, old.thumb, old.durSec))
            r.works + (new.page to m.copy(up = q, was = old.page)) + back
        } ?: r.works
        return r.copy(saved = saved, works = works)
    }
    /** Is this page a better copy the app put in? */
    fun upgraded(d: SiteData, page: String): SiteUpgrade? {
        val w = d.works[page]; val v = d.saved[page]
        val (was, q) = when {
            w != null && w.on && w.up > 0 && w.was.isNotEmpty() -> w.was to w.up
            v != null && v.on && v.up > 0 && v.was.isNotEmpty() -> v.was to v.up
            else -> return null
        }
        val at = maxOf(d.works[was]?.takeIf { !it.on }?.ts ?: 0L, d.saved[was]?.takeIf { !it.on }?.ts ?: 0L)
        return if (at > 0) SiteUpgrade(page, was, q, at) else null
    }
    fun upgrades(d: SiteData): Map<String, SiteUpgrade> =
        (d.works.filterValues { it.on && it.up > 0 }.keys + d.saved.filterValues { it.on && it.up > 0 }.keys).mapNotNull { upgraded(d, it) }.associateBy { it.page }
    /** Not to be replaced: he took the old one back once. */
    fun keepsOld(d: SiteData, page: String) = d.works[page]?.up == -1 || d.saved[page]?.up == -1

    /** «رجّع القديمة»: the old page takes its place back and is never replaced again. */
    fun undoUpgrade(d: SiteData, page: String, now: Long): SiteData {
        val u = upgraded(d, page) ?: return d
        val n = d.saved[page]?.takeIf { it.on }
        val o = d.saved[u.was]
        val saved = if (n == null || o == null) d.saved else
            d.saved + (page to n.copy(on = false, ts = maxOf(now, n.ts + 1), up = 0)) + (u.was to o.copy(on = true, ts = maxOf(now, o.ts + 1), up = -1))
        val works = d.works[page]?.takeIf { it.on }?.let { w ->
            val off = w.copy(on = false, ts = maxOf(now, w.ts + 1), up = 0)
            val src = d.works[u.was]
            val back = w.copy(title = src?.title ?: o?.title ?: w.title, site = src?.site ?: o?.site ?: w.site, thumb = src?.thumb ?: o?.thumb ?: w.thumb, dur = src?.dur ?: o?.dur ?: w.dur,
                was = "", up = -1, also = (SiteWorkRules.family(d, listOf(page)) - u.was).sorted(), ts = maxOf(off.ts, (src?.ts ?: 0L) + 1))
            d.works + (page to off) + (u.was to back)
        } ?: d.works
        val seen = if (d.seen[page]?.on == true && d.seen[u.was]?.on != true) d.seen + (u.was to SiteMark(true, maxOf(now, (d.seen[u.was]?.ts ?: 0L) + 1))) else d.seen
        return d.copy(saved = saved, works = works, seen = seen)
    }

    /** The newest [max] by `ts` (the key decides between equal stamps, so both sides keep the same ones). */
    fun <T : Stamped> cap(m: Map<String, T>, max: Int): Map<String, T> {
        if (m.size <= max) return m
        val keep = m.entries.sortedWith(compareByDescending<Map.Entry<String, T>> { it.value.ts }.thenBy { it.key }).take(max).mapTo(HashSet()) { it.key }
        return m.filterKeys { it in keep }
    }

    /** One play per page and (UTC) day: the longer watched wins. Oldest first. */
    fun played(local: List<SitePlayed>, remote: List<SitePlayed>, max: Int = PLAYED): List<SitePlayed> {
        val by = LinkedHashMap<String, SitePlayed>()
        for (p in local + remote) {
            if (p.page.isBlank()) continue
            val k = playKey(p)
            val o = by[k]
            if (o == null || p.watched > o.watched || (p.watched == o.watched && p.at > o.at)) by[k] = p
        }
        return by.values.sortedWith(compareBy<SitePlayed> { it.at }.thenBy { it.page }).takeLast(max)
    }
    fun playKey(p: SitePlayed) = "${p.at / DAY}|${p.page}"

    fun merge(a: SiteData, b: SiteData) = SiteData(
        marks(a.saved, b.saved, SAVED), marks(a.seen, b.seen, SEEN), marks(a.hidden, b.hidden, HIDDEN),
        marks(a.notHer, b.notHer, NOT_HER), marks(a.ignored, b.ignored, IGNORED), played(a.played, b.played),
        marks(a.follows, b.follows, FOLLOWS), works(a.works, b.works), marks(a.rated, b.rated, WORKS),
    )

    /** What of [ours] the peer needs: [asked] (section + key, see [keys]) or everything, minus what [theirs] already has the same. */
    internal fun give(ours: SiteData, theirs: SiteData?, asked: Set<String>?): SiteData {
        fun <T : Stamped> pick(name: String, mine: Map<String, T>, sent: Map<String, T>?): Map<String, T> = mine.filter { (k, v) ->
            val s = sent?.get(k)
            if (s != null) s.ts != v.ts || s.on != v.on else asked == null || "$name:$k" in asked
        }
        val had = theirs?.played?.associateBy { playKey(it) }.orEmpty()
        return SiteData(
            pick("saved", ours.saved, theirs?.saved), pick("seen", ours.seen, theirs?.seen), pick("hidden", ours.hidden, theirs?.hidden),
            pick("notHer", ours.notHer, theirs?.notHer), pick("ignored", ours.ignored, theirs?.ignored),
            ours.played.filter { p -> val s = had[playKey(p)]; if (s != null) s.watched < p.watched else asked == null || "played:" + playKey(p) in asked },
            pick("follows", ours.follows, theirs?.follows), pick("works", ours.works, theirs?.works), pick("rated", ours.rated, theirs?.rated),
        )
    }

    /** «section:key» of every entry of [b] that is not the same in [a]: what a change on this TV touched. */
    internal fun changed(a: SiteData, b: SiteData): Set<String> {
        val out = LinkedHashSet<String>()
        fun <T : Stamped> diff(name: String, x: Map<String, T>, y: Map<String, T>) { if (x !== y) for ((k, v) in y) if (x[k] != v) out += "$name:$k" }
        diff("saved", a.saved, b.saved); diff("seen", a.seen, b.seen); diff("hidden", a.hidden, b.hidden)
        diff("notHer", a.notHer, b.notHer); diff("ignored", a.ignored, b.ignored); diff("follows", a.follows, b.follows)
        diff("works", a.works, b.works); diff("rated", a.rated, b.rated)
        if (a.played !== b.played) { val had = a.played.toHashSet(); for (p in b.played) if (p !in had) out += "played:" + playKey(p) }
        return out
    }
}
