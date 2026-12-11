package com.favlib.tv.clips

import android.content.Context
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipMark
import com.favlib.tv.data.ClipRepo
import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.RemoteBus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/** clips.json: what the phone sent last (newest first) and its `rev` hash (returned as `clipsRev` in /v1/hello). */
@Serializable
data class PhoneClipsFile(val rev: String = "", val clips: List<Clip> = emptyList())

/**
 * [ClipRepo] backed by two JSON files in filesDir (atomic writes, debounced):
 * clips.json (≤ 400 phone clips) and clipmarks.json (like / save / seen per clip id).
 * Registered by DataModule as `Graph.clips = ClipStore(context)`.
 */
class ClipStore(context: Context) : ClipRepo {
    private val dir: File = context.applicationContext.filesDir
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()

    private val clipsFile = JsonFile(File(dir, "clips.json"), PhoneClipsFile.serializer())
    private val marksFile = JsonFile(File(dir, "clipmarks.json"), MapSerializer(String.serializer(), ClipMark.serializer()))

    private val stored: PhoneClipsFile = clipsFile.read() ?: PhoneClipsFile()
    private val _phone = MutableStateFlow(sanitize(stored.clips))
    private val _marks = MutableStateFlow(marksFile.read() ?: emptyMap())
    @Volatile private var _rev: String = stored.rev

    override val phoneClips: StateFlow<List<Clip>> = _phone.asStateFlow()
    override val marks: StateFlow<Map<String, ClipMark>> = _marks.asStateFlow()

    /** The phone's hash of the last clip list received ("" = none yet). */
    val rev: String get() = _rev

    private val clipsSaver = DebouncedSaver(scope, 500, "clips.json") {
        clipsFile.write(PhoneClipsFile(_rev, _phone.value))
    }
    private val marksSaver = DebouncedSaver(scope, 800, "clipmarks.json") { marksFile.write(_marks.value) }

    override fun replaceFromPhone(clips: List<Clip>) = replaceFromPhone(clips, _rev)

    /** Same as [replaceFromPhone], also remembering the phone's `rev` hash. */
    fun replaceFromPhone(clips: List<Clip>, rev: String) {
        val clean = sanitize(clips)
        synchronized(lock) {
            _rev = rev
            _phone.value = clean
        }
        clipsSaver.schedule()
    }

    override fun mergeMarks(remote: Map<String, ClipMark>): Map<String, ClipMark> {
        val merged: Map<String, ClipMark>
        val changed: Boolean
        synchronized(lock) {
            val before = _marks.value
            merged = ClipMarks.merge(before, remote)
            changed = merged != before
            if (changed) _marks.value = merged
        }
        if (changed) marksSaver.schedule()
        return merged
    }

    override fun setLike(id: String, like: Boolean) = edit(id) { it.copy(like = like) }

    override fun setSave(id: String, save: Boolean) = edit(id) { it.copy(save = save) }

    override fun markSeen(id: String) {
        val now = System.currentTimeMillis()
        edit(id) { it.copy(seen = now) }
    }

    private fun edit(id: String, change: (ClipMark) -> ClipMark) {
        if (id.isEmpty()) return
        val now = System.currentTimeMillis()
        synchronized(lock) {
            val cur = _marks.value
            val next = ClipMarks.bump(cur[id], now, change)
            _marks.value = ClipMarks.prune(cur + (id to next))
        }
        marksSaver.schedule()
        RemoteBus.touch()
    }

    /** Writes pending changes now (call from a background thread, e.g. when the app goes to background). */
    fun flush() {
        clipsSaver.flush()
        marksSaver.flush()
    }

    companion object {
        const val MAX_CLIPS = 400

        /** https only, non-empty ids, no duplicates, at most [MAX_CLIPS] (the phone sends newest first). */
        fun sanitize(clips: List<Clip>): List<Clip> {
            val seen = HashSet<String>()
            val out = ArrayList<Clip>(minOf(clips.size, MAX_CLIPS))
            for (c in clips) {
                if (out.size >= MAX_CLIPS) break
                if (c.id.isEmpty() || !ClipFeed.isHttps(c.url)) continue
                if (!seen.add(c.id)) continue
                out.add(c)
            }
            return out
        }
    }
}
