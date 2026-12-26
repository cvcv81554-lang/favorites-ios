package com.favlib.tv.data

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/**
 * Pure logic for TV-made library edits (tv/SYNC.md «Edit»): building them, applying them to a
 * snapshot and coalescing the pending queue. No Android types, so it is unit-tested on the JVM.
 */
object EditLogic {
    const val KIND_WORK = "work"
    const val KIND_PERFORMER = "performer"
    /** Discover: act = "add" | "dismiss" on a phone suggestion (tv/SYNC.md «Discover»). */
    const val KIND_SUGGESTION = "suggestion"

    fun suggestion(id: String, act: String, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_SUGGESTION, id, "act", JsonPrimitive(if (act == "add") "add" else "dismiss"), ts)

    fun newEdit(kind: String, key: String, field: String, value: JsonElement, ts: Long = System.currentTimeMillis()): Edit =
        Edit(id = UUID.randomUUID().toString(), ts = ts, kind = kind, key = key, set = mapOf(field to value))

    fun workSeen(key: String, seen: Boolean, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_WORK, key, "seen", JsonPrimitive(seen), ts)

    /** «شفته من زمان» ("old") or in a year. Alone in its edit: a phone that doesn't know `wo` leaves it pending instead of writing today. */
    fun workOld(key: String, wo: String, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_WORK, key, "wo", JsonPrimitive(wo), ts)

    fun workQueued(key: String, queued: Boolean, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_WORK, key, "q", JsonPrimitive(queued), ts)

    fun workRating(key: String, stars: Int, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_WORK, key, "r", JsonPrimitive(stars.coerceIn(0, 5)), ts)

    fun performerFav(id: String, fav: Boolean, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_PERFORMER, id, "fav", JsonPrimitive(fav), ts)

    fun performerRating(id: String, stars: Double, ts: Long = System.currentTimeMillis()) =
        newEdit(KIND_PERFORMER, id, "rating", JsonPrimitive(roundRating(stars)), ts)

    /** 0…5 in steps of 0.5 (0 = no rating). */
    fun roundRating(stars: Double): Double {
        if (stars.isNaN()) return 0.0
        return (Math.round(stars * 2.0) / 2.0).coerceIn(0.0, 5.0)
    }

    /** yyyy-MM-dd of [ms] in [tz] (the device zone by default). */
    fun day(ms: Long, tz: TimeZone = TimeZone.getDefault()): String {
        val f = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        f.timeZone = tz
        return f.format(Date(ms))
    }

    /** Noon of a day, for an edit that gives a work this day back. */
    fun noon(day: String, tz: TimeZone = TimeZone.getDefault()): Long =
        runCatching { SimpleDateFormat("yyyy-MM-dd HH", Locale.US).apply { timeZone = tz }.parse("$day 12")!!.time }.getOrDefault(System.currentTimeMillis())

    /** Applies [edits] in `ts` order. Returns the same instance when nothing changed. */
    fun applyAll(snap: LibrarySnapshot, edits: List<Edit>, tz: TimeZone = TimeZone.getDefault()): LibrarySnapshot {
        var out = snap
        for (e in edits.sortedBy { it.ts }) out = apply(out, e, tz)
        return out
    }

    /**
     * Applies one edit to every matching record. Unknown kinds/fields are ignored.
     * Returns the same instance when nothing changed (callers use identity to detect no-ops).
     */
    fun apply(snap: LibrarySnapshot, e: Edit, tz: TimeZone = TimeZone.getDefault()): LibrarySnapshot {
        return when (e.kind) {
            KIND_WORK -> {
                var changed = false
                val works = snap.works.map { w ->
                    if (w.key != e.key) {
                        w
                    } else {
                        val nw = applyToWork(w, e, tz)
                        if (nw != w) changed = true
                        nw
                    }
                }
                if (changed) snap.copy(works = works) else snap
            }
            KIND_PERFORMER -> {
                var changed = false
                val performers = snap.performers.map { p ->
                    if (p.id != e.key) {
                        p
                    } else {
                        val np = applyToPerformer(p, e)
                        if (np != p) changed = true
                        np
                    }
                }
                if (changed) snap.copy(performers = performers) else snap
            }
            // Hidden at once on the TV; stays hidden while pending (re-applied on every new snapshot).
            KIND_SUGGESTION -> {
                val left = snap.suggestions.filterNot { it.id == e.key }
                if (left.size != snap.suggestions.size) snap.copy(suggestions = left) else snap
            }
            else -> snap
        }
    }

    private fun applyToWork(w: Work, e: Edit, tz: TimeZone): Work {
        var out = w
        for ((field, value) in e.set) {
            val prim = value as? JsonPrimitive ?: continue
            when (field) {
                "seen" -> {
                    val seen = prim.booleanOrNull ?: continue
                    out = if (seen) {
                        out.copy(seen = true, wd = day(e.ts, tz), q = false)
                    } else {
                        out.copy(seen = false, wd = "", wo = "")
                    }
                }
                "wo" -> {
                    val wo = OldWatch.clean(prim.content)
                    if (wo.isEmpty()) continue
                    out = out.copy(seen = true, wd = "", wo = wo, q = false)
                }
                "q" -> {
                    val q = prim.booleanOrNull ?: continue
                    out = out.copy(q = q)
                }
                "r" -> {
                    val r = prim.doubleOrNull ?: continue
                    out = out.copy(r = Math.round(r).toInt().coerceIn(0, 5))
                }
            }
        }
        return out
    }

    private fun applyToPerformer(p: Performer, e: Edit): Performer {
        var out = p
        for ((field, value) in e.set) {
            val prim = value as? JsonPrimitive ?: continue
            when (field) {
                "fav" -> {
                    val fav = prim.booleanOrNull ?: continue
                    out = out.copy(fav = fav)
                }
                "rating" -> {
                    val r = prim.doubleOrNull ?: continue
                    out = out.copy(rating = roundRating(r))
                }
            }
        }
        return out
    }

    /**
     * Adds [e] to [pending], dropping older edits of the same record that set exactly the same fields
     * (the newest value wins anyway, so the phone never has to replay a toggle history).
     */
    fun coalesce(pending: List<Edit>, e: Edit): List<Edit> {
        val keys = e.set.keys
        // «شفته» and «شفته من زمان» answer the same question: an older answer must not come after a newer one
        fun same(o: Edit) = o.set.keys == keys || (e.kind == KIND_WORK && o.set.keys.all { it in SEEN } && keys.all { it in SEEN })
        return dropStale(pending, e.ts).filterNot { it.kind == e.kind && it.key == e.key && same(it) } + e
    }

    private val SEEN = setOf("seen", "wo")

    const val SUGGESTION_TTL_MS = 7L * 24 * 3600 * 1000

    /** Suggestion add/dismiss edits older than 7 days go: an old phone that never acks them mustn't keep them forever. */
    fun dropStale(pending: List<Edit>, now: Long = System.currentTimeMillis()): List<Edit> =
        if (pending.none { it.kind == KIND_SUGGESTION && now - it.ts > SUGGESTION_TTL_MS }) pending
        else pending.filterNot { it.kind == KIND_SUGGESTION && now - it.ts > SUGGESTION_TTL_MS }
}
