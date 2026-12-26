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
    /** Public sample videos (Google's test bucket) — neutral trailers for screenshots. */
    private val samples = listOf(
        "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
        "https://www.w3schools.com/html/mov_bbb.mp4",
        "https://samplelib.com/lib/preview/mp4/sample-5s.mp4",
        "https://samplelib.com/lib/preview/mp4/sample-10s.mp4",
        "https://www.w3schools.com/html/movie.mp4",
    )

    fun snapshot(nowMs: Long = System.currentTimeMillis()): LibrarySnapshot {
        val performers = (0 until 48).map { i ->
            Performer(
                id = "demo-p$i",
                name = "${first[i % first.size]} ${last[(i / first.size + i) % last.size]}",
                rating = listOf(5.0, 4.5, 4.0, 3.5, 3.0, 0.0)[i % 6],
                fav = i % 3 == 0,
                photos = List(if (i < 6) 4 else 1) { n -> "https://picsum.photos/seed/favtv$i${if (n == 0) "" else "-$n"}/600/900" },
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
                t = "Scene ${i + 1}: ${listOf("Morning Light", "City Lights", "Weekend", "Golden Hour by the Sea with the Whole Crew", "Blue Room")[i % 5]}",
                s = studios[i % studios.size],
                d = d, y = d.take(4),
                p = "https://picsum.photos/seed/favtvw$i/800/450",
                du = 1500 + (i % 9) * 120,
                r = if (i % 4 == 0) 4 else 0,
                seen = i % 3 == 0 && offset >= 0,
                wo = if (i % 21 == 0) "old" else if (i % 15 == 0) "2021" else "",
                wd = if (i % 21 == 0 || i % 15 == 0) "" else if (i % 3 == 0) java.time.LocalDate.now().minusDays(70L + i % 200).toString() else "",
                q = i % 7 == 0,
                upc = offset < 0,
                who = listOf("demo-p${i % 48}", "demo-p${(i * 5 + 3) % 48}").distinct(),
                tr = if (i % 8 == 0) samples[(i / 8) % samples.size] else "",
            )
        }
        return LibrarySnapshot(rev = 1, generatedAt = nowMs, performers = performers, works = works, studios = studios.take(2),
            smart = listOf(
                SmartList("demo-s1", "قصيرة وعالية", "works", works.filterIndexed { i, _ -> i % 9 == 2 }.map { it.key }, 27),
                SmartList("demo-s2", "شقراوات", "performers", performers.filter { "Blonde" in it.tags || it.rating >= 4.5 }.map { it.id }, 16),
                SmartList("demo-s3", "سهرة الخميس", "works", works.take(40).map { it.key }, 40),
            ))
    }

    /** Site videos he watched and rated, as works (invented titles, neutral pictures). */
    fun siteWorks(now: Long = System.currentTimeMillis()): com.favlib.tv.sites.SiteData {
        val names = snapshot(now).performers.associate { it.id to it.name }
        val day = 86_400_000L
        var d = com.favlib.tv.sites.SiteData()
        listOf("Rooftop Evening", "Rain on the Window", "Train to the Coast", "Lemon Trees", "Late Checkout", "Empty Theatre", "First Snow").forEachIndexed { i, t ->
            val id = "demo-p${if (i < 3) 0 else i * 3}"
            val at = now / day * day - (i * 3 + 1) * day
            val page = "https://demo.invalid/watched/$i"
            val h = com.favlib.tv.sites.SiteHit(com.favlib.tv.sites.Sites.byId(listOf("eporner", "redtube", "xvideos", "hqporner")[i % 4]) ?: return@forEachIndexed,
                if (i == 6) t else "${names[id]} $t", page, "https://picsum.photos/seed/favsite$i/800/450", 1300 + i * 260)
            val rules = com.favlib.tv.sites.SiteWorkRules
            d = rules.setWork(d, h, if (i == 6) emptyList() else listOf(id), if (i == 5) 0 else at, null, at)
            if (i != 5) d = rules.setWatched(d, page, true, at, at)
            if (i % 2 == 0 || i == 5) d = rules.rate(d, page, 3.5 + (i % 4) / 2.0, at)
        }
        return d
    }

    /** Invented private marks on invented works. */
    fun fx(now: Long = System.currentTimeMillis()): FxMap {
        val day = 86_400_000L
        var m: FxMap = emptyMap()
        for (i in listOf(0, 9, 12, 21, 33, 48, 60)) for (k in 0..(i * 5) % 4) m = FxRules.add(m, "demo-w$i", if (k == 0 && i % 21 == 0) FxRules.UNDATED else now - (k * 17L + i + 1) * day, emptyList(), now)
        return m
    }

    /** Invented takes: worth another time, how much, what he liked, and where two of the marks were. */
    fun takes(fx: FxMap, now: Long = System.currentTimeMillis()): TakeMap {
        var m: TakeMap = emptyMap()
        for ((i, k) in fx.keys.withIndex()) {
            m = TakeRules.set(m, listOf(k), TakeRules.HEAT, (3.0 + (i % 5) / 2.0).toString(), now)
            for ((j, t) in FxRules.times(fx, listOf(k)).filter(FxRules::dated).withIndex()) {
                m = TakeRules.set(m, listOf(k), TakeRules.spot(t), "${600 + i * 130 + j * 40}|w:$k", now)
                m = TakeRules.set(m, listOf(k), TakeRules.minutes(t), (9 + i * 3 + j).toString(), now)
            }
        }
        for (i in listOf(3, 6, 12, 15)) m = TakeRules.set(m, listOf("demo-w$i"), TakeRules.REDO, "1", now)
        return m
    }

    /** Invented stories (no feed is asked in demo mode). */
    fun news(now: Long = System.currentTimeMillis()): List<com.favlib.tv.ui.news.NewsItem> = listOf(
        "Alina Vale Wins Performer of the Year at the Annual Awards" to "She thanked her team on stage and said a new series with Studio North starts in spring.",
        "Mira Storm Signs Exclusive Contract With Velvet Films" to "The two-year contract begins in January. Her first title is planned for March.",
        "Nora Lane Returns After Two Years Away" to "In a long interview she talks about the break and what comes next.",
        "Lexa Rowe Interview: Ten Years in Front of the Camera" to "Favourite sets, long days, and the advice she gives newcomers.",
        "Alina Vale to Appear at the Winter Expo" to "Meet her at the main hall on Friday and Saturday.",
        "Atelier X Opens a New Studio by the Sea" to "The studio plans a dozen productions there next year.",
    ).mapIndexed { i, (t, s) -> com.favlib.tv.ui.news.NewsItem(t, "https://demo.invalid/news/$i", now - (i * 9L + 1) * 3_600_000, listOf("Daily Set", "Studio News")[i % 2], s, "https://picsum.photos/seed/favnews$i/800/450") }

    /** A few neutral «accounts» clips (as the phone would send) for the clips screen in CI. */
    fun clips(): List<Clip> = (0 until 6).map { i ->
        Clip(
            id = "demo-c$i",
            url = samples[i % samples.size],
            thumb = "https://picsum.photos/seed/favtvc$i/450/800",
            title = listOf("Behind the scenes", "Studio day", "Golden hour", "On set", "Morning", "Q&A")[i],
            src = listOf("x", "instagram", "bluesky")[i % 3],
            who = listOf("demo-p${i * 3}"),
            handle = "demo_account$i",
        )
    }
}

/** Launch options passed by the CI screenshot script (ignored in normal use). */
object DemoLaunch {
    /** Any app may send the demo intent: on a real TV it would put demo data into his library and moments. */
    val emulator: Boolean get() = android.os.Build.HARDWARE in setOf("ranchu", "goldfish")
    @Volatile var active = false
    @Volatile var waves = false
    @Volatile var route: String? = null
}
