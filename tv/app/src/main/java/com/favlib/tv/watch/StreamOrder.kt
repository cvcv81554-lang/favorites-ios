package com.favlib.tv.watch

import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchPrefs
import java.util.Locale

// Stream ranking (port of FavCore rankStreams / smartOrder and App streamWhy).

/**
 * Ready first, then higher resolution (up to [maxRes]), then bigger. Keeps playable or external links, and
 * torrent-only streams (info-hash, no url) while Real-Debrid is connected ([rd]) — those play through RD.
 */
fun rankStreams(s: List<AddonStream>, maxRes: Int = 2160, rd: Boolean = RealDebrid.enabled): List<AddonStream> =
    s.filter { it.playable || it.externalUrl.isNotEmpty() || (rd && it.hash != null) }.sortedWith(Comparator { a, b ->
        when {
            a.playable != b.playable -> if (a.playable) -1 else 1
            a.cached != b.cached -> if (a.cached) -1 else 1
            else -> {
                val ra = if (a.resolution > maxRes) 0 else a.resolution
                val rb = if (b.resolution > maxRes) 0 else b.resolution
                if (ra != rb) rb.compareTo(ra) else b.bytes.compareTo(a.bytes)
            }
        }
    })

/**
 * Order by your preferences: allowed quality, size under the limit, ready-on-debrid first,
 * then add-ons whose links played before ([addonScore] 0…1), then the normal order.
 */
fun smartOrder(
    s: List<AddonStream>,
    maxRes: Int = 0,
    maxBytes: Long = 0,
    cachedFirst: Boolean = true,
    addonScore: Map<String, Double> = emptyMap(),
    rd: Boolean = RealDebrid.enabled,
    /** Link memory score per stream (see [LinkBook.score]); 0 = nothing known. */
    memory: (AddonStream) -> Int = { 0 },
): List<AddonStream> {
    val cap = if (maxRes > 0) maxRes else 100_000
    fun fits(x: AddonStream) = (maxBytes <= 0 || x.bytes == 0L || x.bytes <= maxBytes) && x.resolution <= cap
    val ranked = rankStreams(s, cap, rd).withIndex().toList()
    // computed once per stream (the comparator runs many times)
    val mem = HashMap<String, Int>()
    for (x in ranked) if (!mem.containsKey(x.value.id)) mem[x.value.id] = try { memory(x.value) } catch (e: Exception) { 0 }
    // iOS compares scores with a 0.15 threshold; that is not transitive (TimSort may throw), so use 0.15-wide buckets.
    fun bucket(x: AddonStream): Int = ((addonScore[x.addon] ?: 0.5) / 0.15).toInt()
    return try {
        ranked.sortedWith(Comparator { a, b ->
            val x = a.value
            val y = b.value
            val fx = fits(x)
            val fy = fits(y)
            val rx = if (x.resolution > cap) 0 else x.resolution
            val ry = if (y.resolution > cap) 0 else y.resolution
            val bx = bucket(x)
            val by = bucket(y)
            val mx = mem[x.id] ?: 0
            val my = mem[y.id] ?: 0
            val tx = LinkBook.tier(mx)
            val ty = LinkBook.tier(my)
            when {
                x.playable != y.playable -> if (x.playable) -1 else 1
                fx != fy -> if (fx) -1 else 1
                x.notCached != y.notCached -> if (!x.notCached) -1 else 1
                // links that really played before come first, links that failed go last (within the tier above)
                tx != ty -> ty.compareTo(tx)
                cachedFirst && x.cached != y.cached -> if (x.cached) -1 else 1
                rx != ry -> ry.compareTo(rx)
                bx != by -> by.compareTo(bx)
                mx != my -> my.compareTo(mx)
                else -> a.index.compareTo(b.index)
            }
        }).map { it.value }
    } catch (e: IllegalArgumentException) {
        ranked.map { it.value }
    }
}

/** Ordered with the synced watch prefs and add-on health. */
fun orderStreams(l: List<AddonStream>, prefs: WatchPrefs = Graph.watch.prefs.value): List<AddonStream> =
    smartOrder(
        l,
        maxRes = prefs.maxres,
        maxBytes = prefs.maxgb.toLong() * 1_073_741_824L,
        cachedFirst = prefs.cached,
        addonScore = AddonHealth.playScores(),
        memory = { LinkMemory.score(it) },
    )

/** Can play inside the app: a direct link, or a torrent while Real-Debrid is connected. */
fun canPlay(s: AddonStream): Boolean = s.playable || (RealDebrid.enabled && s.hash != null)

fun resLabel(r: Int): String = when {
    r >= 2160 -> "4K"
    r > 0 -> "${r}p"
    else -> ""
}

fun fmtBytes(b: Long): String {
    if (b <= 0) return ""
    val gb = b / 1_073_741_824.0
    return if (gb >= 1) String.format(Locale.US, "%.1f GB", gb) else String.format(Locale.US, "%d MB", b / 1_048_576L)
}

/** «4K · 2.1 GB · جاهز» */
fun qualityLabel(s: AddonStream): String =
    listOf(resLabel(s.resolution), fmtBytes(s.bytes), if (s.cached) "جاهز" else "").filter { it.isNotEmpty() }.joinToString(" · ")

/** Why is this link first? (explains the order) */
fun streamWhy(s: AddonStream): String {
    val r = ArrayList<String>()
    if (s.cached) r.add("جاهز على الديبريد")
    else if (RealDebrid.enabled && s.hash != null) r.add("يشتغل من حسابك بالريل ديبريد")
    if (s.resolution > 0) r.add(resLabel(s.resolution))
    if (Graph.watch.prefs.value.maxgb > 0 && s.bytes > 0) r.add("حجم ضمن حدّك")
    if (LinkMemory.workedBefore(s)) r.add("اشتغل معك قبل")
    val sc = AddonHealth.playScores()[s.addon]
    if (sc != null && sc >= 0.7) r.add("إضافة روابطها تشتغل")
    return "ليش أول: " + (if (r.isEmpty()) "أعلى ترتيب" else r.joinToString(" · "))
}
