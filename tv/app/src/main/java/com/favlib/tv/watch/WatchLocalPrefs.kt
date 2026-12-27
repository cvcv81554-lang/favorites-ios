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
        read(p)
        // the old «الوضع الخفيف» switch becomes a fixed level
        val old = ctx.applicationContext.getSharedPreferences("display_options", Context.MODE_PRIVATE)
        if (old.getBoolean("light", false) && !p.contains("perf_fixed")) { setPerfFixed(2); old.edit().remove("light").apply() }
    }

    private fun read(p: SharedPreferences) {
        _trailerHero.value = p.getBoolean(K_TRAILER, true)
        _askSource.value = p.getBoolean(K_ASK, false)
        _noticeHidden.value = p.getBoolean(K_NOTICE, false)
        _views.value = Browse.decodeViews(p.getString(K_VIEWS, null))
        _siteKind.value = p.getString("site_kind", null)?.takeIf { it != "saved" } ?: "full"
        _siteHd.value = p.getBoolean("site_hd", true)
        _tvHome.value = p.getBoolean("tv_home_row", false)
        _peek.value = p.getBoolean("card_peek", true)
        _auto.value = p.getInt("perf_fixed", -1).coerceIn(-1, 3)
        _saver.value = p.getInt("saver_minutes", 0).coerceIn(0, 60)
        _saverNames.value = p.getBoolean("saver_names", false)
        _homeTime.value = p.getBoolean("home_time", true)
        _autoUpdate.value = p.getBoolean("auto_update", true)
    }

    private val _homeTime = MutableStateFlow(true)
    private val _autoUpdate = MutableStateFlow(true)

    /** The home page's rows follow the hour and the day ([DayRhythm]). */
    val homeTime: StateFlow<Boolean> = _homeTime.asStateFlow()
    /** New versions are looked for and downloaded by themselves. */
    val autoUpdate: StateFlow<Boolean> = _autoUpdate.asStateFlow()
    fun setHomeTime(on: Boolean) { _homeTime.value = on; sp?.edit()?.putBoolean("home_time", on)?.apply() }
    fun setAutoUpdate(on: Boolean) { _autoUpdate.value = on; sp?.edit()?.putBoolean("auto_update", on)?.apply() }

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

    private val _auto = MutableStateFlow(-1)
    private val _saver = MutableStateFlow(0)
    private val _saverNames = MutableStateFlow(false)

    /** «أداء التطبيق»: the level he fixed ([com.favlib.tv.diag.PerfLevel]), -1 = by itself. */
    val perfFixed: StateFlow<Int> = _auto.asStateFlow()
    /** «شاشة التوقف»: minutes without a button before his favourites' photos show, 0 = off. */
    val saverMinutes: StateFlow<Int> = _saver.asStateFlow()
    val saverNames: StateFlow<Boolean> = _saverNames.asStateFlow()
    fun setPerfFixed(v: Int) { _auto.value = v; sp?.edit()?.putInt("perf_fixed", v)?.apply() }
    fun setSaverMinutes(v: Int) { _saver.value = v; sp?.edit()?.putInt("saver_minutes", v)?.apply() }
    fun setSaverNames(on: Boolean) { _saverNames.value = on; sp?.edit()?.putBoolean("saver_names", on)?.apply() }

    /** For [com.favlib.tv.sync.TvBackup]: these settings and nothing else in the file. */
    private val BOOLS = setOf(K_TRAILER, K_ASK, "site_hd", "tv_home_row", "card_peek", "saver_names", "play_night", "play_captions", "play_smooth", "play_info",
        "play_even", "play_soft", "home_time", "auto_update")
    private val INTS = setOf("perf_fixed", "saver_minutes")
    private val TEXTS = setOf(K_VIEWS, "site_kind", "play_look", "play_zoom")
    internal val KEPT = BOOLS + INTS + TEXTS
    internal fun export(): String = encode(sp?.all.orEmpty().filterKeys { it in KEPT })
    internal fun encode(m: Map<String, Any?>): String = kotlinx.serialization.json.JsonObject(m.toSortedMap().mapNotNull { (k, v) ->
        when (v) {
            is Boolean -> k to kotlinx.serialization.json.JsonPrimitive(v)
            is Int -> k to kotlinx.serialization.json.JsonPrimitive(v)
            is String -> k to kotlinx.serialization.json.JsonPrimitive(v)
            else -> null
        }
    }.toMap()).toString()
    internal fun decode(s: String): Map<String, Any> {
        val o = kotlinx.serialization.json.Json.parseToJsonElement(s) as? kotlinx.serialization.json.JsonObject ?: return emptyMap()
        return o.mapNotNull { (k, v) ->
            val p = v as? kotlinx.serialization.json.JsonPrimitive ?: return@mapNotNull null
            val x: Any? = if (p.isString) p.content else when (p.content) { "true" -> true; "false" -> false; else -> p.content.toIntOrNull() }
            // another type under a key would throw at every start
            if ((x is Boolean && k in BOOLS) || (x is Int && k in INTS) || (x is String && k in TEXTS)) k to x else null
        }.toMap()
    }
    internal fun import(s: String) {
        val p = sp ?: return
        val e = p.edit()
        for ((k, v) in decode(s)) when (v) { is Boolean -> e.putBoolean(k, v); is Int -> e.putInt(k, v); is String -> e.putString(k, v) }
        e.apply()
        runCatching { read(p) }
        android.os.Handler(android.os.Looper.getMainLooper()).post { com.favlib.tv.player.PlayPrefs.reload() }
    }

    /** Last browser tab (the screen opens where you left it). */
    var lastTab: String
        get() = sp?.getString(K_TAB, null) ?: BrowseTab.ForYou.id
        set(v) { sp?.edit()?.putString(K_TAB, v)?.apply() }

    fun setTrailerHero(on: Boolean) {
        _trailerHero.value = on
        sp?.edit()?.putBoolean(K_TRAILER, on)?.apply()
    }
}
