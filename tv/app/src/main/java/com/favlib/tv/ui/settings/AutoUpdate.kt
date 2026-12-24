package com.favlib.tv.ui.settings

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.SystemUpdate
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.BuildConfig
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.data.FavLog
import com.favlib.tv.diag.DiagMonitor
import com.favlib.tv.player.Blackout
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.watch.WatchLocalPrefs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.io.File
import java.security.MessageDigest

/** When to look for a new version, and what a downloaded file must be. Pure (AutoUpdateTest). */
internal object UpdateRules {
    const val EVERY = 22 * 3600_000L
    /** After a look that failed (no network). */
    const val AGAIN = 3 * 3600_000L
    fun due(now: Long, last: Long, ok: Boolean): Boolean = last <= 0 || now < last || now - last >= if (ok) EVERY else AGAIN

    /** What Android and the release page say of a file. [certs]: SHA-256 of who signed it. */
    data class Apk(val name: String, val version: Long, val certs: Set<String>, val size: Long, val sha: String = "")

    /** "" = it is this app, newer, signed by the same key and whole; else why not. */
    fun refuse(file: Apk?, mine: Apk, wanted: Int, size: Long, digest: String): String = when {
        file == null -> "unreadable"
        file.name != mine.name -> "package"
        file.version != wanted.toLong() || file.version <= mine.version -> "version"
        size > 0 && file.size != size -> "size"
        digest.isNotEmpty() && !digest.equals(file.sha, true) -> "digest"
        file.certs.isEmpty() || file.certs != mine.certs -> "signature"
        else -> ""
    }
    /** GitHub's `digest` of a release file: "sha256:…". */
    fun sha(digest: String?): String = digest?.takeIf { it.startsWith("sha256:") }?.removePrefix("sha256:")?.trim().orEmpty()
}

/**
 * New versions by themselves: a quiet look once a day while the app is idle (or closed, through [UpdateJob]) on an unmetered
 * network, the file fetched and checked, then one question the next time the app is opened. Installing is always the TV's own question.
 */
object AutoUpdate {
    private const val JOB = 7302
    private const val QUIET = 60_000L
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var loop: Job? = null
    private var sp: SharedPreferences? = null
    private fun prefs(ctx: Context) = sp ?: ctx.applicationContext.getSharedPreferences("updates", Context.MODE_PRIVATE).also { sp = it }

