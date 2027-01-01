package com.favlib.tv.sites

import android.content.SharedPreferences
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.diag.Diag
import com.favlib.tv.diag.DiagMonitor
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json

/** What a site did lately. Counters only (no queries, titles or addresses); halved now and then, so old days fade. */
@Serializable
data class SiteLog(
    /** Searches: how many, how many gave something, how many failed; results in all and the whole works among them. */
    val asks: Int = 0, val hits: Int = 0, val fails: Int = 0, val results: Int = 0, val whole: Int = 0,
    /** Videos asked to play: started, did not, ms until the start (sum), heights of the last nine that played. */
    val plays: Int = 0, val broken: Int = 0, val ms: Long = 0, val heights: List<Int> = emptyList(),
    val lastAt: Long = 0, val why: String = "", val whyAt: Long = 0,
    /** Searches without a result one after the other while other sites answered, and since when; the same for videos. */
    val dry: Int = 0, val dryAt: Long = 0, val dead: Int = 0, val deadAt: Long = 0,
    /** Stopped by the app since, last retried; [keep]: he wants it on whatever happens. */
    val paused: Long = 0, val pausedFor: String = "", val retried: Long = 0, val keep: Boolean = false,
)

enum class SiteGrade(val title: String) { NEW("ما انجرب"), GOOD("يشتغل"), WEAK("ضعيف"), BAD("ما ينفع"), PAUSED("موقوف") }

/** The rules of «صحة المواقع» (pure, SiteHealthTest). */
object HealthRules {
    private const val HOUR = 3600_000L
    const val WEEK = 7 * 24 * HOUR
    const val DRY = 25
    const val DRY_FOR = 48 * HOUR
    const val DEAD = 6
    const val DEAD_FOR = 24 * HOUR
    private const val MANY = 200

    /** A search answered. [others]: another site gave results in the last minutes (else the network itself may be down). */
    fun searched(l: SiteLog, state: SiteState, count: Int, whole: Int, why: String, others: Boolean, now: Long): SiteLog {
        val failed = state != SiteState.OK && state != SiteState.EMPTY
        val got = state == SiteState.OK && count > 0
        val x = l.copy(
            asks = l.asks + 1, hits = l.hits + (if (got) 1 else 0), fails = l.fails + (if (failed) 1 else 0),
            results = l.results + count, whole = l.whole + whole, lastAt = now,
            why = if (failed) why else l.why, whyAt = if (failed) now else l.whyAt,
            dry = if (got) 0 else if (others) l.dry + 1 else l.dry, dryAt = if (got) 0 else if (l.dry == 0 && others) now else l.dryAt,
        )
        return if (x.asks < MANY) x else x.copy(asks = x.asks / 2, hits = x.hits / 2, fails = x.fails / 2, results = x.results / 2, whole = x.whole / 2)
    }

    fun played(l: SiteLog, ok: Boolean, ms: Long, height: Int, now: Long): SiteLog {
        val x = if (ok) l.copy(plays = l.plays + 1, ms = l.ms + ms.coerceIn(1, 180_000), dead = 0, deadAt = 0,
                heights = if (height in 144..4320) (l.heights + height).takeLast(9) else l.heights)
            else l.copy(broken = l.broken + 1, dead = l.dead + 1, deadAt = if (l.dead == 0) now else l.deadAt, why = "الفيديو ما اشتغل", whyAt = now)
        return if (x.plays + x.broken < MANY / 2) x else x.copy(plays = x.plays / 2, broken = x.broken / 2, ms = x.ms / 2)
    }

    /** Consistently useless while others work → why it is stopped, else null. [othersPlay]: another site's video started since [SiteLog.deadAt]. */
    fun useless(l: SiteLog, othersPlay: Boolean, now: Long): String? = when {
        l.keep || l.paused > 0 -> null
        l.dry >= DRY && now - l.dryAt >= DRY_FOR -> "ما جاب نتايج في ${l.dry} بحث ورا بعض"
        // it refuses searches from here, and says so every time: no need to ask it for two days
        l.dry >= 6 && "403" in l.why && l.whyAt == l.lastAt && now - l.dryAt >= 12 * HOUR -> "حاجب البحث (403) في ${l.dry} مرات ورا بعض"
        l.dead >= DEAD && now - l.deadAt >= DEAD_FOR && othersPlay -> "ما اشتغل منه فيديو في ${l.dead} محاولات ورا بعض"
        else -> null
    }

    /** Back after a retry: the search counters start over; one that only failed to play gets two more tries. */
    fun revive(l: SiteLog, now: Long): SiteLog =
        l.copy(paused = 0, pausedFor = "", retried = now, dry = 0, dryAt = 0, dead = minOf(l.dead, DEAD - 2), deadAt = if (l.dead == 0) 0 else l.deadAt)

