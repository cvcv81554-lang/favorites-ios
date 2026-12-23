package com.favlib.tv.player

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/** What he chose inside a player, for both players and kept for the next time. Main thread. */
object PlayPrefs {
    private var sp: SharedPreferences? = null

    /** «صوت الليل». */
    var night by mutableStateOf(false); private set
    /** «حركة ناعمة»: the screen follows the video's frame rate. */
    var smooth by mutableStateOf(true); private set
    /** The information line over the video. */
    var info by mutableStateOf(false); private set
    var look by mutableStateOf(Look()); private set

    fun attach(ctx: Context) {
        if (sp != null) return
        // the same file as the other TV-only watch settings, so a copy of it has these too
        val p = ctx.applicationContext.getSharedPreferences("watch_local", Context.MODE_PRIVATE)
        sp = p
        reload()
    }
    /** Also after a restored copy. */
    fun reload() {
        val p = sp ?: return
        night = p.getBoolean("play_night", false)
        smooth = p.getBoolean("play_smooth", true)
        info = p.getBoolean("play_info", false)
        look = Look.read(p.getString("play_look", null))
    }

    fun chooseNight(on: Boolean) { night = on; sp?.edit()?.putBoolean("play_night", on)?.apply() }
    fun chooseSmooth(on: Boolean) { smooth = on; sp?.edit()?.putBoolean("play_smooth", on)?.apply() }
    fun chooseInfo(on: Boolean) { info = on; sp?.edit()?.putBoolean("play_info", on)?.apply() }
    fun chooseLook(l: Look) { look = l; sp?.edit()?.putString("play_look", l.text())?.apply() }
}
