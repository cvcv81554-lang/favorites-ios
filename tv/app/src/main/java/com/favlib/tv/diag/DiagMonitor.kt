package com.favlib.tv.diag

import android.app.Activity
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.view.Choreographer
import androidx.annotation.RequiresApi
import java.io.File
import java.io.InputStream

/**
 * What feeds «الأداء والأعطال» besides the app's own events — all on [Diag.worker], the one low-priority
 * diagnostics thread (no other threads, no loops on the main thread):
 * - exits Android recorded for the previous runs (low-memory kills, native crashes, ANRs…), read at start;
 * - a freeze watchdog: a ping posted to the main looper every ~500 ms while the app is in front;
 * - memory warnings (onTrimMemory / onLowMemory), at most one per level a minute;
 * - the cold launch time (process start → first frame).
 */
object DiagMonitor {
    private const val KEY_EXIT_SEEN = "exit_seen"
    private const val FREEZE_MS = 1000L
    private const val FREEZE_EARLY_MS = 5000L
    private const val PING_MS = 500L

    private lateinit var app: Context

    /** App.onCreate, before anything else. */
    fun start(ctx: Context) {
        app = ctx.applicationContext ?: ctx
        Diag.attach(app)
        // First task on the worker: it reads the previous run's last screen before this run's navigation overwrites it.
        Diag.worker?.post { if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) runCatching { readExits() } }
    }

    // --- exits from previous runs (API 30+) ---

    @RequiresApi(Build.VERSION_CODES.R)
    private fun readExits() {
        val am = app.getSystemService(ActivityManager::class.java) ?: return
        val prefs = Diag.prefs() ?: return
        val seen = prefs.getLong(KEY_EXIT_SEEN, 0L)
        val lastScreen = Diag.savedScreen()
        val list = runCatching { am.getHistoricalProcessExitReasons(app.packageName, 0, 20) }.getOrNull().orEmpty()
        if (list.isEmpty()) return
        val crashTimes = Diag.all().filter { it.kind == "crash" }.map { it.at }
        val newest = list.maxOf { it.timestamp }
        // The WebView sandbox often exits just after the main process.
        val newestApp = list.filter { it.processName == app.packageName }.maxOfOrNull { it.timestamp }
        // Only the most recent exit can be tied to the remembered screen.
        for (x in list.sortedBy { it.timestamp }) {
            if (x.timestamp <= seen) continue
            val k = DiagRules.exitKind(x.reason, x.status, x.importance, x.description)
            if (!k.record) continue
            if (x.reason == DiagRules.R_CRASH && DiagRules.nearAny(x.timestamp, crashTimes)) continue
            val trace = if (x.reason == DiagRules.R_ANR || x.reason == DiagRules.R_CRASH_NATIVE) readTrace(x) else ""
            val screen = if (x.timestamp == newestApp && x.processName == app.packageName) lastScreen else ""
            val detail = DiagRules.exitDetail(
                x.reason, x.status, x.importance, x.pss, x.rss, x.description,
                if (x.processName == app.packageName) "" else x.processName, screen, trace,
            )
            val trail = if (x.timestamp == newestApp && x.processName == app.packageName) memTrailText(prefs) else ""
            Diag.record(DiagEvent(at = x.timestamp, kind = k.kind, title = k.title, detail = if (trail.isEmpty()) detail else detail + "\n\n" + trail, screen = screen.ifEmpty { "—" }))
        }
        if (newest > seen) prefs.edit().putLong(KEY_EXIT_SEEN, newest).apply()
        prefs.edit().remove(KEY_MEM_TRAIL).apply()
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun readTrace(x: ApplicationExitInfo): String = runCatching {
        x.traceInputStream?.use { DiagRules.traceExcerpt(readCapped(it, 256 * 1024)) }.orEmpty()
    }.getOrDefault("")

    private fun readCapped(input: InputStream, cap: Int): ByteArray {
        val buf = ByteArray(cap)
        var off = 0
        while (off < cap) {
            val n = input.read(buf, off, cap - off)
            if (n < 0) break
            off += n
        }
        return buf.copyOf(off)
    }

    // --- freeze watchdog ---

    @Volatile var foreground = false
    private val main by lazy { Handler(Looper.getMainLooper()) }
    @Volatile private var answeredAt = 0L
    private var sentAt = 0L
    private var stack: String? = null
    private var stackScreen = ""
    private var written = false
    private var started = false
    private var hourStart = 0L
    private var hourCount = 0
    private val pong = Runnable { answeredAt = SystemClock.uptimeMillis() }
    private val tick = Runnable { runCatching { step() } }

    private fun startWatchdog() {
        val w = Diag.worker ?: return
        w.post { if (!started) { started = true; w.post(tick); w.postDelayed(memTick, MEM_MS) } }
    }

    private fun step() {
        val w = Diag.worker ?: return
        val now = SystemClock.uptimeMillis()
        if (sentAt == 0L) {
            if (!foreground) { w.postDelayed(tick, 2000); return }
            sentAt = now; answeredAt = 0L; stack = null; stackScreen = ""; written = false
            main.post(pong)
            w.postDelayed(tick, PING_MS)
            return
        }
        val ans = answeredAt
        if (ans != 0L) {
            val blocked = ans - sentAt
            if (blocked >= FREEZE_MS && !written) writeFreeze(blocked, still = false)
            sentAt = 0L
            w.post(tick)
            return
        }
        val blocked = now - sentAt
        if (blocked >= FREEZE_MS && stack == null) {
            stack = mainStack()
            stackScreen = Diag.screen
        }
        // Long freezes are written while still frozen: an ANR kill would lose them otherwise.
        if (blocked >= FREEZE_EARLY_MS && !written) writeFreeze(blocked, still = true)
        w.postDelayed(tick, 250)
    }

    private fun writeFreeze(ms: Long, still: Boolean) {
        written = true
        val now = SystemClock.uptimeMillis()
        if (now - hourStart > 3_600_000L) { hourStart = now; hourCount = 0 }
        if (++hourCount > 30) return   // a flood says nothing more
        val title = if (still) "الواجهة وقفت أكثر من ${DiagRules.secs(ms)}" else "الواجهة وقفت ${DiagRules.secs(ms)}"
        val detail = buildString {
            append("مدة التجمّد: ").append(DiagRules.secs(ms))
            if (still) append(" (لسا ما رجعت وقت التسجيل)")
            append('\n').append(memLine()).append('\n')
            append("\nالخيط الرئيسي وقت التجمّد:\n").append(stack ?: "ما انمسك (رجع قبل اللقطة)")
        }
        Diag.record(DiagEvent(System.currentTimeMillis(), "freeze", title, DiagRules.redact(detail), stackScreen.ifEmpty { Diag.screen }, ms))
    }

    private fun mainStack(): String = runCatching {
        Looper.getMainLooper().thread.stackTrace.take(25).joinToString("\n") { "  at $it" }
    }.getOrDefault("")

    // --- memory ---

    private val lastTrim = HashMap<Int, Long>()

    /** Application.onTrimMemory / onLowMemory (-1). Main thread: everything is handed to the worker. */
    fun trim(level: Int) {
        val title = if (level == -1) "الجهاز كله خلصت ذاكرته" else DiagRules.trimTitle(level) ?: return
        val screen = Diag.screen
        Diag.worker?.post {
            runCatching {
                val now = SystemClock.uptimeMillis()
                val last = lastTrim[level]
                if (last != null && now - last < 60_000L) return@runCatching
                lastTrim[level] = now
                Diag.record(DiagEvent(System.currentTimeMillis(), "memory", title, memLine(withSystem = true), screen))
            }
        }
    }

    // --- memory trail: the last readings before an exit (a native crash leaves no stack on Android 11) ---

    private const val MEM_MS = 15_000L
    private const val KEY_MEM_TRAIL = "mem_trail"
    /** Above this the app frees what it can (image memory cache); the TV's app limit is 192 MB Java, but natives add up. */
    private const val RELIEF_RSS_KB = 380L * 1024
    private var lastRelief = 0L
    private var peakRss = 0L

    private val memTick: Runnable = Runnable { runCatching { memStep() }; Diag.worker?.postDelayed(memTick, MEM_MS) }

    private fun procKb(): Triple<Long, Long, Long> {
        var rss = 0L; var vm = 0L; var th = 0L
        runCatching {
            File("/proc/self/status").forEachLine { l ->
                val v = l.substringAfter(':').trim().substringBefore(' ').toLongOrNull() ?: return@forEachLine
                when {
                    l.startsWith("VmRSS:") -> rss = v
                    l.startsWith("VmSize:") -> vm = v
                    l.startsWith("Threads:") -> th = v
                }
            }
        }
        return Triple(rss, vm, th)
    }

    private fun memStep() {
        if (!foreground) return
        val (rss, vm, th) = procKb()
        if (rss <= 0) return
        val rt = Runtime.getRuntime()
        val heap = (rt.totalMemory() - rt.freeMemory()) / 1048576
        val line = "${System.currentTimeMillis()}|${rss / 1024}|${vm / 1024}|$th|$heap|${Diag.screen.replace("|", " ").take(30)}"
        Diag.prefs()?.let { p ->
            val old = p.getString(KEY_MEM_TRAIL, "").orEmpty().split('\n').filter { it.isNotBlank() }.takeLast(9)
            p.edit().putString(KEY_MEM_TRAIL, (old + line).joinToString("\n")).apply()
        }
        if (rss > peakRss + 50 * 1024 && rss > 300L * 1024) {
            peakRss = rss
            Diag.record(DiagEvent(System.currentTimeMillis(), "memory", "الذاكرة وصلت ${rss / 1024} MB", memLine(withSystem = true), Diag.screen))
        }
        val now = SystemClock.uptimeMillis()
        if (rss > RELIEF_RSS_KB && (lastRelief == 0L || now - lastRelief > 60_000L)) {
            lastRelief = now
            main.post {
                runCatching { coil.Coil.imageLoader(app).memoryCache?.clear() }
            }
            Diag.record(DiagEvent(System.currentTimeMillis(), "memory", "ضغط ذاكرة (${rss / 1024} MB): فضّيت ذاكرة الصور", memLine(withSystem = true), Diag.screen))
        }
    }

    /** The saved readings as text for the exit that followed them. */
    private fun memTrailText(prefs: android.content.SharedPreferences): String {
        val rows = prefs.getString(KEY_MEM_TRAIL, "").orEmpty().split('\n').filter { it.isNotBlank() }
        if (rows.isEmpty()) return ""
        val fmt = java.text.SimpleDateFormat("HH:mm:ss", java.util.Locale.US)
        return "آخر قراءات الذاكرة قبل الخروج:\n" + rows.joinToString("\n") { r ->
            val f = r.split('|')
            if (f.size < 6) r else "${fmt.format(java.util.Date(f[0].toLongOrNull() ?: 0L))} · RSS ${f[1]} MB · VmSize ${f[2]} MB · خيوط ${f[3]} · جافا ${f[4]} MB · ${f[5]}"
        }
    }

    /** heap used/max, VmRSS, Threads (and the device's free memory). Worker thread only. */
    private fun memLine(withSystem: Boolean = false): String = buildString {
        val rt = Runtime.getRuntime()
        append("ذاكرة جافا: ").append((rt.totalMemory() - rt.freeMemory()) / 1048576).append("/").append(rt.maxMemory() / 1048576).append(" MB")
        runCatching {
            File("/proc/self/status").readLines()
                .filter { it.startsWith("VmRSS:") || it.startsWith("Threads:") || it.startsWith("VmSize:") }
                .forEach { append(" · ").append(it.replace(Regex("\\s+"), " ")) }
        }
        if (withSystem) runCatching {
            val am = app.getSystemService(ActivityManager::class.java)
            val mi = ActivityManager.MemoryInfo()
            am?.getMemoryInfo(mi)
            append("\nالجهاز: متاح ").append(mi.availMem / 1048576).append(" من ").append(mi.totalMem / 1048576).append(" MB")
                .append(" · الحد ").append(mi.threshold / 1048576).append(" MB")
                .append(if (mi.lowMemory) " · النظام يعتبرها قليلة" else "")
        }
    }

    // --- launch time + watchdog start ---

    private var launchDone = false

    /** MainActivity.onCreate: records the cold launch at the first frame, then starts the watchdog. */
    fun onActivityCreated(a: Activity) {
        if (launchDone) return
        launchDone = true
        val createdAt = SystemClock.uptimeMillis()
        val start = Process.getStartUptimeMillis()
        runCatching {
            Choreographer.getInstance().postFrameCallback {
                a.window?.decorView?.post {
                    val ms = SystemClock.uptimeMillis() - start
                    // A process started earlier for something else (not an open from the home screen) is not a launch.
                    if (createdAt - start in 0..15_000L && ms in 1..120_000L) {
                        Diag.timed("launch", "فتح التطبيق · ${DiagRules.secs(ms)}", ms,
                            "من بداية التشغيل لأول شاشة: ${DiagRules.secs(ms)}\nقبل الواجهة: ${DiagRules.secs(createdAt - start)}", "الرئيسية")
                    }
                    startWatchdog()
                }
            }
        }.onFailure { startWatchdog() }
    }

    /** Lines about the device for the shared log (no ids, no network names). */
    fun deviceHeader(): List<String> {
        val am = runCatching { app.getSystemService(ActivityManager::class.java) }.getOrNull()
        val mi = ActivityManager.MemoryInfo()
        runCatching { am?.getMemoryInfo(mi) }
        val ver = runCatching { com.favlib.tv.BuildConfig.VERSION_NAME }.getOrDefault("")
        return listOf(
            "الإصدار: $ver",
            "الجهاز: ${Build.MANUFACTURER} ${Build.MODEL} · أندرويد ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "العملية: ${if (Process.is64Bit()) "64-bit" else "32-bit"}",
            "ذاكرة الجهاز: ${mi.totalMem / 1048576} MB · حد التطبيق ${(am?.memoryClass ?: 0)} MB (كبير ${(am?.largeMemoryClass ?: 0)} MB)",
        )
    }

    fun lastCrash(): String = runCatching {
        File(app.filesDir, "last_crash.txt").takeIf { it.exists() }?.readText().orEmpty()
    }.getOrDefault("")

    /** The redacted text the phone gets. Any thread but the main one. */
    fun shareText(): String = DiagRules.shareText(Diag.all(), deviceHeader(), lastCrash(), System.currentTimeMillis())
}
