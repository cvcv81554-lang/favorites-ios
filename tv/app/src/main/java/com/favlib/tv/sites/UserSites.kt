package com.favlib.tv.sites

import android.content.SharedPreferences
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.Graph
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/** What the test of an added site found. */
enum class SiteTest(val label: String, val searchable: Boolean = false) {
    NEW("بانتظار الفحص"),
    WORKS("يشتغل داخل التطبيق", true),
    SEARCH("البحث شغّال، والفيديو من صفحة الموقع", true),
    PAGE("يفتح صفحته بس، ما لقيت بحث ينقرا"),
    BLOCKED("محجوب عن شبكتك أو يطلب تحقق، شغّل الـVPN وأعد الفحص"),
    OFFLINE("ما يفتح"),
    REFUSED("ما ينضاف: محتوى مستبعد"),
}

/** A site the owner added (or one of the ready batch that passed). Kept on this TV only. */
@Serializable
data class UserSite(
    val host: String,
    val name: String = "",
    val base: String = "",
    val search: String = "",
    val link: String = "",
    val kvs: Boolean = false,
    val domains: List<String> = emptyList(),
    val test: SiteTest = SiteTest.NEW,
    val ready: Boolean = false,
    val at: Long = 0,
    /** Stopped by the app after repeated failures; tried again once a day. */
    val paused: Boolean = false,
    /** Its performers' pages ({slug}), empty = none found. */
    val performer: String = "",
    /** Which version of the test it passed ([UserSites.TEST]): older ones are tested again by themselves. */
    val v: Int = 0,
) {
    val id: String get() = "u." + host
    fun def(): SiteDef? = if (!test.searchable || paused || search.isEmpty() || link.isEmpty()) null else SiteDef(
        id, name.ifEmpty { host }, SiteKind.HTML, search, link = link, base = base, performer = performer,
        media = if (kvs) SiteMediaKind.KVS else SiteMediaKind.GENERIC, domains = domains,
    )
}

/** «أضف أي موقع بنفسك» and «افحص المواقع»: the added sites, their test, and stopping / bringing back the ones that die. */
object UserSites {
    data class Check(val done: Int, val total: Int, val ok: Int, val running: Boolean)

    private val json = Json { ignoreUnknownKeys = true }
    private var prefs: SharedPreferences? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val gate = Semaphore(2)
    private val _sites = MutableStateFlow<List<UserSite>>(emptyList())
    val sites: StateFlow<List<UserSite>> = _sites
    private val _check = MutableStateFlow<Check?>(null)
    val check: StateFlow<Check?> = _check
    private val busy = MutableStateFlow<Set<String>>(emptySet())
    /** Hosts being tested right now. */
    val testing: StateFlow<Set<String>> = busy
    private var job: Job? = null

    // ── a site of the app that changed ──────────────────────────────────────────

    /** Site id → how it is searched now, read from the site itself ([repair]). [UserSite.name] is the id; a try that found nothing is kept for its time. */
    private val _fixed = MutableStateFlow<Map<String, UserSite>>(emptyMap())

    /** It gave nothing for long and was not read anew in the last week. */
    internal fun broken(d: SiteDef, now: Long): Boolean = !d.id.startsWith("u.") && d.id !in Sites.dead && now - (_fixed.value[d.id]?.at ?: 0) > HealthRules.WEEK &&
        HealthRules.changed(SiteHealth.log(d.id))

    @Synchronized private fun keep(s: UserSite) {
        _fixed.value = _fixed.value + (s.name to s)
        prefs?.edit()?.putString("siteFixed", json.encodeToString(ListSerializer(UserSite.serializer()), _fixed.value.values.toList()))?.apply()
    }
    /** It had its look: not again for a week. */
    internal fun looked(d: SiteDef) { if (!d.id.startsWith("u.")) keep((_fixed.value[d.id] ?: UserSite("", d.id)).copy(at = System.currentTimeMillis())) }

