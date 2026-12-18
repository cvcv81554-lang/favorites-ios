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
fun siteHitPerformers(
    title: String,
    cast: List<String>,
    named: List<Performer>,
    matcher: PerformerMatcher = PerformerMatcher(named),
    /** false (free search on one site): no «found by her name» fallback — only names the result really carries. */
    fallbackAll: Boolean = true,
): List<String>? {
    val ids = named.map { it.id }.toHashSet()
    val cleanCast = cast.map { it.trim() }.filter { it.isNotEmpty() }
    if (cleanCast.isNotEmpty()) {
        val fromCast = matcher.match("", cleanCast).filter { it in ids }
        if (fromCast.isNotEmpty()) return fromCast
    }
    val fromTitle = matcher.match(title).filter { it in ids }
    if (fromTitle.isNotEmpty()) return fromTitle
    if (!fallbackAll) return null
    return if (cleanCast.isEmpty()) named.map { it.id } else null
}

// ── free search on one site («المواقع» → a chosen site) ─────────────────────────────────────────────

/** The text sent to the site: trimmed, single spaces, at most 100 characters; "" = nothing to search. */
fun manualSiteText(q: String): String = q.trim().replace(Regex("\\s+"), " ").take(100).trim()

/**
 * Free search is allowed for any text, except one that names a library performer who is not a confirmed adult
 * (same 18+ rule as every site search: a blocked or unknown birth date means no search).
 */
fun manualSiteAllowed(q: String, performers: List<Performer>, today: java.time.LocalDate = java.time.LocalDate.now(), matcher: PerformerMatcher = PerformerMatcher(performers)): Boolean =
    performersNamedIn(q, performers, matcher).none { isMinorBirth(it.birth, today) }

/**
 * Library performers a free-search result names (cast list or title), or null when it names one who is not a
 * confirmed adult (the result is left out). Results naming nobody of the library are kept with no names.
 */
fun manualHitPerformers(title: String, cast: List<String>, library: List<Performer>, matcher: PerformerMatcher, today: java.time.LocalDate = java.time.LocalDate.now()): List<String>? {
    val byId = library.associateBy { it.id }
    fun notAdult(id: String) = byId[id]?.let { isMinorBirth(it.birth, today) } != false
    // 18+ first, over the cast AND the title: the names below come from the cast alone when it names someone,
    // so a title naming a performer who is not a confirmed adult would slip through
    val cleanCast = cast.map { it.trim() }.filter { it.isNotEmpty() }
    if (matcher.match(title).any(::notAdult) || matcher.match("", cleanCast).any(::notAdult)) return null
    val ids = siteHitPerformers(title, cast, library, matcher, fallbackAll = false) ?: return emptyList()
    if (ids.any(::notAdult)) return null
    return ids
}

/**
 * Next result page appended without repeats ([key] = the video page). Returns the list and whether another page is
 * worth asking for (the site sent something new).
 */
fun <T> appendPage(old: List<T>, more: List<T>, key: (T) -> String): Pair<List<T>, Boolean> {
    val seen = old.mapTo(HashSet()) { key(it) }
    val fresh = more.filter { seen.add(key(it)) }
    return Pair(old + fresh, fresh.isNotEmpty())
}