    /** Searching it gives nothing, again and again: its address or its pages changed. Not one whose videos only don't play. */
    fun changed(l: SiteLog): Boolean = l.dry >= 6 || (l.asks >= 8 && l.hits == 0)

    fun due(l: SiteLog, now: Long) = l.paused > 0 && now - maxOf(l.paused, l.retried) >= WEEK

    fun grade(l: SiteLog): SiteGrade {
        val tries = l.plays + l.broken
        return when {
            l.paused > 0 -> SiteGrade.PAUSED
            l.asks < 3 && tries == 0 -> SiteGrade.NEW
            (l.asks >= 8 && l.hits == 0) || (l.dead >= 4 && l.plays == 0) -> SiteGrade.BAD
            l.hits * 4 < l.asks || l.fails * 2 > l.asks || (tries >= 4 && l.plays * 2 < tries) -> SiteGrade.WEAK
            else -> SiteGrade.GOOD
        }
    }

    /** The middle one of the last heights: what the site usually gives. 0 = not known. */
    fun height(l: SiteLog): Int = l.heights.sorted().let { if (it.isEmpty()) 0 else it[it.size / 2] }
    fun wholeShare(l: SiteLog): Int = if (l.results == 0) 0 else 100 * l.whole / l.results
    fun startMs(l: SiteLog): Long = if (l.plays == 0) 0 else l.ms / l.plays
}

/**
 * «صحة المواقع»: keeps [SiteLog] of every site (built-in and added), stops the ones that give nothing while others work —
 * a stopped site is not asked, so every search is faster — and tries them again once a week.
 */
object SiteHealth {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    private val ser = MapSerializer(String.serializer(), SiteLog.serializer())
    private var prefs: SharedPreferences? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _logs = MutableStateFlow<Map<String, SiteLog>>(emptyMap())
    val logs: StateFlow<Map<String, SiteLog>> = _logs
    private val _testing = MutableStateFlow<Set<String>>(emptySet())
    val testing: StateFlow<Set<String>> = _testing
    /** What the last «جرّبه» said, per site (this session). */
    private val _said = MutableStateFlow<Map<String, String>>(emptyMap())
    val said: StateFlow<Map<String, String>> = _said
    private var unsaved = 0
    private var lastOk = "" to 0L
    private var lastPlay = "" to 0L
    /** Who answered lately, results or not (this session). */
    private val answered = HashMap<String, Pair<Boolean, Long>>()

    /** The way out works: most of the other sites asked in the last minutes answered, and the app's own VPN isn't down. */
    @Synchronized private fun netOk(id: String, now: Long): Boolean {
        val l = answered.filter { it.key != id && now - it.value.second < 10 * 60_000 }.values
        return l.size >= 3 && l.count { it.first } * 2 > l.size && SitePrep.routeOk()
    }

    internal fun init(p: SharedPreferences) {
        prefs = p
        _logs.value = p.getString("siteHealth", null)?.let { runCatching { json.decodeFromString(ser, it) }.getOrNull() }.orEmpty()
    }

    fun log(id: String): SiteLog = _logs.value[id] ?: SiteLog()
    val paused: Set<String> get() = _logs.value.filterValues { it.paused > 0 }.keys

    @Synchronized private fun put(id: String, l: SiteLog, now: Boolean, his: Boolean = false) {
        val before = log(id)
        _logs.value = _logs.value + (id to l)
        unsaved++
        if (now || unsaved >= 20) flush()
        // his own doing counts at once; what the app decides waits for the next opening of the watch section ([tick]): the lists
        // are rebuilt when the asked sites change, and he may be among the cards. Never under this lock: [Sites.select] holds its own.
        if (his && (before.paused > 0) != (l.paused > 0)) scope.launch { Sites.adopt() }
    }
    @Synchronized fun flush() {
        if (unsaved == 0) return
        unsaved = 0
        prefs?.edit()?.putString("siteHealth", json.encodeToString(ser, _logs.value))?.apply()
    }

    @Synchronized internal fun searched(id: String, r: SiteResult, whole: Int) {
        val up = r.state == SiteState.OK || r.state == SiteState.EMPTY
        answered[id] = up to r.at
        // blocked or silent says nothing about the site while the VPN is off: then most of the others are silent too
        val others = lastOk.first != id && r.at - lastOk.second < 10 * 60_000 && (up || netOk(id, r.at))
        if (r.state == SiteState.OK && r.count > 0) lastOk = id to r.at
        check(id, HealthRules.searched(log(id), r.state, r.count, whole, r.why.ifEmpty { Sites.stateLabel(r) }, others, r.at), r.at)
    }