    /** Looks for the search of [d] on the site itself, as for an added one. true = it answers again, with the new address. */
    internal suspend fun repair(d: SiteDef): Boolean {
        if (d.id.startsWith("u.") || d.id in Sites.dead || com.favlib.tv.data.DemoLaunch.active) return false
        val host = Sites.baseDomain(Capture.host(d.base.ifEmpty { d.browse }.ifEmpty { d.search }))
        val r = withTimeoutOrNull(100_000) { examine(host) } ?: return false
        // the road to it is closed: says nothing about the site
        if (r.test == SiteTest.BLOCKED || r.test == SiteTest.OFFLINE) return false
        if (!r.test.searchable) return false
        keep(r.copy(name = d.id, at = System.currentTimeMillis()))
        Sites.setFixed(_fixed.value)
        com.favlib.tv.diag.Diag.event("search", "صلّحت ${d.name}", "لقيت بحثه الجديد من الموقع نفسه")
        return true
    }

    internal fun init(p: SharedPreferences) {
        prefs = p
        _fixed.value = p.getString("siteFixed", null)?.let { s -> runCatching { json.decodeFromString(ListSerializer(UserSite.serializer()), s) }.getOrNull() }.orEmpty().associateBy { it.name }
        Sites.setFixed(_fixed.value)
        _sites.value = p.getString("userSites", null)?.let { s -> runCatching { json.decodeFromString(ListSerializer(UserSite.serializer()), s) }.getOrNull() }.orEmpty()
        Sites.setExtra(_sites.value.mapNotNull { it.def() })
    }

    /** For [com.favlib.tv.sync.TvBackup]. */
    internal fun export(): String = json.encodeToString(ListSerializer(UserSite.serializer()), _sites.value)
    internal fun import(s: String) {
        val l = json.decodeFromString(ListSerializer(UserSite.serializer()), s).filter { it.host.isNotBlank() && !SiteFinder.refused(it.host, it.name) }
        store((_sites.value + l).distinctBy { it.host }.take(200))
    }

    @Synchronized private fun put(s: UserSite) = store(_sites.value.filterNot { it.host == s.host } + s)
    @Synchronized private fun store(l: List<UserSite>) {
        _sites.value = l
        prefs?.edit()?.putString("userSites", json.encodeToString(ListSerializer(UserSite.serializer()), l))?.apply()
        Sites.setExtra(l.mapNotNull { it.def() })
    }

    /** Adds every address in [text] and tests it. Returns what to tell the owner. */
    fun add(text: String): String {
        if (text.trim().none { it.isWhitespace() } && Follows.parse(text) != null) { Follows.add(text); return "هذي قناة، أتابعها لك الحين" }
        val hosts = SiteFinder.hosts(text)
        if (hosts.isEmpty()) return "ما لقيت رابط صحيح. اكتبه مثل: example.com"
        var fresh = 0
        for (h in hosts) {
            val known = Sites.byHost(h)
            if (known != null && !known.id.startsWith("u.")) { Sites.setEnabled(known.id, true); continue }
            if (_sites.value.count { !it.ready } >= MAX && _sites.value.none { it.host == h }) return "وصلت الحد (${MAX} موقع). احذف موقع وأضف غيره."
            fresh++
            if (_sites.value.none { it.host == h }) put(UserSite(h))
            test(h)
        }
        return when {
            fresh == 0 -> "الموقع موجود عندنا، وشغّلته لك"
            fresh == 1 -> "وصل، والتلفزيون يفحصه الحين"
            else -> "وصلت $fresh مواقع، والتلفزيون يفحصها الحين"
        }
    }

    fun test(host: String) { scope.launch { gate.withPermit { run(host, ready = _sites.value.firstOrNull { it.host == host }?.ready == true) } } }

    fun remove(host: String) {
        store(_sites.value.filterNot { it.host == host })
        Sites.dropExtra("u.$host")
    }

