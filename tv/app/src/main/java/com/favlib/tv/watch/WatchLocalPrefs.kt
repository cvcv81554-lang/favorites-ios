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
    private const val K_ASK = "ask_source"
    private const val K_VIEWS = "browse_views"
    private const val K_TAB = "browse_tab"
    private const val K_NOTICE = "addons_notice_hidden"

    @Volatile private var sp: SharedPreferences? = null
    private val _trailerHero = MutableStateFlow(true)

    /** Play the work's trailer muted behind the item page (default on). */
    val trailerHero: StateFlow<Boolean> = _trailerHero.asStateFlow()

    private val _askSource = MutableStateFlow(false)
    private val _views = MutableStateFlow<List<SavedView>>(emptyList())

    /** «اسألني كل مرة»: show the source choice before playing (off = one tap plays the best source). */
    val askSource: StateFlow<Boolean> = _askSource.asStateFlow()

    /** Saved browser views (name + tab + filters), newest first. */
    val views: StateFlow<List<SavedView>> = _views.asStateFlow()

    private val _noticeHidden = MutableStateFlow(false)

    /** «أضف إضافاتك…» was closed; comes back only if add-ons are added and all removed again. */
    val noticeHidden: StateFlow<Boolean> = _noticeHidden.asStateFlow()

    fun setNoticeHidden(on: Boolean) {
        if (_noticeHidden.value == on) return
        _noticeHidden.value = on
        sp?.edit()?.putBoolean(K_NOTICE, on)?.apply()
    }

    fun attach(ctx: Context) {
        if (sp != null) return
        val p = ctx.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)
        sp = p
        _trailerHero.value = p.getBoolean(K_TRAILER, true)
        _askSource.value = p.getBoolean(K_ASK, false)
        _noticeHidden.value = p.getBoolean(K_NOTICE, false)
        _views.value = Browse.decodeViews(p.getString(K_VIEWS, null))
        _siteKind.value = p.getString("site_kind", null)?.takeIf { it != "saved" } ?: "full"
        _siteHd.value = p.getBoolean("site_hd", true)
        _tvHome.value = p.getBoolean("tv_home_row", false)
        _peek.value = p.getBoolean("card_peek", true)
    }

    fun setAskSource(on: Boolean) {
        _askSource.value = on
        sp?.edit()?.putBoolean(K_ASK, on)?.apply()
    }

    fun setViews(v: List<SavedView>) {
        _views.value = v
        sp?.edit()?.putString(K_VIEWS, Browse.encodeViews(v))?.apply()
    }

    private val _siteKind = MutableStateFlow("full")
    private val _siteHd = MutableStateFlow(true)

    /** «من المواقع»: which videos show: "full", "clips", "maybe" (not proven), "saved". */
    val siteKind: StateFlow<String> = _siteKind.asStateFlow()

    /** «جودة عالية»: results known to be under 720 are left out. */
    val siteHd: StateFlow<Boolean> = _siteHd.asStateFlow()
    fun setSiteKind(k: String) { _siteKind.value = k; sp?.edit()?.putString("site_kind", k)?.apply() }
    fun setSiteHd(on: Boolean) { _siteHd.value = on; sp?.edit()?.putBoolean("site_hd", on)?.apply() }

    private val _tvHome = MutableStateFlow(false)
    private val _peek = MutableStateFlow(true)

    /** «Play Next» on the TV's own home screen: off, because anyone who turns the TV on sees it. */
    val tvHome: StateFlow<Boolean> = _tvHome.asStateFlow()
    /** A site card plays a short silent look after two seconds on it. */
    val peek: StateFlow<Boolean> = _peek.asStateFlow()
    fun setTvHome(on: Boolean) { _tvHome.value = on; sp?.edit()?.putBoolean("tv_home_row", on)?.apply() }
    fun setPeek(on: Boolean) { _peek.value = on; sp?.edit()?.putBoolean("card_peek", on)?.apply() }

    /** Last browser tab (the screen opens where you left it). */
    var lastTab: String
        get() = sp?.getString(K_TAB, null) ?: BrowseTab.ForYou.id
        set(v) { sp?.edit()?.putString(K_TAB, v)?.apply() }

    fun setTrailerHero(on: Boolean) {
        _trailerHero.value = on
        sp?.edit()?.putBoolean(K_TRAILER, on)?.apply()
    }
}
