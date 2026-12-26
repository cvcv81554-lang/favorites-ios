package com.favlib.tv.sites

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.SystemClock
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Work
import com.favlib.tv.diag.DiagMonitor
import com.favlib.tv.player.Blackout
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.sites.SiteFeed
import com.favlib.tv.vpn.AppVpn
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.time.LocalDate

/**
 * Prepares «من المواقع» by itself: all results of each favourite once a day, and his library works that have no link yet
 * («لقيت لك»). While the app is open and nobody touches the remote for a minute and a half, and a few minutes now and then
 * in the background. Never beside a video, never without the app's VPN when he uses it.
 */
object SitePrep {
    private const val DAY = 20 * 3600_000L
    private const val QUIET = 90_000L
    private const val JOB_ID = 7301
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var loop: Job? = null

    fun start(ctx: Context) {
        if (loop != null) return
        loop = scope.launch {
            while (true) {
                delay(30_000)
                if (!free()) continue
                val work = launch { step() }
                while (work.isActive) { delay(1_000); if (!free()) work.cancel() }
            }
        }
        runCatching {
            val js = ctx.getSystemService(JobScheduler::class.java)
            if (js.getPendingJob(JOB_ID) == null) js.schedule(JobInfo.Builder(JOB_ID, ComponentName(ctx, PrepJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setPeriodic(6 * 3600_000L).setPersisted(true).build())
        }
    }

    private fun free() = !com.favlib.tv.data.DemoLaunch.active && DiagMonitor.foreground && com.favlib.tv.diag.Perf.prepare && !Cloud.playback.value && !Blackout.on &&
        SystemClock.elapsedRealtime() - Blackout.lastKey > QUIET && routeOk()

    internal fun routeOk() = !(AppVpn.auto && AppVpn.hasConfig.value) || AppVpn.state.value == AppVpn.State.On

    /** One thing to prepare, the one waiting longest first. false = everything is fresh. */
    internal suspend fun step(): Boolean {
        if (Sites.enabled.value.isEmpty()) return false
        if (SiteNews.channels() || Rescue.step() || Upgrades.step()) return true
        val now = System.currentTimeMillis()
        val lib = Graph.library.snapshot.value
        val s = SiteNews.state.value
        val today = LocalDate.now()
        val favs = lib.performers.filter { (it.fav || it.rating >= 4.0) && it.name.isNotBlank() && "p:" + it.id !in SiteMarks.state.value.ignored && !isMinorBirth(it.birth, today) }
        val next = favs.filter { now - (s.prep[it.id] ?: 0) > DAY }.minByOrNull { s.prep[it.id] ?: 0 }
        val want = wanted(lib.works, s, today.toString(), now).firstOrNull()
        // turn about: a work after every performer
        if (next != null && (want == null || (s.prep.values.maxOrNull() ?: 0) <= (s.tried.values.maxOrNull() ?: 0))) {
            val hits = SiteFeed.forPerformer(next.name, wide = true, limit = Int.MAX_VALUE, aliases = next.aliases, deep = true)
            SiteNews.prepared(next.id, hits)
            return true
        }
        if (want == null) return Recognize.idle()
        val people = want.who.map { id -> lib.performers.firstOrNull { it.id == id } }
        val hits = if (people.isEmpty() || people.any { it == null || isMinorBirth(it.birth, today) }) emptyList() else
            withTimeoutOrNull(60_000) { Sites.searchAll(com.favlib.tv.ui.sites.siteQueryFor(want.t, people.mapNotNull { it?.name }, want.s, want.du, want.u)) }.orEmpty()
        val best = hits.filter { it.score >= 0.62 && HitRules.full(it.durSec, want.minutes * 60) && SourceChoice.quality(it).let { q -> q == 0 || q >= 720 } }
            .maxByOrNull { SiteFeed.grade(it) + it.score * 20 }
        SiteNews.tried(want.key, best?.copy(work = want.key), want.who)
        return true
    }

    /** Library works still to look for: not seen, not in his cloud, not found; those he queued first, then his best rated and the newest. */
    internal fun wanted(works: List<Work>, s: SiteNews.State, today: String, now: Long): List<Work> {
        val cloud = Cloud.state.value.works.keys
        return works.asSequence().filter { w ->
            !w.seen && !w.upc && w.t.isNotBlank() && w.who.isNotEmpty() && (w.date.isEmpty() || w.date <= today) && w.key !in cloud && w.key !in s.found &&
                now - (s.tried[w.key] ?: 0) > 7 * 24 * 3600_000L
        }.sortedWith(compareByDescending<Work> { it.q }.thenByDescending { it.fav }.thenByDescending { it.r }.thenByDescending { it.date }).take(20).toList()
    }
}

/** A few minutes of [SitePrep] while the app is closed. The system decides when (on Wi-Fi or cable). */
class PrepJob : JobService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var job: Job? = null
    override fun onStartJob(p: JobParameters): Boolean {
        if (DiagMonitor.foreground) return false   // the open app does it itself
        job = scope.launch {
            try {
                delay(3_000)
                if (SitePrep.routeOk()) withTimeoutOrNull(7 * 60_000L) { while (!DiagMonitor.foreground && SitePrep.step()) delay(1_000) }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { } finally { jobFinished(p, false) }
        }
        return true
    }
    override fun onStopJob(p: JobParameters): Boolean { job?.cancel(); return false }
}