    private suspend fun run(host: String, ready: Boolean): UserSite? {
        busy.update { it + host }
        try {
            val r = (withTimeoutOrNull(100_000) { examine(host) } ?: UserSite(host, test = SiteTest.OFFLINE)).copy(v = TEST)
            val old = _sites.value.firstOrNull { it.host == host }
            if (old == null && !ready) return r   // deleted meanwhile
            // a site that worked before and does not answer now keeps what is known about it
            val s = if (old != null && old.test.searchable && !r.test.searchable && r.test == SiteTest.PAGE) old.copy(v = TEST)
                else if (old != null && old.test.searchable && r.test in setOf(SiteTest.BLOCKED, SiteTest.OFFLINE)) old.copy(paused = true, at = System.currentTimeMillis(), v = TEST)
                else r.copy(ready = ready, at = System.currentTimeMillis())
            if (ready && old == null && !s.test.searchable) return s   // only the ready sites that work are kept
            put(s)
            if (s.def() != null && (old == null || !old.test.searchable || old.paused)) Sites.setEnabled(s.id, true, his = false)
            return s
        } catch (e: CancellationException) { throw e } catch (e: Exception) { return null } finally { busy.update { it - host } }
    }

    /** Names to search with: the owner's best rated confirmed adults, then a plain word. */
    private fun names(): List<String> {
        val ps = Graph.library.snapshot.value.performers
        return ps.filter { !isMinorBirth(it.birth) && Match.words(it.name).size >= 2 }
            .sortedWith(compareByDescending<com.favlib.tv.data.Performer> { it.rating }.thenByDescending { it.fav }).take(3).map { it.name } + "blonde"
    }

    /** Reads the site's home page, finds its search, tries it, then reads one video page. At most ~16 requests. */
    internal suspend fun examine(host: String, names: List<String> = names()): UserSite {
        val out = UserSite(host)
        if (com.favlib.tv.data.DemoLaunch.active) return out.copy(test = SiteTest.OFFLINE)
        if (SiteFinder.refused(host, "")) return out.copy(test = SiteTest.REFUSED)
        val home = try { page("https://$host/") } catch (e: SiteBlocked) { return out.copy(test = SiteTest.BLOCKED) } catch (e: java.io.IOException) {
            try { page("https://www.$host/") } catch (e: SiteBlocked) { return out.copy(test = SiteTest.BLOCKED) } catch (e: java.io.IOException) { return out.copy(test = SiteTest.OFFLINE) }
        }
        val real = Capture.host(home.url).ifEmpty { host }
        if (Capture.looksLikeBlockHost(real)) return out.copy(test = SiteTest.BLOCKED)
        if (home.code !in 200..299) return out.copy(test = SiteTest.OFFLINE)
        val title = Extract.pageTitle(home.body)
        if (SiteFinder.refused(real, title)) return out.copy(test = SiteTest.REFUSED)
        if (Sites.wall("https://$real/", home.url, home.body) != null) return out.copy(test = SiteTest.BLOCKED)
        val base = "https://$real"
        val domains = listOf(Sites.baseDomain(host), Sites.baseDomain(real)).distinct()
        val label = host.substringBeforeLast('.').substringAfterLast('.').replaceFirstChar { it.uppercase() }
        val site = out.copy(name = label, base = base, domains = domains, test = SiteTest.PAGE)

        val announced = SiteFinder.openSearchUrl(home.body, base)?.takeIf { Sites.baseDomain(Capture.host(it)) in domains }
            ?.let { u -> quiet { page(u).body }?.let { SiteFinder.openSearchForm(it, base) } }
        var forms = (listOfNotNull(announced) + SiteFinder.forms(home.body, base) + SiteFinder.guesses(base)).distinct().take(9)
        var requests = 0
        var blocked = false
        for (name in names) {
            val words = Match.words(name)
            val alive = ArrayList<String>()
            for (form in forms) {
                if (requests++ >= 16) break
                val asked = Sites.fill(form, name, 1)
                val res = try { page(asked) } catch (e: SiteBlocked) { blocked = true; continue } catch (e: java.io.IOException) { continue }
                if (res.code !in 200..299 || Sites.wall(asked, res.url, res.body) != null) continue
                alive += form
                val link = SiteFinder.linkPattern(res.body, words) { h -> Sites.baseDomain(h) in domains } ?: continue
                val found = site.copy(search = form, link = link, test = SiteTest.SEARCH)
                val def = found.def() ?: continue
                val hits = Sites.parseHtml(def, res.body, "").filter { SiteFinder.relevant(it.title + " " + it.page.replace('/', ' '), words) && !Match.isExcluded(it.title) }
                if (hits.size < 2) continue
                val video = quiet { page(hits.first().page) } ?: return found
                val stars = if (words.size < 2) "" else performer(def, name, res.body + "\n" + video.body, base) { h -> Sites.baseDomain(h) in domains }
                val kvs = SiteFinder.isKvs(video.body)
                val media = quiet { Extract.candidates(def.copy(media = if (kvs) SiteMediaKind.KVS else SiteMediaKind.GENERIC), video.url.ifEmpty { hits.first().page }, video.body) }
                return found.copy(kvs = kvs, performer = stars, test = if (media != null && Extract.pick(media) != null) SiteTest.WORKS else SiteTest.SEARCH)
            }
            if (alive.isEmpty()) break
            forms = alive.take(4)
        }
        return if (blocked && requests > 0 && site.search.isEmpty()) site.copy(test = SiteTest.BLOCKED) else site
    }

