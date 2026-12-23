package com.favlib.tv

import androidx.test.core.app.ApplicationProvider
import com.favlib.tv.data.*
import com.favlib.tv.sites.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30], application = android.app.Application::class)
class LiveSitesTest {
    private val names = listOf("Mia Malkova", "Angela White", "Abella Danger")
    private fun setup() {
        val snap = MutableStateFlow(LibrarySnapshot(performers = listOf(Performer("a", names[0], birth = "1992-07-01", fav = true, rating = 5.0))))
        Graph.library = java.lang.reflect.Proxy.newProxyInstance(javaClass.classLoader, arrayOf(LibraryRepo::class.java)) { _, m, _ ->
            if (m.name == "getSnapshot") snap else null } as LibraryRepo
        Sites.init(ApplicationProvider.getApplicationContext())
    }
    private fun say(s: String) = println("LIVE $s")
    private fun one(s: String) = s.replace(Regex("\\s+"), " ")
    private suspend fun raw(u: String) = Sites.fetchRaw(u, maxBytes = 2L * 1024 * 1024)

    private suspend fun numbers(tag: String, d: SiteDef) {
        for (n in names) {
            val hits = withTimeoutOrNull(40_000) { runCatching { Sites.searchForTest(d, n) }.getOrNull() } ?: emptyList()
            val slug = n.lowercase()
            val right = hits.filter { h -> slug in h.title.lowercase() || h.names.any { it.equals(n, true) } || slug.replace(' ', '-') in h.page.lowercase() }
            say("NUM $tag [$n] n=${hits.size} right=${right.size} dur=${hits.count { it.durSec > 0 }} full=${right.count { it.durSec >= 1080 }} q=${hits.count { it.q >= 720 }} thumb=${hits.count { it.thumb.isNotEmpty() }} clip=${hits.count { it.clip.isNotEmpty() }}")
            if (n == names[1]) {
                val pick = (right.sortedByDescending { it.durSec }.take(2) + right.take(1)).distinct()
                for (h in pick) {
                    val f = withTimeoutOrNull(30_000) { SiteFacts.read(h) }
                    val q = withTimeoutOrNull(30_000) { runCatching { Extract.quick(h.page) }.getOrNull() }
                    val u = q?.media?.url
                    val ok = if (u == null) "-" else withTimeoutOrNull(20_000) { runCatching {
                        q.media!!.client().newCall(okhttp3.Request.Builder().url(u).apply { q.media!!.headers.forEach { (k, v) -> header(k, v) } }.header("Range", "bytes=0-1000").build()).execute().use { it.code.toString() + ":" + it.header("Content-Type") }
                    }.getOrElse { it.javaClass.simpleName } }
                    say("PLAY $tag sec=${h.durSec}/${f?.d} best=${f?.h} cast=${f?.cast?.take(4)} media=${u != null} ${q?.media?.quality}p hls=${q?.media?.hls} http=$ok ${q?.diag}")
                }
            }
        }
    }

    @Test fun hosts() = runBlocking(Dispatchers.IO) {
        setup()
        val gate = Semaphore(10)
        CAND.distinct().filter { Sites.byHost(it) == null && it !in UserSites.READY }.map { h -> async { gate.withPermit {
            val r = withTimeoutOrNull(110_000) { runCatching { UserSites.examine(h, names) }.getOrNull() }
            say("HOST $h ${r?.test ?: "TIMEOUT"} base=${r?.base} kvs=${r?.kvs} star=${r?.performer} search=${r?.search} link=${r?.link}")
            r?.def()?.let { numbers(h, it) }
            Unit
        } } }.awaitAll()
        Unit
    }

