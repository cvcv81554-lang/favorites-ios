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
    private val extra = java.util.Collections.synchronizedList(ArrayList<SiteDef>())
    private fun register(d: SiteDef) = synchronized(extra) { extra += d; Sites.setExtra(extra.toList()) }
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
                    say("PLAY $tag sec=${h.durSec}/${f?.d} best=${f?.h} cast=${f?.cast?.take(4)} media=${u != null} ${q?.media?.quality}p tags=${f?.tags?.take(6)} chan=${f?.chanName}@${f?.chan} hls=${q?.media?.hls} http=$ok ${q?.diag}")
                    if (u == null) runCatching { hint(tag, raw(Extract.watchPage(h.page))) }.onFailure { say("HINT $tag $it") }
                }
            }
        }
    }

    private var hinted = HashSet<String>()
    private fun hint(tag: String, r: com.favlib.tv.watch.HttpText) {
        if (!synchronized(hinted) { hinted.add(tag) }) return
        val b = r.body
        say("HINT $tag ${r.code} ${r.url} len=${b.length} iframes=" + Regex("<iframe[^>]{0,300}?src=[\"']([^\"']+)").findAll(b).take(4).map { it.groupValues[1].take(110) }.toList() +
            " media=" + Regex("(?i).{60}(?:\\.mp4|m3u8|player_config|get_file|dataEnc|setup\\()").findAll(b.replace("\n", " ")).take(5).map { one(it.value) }.toList())
    }

    @Test fun hosts() = runBlocking(Dispatchers.IO) {
        setup()
        if (System.getenv("LIVE_WHAT") == "builtin") return@runBlocking
        val gate = Semaphore(10)
        CAND.distinct().filter { Sites.byHost(it) == null && it !in UserSites.READY }.map { h -> async { gate.withPermit {
            val r = withTimeoutOrNull(110_000) { runCatching { UserSites.examine(h, names) }.getOrNull() }
            say("HOST $h ${r?.test ?: "TIMEOUT"} base=${r?.base} kvs=${r?.kvs} star=${r?.performer} search=${r?.search} link=${r?.link}")
            r?.def()?.let { d -> register(d); numbers(h, d) }
            Unit
        } } }.awaitAll()
        Unit
    }

    /** Built-in ones, and the markup of their pages: tags, uploader, related list. */
    @Test fun builtin() = runBlocking(Dispatchers.IO) {
        setup()
        if (System.getenv("LIVE_WHAT") == "hosts") return@runBlocking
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

    private val CAND = ("slutload.com xxxdan.com pornjam.com playvids.com peekvids.com justporn.com hqbang.com sextvx.com pornmaki.com hd21.com theyarehuge.com thepornbang.com vivatube.com viptube.com tubeon.com serviporno.com zbporn.com tukif.com pornomovies.com zenporn.com ah-me.com xxxvogue.net " +
        "goodporn.se xozilla.xxx xozilla.tv thumbzilla.com pornflip.com " +
        "pornxs.com porn555.com pornoid.com pornoaffe.com pornohammer.com gutesexfilme.com pornohirsch.net pornodrome.tv mrsexe.com pornovore.fr voissa.com porno.fr tubecup.com freeviewmovies.com moviefap.com madthumbs.com shufuni.com hardsextube.com tjoob.com " +
        "orgasmatrix.com apetube.com porndroids.com melonstube.com lesbify.com milffox.com hotntubes.com yourlust.com pornpapa.com pornrewind.com 3prn.com pornsos.com pornlandvideos.com vipwank.com wank.xxx perfectgirls.net hdsexmovies.xxx hqtube.xxx " +
        "sexmotors.com pussyspot.net cliti.com pornmilo.me tub8.com pornl.com pornmz.com eskimotube.com jizzhut.com pornerbros.tv rude.com porngames.xxx pornspot.com hqseek.com xxxaporn.com nesaporn.com pornclipsxxx.com pornado.xxx pornwhite.tv " +
        "sexylesbians.tube lesbianbliss.com girlsinuniform.tube bustytube.tube milftube.xxx maturepornhub.com maturexxx.tv bigboobs.tube analporn.xxx interracialporn.xxx pornhd.xxx hdpornmovies.xxx hdxxxvideos.xxx pornhq.xxx tubehd.xxx hd-porn.tube " +
        "sexhub.tv xxxtube.xxx xtube.xxx pornstar.tube pornstars.tube famousporn.tube pornstarbay.com pornstarhub.com pornstarnetwork.com pornstarclassics.co.uk pornstarchive.com eurobabeindex.com " +
        "pornalized.com pornrabbit.xxx sexjk.com sexm.xxx sexyporn.xxx xxxhdvideo.mobi porntube.xxx tubesex.xxx pornclub.xxx vporn.com vporn.xxx pornoeggs.com pornmonde.com lustporn.tv xmoments.com pornhat.tv porntry.xxx pornjk.com pornkay.com camsoda.tube " +
        "ass4all.com fapmeifyoucan.com fapvid.com fapster.com wankflix.com wanktank.com watchmyporn.com watchporn.xxx hoes.tube hotpornfile.com pornmegaload.com pornissimo.org pornstarpics.com pornstarempire.com bigtitstube.com bigboobtube.com bestfreetube.xxx besttubeclips.com " +
        "coedcherry.com erotic-beauties.com girlsway.com 21sextury.com 21naturals.com ddfnetwork.com sexart.com joymii.com x-art.com metartx.com vivthomas.com nubilefilms.com pornfidelity.com hustler.com penthouse.com mofos.com realitykings.com digitalplayground.com brazzers.com evilangel.com puretaboo.com zerotolerancefilms.com cherrypimps.com pornstarplatinum.com spizoo.com archangelvideo.com manuelferrara.com lesbea.com danejones.com massagerooms.com sexyhub.com girlfriendsfilms.com devilsfilm.com elegantangel.com hardx.com").split(' ')
}
