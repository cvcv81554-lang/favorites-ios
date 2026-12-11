package com.favlib.tv.data

/**
 * Neutral demo library for automated screenshots in CI (emulator only).
 * Activated by launching MainActivity with `--ez demo true` on a TV that has no library yet.
 */
object DemoData {
    private val first = listOf("Alina", "Mira", "Lexa", "Nora", "Talia", "Vera", "Kira", "Zoe", "Elle", "Rina", "Sasha", "Dara")
    private val last = listOf("Vale", "Storm", "Rowe", "Lane", "Frost", "Wilde", "Hart", "Moon")
    private val countries = listOf("CZ", "UA", "RU", "US", "HU", "FR")
    private val studios = listOf("Studio North", "Velvet Films", "Atelier X", "Blue Room", "Lumen")

    fun snapshot(nowMs: Long = System.currentTimeMillis()): LibrarySnapshot {
        val performers = (0 until 48).map { i ->
            Performer(
                id = "demo-p$i",
                name = "${first[i % first.size]} ${last[(i / first.size + i) % last.size]}",
                rating = listOf(5.0, 4.5, 4.0, 3.5, 3.0, 0.0)[i % 6],
                fav = i % 3 == 0,
                photos = listOf("https://picsum.photos/seed/favtv$i/600/900"),
                birth = "${1996 + i % 7}-0${1 + i % 9}-1${i % 9}",
                country = countries[i % countries.size],
                tags = listOf("Natural", "Petite", "Brunette", "Blonde").take(1 + i % 3),
                views = (i * 7) % 40,
                status = if (i % 11 == 0) "retired" else "active",
                statusLabel = if (i % 11 == 0) "معتزلة" else "نشطة",
            )
        }
        val day = 86_400_000L
        val works = (0 until 240).map { i ->
            val offset = (i % 60) - 8                     // a few upcoming
            val t = nowMs - offset * day * 3
            val d = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US).format(java.util.Date(t))
            Work(
                key = "demo-w$i",
                t = "Scene ${i + 1}: ${listOf("Morning Light", "City Lights", "Weekend", "Golden Hour", "Blue Room")[i % 5]}",
                s = studios[i % studios.size],
                d = d, y = d.take(4),
                p = "https://picsum.photos/seed/favtvw$i/800/450",
                du = 1500 + (i % 9) * 120,
                r = if (i % 4 == 0) 4 else 0,
                seen = i % 3 == 0 && offset >= 0,
                q = i % 7 == 0,
                upc = offset < 0,
                who = listOf("demo-p${i % 48}", "demo-p${(i * 5 + 3) % 48}").distinct(),
            )
        }
        return LibrarySnapshot(rev = 1, generatedAt = nowMs, performers = performers, works = works, studios = studios.take(2))
    }
}

/** Launch options passed by the CI screenshot script (ignored in normal use). */
object DemoLaunch {
    @Volatile var active = false
    @Volatile var route: String? = null
}
