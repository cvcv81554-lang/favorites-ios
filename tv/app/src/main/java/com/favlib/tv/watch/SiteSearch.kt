package com.favlib.tv.watch

import com.favlib.tv.data.Performer

// Who a typed search and a site result are about (the search screen's «المواقع» tab). Pure, JVM-tested in SiteSearchTest.

/**
 * Library performers the search text names: whole words of her name or a strong alias (strict matcher), or the whole
 * text equal to her name. Substrings never count («Anna» is not named by «Annabelle Rose»).
 * Includes minors on purpose: the caller refuses any site search that names one.
 */
fun performersNamedIn(q: String, performers: List<Performer>, matcher: PerformerMatcher = PerformerMatcher(performers)): List<Performer> {
    val nq = normTitle(watchFold(q))
    if (nq.isEmpty()) return emptyList()
    val byId = LinkedHashMap<String, Performer>()
    for (p in performers) if (p.id.isNotEmpty() && p.name.isNotBlank() && !byId.containsKey(p.id)) byId[p.id] = p
    val out = LinkedHashMap<String, Performer>()
    for (id in matcher.match(q)) byId[id]?.let { out[id] = it }
    // short / common names the matcher keeps for exact cast entries only: the whole text must be her name
    for (p in byId.values) if (!out.containsKey(p.id) && normTitle(watchFold(p.name)) == nq) out[p.id] = p
    return out.values.toList()
}

/**
 * The ids of [named] a site result is about: its cast list first (the reference when the site gives one), then its
 * title. A result whose cast names none of them is not theirs (null: leave it out). No cast and no name in the title:
 * all of [named] (the site found it searching their names).
 */
fun siteHitPerformers(title: String, cast: List<String>, named: List<Performer>, matcher: PerformerMatcher = PerformerMatcher(named)): List<String>? {
    val ids = named.map { it.id }.toHashSet()
    val cleanCast = cast.map { it.trim() }.filter { it.isNotEmpty() }
    if (cleanCast.isNotEmpty()) {
        val fromCast = matcher.match("", cleanCast).filter { it in ids }
        if (fromCast.isNotEmpty()) return fromCast
    }
    val fromTitle = matcher.match(title).filter { it in ids }
    if (fromTitle.isNotEmpty()) return fromTitle
    return if (cleanCast.isEmpty()) named.map { it.id } else null
}
