package com.favlib.tv.player

import android.os.SystemClock
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay

/** When to ask «لسا تتفرج؟»: three videos in a row that started by themselves, or two hours, without a button (PlayComfortTest). */
class StillRule(private val videos: Int = 3, private val quietMs: Long = 2 * 3600_000L) {
    private var count = 0
    private var last = 0L

    /** The next video starts; it started by itself when no button was pressed just now. */
    fun next(now: Long, lastKey: Long) {
        count = if (now - lastKey < 2_000) 0 else if (lastKey > last) 1 else count + 1
        last = now
    }
    fun due(now: Long, lastKey: Long) = (count >= videos && lastKey <= last) || now - lastKey >= quietMs
}

/**
 * «لسا تتفرج؟» for both players: the player pauses and asks; any button is a yes ([Blackout.key] hands it over), a minute
 * without one is a no. The card is drawn above everything ([BlackoutCover]).
 */
object StillWatching {
    const val WAIT_SEC = 60
    private val rule = StillRule()
    private var yes: () -> Unit = {}
    private var no: () -> Unit = {}
    private var touchedAt = 0L
    private var nextAt = -10_000L
    var asking by mutableStateOf(false)
        private set

    private fun now() = SystemClock.elapsedRealtime()
    private fun lastKey() = maxOf(Blackout.lastKey, touchedAt)

    /** Another sign of life than a button: a command from the phone. */
    fun touched() { touchedAt = now(); if (asking) answer(true) }
    fun next() { nextAt = now(); rule.next(nextAt, lastKey()) }
    /** The next one took a while to be found: still the one [next] told of. */
    fun found() { if (now() - nextAt < 90_000) nextAt = now() }
    /** A video was opened: by him, unless it is the next one that [next] just told of. */
    fun opened() { if (now() - nextAt > 3_000) touched() }
    /** Asked every second while something plays. */
    fun due() = !asking && rule.due(now(), lastKey())
    fun ask(onYes: () -> Unit, onNo: () -> Unit) { yes = onYes; no = onNo; asking = true }
    fun answer(still: Boolean) {
        if (!asking) return
        val f = if (still) yes else no
        cancel()
        if (still) touchedAt = now()
        f()
    }
    /** The player is gone. */
    fun cancel() { asking = false; yes = {}; no = {} }
}

@Composable
internal fun StillCard() {
    if (!StillWatching.asking) return
    var left by androidx.compose.runtime.remember { mutableIntStateOf(StillWatching.WAIT_SEC) }
    LaunchedEffect(Unit) {
        while (left > 0) { delay(1_000); left-- }
        StillWatching.answer(false)
    }
    Box(Modifier.fillMaxSize()) {
        CenterCard {
            Text("لسا تتفرج؟", style = MaterialTheme.typography.headlineMedium, color = Fav.text)
            Text("اضغط أي زر وتكمل.", style = com.favlib.tv.ui.theme.FavType.lead, color = Fav.text)
            Text("بدون رد أوقّفه بعد $left ث", style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
        }
    }
}
