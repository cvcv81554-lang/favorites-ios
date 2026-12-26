package com.favlib.tv.ui.sites

import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.sites.SiteChannel
import com.favlib.tv.sites.SiteHit
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.Sites

/** CI screenshots only (no network, a neutral library): invented results of every kind. */
internal object DemoSites {
    val on: Boolean get() = DemoLaunch.active
    /** `--ez waves true`: the real search flow, each site answering late (the proof that a list he is in does not move). */
    val waves: Boolean get() = DemoLaunch.active && DemoLaunch.waves
    private val sites = listOf("eporner", "redtube", "xvideos", "hqporner")
    private val tags = listOf(listOf("blonde", "outdoor"), listOf("massage", "romantic"), listOf("office", "brunette", "glasses"), listOf("romantic", "natural"), listOf("outdoor", "story"))
    private val names = listOf("Morning Light", "City Lights Weekend", "Golden Hour by the Sea", "Blue Room Afternoon", "Garden House Story")

    fun follows() {
        if (SiteMarks.state.value.follows.isNotEmpty()) return
        for ((id, name) in listOf("redtube" to "Blue Room Studio", "eporner" to "Garden House"))
            Sites.byId(id)?.let { SiteMarks.follow(it, SiteChannel("https://demo.invalid/channels/" + name.lowercase().replace(' ', '-'), name)) }
    }

    suspend fun answer(site: String, text: String): List<SiteHit> {
        if (waves) sites.indexOf(site).let { if (it >= 0) kotlinx.coroutines.delay((it + 1) * 2_000L) }
        return of(site, text)
    }

    /** What one site «answers» to a search. */
    fun of(site: String, text: String): List<SiteHit> =
        hits(text).flatMap { h -> (listOf(h) + h.others).map { it.copy(others = emptyList()) } }.filter { it.site.id == site }

    fun hits(name: String): List<SiteHit> = (0 until 12).mapNotNull { i ->
        val seed = name.hashCode().toLong() * 31 + i
        fun hit(s: Int, q: Int) = Sites.byId(sites[(i + s) % 4])?.let { d ->
            SiteHit(d, "$name ${names[i % 5]} ${i + 1}", "https://demo.invalid/${name.hashCode()}/$i/$s", "https://picsum.photos/seed/favs$seed/640/360",
                if (i % 4 == 3) 480 else 1500 + i * 130, listOf(name), q = q, tags = tags[i % 5], sure = i % 6 != 5,
                clip = if (i % 2 == 0) "http://127.0.0.1:8000/demo.mp4" else "", stills = (1..4).map { "https://picsum.photos/seed/favs$seed-$it/640/360" })
        }
        hit(0, listOf(1080, 720, 2160, 0, 480)[i % 5])?.copy(others = if (i % 2 == 0) listOfNotNull(hit(1, 720), hit(2, 480)) else emptyList())
    }
}
