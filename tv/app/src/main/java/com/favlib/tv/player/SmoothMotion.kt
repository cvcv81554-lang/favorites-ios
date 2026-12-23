package com.favlib.tv.player

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import kotlin.math.abs
import kotlin.math.roundToInt

/** One mode of the screen. */
data class ScreenMode(val id: Int, val w: Int, val h: Int, val hz: Float)

/** Which screen mode shows a frame rate evenly (PlayComfortTest). */
object RateRules {
    private val KNOWN = floatArrayOf(23.976f, 24f, 25f, 29.97f, 30f, 50f, 59.94f, 60f)
    /** 24 on a 23.976 screen repeats one frame in 40 seconds: nobody sees it. */
    private const val EVEN = 0.0015f

    /** A rate read from a file or measured, as the real rate it stands for; 0 = none of them (variable). */
    fun real(fps: Float): Float {
        if (fps <= 0f) return 0f
        val k = KNOWN.minBy { abs(it - fps) }
        return if (abs(k - fps) / k <= 0.01f) k else 0f
    }

    /** The mean rate of frames shown at [us] (any order), 0 when there are too few or they are not regular. */
    fun measure(us: List<Long>): Float {
        val t = us.distinct().sorted()
        if (t.size < 24) return 0f
        val mean = (t.last() - t.first()).toDouble() / (t.size - 1)
        if (mean <= 0 || t.zipWithNext().any { (a, b) -> b - a > mean * 1.7 || b - a < mean * 0.3 }) return 0f
        return real((1_000_000 / mean).toFloat())
    }

    private fun off(hz: Float, fps: Float): Float {
        val n = (hz / fps).roundToInt()
        return if (n < 1) 1f else abs(hz / (n * fps) - 1f)
    }

    /** The mode to change to, null = stay. Only the same picture size, so nothing on screen is laid out again. */
    fun pick(fps: Float, modes: List<ScreenMode>, now: ScreenMode): ScreenMode? {
        if (fps <= 0f || off(now.hz, fps) <= EVEN) return null
        return modes.filter { it.w == now.w && it.h == now.h && it.id != now.id && off(it.hz, fps) <= EVEN }
            .sortedWith(compareBy<ScreenMode> { (off(it.hz, fps) * 2000).roundToInt() }.thenByDescending { it.hz }).firstOrNull()
    }
}

/**
 * Asks Android for the screen mode that fits the video (the window's preferred mode, which works on every Android TV;
 * Media3 itself still hints the frame rate where the change is seamless). One change per video; a TV that doesn't follow
 * the request, or keeps being asked, is left alone until the app starts again.
 */
internal object DisplayRate {
    private val main = Handler(Looper.getMainLooper())
    private var window: Activity? = null
    private var asked = 0
    private var recent = ArrayList<Long>()
    private var broken = false
    private val restore = Runnable { reset() }

    fun activity(ctx: Context): Activity? {
        var c: Context? = ctx
        while (c is ContextWrapper) { if (c is Activity) return c; c = c.baseContext }
        return null
    }

    @Suppress("DEPRECATION")
    private fun display(a: Activity) = a.windowManager.defaultDisplay

    private fun android.view.Display.Mode.mine() = ScreenMode(modeId, physicalWidth, physicalHeight, refreshRate)

    fun now(a: Activity): ScreenMode = display(a).mode.mine()

    /** false = this TV has one rate for its picture size: nothing to choose. */
    fun several(a: Activity): Boolean {
        val n = now(a)
        return display(a).supportedModes.map { it.mine() }.any { it.w == n.w && it.h == n.h && abs(it.hz - n.hz) > 0.5f }
    }

    /** A video of [fps] is on screen. */
    fun want(a: Activity, fps: Float) {
        main.removeCallbacks(restore)
        if (broken) return
        val m = RateRules.pick(fps, display(a).supportedModes.map { it.mine() }, now(a)) ?: return
        if (m.id == asked && window === a) return
        val t = SystemClock.elapsedRealtime()
        recent.removeAll { t - it > 60_000 }
        if (recent.size >= 3) { stop(); return }
        recent.add(t)
        window = a
        asked = m.id
        set(a, m.id)
        main.postDelayed({ if (window === a && asked == m.id && !a.isDestroyed && now(a).id != m.id) stop() }, 5_000)
    }

    private fun stop() { broken = true; reset() }
    private fun set(a: Activity, id: Int) { a.window.attributes = a.window.attributes.apply { preferredDisplayModeId = id } }
    private fun reset() {
        val a = window ?: return
        window = null
        asked = 0
        if (!a.isDestroyed) set(a, 0)
    }

    /** The video is over. A moment is left for the next one, so the screen doesn't change twice between two videos. */
    fun letGo() { main.removeCallbacks(restore); main.postDelayed(restore, 1_500) }
}
