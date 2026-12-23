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
        CAND.distinct().filterIndexed { i, _ -> i % 4 == (System.getenv("LIVE_PART")?.toIntOrNull() ?: 0) }.filter { Sites.byHost(it) == null && it !in UserSites.READY }.map { h -> async { gate.withPermit {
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
        if (true) { looks(); return@runBlocking }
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

    private suspend fun looks() {
        for (u in listOf("https://www.4tube.com/pornstar/angela-white", "https://www.fux.com/pornstar/angela-white", "https://www.porntube.com/pornstars/angela-white", "https://www.porntube.com/search?q=angela+white", "https://www.xozilla.com/search/angela-white/", "https://www.tube8.com/search/?query=angela+white", "https://www.xhamster.com/videos")) {
            val r = runCatching { raw(u) }.onFailure { say("LOOK $u $it") }.getOrNull() ?: continue
            val b = r.body
            say("LOOK $u ${r.code} ${r.url} len=${b.length} t=${Extract.pageTitle(b)} forms=${SiteFinder.forms(b, "https://" + Capture.host(r.url))}")
            val at = Regex("(?i)angela white").findAll(b).map { it.range.first }.filter { it > b.length / 6 }.toList()
            for (i in at.filterIndexed { k, _ -> k % maxOf(1, at.size / 3) == 0 }.take(3)) say("  CARD " + one(b.substring(maxOf(0, i - 700), minOf(b.length, i + 700))))
        }
        for (id in listOf("4tube", "fux")) runCatching {
            val b = raw("https://www.$id.com/pornstar/angela-white").body
            val v = Regex("href=\"([^\"]*/(?:videos?|watch|out|go|redirect|view)[^\"]*)\"").findAll(b).map { it.groupValues[1] }.distinct().take(8).toList()
            say("VID $id $v")
        }
        for (id in listOf("xozilla", "analdin")) runCatching {
            val d = Sites.builtin.first { it.id == id }
            val h = Sites.searchForTest(d, names[1]).first()
            val b = raw(h.page).body
            say("DUR $id ${h.page} " + Regex("(?i).{40}(?:duration|\\b\\d{1,2}:\\d{2}\\b).{60}").findAll(b.replace("\n", " ")).take(6).map { one(it.value) }.toList())
        }
        for (u in listOf("https://lesbify.com/video/4643818/dark-haired-beauties-and-enjoy-hot-lesbian-sex-kissa-sins-and-angela-white")) runCatching {
            val b = raw(u).body
            Regex("media=hls").findAll(b).take(2).forEach { say("HLS " + one(b.substring(maxOf(0, it.range.first - 400), it.range.first + 300))) }
        }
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

    private val CAND = ("justporn.com theyarehuge.com ah-me.com hoes.tube pornmonde.com pornrewind.com thepornbang.com hd21.com tubeon.com vivatube.com viptube.com xxxvogue.net serviporno.com playvids.com " +
        "pornoeggs.com hqbang.com lesbianbliss.com tukif.com zenporn.com lesbify.com peekvids.com milffox.com slutload.com moviefap.com hdtube.porn pornomovies.com cumlouder.com beeg.com " +
        "hdpornt.com tubxporn.com porn.com pornyeah.com tubxporn.xxx xxxshake.com fapality.com tub99.com xcum.com wetplace.com bellesa.co porntv.com porneq.com bang.com " +
        "freeones.com gotporn.com porntry.com canalporno.com xecce.com muyporno.com deutschsex.com petardas.com bigporn.com whitexxxtube.com sexytube.com sex.com milfmovs.com tubsexer.com " +
        "pervclips.com hdsexdino.com sexu.com largeporntube.com maturetube.com xxxdessert.com pornperfect.com eroxia.com tubepleasure.com porn.biz pornrox.com ebonygalore.com lesbianpornvideos.com txxx.com " +
        "upornia.com hdzog.com vxxx.com hotmovs.com porzo.com rexporn.com bdsmx.tube blackporn.tube viewxxx.com manysex.com inporn.com tubepornclassic.com sex3.com abxxx.com " +
        "xxxonxxx.com dansmovies.com hdmovz.com tubedupe.com redporn.xxx pornwatchers.com dinotube.com gonzoxxxmovies.com xxx.com nonktube.com tubev.sex definebabe.com pornkai.com yobt.tv " +
        "porncore.net xxxfiles.com dampxxx.com bigfuck.tv ruleporn.com pornhd.com joysporn.com videosection.com fapnado.xxx fuqer.com xtits.xxx bigwank.com porn7.net h2porn.com " +
        "4porn.com porno.com bestporn.com pornstar.com ozporno.com tubepornstars.com bdsmtube.com pornfuzzy.com vintagetube.xxx analdin.xxx tubator.com hdxxx.com tastyblacks.com hdporn.net " +
        "pornoperra.com erotic.tv pornmate.com heavyfetish.com pornohdx.com fetishpapa.com hottystop.com boundhub.com maturesladies.com goodporn.se pornoid.com pornovore.fr mrsexe.com voissa.com " +
        "freeviewmovies.com hardsextube.com tjoob.com apetube.com melonstube.com porn555.com yourlust.com tubecup.com hotntubes.com pornpapa.com pornsos.com pornlandvideos.com vipwank.com wank.xxx " +
        "hqtube.xxx cliti.com sexmotors.com hdsexmovies.xxx pussyspot.net rude.com hqseek.com pornl.com porngames.xxx nesaporn.com interracialporn.xxx tubehd.xxx pornstarhub.com hdpornmovies.xxx " +
        "pornstars.tube eurobabeindex.com sexjk.com pornstarclassics.co.uk sexm.xxx pornalized.com pornkay.com tub8.com ass4all.com fapvid.com wanktank.com pornjk.com hotpornfile.com pornmegaload.com " +
        "pornhat.tv pornstarpics.com coedcherry.com watchmyporn.com bigboobtube.com bestfreetube.xxx pornstarempire.com nubilefilms.com pornclipsxxx.com porn300.tv pornhub.tube fapnado.com bigbumfun.com bustybuffy.xxx " +
        "sexvidxxx.com vidsvidsvids.com videosdemadurasx.com pornotube.tv porngals4.com nakedgirls.xxx pornq.com hdpornsex.tv xxxhd.tube mature-tube.xxx milf300.com milfzr.net momzr.com matureclub.com " +
        "maturetubehere.com maturesex.tv oldermaturewomen.com lesbiantubehd.com lesporn.tv lezpoo.com girlongirl.tv allgirls.xxx bigtits.tube tits.tube boobs.tube busty.tube curvyporn.tv bbwtube.porn " +
        "analtube.xxx assporn.tv asstraffic.tv hotwife.tube interracial.tube romanticporn.tube eroticaxxx.tv femalefriendly.tube pornforher.com forhertube.com heavy.xxx pornfactors.com vid2c.com vidmax.xxx " +
        "xxxfree.watch xvids.tube xhd.tube xhdporno.com xbef.com xxxstar.tube starporn.tv babesporn.tv glam0ur.com hdlove.xxx pornlux.com pornpics.tube porn-tube.xxx porndead.org " +
        "pornhdvideos.net pornheal.com pornhugo.com pornicom.tv pornogids.net pornojux.com pornokeep.com pornhulk.com pornoxo.tv pornrox.tv pornsai.com pornsharing.com porntitan.com porntub.tv " +
        "pornvid.xxx pornwild.com sexmummy.com sextube.fm sexbot.tv sleepytube.com spicytube.xxx stileproject.com sunbasket.xxx sweetshow.com tnaflix.tv tubegals.com tubepatrol.xxx tubepornup.com " +
        "tubesplash.com tubestack.com vidz72.com wetwetporn.com xcafe.xxx xfree.com xfuckonline.com xxxbp.tv xxxmovies.xxx yourfreeporn.tv youx.xxx zegaporn.com ").trim().split(' ')
}
