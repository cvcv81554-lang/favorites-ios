package com.favlib.tv.watch

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** TV-only watch settings (not synced with the phone). */
object WatchLocalPrefs {
    private const val FILE = "watch_local"
    private const val K_TRAILER = "trailer_hero"

    @Volatile private var sp: SharedPreferences? = null
    private val _trailerHero = MutableStateFlow(true)

    /** Play the work's trailer muted behind the item page (default on). */
    val trailerHero: StateFlow<Boolean> = _trailerHero.asStateFlow()

    fun attach(ctx: Context) {
        if (sp != null) return
        val p = ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        sp = p
        _trailerHero.value = p.getBoolean(K_TRAILER, true)
    }

    fun setTrailerHero(on: Boolean) {
        _trailerHero.value = on
        sp?.edit()?.putBoolean(K_TRAILER, on)?.apply()
    }
}