    /** The site's performer pages: her link on the pages just read, else the usual addresses; kept only when the page is hers and lists videos. */
    private suspend fun performer(def: SiteDef, name: String, html: String, base: String, own: (String) -> Boolean): String {
        for (t in (listOfNotNull(SiteFinder.performerPath(html, name, base, own)) + SiteFinder.performerGuesses(base)).distinct()) {
            val hits = quiet { Sites.performerPage(def.copy(performer = t), name) }.orEmpty()
            if (hits.count { it.credited } >= 4) return t
        }
        return ""
    }

    private suspend fun page(url: String) = Sites.fetchRaw(url, maxBytes = 2L * 1024 * 1024).also { Sites.checkCode(it) }
    private suspend fun <T> quiet(block: suspend () -> T): T? = try { block() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }

    // ── «افحص المواقع» ──────────────────────────────────────────────────────────

    /** Tests the built-in sites, the added ones and the ready batch; turns on every one that answers. Leaves the rest as they are. */
    fun checkAll() {
        if (job?.isActive == true) return
        val builtin = Sites.builtin.filter { it.id !in Sites.dead }
        val hosts = (_sites.value.map { it.host } + READY).distinct().filter { h -> Sites.byHost(h)?.id?.startsWith("u.") != false }
        _check.value = Check(0, builtin.size + hosts.size, 0, true)
        fun step(ok: Boolean) = _check.update { c -> c?.copy(done = c.done + 1, ok = c.ok + if (ok) 1 else 0) }
        job = scope.launch {
            try {
                val names = names()
                (builtin.map { d -> async { gate.withPermit { idle(); step(answers(Sites.byId(d.id) ?: d, names)) } } } +
                    hosts.map { h -> async { gate.withPermit { idle(); step(run(h, ready = _sites.value.none { it.host == h && !it.ready })?.def() != null) } } }).awaitAll()
            } finally { _check.update { it?.copy(running = false) } }
        }
    }

    fun stopCheck() { job?.cancel() }

    /** Never beside a video: the TV has one decoder and 2 GB. */
    private suspend fun idle() { while (Cloud.playback.value || !com.favlib.tv.diag.DiagMonitor.foreground) delay(1_500) }