    /** Built-in ones, and the markup of their pages: tags, uploader, related list. */
    @Test fun builtin() = runBlocking(Dispatchers.IO) {
        setup()
        val gate = Semaphore(6)
        Sites.builtin.map { d -> async { gate.withPermit {
            numbers("=" + d.id, d)
            val info = Sites.javaClass.getDeclaredField("lastInfo").apply { isAccessible = true }.get(Sites) as Map<*, *>
            say("INFO ${d.id} ${Sites.lastResult(d.id)?.state} ${info[d.id]}")
            val hits = runCatching { Sites.searchForTest(d, names[1]) }.getOrElse { say("ERR ${d.id} ${it.javaClass.simpleName} ${it.message}"); emptyList() }
            if (hits.isEmpty()) {
                val r = runCatching { raw(d.base + "/") }.getOrElse { say("HOME ${d.id} ${it.javaClass.simpleName} ${it.message}"); return@withPermit }
                say("HOME ${d.id} ${r.code} ${r.url} bytes=${r.body.length} t=${one(Extract.pageTitle(r.body)).take(80)} forms=${SiteFinder.forms(r.body, d.base)}")
                val s = runCatching { raw(Sites.fill(d.search, names[1], 1)) }.getOrNull() ?: return@withPermit
                say("SRCH ${d.id} ${s.code} ${s.url} bytes=${s.body.length} t=${one(Extract.pageTitle(s.body)).take(80)} links=" + Regex("href=\"([^\"]{5,120})\"").findAll(s.body).map { it.groupValues[1] }.filter { !it.endsWith(".css") }.distinct().drop(25).take(14).toList())
                say("PATT ${d.id} " + SiteFinder.linkPattern(s.body, Match.words(names[1])) { true })
                return@withPermit
            }
            shape(d.id, hits.first())
        } } }.awaitAll()
        Unit
    }

    private suspend fun shape(id: String, h: SiteHit) {
        val p = Extract.watchPage(h.page)
        val b = runCatching { raw(p).body }.getOrNull() ?: return
        val h1 = b.indexOf("<h1").coerceAtLeast(0)
        val rel = Regex("(?i)(?:id|class)=[\"'][^\"']*(?:related|recommended|suggest|similar)[^\"']*[\"']").findAll(b).filter { it.range.first > h1 }.take(3).map { "${it.range.first}:${it.value.take(60)}" }.toList()
        val links = Regex("(?is)<a\\b[^>]{0,300}?href=[\"']([^\"']{3,140})[\"'][^>]{0,300}>(.{0,160}?)</a>").findAll(b).filter { it.range.first > h1 - 3000 }.map { Triple(it.range.first, it.groupValues[1], one(it.groupValues[2].replace(Regex("<[^>]*>"), " ")).trim().take(30)) }.toList()
        fun of(rx: String) = links.filter { Regex(rx).containsMatchIn(it.second) }.take(6).joinToString(" ; ") { "${it.first} ${it.second.takeLast(60)} «${it.third}»" }
        say("SHAPE $id len=${b.length} h1=$h1 rel=$rel")
        say("SHTAG $id " + of("(?i)/(?:tags?|categor(?:y|ies)|c|cat|keywords?|k)/|[?&](?:k|tags)="))
        say("SHCHN $id " + of("(?i)/(?:channels?|studios?|sites?|creators?|users?|members?|profiles?|uploader|network|paysite|model)/"))
        val rh = runCatching { Sites.parsePage(h.site, b, p) }.getOrDefault(emptyList())
        say("SHREL $id hits=${rh.size} dur=${rh.count { it.durSec > 0 }}")
        say("SHMETA $id " + Regex("(?i)<meta[^>]*(?:keywords|video:tag|article:tag)[^>]*>").findAll(b).take(3).joinToString { it.value.take(160) } + " LD=" + Regex("\"(?:keywords|genre|author|publisher|productionCompany)\"\\s*:\\s*.{0,90}").findAll(b).take(4).joinToString { one(it.value) })
    }

