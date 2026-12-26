package com.favlib.tv.ui

import android.app.Instrumentation
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import com.favlib.tv.data.RemoteBus
import com.favlib.tv.data.RemotePlay
import com.favlib.tv.player.Blackout
import com.favlib.tv.sync.RemoteCommand
import com.favlib.tv.sync.RemoteRules
import java.lang.ref.WeakReference
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * The phone as a remote (`/v1/remote`, tv/SYNC.md v3). Buttons are pressed the way a test does it: into the window of this
 * app that has the focus, dialogs included — Android refuses anything outside the app, so it can only act in here.
 * [com.favlib.tv.sync.RemoteRules] has already turned away the lock screen and the background.
 */
object RemoteHands {
    private val hands by lazy { Instrumentation() }
    /** One button after the other; more than eight waiting means the screen is stuck: the rest are dropped. */
    private val line = ThreadPoolExecutor(1, 1, 20, TimeUnit.SECONDS, LinkedBlockingQueue(8), { r -> Thread(r, "fav-remote") }, ThreadPoolExecutor.DiscardPolicy())
        .apply { allowCoreThreadTimeOut(true) }
    private val main by lazy { Handler(Looper.getMainLooper()) }

    /** The on-screen keyboard of a page takes text from the phone as if it was typed on it (set while one is shown). */
    @Volatile var pad: ((String) -> Unit)? = null
    /** The shell's route: what plays decides how it is blacked out. */
    @Volatile var route = ""
    @Volatile private var activity: WeakReference<android.app.Activity>? = null
    @Volatile private var app: android.content.Context? = null
    fun attach(a: android.app.Activity) { activity = WeakReference(a); app = a.applicationContext }

    /** Sync thread. "" = done. */
    fun run(c: RemoteCommand): String = when (c.cmd) {
        "key" -> if (c.key == "home") open("home") else { press(RemoteRules.KEYS.getValue(c.key), long = c.key == "okLong"); "" }
        "text" -> if (type(c.text)) "" else "bad"
        "seek" -> {
            val key = RemoteBus.nowPlaying.value?.item?.key
            if (RemoteBus.controls.subscriptionCount.value > 0 && RemoteBus.controls.tryEmit(RemotePlay(kind = "seekCurrent", workKey = key, startAt = c.to))) "" else "bad"
        }
        "blackout" -> { black(c.on); "" }
        "open" -> open(c.route)
        "lock" -> lock()
        else -> "bad"
    }

    /**
     * «اقفل التلفزيون»: the player goes, the screen is black, and behind the black is the PIN lock; without a PIN the home page.
     * In the background there is nothing to hide: the app asks for the PIN when it is opened next.
     */
    private fun lock(): String {
        val pin = com.favlib.tv.ui.lock.PinStore(app ?: return "background").isSet()
        main.post {
            com.favlib.tv.player.StillWatching.cancel()
            com.favlib.tv.ui.saver.Saver.hide()
            Blackout.hide(resume = false)
            if (pin) Session.lock() else RemoteBus.open.tryEmit("home")
            if (com.favlib.tv.diag.DiagMonitor.foreground) Blackout.show()
        }
        return if (pin) "" else RemoteRules.NO_PIN
    }

    private fun open(route: String): String {
        main.post { Blackout.hide(resume = false); com.favlib.tv.ui.saver.Saver.hide() }
        return if (RemoteBus.open.subscriptionCount.value > 0 && RemoteBus.open.tryEmit(route)) "" else "background"
    }

    private fun press(code: Int, long: Boolean) = line.execute {
        val down = SystemClock.uptimeMillis()
        fun send(action: Int, repeat: Int, flags: Int = 0) {
            // the lock can come up between two presses
            if (RemoteBus.locked.value) return
            try { hands.sendKeySync(KeyEvent(down, SystemClock.uptimeMillis(), action, code, repeat, 0, -1, 0, KeyEvent.FLAG_FROM_SYSTEM or flags)) }
            catch (e: SecurityException) { }   // the focus is in another app's window (the TV's own menu)
            catch (e: RuntimeException) { }
        }
        send(KeyEvent.ACTION_DOWN, 0)
        if (long) {
            // Android repeats a held button only for real remotes: the repeats a long press is made of are sent by hand
            Thread.sleep(420)
            for (i in 1..3) { send(KeyEvent.ACTION_DOWN, i, if (i == 1) KeyEvent.FLAG_LONG_PRESS else 0); Thread.sleep(60) }
        }
        send(KeyEvent.ACTION_UP, 0)
    }

    /** Text goes to the page's on-screen keyboard, else to the text field with the focus. */
    private fun type(text: String): Boolean {
        var done = false
        val latch = CountDownLatch(1)
        main.post {
            try {
                val p = pad
                if (p != null) { p(text); done = true } else {
                    val field = window()?.findFocus()
                    done = field != null && field.onCheckIsTextEditor() && field.onCreateInputConnection(EditorInfo())?.commitText(text, 1) == true
                }
            } catch (e: Exception) { } finally { latch.countDown() }
        }
        return latch.await(2, TimeUnit.SECONDS) && done
    }

    /** The root view of the window with the focus (a dialog has its own). Main thread. */
    private fun window(): View? {
        if (Build.VERSION.SDK_INT >= 29) android.view.inspector.WindowInspector.getGlobalWindowViews().lastOrNull { it.hasWindowFocus() }?.let { return it }
        return activity?.get()?.window?.decorView
    }

    private fun black(on: Boolean) {
        main.post {
            if (on == Blackout.on) return@post
            if (!on) { Blackout.hide(); return@post }
            when (route) {
                // the player stops by itself and goes on when the picture is back; never a pressed button: it could land on a row of its panel
                Routes.PLAYER, "web" -> if (RemoteBus.controls.subscriptionCount.value == 0 || !RemoteBus.controls.tryEmit(RemotePlay(kind = "blackoutCurrent"))) Blackout.show()
                // held OK is a like there
                Routes.CLIPS, "glimpses" -> {
                    press(KeyEvent.KEYCODE_MEDIA_PAUSE, false)   // before the cover: any button lifts it
                    line.execute { main.post { Blackout.show { press(KeyEvent.KEYCODE_MEDIA_PLAY, false) } } }
                }
                else -> Blackout.show()
            }
        }
    }
}
