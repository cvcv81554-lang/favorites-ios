package com.favlib.tv.diag

import android.content.Context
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
)

object Diag {
    const val MAX = 300
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    private val lock = Any()
    private var file: File? = null
    private var cache: MutableList<DiagEvent>? = null
    private val _rev = MutableStateFlow(0)
    /** Bumped on every new event (screens refresh on it). */
    val rev: StateFlow<Int> = _rev

    /** The screen the owner is on (set by navigation), kept with each event. */
    @Volatile var screen: String = ""

    fun attach(ctx: Context) {
        synchronized(lock) {
            if (file != null) return
            val d = File(ctx.filesDir, "diag").apply { mkdirs() }
            file = File(d, "log.jsonl")
        }
    }

    /** Safe from any thread, never throws. */
    fun event(kind: String, title: String, detail: String = "", screen: String = "") {
        runCatching {
            val e = DiagEvent(System.currentTimeMillis(), kind, title.take(200), detail.take(6000), screen.ifEmpty { this.screen })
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

    /** Newest first. */
    fun all(): List<DiagEvent> = synchronized(lock) { loadLocked().asReversed().toList() }

    fun clear() {
        synchronized(lock) { cache = mutableListOf(); runCatching { file?.delete() } }
        _rev.value++
    }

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
