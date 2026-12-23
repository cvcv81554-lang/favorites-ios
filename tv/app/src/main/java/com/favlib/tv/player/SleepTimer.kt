package com.favlib.tv.player

import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

/** «مؤقت النوم», one for both players: it goes on from one video to the next. Main thread. */
object SleepTimer {
    /** 0 = off, 1 = at a time, 2 = at the end of this video. */
    var mode by mutableIntStateOf(0); private set
    /** The choice in minutes (mode 1), and how many are left. */
    var minutes by mutableIntStateOf(0); private set
    var leftMin by mutableIntStateOf(0); private set
    private var at = 0L
    private var ticked = 0L

    /** [min] > 0: after that long; -1: at the end of this video; 0: off. Returns what to tell him. */
    fun set(min: Int): String {
        mode = when { min > 0 -> 1; min < 0 -> 2; else -> 0 }
        minutes = min.coerceAtLeast(0)
        leftMin = minutes
        at = SystemClock.elapsedRealtime() + min * 60_000L
        return when (mode) { 1 -> "مؤقت النوم: بعد $min دقيقة"; 2 -> "مؤقت النوم: مع نهاية الفيديو"; else -> "انلغى مؤقت النوم" }
    }

    /**
     * A player opened. A timer that ran out, or «the end of this video», is over once no player was open for a while; between
     * two videos (a link being looked for, another copy) it still counts, or the night would go on without it.
     */
    fun opened() {
        val now = SystemClock.elapsedRealtime()
        if ((mode == 2 || (mode == 1 && now >= at)) && now - ticked > 5 * 60_000L) set(0)
    }

    /** Every second while a player is open; true = time to stop. */
    fun tick(): Boolean {
        ticked = SystemClock.elapsedRealtime()
        if (mode != 1) return false
        val left = at - ticked
        leftMin = ((left + 59_999) / 60_000).toInt().coerceAtLeast(0)
        return left <= 0
    }
}