    fun start(ctx: Context) {
        if (loop != null) return
        val app = ctx.applicationContext
        loop = scope.launch {
            recall(app)
            while (true) {
                delay(60_000)
                if (!free()) continue
                val work = launch { step(app) }
                while (work.isActive) { delay(1_000); if (!free()) work.cancel() }
            }
        }
        runCatching {
            val js = app.getSystemService(JobScheduler::class.java)
            if (js.getPendingJob(JOB) == null) js.schedule(JobInfo.Builder(JOB, ComponentName(app, UpdateJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setPeriodic(12 * 3600_000L).setPersisted(true).build())
        }
    }

    private fun free() = DiagMonitor.foreground && !Cloud.playback.value && !Blackout.on && SystemClock.elapsedRealtime() - Blackout.lastKey > QUIET

    private fun unmetered(ctx: Context): Boolean = runCatching {
        val cm = ctx.getSystemService(android.net.ConnectivityManager::class.java)
        cm.activeNetwork != null && !cm.isActiveNetworkMetered
    }.getOrDefault(false)

    /** One look, and the download when there is something new. The manual button's work is never touched. */
    internal suspend fun step(ctx: Context) {
        val p = prefs(ctx)
        val now = System.currentTimeMillis()
        if (!WatchLocalPrefs.autoUpdate.value || !UpdateRules.due(now, p.getLong("last", 0), p.getBoolean("ok", true)) || !unmetered(ctx)) return
        when (Updater.state.value) { is UpdateState.Checking, is UpdateState.Downloading -> return; else -> Unit }
        // a file that waits (from this run or an earlier one) isn't fetched again, but a newer version takes its place
        if (Updater.state.value is UpdateState.Idle) recall(ctx)
        val had = (Updater.state.value as? UpdateState.Ready)?.version ?: 0
        p.edit().putLong("last", now).putBoolean("ok", false).apply()
        try {
            Updater.check()
            val s = Updater.state.value
            if (s is UpdateState.Available && s.version > had) Updater.download(ctx, s.version, s.url)
            val end = Updater.state.value
            p.edit().putBoolean("ok", end is UpdateState.UpToDate || end is UpdateState.Ready || (end is UpdateState.Available && end.version <= had)).apply()
            FavLog.i("auto update: ${end.javaClass.simpleName}")
        } finally {
            // a look nobody asked for leaves no error on the settings page
            if (Updater.state.value !is UpdateState.Ready) { Updater.reset(); if (had > 0) withContext(NonCancellable) { recall(ctx) } }
        }
    }

    /** The file of an earlier run is offered again only if it is still whole and newer than what runs. */
    private suspend fun recall(ctx: Context) = withContext(Dispatchers.IO) {
        val p = prefs(ctx)
        val v = p.getInt("ready", 0)
        val f = Updater.file(ctx)
        if (v > BuildConfig.VERSION_CODE && f.isFile && check(ctx, f, v, p.getLong("size", 0), p.getString("sha", "").orEmpty()).isEmpty()) Updater.found(v, f)
        else if (f.isFile && Updater.state.value is UpdateState.Idle) f.delete()
    }
    internal fun keep(ctx: Context, version: Int, size: Long, sha: String) { prefs(ctx).edit().putInt("ready", version).putLong("size", size).putString("sha", sha).apply() }

    /** Asked once for each version; afterwards it waits in Settings. */
    fun ask(ctx: Context, version: Int): Boolean = prefs(ctx).getInt("asked", 0) != version
    fun asked(ctx: Context, version: Int) { prefs(ctx).edit().putInt("asked", version).apply() }

    // ── the file itself ──

    internal fun check(ctx: Context, f: File, version: Int, size: Long, sha: String): String {
        val pm = ctx.packageManager
        // some TVs give only the older kind for a file that isn't installed
        @Suppress("DEPRECATION")
        fun certs(i: PackageInfo): Set<String> {
            val s = if (Build.VERSION.SDK_INT >= 28) i.signingInfo?.let { if (it.hasMultipleSigners()) it.apkContentsSigners else it.signingCertificateHistory } else null
            return (s?.takeIf { it.isNotEmpty() } ?: i.signatures)?.mapNotNull { it?.toByteArray()?.let(::hex) }.orEmpty().toSet()
        }
        @Suppress("DEPRECATION")
        val flags = PackageManager.GET_SIGNATURES or if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES else 0
        @Suppress("DEPRECATION")
        fun version(i: PackageInfo): Long = i.versionCode.toLong()
        fun apk(i: PackageInfo?, size: Long, sha: String) = i?.let { UpdateRules.Apk(it.packageName, if (Build.VERSION.SDK_INT >= 28) it.longVersionCode else version(it), certs(it), size, sha) }
        val mine = apk(pm.getPackageInfo(ctx.packageName, flags), 0, "") ?: return "self"
        val theirs = runCatching { pm.getPackageArchiveInfo(f.path, flags) }.getOrNull()
        return UpdateRules.refuse(apk(theirs, f.length(), if (sha.isEmpty()) "" else hash(f)), mine, version, size, sha)
    }
    private fun hex(b: ByteArray) = MessageDigest.getInstance("SHA-256").digest(b).joinToString("") { "%02x".format(it) }
    private fun hash(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { i -> val buf = ByteArray(64 * 1024); while (true) { val n = i.read(buf); if (n < 0) break; md.update(buf, 0, n) } }
        return md.digest().joinToString("") { "%02x".format(it) }
    }
}

/** The daily look while the app is closed. The system decides when (on Wi-Fi or cable). */
class UpdateJob : JobService() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var job: Job? = null
    override fun onStartJob(p: JobParameters): Boolean {
        if (DiagMonitor.foreground) return false   // the open app does it itself
        job = scope.launch {
            try {
                withTimeoutOrNull(8 * 60_000L) {
                    val work = launch { AutoUpdate.step(applicationContext) }
                    // he opened the app: nothing is fetched beside what he watches
                    while (work.isActive && !DiagMonitor.foreground) delay(500)
                    work.cancel()
                }
            }
            catch (e: CancellationException) { throw e } catch (e: Exception) { } finally { jobFinished(p, false) }
        }
        return true
    }
    override fun onStopJob(p: JobParameters): Boolean { job?.cancel(); return false }
}

/** One question on the home page when a checked file waits. «بعدين» leaves it in Settings. */
@Composable
fun UpdateReady() {
    val ctx = LocalContext.current
    // a download that ends while he is here waits for the next opening
    val offer by Updater.offer.collectAsState()
    val ready = offer ?: return
    var open by remember(ready.version) { mutableStateOf(AutoUpdate.ask(ctx, ready.version)) }
    if (!open) return
    fun close() { AutoUpdate.asked(ctx, ready.version); open = false }
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = ::close) {
        Column(Modifier.width(480.dp).background(Fav.surface, Radius.panel).padding(24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("نسخة جديدة جاهزة", style = MaterialTheme.typography.titleLarge, color = Fav.text)
            Text("1.0.${ready.version} محمّلة ومتأكدين منها. التلفزيون يسألك مرة وتتركب، وكل شي عندك يبقى.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FavButton("ثبّتها الحين", { close(); Updater.install(ctx, ready) }, Modifier.focusRequester(first), icon = Icons.Filled.SystemUpdate, primary = true)
                FavButton("بعدين", ::close)
            }
        }
        LaunchedEffect(Unit) { delay(80); first.tryFocus() }
    }
}