    @Synchronized internal fun played(id: String, ok: Boolean, ms: Long, height: Int) {
        val now = System.currentTimeMillis()
        if (ok) lastPlay = id to now
        check(id, HealthRules.played(log(id), ok, ms, height, now), now)
    }

    private fun check(id: String, l: SiteLog, now: Long) {
        // an added site that stopped answering has its own daily retry ([UserSites.noted])
        val why = HealthRules.useless(l, lastPlay.first != id && lastPlay.second > l.deadAt, now)
        if (why == null) { put(id, l, false); return }
        put(id, l.copy(paused = now, pausedFor = why), true)
        Diag.event("search", "وقّفت ${Sites.byId(id)?.name ?: id}: $why", "يتجرّب مرة كل أسبوع، وتقدر ترجّعه من «صحة المواقع»")
    }

    /** He turned it on himself. */
    fun revive(id: String, his: Boolean = true) { if (log(id).paused > 0) put(id, HealthRules.revive(log(id), System.currentTimeMillis()), true, his) }
    fun setKeep(id: String, on: Boolean) = put(id, log(id).let { if (on) HealthRules.revive(it, System.currentTimeMillis()).copy(keep = true) else it.copy(keep = false) }, true, his = true)

    /** The choice kept in [TvBackup] (not the counters). */
    internal fun kept(): List<String> = _logs.value.filterValues { it.keep }.keys.sorted()

    /** «جرّبه الحين»: one search with a performer of his, then a look at one video's page. Turns a stopped site on when it answers. */
    fun test(id: String) {
        val def = Sites.byId(id)
        if (def == null) { if (id.startsWith("u.")) UserSites.test(id.removePrefix("u.")); return }
        if (id in _testing.value) return
        scope.launch { say(id, look(def, true)) }
    }
    private fun say(id: String, s: String) = _said.update { it + (id to s) }

    private suspend fun look(def: SiteDef, deep: Boolean, first: Boolean = true): String {
        _testing.update { it + def.id }
        try {
            val hits = quiet { withTimeoutOrNull(40_000) { UserSites.probe(def) } }
            if (hits.isNullOrEmpty()) {
                if (first && quiet { UserSites.repair(def) } == true) Sites.byId(def.id)?.let { return "صلّحت بحثه. " + look(it, deep, first = false) }
                if (hits == null) return failed(def)
                retried(def.id); return "رد بس ما جاب نتايج"
            }
            revive(def.id, his = deep)
            val media = if (!deep) null else quiet { withTimeoutOrNull(20_000) { SiteFacts.read(hits.first()) } }
            return "رد وجاب ${hits.size} نتيجة" + if (!deep) "" else if ((media?.h ?: 0) > 0) "، وفيديوهاته تنقرا (${media?.h}p)" else "، والفيديو يحتاج صفحة الموقع"
        } finally { _testing.update { it - def.id } }
    }
    private fun failed(def: SiteDef): String { if (netOk(def.id, System.currentTimeMillis())) retried(def.id); return "ما رد. لو أغلب المواقع كذا شغّل الـVPN" }
    private fun retried(id: String) { if (log(id).paused > 0) put(id, log(id).copy(retried = System.currentTimeMillis()), true) }
    private suspend fun <T> quiet(b: suspend () -> T): T? = try { b() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }

    private var weekly: Job? = null
    /** Opening the watch section: stopped sites whose week is over, one at a time and never beside a video. */
    fun tick() {
        Sites.refresh()
        // an added site that answers but gave nothing ten times: its search is read anew, at most once a week ([UserSites.test])
        val at = System.currentTimeMillis()
        UserSites.sites.value.filter { s -> !s.paused && s.test.searchable && at - s.at > HealthRules.WEEK && log(s.id).let { it.dry >= 10 && it.hits == 0 } }.take(2).forEach { UserSites.test(it.host) }
        if (weekly?.isActive == true || !SitePrep.routeOk()) return
        val now = System.currentTimeMillis()
        // stopped ones whose week is over, and those that changed: not a week's wait for these
        val due = (_logs.value.filterValues { HealthRules.due(it, now) }.keys.mapNotNull { Sites.byId(it) } + Sites.all.filter { it.id in Sites.chosen.value && UserSites.broken(it, now) }.take(4)).distinctBy { it.id }
        if (due.isEmpty()) return
        weekly = scope.launch {
            delay(30_000)
            for (d in due) {
                while (Cloud.playback.value || !DiagMonitor.foreground) delay(2_000)
                say(d.id, look(d, false))
                UserSites.looked(d)
            }
        }
    }
}