    private val CAND = ("beeg.com pornburst.xxx slutload.com pornjam.com cumlouder.com porn.com xxxdan.com tubxporn.com tubxporn.xxx pornvibe.org hdtube.porn hdpornt.com hd21.com gotporn.com sextvx.com " +
        "hqbang.com pornyeah.com xxxshake.com tub99.com thepornbang.com justporn.com playvids.com peekvids.com porntv.com pornmaki.com porneq.com lobstertube.com fapality.com gimmeporn.xxx theyarehuge.com " +
        "xcum.com wetplace.com puba.com bellesa.co letsdoeit.com lustery.com newsensations.com julesjordan.com private.com wicked.com bangbros.com teamskeet.com mylf.com bang.com naughtyamerica.com freeones.com " +
        "babes.com vixen.com blacked.com tushy.com deeper.com dorcelclub.com adultempire.com hotmovies.com pornworld.com " +
        "porntry.com xecce.com viptube.com vivatube.com tubeon.com bigporn.com canalporno.com serviporno.com pornoingles.com muyporno.com petardas.com tukif.com deutschsex.com " +
        "zbporn.com zbporn.tv xxxymovies.com sexytube.com sex.com sexu.com whitexxxtube.com maturetube.com milfporn.xxx milfmovs.com bdsmstreak.com pervclips.com pornrox.com tubsexer.com hdsexdino.com xxxdessert.com " +
        "ebonygalore.com lesbianpornvideos.com largeporntube.com eroxia.com mofosex.com porn.biz pornperfect.com tubepleasure.com porzo.com smutr.com alohatube.com hdzog.com txxx.com upornia.com hotmovs.com vxxx.com inporn.com tubepornclassic.com " +
        "abxxx.com bdsmx.tube blackporn.tube manysex.com rexporn.com sex3.com viewxxx.com xxxonxxx.com pornomovies.com dansmovies.com dinotube.com fantasti.cc gonzoxxxmovies.com hdmovz.com pornfd.com porndreamer.com pornwatchers.com " +
        "redporn.xxx tiava.com tubedupe.com tubev.sex userporn.com worldsex.com xxx.com yobt.tv hotgirlclub.com beemtube.com nonktube.com xxxfiles.com interracial.com definebabe.com pornkai.com pornhd.com porncore.net ruleporn.com lupoporno.com dampxxx.com " +
        "xtits.xxx h2porn.com zenporn.com bigfuck.tv videosection.com pornktube.tv joysporn.com fuqer.com bigwank.com fapnado.xxx tubepornstars.com ah-me.com cliphunter.com porn7.net xmegadrive.com " +
        "pornfuzzy.com hdfuck.me pornhost.com 4porn.com porno.com pornstar.com pornfapr.com bestporn.com pornalin.com ozporno.com xxxvideo.link freepornvideo.sex tubesafari.com nudevista.com fuq.com ixxx.com " +
        "sexmex.xxx fakehub.com private-tube.com xempire.com bdsmtube.com analdin.xxx pornohd.xxx pornozot.com oldies.xxx classicporn.club retroporn.tv vintagetube.xxx " +
        "pornstreams.eu sexbjcam.com tubator.com alphatube.com hottystop.com hotscope.tv hdpornos.net pornojenny.com 4tubes.com pornbox.com pornbest.org xvids.com sexyfuckgames.com pornmega.com " +
        "xxxstreamed.com tastyblacks.com pornohdx.com pornosexizle.com hdporn.net hdxxx.com xtube.com pornloop.com realpornclip.com pornsocket.com fullporn.xxx pornbraze.com pornhun.com xxxvogue.net realgfporn.com " +
        "sexoquente.tv xvideos.red camfuze.com pornmate.com pornbase.com pornoperra.com pornzone.com erotic.tv sexkino.to eroticmv.com milfzr.com maturesladies.com cuckoldplace.tube heavyfetish.com fetishpapa.com fetish-matters.net punishworld.com bdsmone.com boundhub.com").split(' ')
        .filterNot { it in setOf("realgfporn.com", "pornstreams.eu", "sexkino.to", "xvideos.red", "sexyfuckgames.com", "pornhun.com", "xxxstreamed.com", "hotscope.tv", "xmegadrive.com", "pornhost.com", "sexbjcam.com", "camfuze.com") }
}
