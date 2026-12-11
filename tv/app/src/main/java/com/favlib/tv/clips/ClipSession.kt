package com.favlib.tv.clips

import android.content.Context
import com.favlib.tv.data.Clip
import com.favlib.tv.data.ClipRepo
import com.favlib.tv.data.Graph
import kotlinx.coroutines.flow.MutableStateFlow

/**
 * Process-wide clips state: one shuffle seed per app session (Home row and player agree on the order),
 * clips that failed to play (hidden until the app restarts), where the viewer was (Back from a work or
 * performer page lands on the same clip), and a clip handed over by the shell (phone «شغّل على التلفزيون»).
 */
object ClipSession {
    val seed: Long = System.currentTimeMillis()

    private val failedIds = HashSet<String>()
    val failed: Set<String> get() = synchronized(failedIds) { HashSet(failedIds) }
    fun fail(id: String) { synchronized(failedIds) { failedIds.add(id) } }
    fun clearFailed() { synchronized(failedIds) { failedIds.clear() } }

    /** Where the viewer left the clips screen. */
    data class Resume(val tab: Int, val ids: List<String>, val index: Int, val posMs: Long, val at: Long)
    @Volatile var resume: Resume? = null

    /** A clip to insert at the top of the feed on the next open (taken once). */
    @Volatile private var extra: Clip? = null
    fun putExtra(c: Clip) { extra = c }
    fun takeExtra(id: String?): Clip? {
        val e = extra ?: return null
        if (id != null && e.id != id) return null
        extra = null
        return e
    }

    /** A clip request for an already open clips screen (it jumps to it at once). */
    val jump = MutableStateFlow<Clip?>(null)
}

/** «تشغيل متواصل» and mute, remembered on the TV. */
class ClipPrefs(context: Context) {
    private val sp = context.applicationContext.getSharedPreferences("clips_prefs", Context.MODE_PRIVATE)
    var autoplay: Boolean
        get() = sp.getBoolean("autoplay", true)
        set(v) { sp.edit().putBoolean("autoplay", v).apply() }
    var muted: Boolean
        get() = sp.getBoolean("muted", false)
        set(v) { sp.edit().putBoolean("muted", v).apply() }
}

/** The clips repo; falls back to a local store when DataModule has not registered one (never crashes the UI). */
object Clips {
    @Volatile private var fallback: ClipRepo? = null

    fun repo(context: Context): ClipRepo {
        val r = runCatching { Graph.clips }.getOrNull()
        if (r != null) return r
        synchronized(this) {
            val f = fallback ?: ClipStore(context.applicationContext).also { fallback = it }
            runCatching { Graph.clips = f }
            return f
        }
    }
}
