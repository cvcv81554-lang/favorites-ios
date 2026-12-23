package com.favlib.tv.player

import android.os.SystemClock
import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color

/**
 * «تعتيم»: the picture stops and the whole screen goes black without leaving the video; any button brings it back as it was.
 * One for the whole app (every player, the clips, a site's page): it covers everything and [com.favlib.tv.MainActivity]
 * gives it the buttons first, so none of them reaches what is underneath.
 */
object Blackout {
    var on by mutableStateOf(false)
        private set
    private var back: () -> Unit = {}
    private var waking = -1

    /** [onBack] runs when the picture is back (play again if it was playing). */
    fun show(onBack: () -> Unit = {}) { back = onBack; on = true }

    fun hide(resume: Boolean = true) {
        if (!on) return
        on = false
        val b = back
        back = {}
        if (resume) b()
    }

    /** Last button press in the app (elapsed ms): the TV prepares things only when nobody is using it. */
    @Volatile var lastKey = SystemClock.elapsedRealtime()
        private set

    /** true = taken. The button that woke the screen does nothing else, its release included; volume keeps working. */
    fun key(e: KeyEvent): Boolean {
        lastKey = SystemClock.elapsedRealtime()
        if (e.keyCode == waking) {
            if (e.action == KeyEvent.ACTION_UP) waking = -1
            if (e.repeatCount > 0 || e.action == KeyEvent.ACTION_UP) return true
            waking = -1
        }
        if (e.keyCode in setOf(KeyEvent.KEYCODE_VOLUME_UP, KeyEvent.KEYCODE_VOLUME_DOWN, KeyEvent.KEYCODE_VOLUME_MUTE)) return false
        if (StillWatching.asking) {
            if (e.action == KeyEvent.ACTION_DOWN) { waking = e.keyCode; StillWatching.answer(true) }
            return true
        }
        if (!on) return false
        // the press that asked for the black screen may still be held down
        if (e.action == KeyEvent.ACTION_DOWN && e.repeatCount == 0) { waking = e.keyCode; hide() }
        return true
    }
}

/** Above everything the app shows. */
@Composable
fun BlackoutCover() {
    StillCard()
    if (Blackout.on) Box(Modifier.fillMaxSize().background(Color.Black))
}
