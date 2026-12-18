package com.favlib.tv.diag

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Process
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

/**
 * «الأداء والأعطال» log, on the TV only (nothing is sent anywhere). One JSON line per event in
 * filesDir/diag/log.jsonl, newest last, at most [MAX] kept. Never put keys, add-on URLs, VPN configs or
 * cookies in an event — hosts, codes, sizes and stack traces only.
 *
 * kind: crash | exit | anr | native | freeze | memory | site | search | launch | info
 */
@Serializable
data class DiagEvent(
    val at: Long,
    val kind: String,
    val title: String,
    val detail: String = "",
    val screen: String = "",
    /** Duration for freeze / launch events (ms), 0 = none. */
    val ms: Long = 0,
)

object Diag {
    const val MAX = 300
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    private val lock = Any()
    private var file: File? = null
    private var cache: MutableList<DiagEvent>? = null
    private var prefs: SharedPreferences? = null
    private val _rev = MutableStateFlow(0)
    /** Bumped on every new event (screens refresh on it). */
    val rev: StateFlow<Int> = _rev

    /**
     * The one diagnostics thread (low priority): file writes asked from the main thread, the freeze
     * watchdog and the start-up exit-reason read all run here, one after another. Null before [attach].
     */
    @Volatile var worker: Handler? = null
        private set

    /** The screen the owner is on (set by navigation), kept with each event and remembered across a kill. */
    @Volatile var screen: String = ""
        set(v) {
            if (field == v) return
            field = v
            val p = prefs ?: return
            worker?.post { runCatching { p.edit().putString(KEY_SCREEN, v).apply() } }
        }

    internal const val PREFS = "diag_state"
    internal const val KEY_SCREEN = "screen"

    fun attach(ctx: Context) {
        synchronized(lock) {
            if (file != null) return
            val app = ctx.applicationContext ?: ctx
            val d = File(app.filesDir, "diag").apply { mkdirs() }
            file = File(d, "log.jsonl")
            prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            runCatching {
                val t = HandlerThread("fav-diag", Process.THREAD_PRIORITY_BACKGROUND)
                t.start()
                worker = Handler(t.looper)
            }
        }
    }

    /** Safe from any thread, never throws. From the main thread the file write moves to [worker]. */
    fun event(kind: String, title: String, detail: String = "", screen: String = "") {
        record(DiagEvent(System.currentTimeMillis(), kind, title, detail, screen))
    }

    /** Like [event], with a duration (freeze / launch). */
    fun timed(kind: String, title: String, ms: Long, detail: String = "", screen: String = "") {
        record(DiagEvent(System.currentTimeMillis(), kind, title, detail, screen, ms))
    }

    /**
     * Adds a ready event (its own time, e.g. an exit Android reported). [sync] writes on the calling thread
     * even on the main thread — only for the crash handler, where the process dies right after.
     */
    fun record(e: DiagEvent, sync: Boolean = false) {
        runCatching {
            val ev = e.copy(title = e.title.take(200), detail = e.detail.take(6000), screen = e.screen.ifEmpty { this.screen })
            val w = worker
            if (!sync && w != null && Looper.myLooper() == Looper.getMainLooper()) w.post { write(ev) } else write(ev)
        }
    }

    private fun write(e: DiagEvent) {
        runCatching {
            synchronized(lock) {
                val l = loadLocked()
                l.add(e)
                if (l.size > MAX) {
                    repeat(l.size - MAX) { l.removeAt(0) }
                    writeAllLocked(l)
                } else {
                    file?.appendText(json.encodeToString(DiagEvent.serializer(), e) + "\n")
                }
            }
            _rev.value++
        }
    }

    /** Newest first (by insertion; exits read at start carry their own older time — sort by [DiagEvent.at] to show). */
    fun all(): List<DiagEvent> = synchronized(lock) { loadLocked().asReversed().toList() }

    fun clear() {
        synchronized(lock) { cache = mutableListOf(); runCatching { file?.delete() } }
        _rev.value++
    }

    /** The screen remembered from the previous run (read before this run's navigation changes it). */
    internal fun savedScreen(): String = runCatching { prefs?.getString(KEY_SCREEN, "").orEmpty() }.getOrDefault("")

    internal fun prefs(): SharedPreferences? = prefs

    private fun loadLocked(): MutableList<DiagEvent> {
        cache?.let { return it }
        val l = mutableListOf<DiagEvent>()
        runCatching {
            file?.takeIf { it.exists() }?.forEachLine { line ->
                if (line.isNotBlank()) runCatching { l.add(json.decodeFromString(DiagEvent.serializer(), line)) }
            }
        }
        while (l.size > MAX) l.removeAt(0)
        cache = l
        return l
    }

    private fun writeAllLocked(l: List<DiagEvent>) {
        runCatching {
            val f = file ?: return
            val tmp = File(f.path + ".tmp")
            tmp.writeText(l.joinToString("") { json.encodeToString(DiagEvent.serializer(), it) + "\n" })
            tmp.renameTo(f)
        }
    }
}
