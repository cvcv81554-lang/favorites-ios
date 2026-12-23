package com.favlib.tv.diag

import android.app.Activity
import android.os.SystemClock
import android.view.FrameMetrics
import android.view.Window
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.watch.WatchLocalPrefs

/** How much the app does for looks and in the background; each level drops something more. */
enum class PerfLevel(val title: String, val note: String) {
    FULL("كامل", "كل المؤثرات والمعاينات"),
    MEDIUM("متوسط", "بدون معاينة على البطاقات وبدون صور متحركة"),
    LIGHT("خفيف", "وبدون إعلان خلف الصفحة ولا خلفيات ولا تلاشي"),
    LIGHTEST("الأخف", "وصور أصغر وبدون تجهيز في الخلفية");
    companion object { fun of(i: Int) = entries[i.coerceIn(0, entries.size - 1)] }
}

/** When to step down and up again (pure, PerfRulesTest). */
object PerfRules {
    /** One look at the frames: [slow] of [frames] took three screen refreshes or more. */
    data class Look(val frames: Int, val slow: Int)
    data class State(
        val level: Int = 0, val bad: Int = 0, val good: Int = 0,
        /** Last change of the level, and the last step up (more effects). */
        val at: Long = 0, val upAt: Long = 0,
        /** How long it has to be calm before the next step up; doubles when a step up did not hold. */
        val calm: Long = CALM,
    )
    const val CALM = 10 * 60_000L
    private const val MAX_CALM = 24 * 3600_000L
    /** A look with fewer frames says nothing (nobody is moving). */
    const val MIN_FRAMES = 60
    private const val DEEPEST = 3

    fun next(s: State, l: Look, now: Long): State {
        if (l.frames < MIN_FRAMES) return s
        val share = 100 * l.slow / l.frames
        return when {
            share >= 25 -> if (s.bad + 1 >= 2) down(s, now) else s.copy(bad = s.bad + 1, good = 0)
            share <= 8 -> {
                val x = s.copy(bad = 0, good = s.good + 1)
                if (x.level > 0 && x.good >= 6 && now - x.at >= x.calm) x.copy(level = x.level - 1, good = 0, at = now, upAt = now) else x
            }
            else -> s.copy(bad = 0)
        }
    }

    /** The memory is nearly full: one step at once, at most one a minute. */
    fun pressure(s: State, now: Long): State = if (s.at > 0 && now - s.at < 60_000) s.copy(good = 0) else down(s, now)

    private fun down(s: State, now: Long): State {
        val tooSoon = s.upAt > 0 && now - s.upAt < 15 * 60_000L   // the last step up did not hold
        return s.copy(level = (s.level + 1).coerceAtMost(DEEPEST), bad = 0, good = 0, at = now, calm = if (tooSoon) (s.calm * 2).coerceAtMost(MAX_CALM) else s.calm)
    }
}

/** «أداء التطبيق»: the level in use — the one he fixed, or the one measured from the frames and the memory. */
object Perf {
    private const val WINDOW = 15_000L
    private const val SLOW_NS = 48_000_000L
    var level by mutableStateOf(PerfLevel.FULL)
        private set
    @Volatile private var state = PerfRules.State()
    private var frames = 0
    private var slow = 0
    private var since = 0L

    val peek get() = level < PerfLevel.MEDIUM
    val portraits get() = level < PerfLevel.MEDIUM
    val backdrops get() = level < PerfLevel.LIGHT
    val fades get() = level < PerfLevel.LIGHT
    /** The slight lift of the card with the focus. */
    val lift get() = level < PerfLevel.LIGHTEST
    val prepare get() = level < PerfLevel.LIGHTEST
    /** Pictures are decoded at this share of the size they are drawn at. */
    val imageScale get() = if (level < PerfLevel.LIGHTEST) 1f else 0.66f

    private fun now() = SystemClock.elapsedRealtime()

    fun attach(a: Activity) {
        Diag.prefs()?.getInt("perf_level", 0)?.let { state = state.copy(level = it.coerceIn(0, 3), at = now()) }
        apply()
        val worker = Diag.worker ?: return
        // only frames that are really drawn are counted; nothing runs while the screen stands still
        runCatching { a.window.addOnFrameMetricsAvailableListener(listener, worker) }
    }
    private val listener = Window.OnFrameMetricsAvailableListener { _, m, dropped -> frame(m.getMetric(FrameMetrics.TOTAL_DURATION), dropped) }

    /** Diagnostics thread. A video draws over the page by itself: its frames say nothing about the pages. */
    private fun frame(ns: Long, dropped: Int) {
        if (Cloud.playback.value) { frames = 0; slow = 0; since = 0; return }
        val t = now()
        if (since == 0L || t - since > 4 * WINDOW) { since = t; frames = 0; slow = 0 }
        frames += 1 + dropped
        if (ns >= SLOW_NS) slow++
        if (t - since < WINDOW) return
        val look = PerfRules.Look(frames, slow)
        since = t; frames = 0; slow = 0
        move(PerfRules.next(state, look, t))
    }

    /** [DiagMonitor]: the app is close to its memory limit. A playing video fills it by itself, which says nothing about the pages. */
    fun pressure() { if (!Cloud.playback.value) move(PerfRules.pressure(state, now())) }

    private fun move(s: PerfRules.State) {
        val before = state.level
        state = s
        if (s.level == before) return
        Diag.prefs()?.edit()?.putInt("perf_level", s.level)?.apply()
        if (WatchLocalPrefs.perfFixed.value < 0) Diag.event("memory", "الأداء: " + PerfLevel.of(before).title + " ← " + PerfLevel.of(s.level).title, DiagMonitor.memShort())
        android.os.Handler(android.os.Looper.getMainLooper()).post { apply() }
    }

    /** Main thread; also after he fixed a level or gave it back. */
    fun apply() {
        val fixed = WatchLocalPrefs.perfFixed.value
        level = PerfLevel.of(if (fixed >= 0) fixed else state.level)
    }
}
