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
    /** The same loudness for every video. */
    var even by mutableStateOf(true); private set
    /** The sound rises gently when a video starts. */
    var soft by mutableStateOf(true); private set
    /** «ترجمة عربية», made by the phone. */
    var captions by mutableStateOf(false); private set
    var captionSize by mutableStateOf(1); private set
    /** Seconds; more = the lines come later. For this sitting. */
    var captionShift by mutableStateOf(0.0); private set
    /** [Zoom] choices by site / studio. */
    var zooms by mutableStateOf<Map<String, Int>>(emptyMap()); private set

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
        even = p.getBoolean("play_even", true)
        soft = p.getBoolean("play_soft", true)
        captions = p.getBoolean("play_captions", false)
        captionSize = p.getInt("play_caption_size", 1)
        zooms = Zoom.read(p.getString("play_zoom", null))
    }

    fun chooseCaptions(on: Boolean) { captions = on; sp?.edit()?.putBoolean("play_captions", on)?.apply() }
    fun chooseCaptionSize(n: Int) { captionSize = n; sp?.edit()?.putInt("play_caption_size", n)?.apply() }
    fun shiftCaptions(by: Double) { captionShift = (captionShift + by).coerceIn(-10.0, 10.0) }
    fun chooseNight(on: Boolean) { night = on; sp?.edit()?.putBoolean("play_night", on)?.apply() }
    fun chooseSmooth(on: Boolean) { smooth = on; sp?.edit()?.putBoolean("play_smooth", on)?.apply() }
    fun chooseInfo(on: Boolean) { info = on; sp?.edit()?.putBoolean("play_info", on)?.apply() }
    fun chooseLook(l: Look) { look = l; sp?.edit()?.putString("play_look", l.text())?.apply() }
    fun chooseEven(on: Boolean) { even = on; sp?.edit()?.putBoolean("play_even", on)?.apply() }
    fun chooseSoft(on: Boolean) { soft = on; sp?.edit()?.putBoolean("play_soft", on)?.apply() }
    /** [key] "" (a work without a studio) = for everything. */
    fun chooseZoom(key: String, v: Int) = keep(Zoom.put(zooms, key.ifEmpty { Zoom.ALL }, v))
    fun zoomForAll(v: Int) = keep(Zoom.put(emptyMap(), Zoom.ALL, v))
    private fun keep(m: Map<String, Int>) { zooms = m; sp?.edit()?.putString("play_zoom", Zoom.text(m))?.apply() }
}