    /** [SiteHealth]'s look at one site: what it gives for a performer of his (the relevant ones). Errors are thrown. */
    internal suspend fun probe(d: SiteDef): List<SiteHit> {
        var error: Exception? = null
        for (n in names().let { it.take(2) + it.last() }) {
            try {
                val hits = Sites.searchForTest(d, n).filter { SiteFinder.relevant(it.title + " " + it.page.replace('/', ' ') + " " + it.names.joinToString(" "), Match.words(n)) }
                if (hits.size >= 2) return hits
            } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e }
        }
        error?.let { throw it }
        return emptyList()
    }

    private suspend fun answers(d: SiteDef, names: List<String>, again: Boolean = true): Boolean {
        for (n in names.take(2) + names.last()) {
            val hits = quiet { withTimeoutOrNull(22_000) { Sites.searchForTest(d, n) } } ?: break
            if (hits.count { SiteFinder.relevant(it.title + " " + it.page.replace('/', ' ') + " " + it.names.joinToString(" "), Match.words(n)) } >= 2) {
                Sites.setEnabled(d.id, true, his = false)
                return true
            }
        }
        // it answers and gives nothing of hers: its search changed
        return again && repair(d) && Sites.byId(d.id)?.let { answers(it, names, again = false) } == true
    }

    // ── a site that dies ────────────────────────────────────────────────────────

    private val fails = HashMap<String, Pair<Int, Long>>()

    /** Every answer of a site. After 6 failures in a row over 2 hours, while other sites answer, an added site is stopped. */
    @Synchronized internal fun noted(id: String, failed: Boolean) {
        if (!id.startsWith("u.")) return
        if (!failed || SiteHealth.log(id).keep) { fails.remove(id); return }
        val now = System.currentTimeMillis()
        if (Sites.health.value.none { (k, r) -> k != id && !r.failed && now - r.at < 10 * 60_000 }) return   // the network itself is down
        val (n, since) = fails[id] ?: (0 to now)
        fails[id] = (n + 1) to since
        if (n + 1 < 6 || now - since < 2 * 3600_000) return
        fails.remove(id)
        _sites.value.firstOrNull { it.id == id }?.let { put(it.copy(paused = true, at = now)) }
    }

    /** Opening the watch section: stopped sites get another try once a day. */
    fun tick() {
        if (com.favlib.tv.ui.sites.DemoSites.waves) scope.launch {   // CI: sites that join by themselves while he looks through the list
            for (id in (Sites.optional - Sites.dead).sorted().filter { it !in Sites.enabled.value }.take(9)) { delay(12_000); Sites.setEnabled(id, true, his = false) }
        }
        val now = System.currentTimeMillis()
        SiteHealth.tick()
        for (s in _sites.value) if (s.paused && now - s.at > 24 * 3600_000L && s.host !in busy.value) test(s.host)
        catchUp()
    }

    private var later: Job? = null

    /**
     * By itself, a few at each opening and never beside a video: the ready sites this TV has not tried yet, and the added
     * ones that passed an older test (they get their performers' pages this way).
     */
    private fun catchUp() {
        if (com.favlib.tv.data.DemoLaunch.active) return
        if (later?.isActive == true || job?.isActive == true) return
        val p = prefs ?: return
        // "host", or "host@day" when it didn't open: it may have been the network, so again after two weeks
        val day = System.currentTimeMillis() / 86_400_000L
        val tried = p.getStringSet("readyTried2", emptySet()).orEmpty().filter { '@' !in it || day - (it.substringAfter('@').toLongOrNull() ?: 0) < 14 }.mapTo(HashSet()) { it.substringBefore('@') }
        val have = _sites.value.map { it.host }.toSet()
        val fresh = READY.filter { it !in tried && it !in have && Sites.byHost(it) == null }
        val old = _sites.value.filter { it.v < TEST && !it.paused }.map { it.host }
        val todo = (fresh.map { it to true } + old.map { it to false }).take(10)
        if (todo.isEmpty()) return
        later = scope.launch {
            delay(20_000)
            for ((h, isNew) in todo) {
                idle()
                if (!SitePrep.routeOk()) return@launch
                val r = gate.withPermit { run(h, ready = isNew || _sites.value.firstOrNull { it.host == h }?.ready == true) } ?: continue
                if (isNew) p.edit().putStringSet("readyTried2", p.getStringSet("readyTried2", emptySet()).orEmpty().filterTo(HashSet()) { it.substringBefore('@') != h } +
                    (if (r.test == SiteTest.OFFLINE || r.test == SiteTest.BLOCKED) "$h@$day" else h)).apply()
            }
        }
    }

    private const val MAX = 40
    private const val TEST = 2

    /** Ready batch: known English-language video sites, not checked from here. Only those that pass the test on the owner's network are added. */
    internal val READY = listOf(
        "pornone.com", "porndoe.com", "porn300.com", "pornoxo.com", "alphaporno.com", "anysex.com", "anyporn.com", "bravoporn.com",
        "bravotube.net", "fetishshrine.com", "hellporno.com", "wankoz.com", "sleazyneasy.com", "vikiporn.com", "pornicom.com",
        "katestube.com", "pornwhite.com", "sexvid.xxx", "crocotube.com", "fapster.xxx", "pornrabbit.com", "tubewolf.com",
        "zedporn.com", "befuck.com", "3movs.com", "finevids.xxx", "4kporn.xxx", "porntop.com", "perfectgirls.xxx",
        "iceporn.com", "winporn.com", "ok.xxx", "xcafe.com", "pornky.com", "babestube.com", "pornzog.com", "extremetube.com",
        "keezmovies.com", "xxxbunker.com", "porngo.com",
        // tried live on 2026-12-23: a page for each performer and / or her name on every video, 720p and up where it could be read
        "xgroovy.com", "mylust.com", "pornid.xxx", "shameless.com", "deviants.com", "momvids.com", "xhand.com", "hello.porn", "pornhd.tube",
        "xxxi.porn", "hdsex.org", "porntn.com", "superporn.com", "porndr.com", "porngem.com", "trendyporn.com", "porndig.com", "alotporn.com",
        "hd-easyporn.com", "24porn.com", "yeptube.com", "proporn.com",
        "pornve.com", "fpo.xxx", "wowxxx.to", "lesbian8.com", "faptor.com", "punishbang.com", "bigtitslust.com", "sexu.tv", "letmejerk.app", "pornwex.tv",
        "pornoflux.com", "pornlib.com", "onlyporn.tube", "pornbimbo.com", "rat.xxx", "pornheed.com",
        "fapcat.com", "xxxbule.com", "sexpester.com", "milfzr.com", "pornodoido.com", "pornoreino.com", "xbabe.com", "pornhex.com", "youcrazyx.com", "hdporno.tv",
        "hornybank.com", "jizzbunker.com", "megatube.xxx", "babesxworld.com", "hotsex.tv",
        // tried live on 2026-12-24 with three performers
        "justporn.com", "hoes.tube", "momzr.com", "hd21.com", "tubeon.com", "vivatube.com", "viptube.com", "ah-me.com",
        "lesbify.com", "tukif.com", "pornoeggs.com", "playvids.com", "pornmonde.com", "serviporno.com", "xxxvogue.net", "theyarehuge.com",
        "lesbianbliss.com", "hqbang.com", "fapnado.com", "maturetubehere.com", "bigbumfun.com",
        // added 2027-01-01 by name only
        "txxx.com", "hclips.com", "upornia.com", "hdzog.com", "hotmovs.com", "tubepornclassic.com", "vxxx.com", "inporn.com",
        "pornl.com", "beeg.com", "slutload.com", "gotporn.com", "porn.com", "pornhd.com", "yourlust.com", "sexu.com",
        "fuqer.com", "h2porn.com", "xcum.com", "cliphunter.com", "pervclips.com", "zbporn.com", "xtits.com", "xtits.xxx",
        "freshporno.net", "neporn.com", "porn7.xxx", "pornmaki.com", "bigporn.com", "hdporn.com", "pornburst.xxx", "pornktube.tv",
        "pornditt.com", "hdtube.porn", "sextvx.com", "whoreshub.com", "fullporner.com", "xxxfiles.com", "longvideos.xxx", "xxxdan.com",
        "heroero.com", "homemoviestube.com", "alohatube.com", "tubegalore.com", "madthumbs.com", "bellesa.co", "pornalin.com", "sexvid.porn",
        "hdpussy.xxx", "porngo.xxx", "pornstar.tube", "xfreehd.com", "hdbraze.com", "pornwild.to", "netfapx.com", "pornxp.com",
    )
}
