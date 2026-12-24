package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.watch.PerformerMatcher
import com.favlib.tv.watch.isMinorBirth
import com.favlib.tv.watch.manualHitPerformers
import java.time.LocalDate

/**
 * The adult rule for results nobody asked a name for («مثل هذا», followed channels, «لمحات»): a video naming a performer of the
 * library who is not a confirmed adult is out, and one naming nobody known is out when anything about it hints at youth.
 * Pure (SiteGateTest); FavCore `SiteStranger` is the same.
 */
class SiteGate(private val library: List<Performer>, private val today: LocalDate = LocalDate.now()) {
    private val adults = library.filter { !isMinorBirth(it.birth, today) }.mapTo(HashSet()) { it.id }
    private val matcher = PerformerMatcher(library, strictAliases = true)

    /** Its performers in the library, empty = none of them; null = not allowed. */
    fun who(h: SiteHit): List<String>? {
        if (Match.isExcluded(h.title) || HitRules.offTopic(h.title) || minor(h.title)) return null
        val ids = manualHitPerformers(h.title, h.names + h.weak, library, matcher, today) ?: return null
        val proven = manualHitPerformers(h.title, h.names, library, matcher, today) ?: return null
        if (ids.isEmpty() && young(h.title + " | " + h.weak.joinToString(" | "))) return null
        return proven
    }
    fun adult(id: String) = id in adults

    companion object {
        private val MINOR = Regex("""(?i)\b(?:under ?age[dr]?|minors?|pre ?teens?|jail ?bait|lolit\w*|(?:[1-9]|1[0-7])[ -]?(?:yo|y/?o|years?[ -]old|year[ -]old))\b""")
        private val YOUNG = Regex("""(?i)\b(?:teen\w*|young\w*|school ?girls?|schoolgirl\w*|high ?school|barely legal|18[ -]?(?:yo|y/?o|years?|year)|just turned|girl ?scouts?|babysitter|virgins?)\b""")
        fun minor(s: String) = MINOR.containsMatchIn(s)
        fun young(s: String) = MINOR.containsMatchIn(s) || YOUNG.containsMatchIn(s)
    }
}
