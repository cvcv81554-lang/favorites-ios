package com.favlib.tv.ui.sites

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Message
import android.view.KeyEvent
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Language
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.sites.Extract
import com.favlib.tv.sites.MediaCand
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.sites.Sites
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay
import org.json.JSONObject

private enum class SiteMode { Resolving, Native, Web }

/**
 * Plays a site video. First tries the app's own player with a direct link read from the page ([Extract]);
 * when there is none (or it fails) the site's page opens in the remote-driven web player below.
 * While the page plays, links its player loads are noticed and ▲ moves to the app's player.
 */
@Composable
fun WebPlayerScreen(nav: AppNav, page: String, title: String) {
    val ctx = androidx.compose.ui.platform.LocalContext.current
    remember { Sites.init(ctx); true }
    val tryNative = remember(page) { Sites.preferNative && Extract.supports(page) }
    var mode by remember(page) { mutableStateOf(if (tryNative) SiteMode.Resolving else SiteMode.Web) }
    var media by remember(page) { mutableStateOf<SiteMedia?>(null) }
    var note by remember(page) { mutableStateOf("") }
    fun savePos(t: Double, d: Double) { if (d > 60 && t > 20) Sites.savePosition(page, if (t > d - 45) 0.0 else t) }

    when (mode) {
        SiteMode.Resolving -> {
            BackHandler { nav.back() }
            LaunchedEffect(page) {
                val m = Extract.resolve(page)
                if (m != null) { media = m; mode = SiteMode.Native }
                else { note = "ما لقيت رابط مباشر — فتحت صفحة الموقع"; mode = SiteMode.Web }
            }
            Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("أجهّز الفيديو من ${siteHost(page)}…", style = MaterialTheme.typography.titleLarge, color = Color.White)
                    if (title.isNotBlank()) Text(title, style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.7f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text("رجوع للإلغاء", style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.6f))
                }
            }
        }
        SiteMode.Native -> {
            BackHandler { nav.back() }
            val m = media
            if (m != null) {
                SiteVideoPlayer(m, page, title,
                    onFail = { note = "ما اشتغل بمشغّل التطبيق — فتحت صفحة الموقع"; media = null; mode = SiteMode.Web },
                    onPosition = { t, d -> savePos(t, d) })
            } else LaunchedEffect(Unit) { mode = SiteMode.Web }
        }
        SiteMode.Web -> WebPage(nav, page, title, note) { m -> media = m; note = ""; mode = SiteMode.Native }
    }
}

/**
 * The site's page inside a WebView, driven by the remote:
 * OK = play/pause, ◀ ▶ = 10 s, ▲ = the app's player when a direct link was seen (else info),
 * ▼ = browse the page (age gate, quality), Back = exit / leave browse mode.
 * The page's <video> is stretched over the screen; popups and jumps to other sites are blocked.
 */
@Composable
private fun WebPage(nav: AppNav, page: String, title: String, note: String, onNative: (SiteMedia) -> Unit) {
    var browse by remember { mutableStateOf(false) }
    var overlayAt by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var status by remember { mutableStateOf(VStatus()) }
    var loading by remember { mutableStateOf(true) }
    var view by remember { mutableStateOf<WebView?>(null) }
    var resumed by remember { mutableStateOf(false) }
    // media requests the page made (from the WebView's network callback, any thread)
    val sniffed = remember { java.util.concurrent.CopyOnWriteArrayList<MediaCand>() }
    var direct by remember { mutableStateOf<SiteMedia?>(null) }
    var noteShown by remember { mutableStateOf(note.isNotEmpty()) }
    LaunchedEffect(note) { if (note.isNotEmpty()) { delay(6_000); noteShown = false } }

    fun js(code: String) { view?.evaluateJavascript(code, null) }

    // Pointer for browse mode (no mouse on a TV): position in WebView pixels.
    var px by remember { mutableStateOf(-1f) }
    var py by remember { mutableStateOf(-1f) }
    fun pointerKey(e: KeyEvent): Boolean {
        val w = view ?: return false
        val handled = e.keyCode in setOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER)
        if (!handled) return false
        if (e.action != KeyEvent.ACTION_DOWN) return true
        if (px < 0) { px = w.width / 2f; py = w.height / 2f }
        val step = when { e.repeatCount > 12 -> 90f; e.repeatCount > 4 -> 50f; else -> 26f }
        when (e.keyCode) {
            KeyEvent.KEYCODE_DPAD_LEFT -> px = (px - step).coerceAtLeast(0f)
            KeyEvent.KEYCODE_DPAD_RIGHT -> px = (px + step).coerceAtMost(w.width - 1f)
            KeyEvent.KEYCODE_DPAD_UP -> { if (py - step < 40f) js("window.scrollBy(0,-260)") else py -= step }
            KeyEvent.KEYCODE_DPAD_DOWN -> { if (py + step > w.height - 40f) js("window.scrollBy(0,260)") else py += step }
            else -> tap(w, px, py)
        }
        return true
    }
    fun savePos() {
        val s = status
        if (s.dur > 60 && s.t > 20) Sites.savePosition(page, if (s.t > s.dur - 45) 0.0 else s.t)
    }

    fun onKey(e: KeyEvent): Boolean {
        if (browse) return pointerKey(e)  // D-pad moves the pointer, OK taps; Back is handled by BackHandler
        if (e.action != KeyEvent.ACTION_DOWN) {
            return e.keyCode in setOf(KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_DPAD_LEFT,
                KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN,
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD, KeyEvent.KEYCODE_MEDIA_REWIND)
        }
        overlayAt = System.currentTimeMillis()
        val step = if (e.repeatCount > 8) 60 else if (e.repeatCount > 2) 30 else 10
        when (e.keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> js("window.__favToggle&&__favToggle()")
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> js("window.__favSeek&&__favSeek($step)")
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_MEDIA_REWIND -> js("window.__favSeek&&__favSeek(-$step)")
            KeyEvent.KEYCODE_DPAD_UP -> direct?.let { m -> if (e.repeatCount == 0) { savePos(); onNative(m) } } // else just shows the overlay
            KeyEvent.KEYCODE_DPAD_DOWN -> { browse = true; px = -1f; js("window.__favRelease&&__favRelease()") }
            else -> return false
        }
        return true
    }

    BackHandler {
        if (browse) { browse = false; js("window.__favFill&&__favFill()"); overlayAt = System.currentTimeMillis() }
        else { savePos(); nav.back() }
    }

    // Poll the page's video state (1 s) — drives the overlay, resume and the "no video" hint.
    LaunchedEffect(view) {
        val v = view ?: return@LaunchedEffect
        var ticks = 0
        while (true) {
            delay(1_000)
            ticks++
            v.evaluateJavascript("window.__favState?__favState():'{}'") { raw ->
                val s = VStatus.parse(raw)
                status = s
                if (s.src.startsWith("http")) Extract.sniffed(s.src)?.let { c -> if (sniffed.none { it.url == c.url }) sniffed.add(0, c) }
                if (sniffed.isNotEmpty()) direct = Extract.fromSniffed(sniffed.toList(), page)
                if (s.has && !resumed && s.dur > 0) {
                    resumed = true
                    val at = Sites.position(page)
                    if (at > 30 && at < s.dur - 60) v.evaluateJavascript("window.__favSeekTo&&__favSeekTo($at)", null)
                }
            }
            // keep re-applying: players rebuild their DOM; after 4 s without a video try the page's iframe / play button
            if (!browse) v.evaluateJavascript("window.__favTick&&__favTick($ticks)", null)
            if (ticks % 15 == 0) savePos()
        }
    }

    val lifecycle = LocalLifecycleOwner.current
    DisposableEffect(lifecycle) {
        val obs = LifecycleEventObserver { _, ev ->
            if (ev == Lifecycle.Event.ON_STOP) { savePos(); view?.evaluateJavascript("window.__favPause&&__favPause()", null); view?.onPause() }
            if (ev == Lifecycle.Event.ON_START) view?.onResume()
        }
        lifecycle.lifecycle.addObserver(obs)
        onDispose { lifecycle.lifecycle.removeObserver(obs) }
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { ctx ->
                TvWebView(ctx) { e -> onKey(e) }.also { w ->
                    setup(w, page, sniffed) { loading = it }
                    presetAgeCookies(page)
                    w.loadUrl(page)
                    w.requestFocus()
                    view = w
                }
            },
            onRelease = { w ->
                savePos()
                w.stopLoading()
                w.loadUrl("about:blank")
                w.destroy()
            },
        )

        val showOverlay = !browse && (System.currentTimeMillis() - overlayAt < 4_000 || !status.has || status.paused)
        if (showOverlay) {
            Box(
                Modifier.fillMaxWidth().align(Alignment.BottomCenter)
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                    .padding(horizontal = 48.dp, vertical = 28.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Filled.Language, null, tint = Fav.gold, modifier = Modifier.size(22.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(siteHost(page), style = MaterialTheme.typography.labelLarge, color = Fav.gold)
                    }
                    if (title.isNotBlank()) Text(title, style = MaterialTheme.typography.titleLarge, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (status.has && status.dur > 0) {
                        Box(Modifier.fillMaxWidth().height(5.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(3.dp))) {
                            Box(Modifier.fillMaxWidth((status.t / status.dur).toFloat().coerceIn(0f, 1f)).height(5.dp).background(Fav.gold, RoundedCornerShape(3.dp)))
                        }
                        Text("${clockText(status.t)} / ${clockText(status.dur)}", style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.85f))
                    } else if (!loading) {
                        Text("ما لقيت الفيديو في الصفحة للحين — اضغط ▼ وتصفّح الصفحة (مثلاً زر التشغيل أو تأكيد العمر)",
                            style = MaterialTheme.typography.bodyMedium, color = Color.White.copy(alpha = 0.85f))
                    }
                    if (direct != null) Text("▲ شغّله بمشغّل التطبيق (أوضح وبدون إعلانات)", style = MaterialTheme.typography.bodyMedium, color = Fav.gold)
                    Text("OK تشغيل/إيقاف  ·  ◀ ▶ عشر ثواني (اضغط مطوّل أسرع)  ·  ▼ تصفّح الصفحة  ·  رجوع للخروج",
                        style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = 0.7f))
                }
            }
        }
        if (browse && px >= 0) {
            val d = androidx.compose.ui.platform.LocalDensity.current
            Box(
                Modifier
                    .offset { androidx.compose.ui.unit.IntOffset((px - with(d) { 13.dp.toPx() }).toInt(), (py - with(d) { 13.dp.toPx() }).toInt()) }
                    .size(26.dp)
                    .background(Fav.gold.copy(alpha = 0.85f), androidx.compose.foundation.shape.CircleShape)
                    .border(3.dp, Color.White, androidx.compose.foundation.shape.CircleShape),
            )
        }
        if (browse) {
            Text(
                "وضع التصفّح: حرّك المؤشر بالأسهم واضغط OK للضغط · رجوع يرجّعك للفيديو",
                style = MaterialTheme.typography.labelLarge, color = Color.Black,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 20.dp)
                    .background(Fav.gold, RoundedCornerShape(20.dp)).padding(horizontal = 18.dp, vertical = 8.dp),
            )
        }
        if (noteShown && note.isNotEmpty()) {
            Text(
                note, style = MaterialTheme.typography.labelLarge, color = Color.Black,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 20.dp)
                    .background(Fav.gold, RoundedCornerShape(20.dp)).padding(horizontal = 18.dp, vertical = 8.dp),
            )
        }
        if (loading && !status.has) {
            Text("أفتح الصفحة…", style = MaterialTheme.typography.titleMedium, color = Color.White,
                modifier = Modifier.align(Alignment.Center))
        }
    }
}

/** A finger tap at (x, y) — what OK does in browse mode. */
private fun tap(w: WebView, x: Float, y: Float) {
    val t = android.os.SystemClock.uptimeMillis()
    val down = android.view.MotionEvent.obtain(t, t, android.view.MotionEvent.ACTION_DOWN, x, y, 0)
    val up = android.view.MotionEvent.obtain(t, t + 60, android.view.MotionEvent.ACTION_UP, x, y, 0)
    down.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
    up.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
    w.dispatchTouchEvent(down); w.dispatchTouchEvent(up)
    down.recycle(); up.recycle()
}

/** WebView that offers key events to the screen first (Compose key modifiers don't see keys inside an interop view). */
@SuppressLint("ViewConstructor")
private class TvWebView(ctx: Context, private val handler: (KeyEvent) -> Boolean) : WebView(ctx) {
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BACK) return super.dispatchKeyEvent(event)
        return handler(event) || super.dispatchKeyEvent(event)
    }
}

@SuppressLint("SetJavaScriptEnabled")
private fun setup(w: WebView, page: String, sniffed: MutableList<MediaCand>, onLoading: (Boolean) -> Unit) {
    val home = baseDomain(Uri.parse(page).host ?: "")
    val brand = home.substringBefore('.')
    Sites.byHost(Uri.parse(page).host ?: "")?.domains?.let { allowed.addAll(it) }
    CookieManager.getInstance().setAcceptCookie(true)
    CookieManager.getInstance().setAcceptThirdPartyCookies(w, true)
    w.setBackgroundColor(android.graphics.Color.BLACK)
    w.isFocusable = true
    w.isFocusableInTouchMode = true
    with(w.settings) {
        javaScriptEnabled = true
        domStorageEnabled = true
        mediaPlaybackRequiresUserGesture = false
        userAgentString = Sites.WEB_UA
        loadWithOverviewMode = true
        useWideViewPort = true
        setSupportMultipleWindows(true)     // + onCreateWindow=false → popups are swallowed
        javaScriptCanOpenWindowsAutomatically = false
        mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
        cacheMode = WebSettings.LOAD_DEFAULT
    }
    // Lets the page script allow the player iframe's host before opening it as the top page.
    w.addJavascriptInterface(object {
        @android.webkit.JavascriptInterface
        fun allow(u: String) { Uri.parse(u).host?.let { allowed.add(baseDomain(it)) } }
    }, "FavHost")
    w.webChromeClient = object : WebChromeClient() {
        override fun onCreateWindow(view: WebView?, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message?): Boolean = false
    }
    w.webViewClient = object : WebViewClient() {
        // Stay on the video's site (and the embed hosts it loads); ad redirects to other sites are dropped.
        // An iframe source we promoted to the top level (hqporner → its player host) is allowed via `allowed`.
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (!request.isForMainFrame) return false
            val host = request.url.host ?: return true
            val d = baseDomain(host)
            // the site's own mirrors (xhamster.com → xhamster.desi) arrive as redirects
            if (request.isRedirect && brand.length >= 4 && d.startsWith(brand)) return false
            return !(d == home || d in allowed)
        }

        // Noticed, never changed: the page's own player requests its video; that link can go to the app's player.
        override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): android.webkit.WebResourceResponse? {
            val u = request.url?.toString() ?: return null
            if (u.startsWith("http") && sniffed.size < 40) Extract.sniffed(u)?.let { c -> if (sniffed.none { it.url == c.url }) sniffed.add(c) }
            return null
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) { onLoading(true) }

        override fun onPageFinished(view: WebView, url: String?) {
            onLoading(false)
            view.evaluateJavascript(INJECT, null)
        }
    }
}

/** Hosts a page's player iframe may live on (registrable domains), added when we promote an iframe. */
private val allowed: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()

/** Common "I'm 18+" cookies, set before the page loads so most age gates never show (harmless elsewhere). */
private fun presetAgeCookies(page: String) {
    val host = Uri.parse(page).host ?: return
    val cm = CookieManager.getInstance()
    val origin = "https://" + baseDomain(host)
    for (c in listOf("age_verified=1", "ageVerified=1", "age_pass=1", "accessAgeDisclaimerPH=1", "accessAgeDisclaimerUK=1",
        "agecheck=1", "over18=1", "adult=1", "disclaimer=1", "warning_seen=1")) {
        cm.setCookie(origin, "$c; path=/; domain=." + baseDomain(host))
    }
    cm.flush()
}

private fun baseDomain(host: String): String {
    val parts = host.lowercase().removePrefix("www.").split('.')
    return if (parts.size >= 2) parts.takeLast(2).joinToString(".") else host
}


private data class VStatus(val has: Boolean = false, val t: Double = 0.0, val dur: Double = 0.0, val paused: Boolean = true, val src: String = "") {
    companion object {
        fun parse(raw: String?): VStatus = runCatching {
            // evaluateJavascript returns the value JSON-encoded: our JSON text arrives as a string literal
            val s = org.json.JSONTokener(raw ?: return VStatus()).nextValue() as? String ?: return VStatus()
            val o = JSONObject(s)
            VStatus(o.optBoolean("has"), o.optDouble("t", 0.0).let { if (it.isNaN()) 0.0 else it },
                o.optDouble("d", 0.0).let { if (it.isNaN() || it.isInfinite()) 0.0 else it }, o.optBoolean("p", true), o.optString("s", ""))
        }.getOrDefault(VStatus())
    }
}

/**
 * Page helpers: find the biggest <video>, stretch it over the screen, play/pause/seek, report state.
 * __favTick: re-apply the stretch; after a few seconds without a video click the page's play button,
 * then try its player iframe as the top page (same-origin rules hide videos inside other sites' iframes).
 */
private const val INJECT = """
(function(){
  if (window.__favReady) return; window.__favReady = true;
  var filled = false, released = false, clicked = 0, promoted = false;
  function vid(){ var vs=[].slice.call(document.querySelectorAll('video')), best=null, ba=-1;
    vs.forEach(function(v){ var r=v.getBoundingClientRect(), a=r.width*r.height + (v.duration>0?1e9:0); if(a>ba){ba=a;best=v;} }); return best; }
  window.__favFill = function(){ released=false; var v=vid(); if(!v) return false;
    v.style.setProperty('position','fixed','important'); v.style.setProperty('left','0','important'); v.style.setProperty('top','0','important');
    v.style.setProperty('width','100vw','important'); v.style.setProperty('height','100vh','important');
    v.style.setProperty('z-index','2147483647','important'); v.style.setProperty('background','#000','important');
    v.style.setProperty('object-fit','contain','important'); v.style.setProperty('max-width','none','important'); v.style.setProperty('max-height','none','important');
    v.controls=false; document.documentElement.style.overflow='hidden'; document.body && (document.body.style.overflow='hidden');
    filled=true; return true; };
  window.__favRelease = function(){ released=true; var v=vid(); if(v){ v.removeAttribute('style'); } document.documentElement.style.overflow=''; if(document.body) document.body.style.overflow=''; };
  window.__favToggle = function(){ var v=vid(); if(!v) return; if(v.paused){ var p=v.play(); if(p&&p.catch)p.catch(function(){}); } else v.pause(); };
  window.__favPause = function(){ var v=vid(); if(v) v.pause(); };
  window.__favSeek = function(d){ var v=vid(); if(!v) return; var t=(v.currentTime||0)+d; if(v.duration>0) t=Math.max(0,Math.min(v.duration-1,t)); v.currentTime=Math.max(0,t); };
  window.__favSeekTo = function(t){ var v=vid(); if(v) v.currentTime=t; };
  window.__favState = function(){ var v=vid(); if(!v) return JSON.stringify({has:false});
    return JSON.stringify({has:true,t:v.currentTime||0,d:(isFinite(v.duration)?v.duration:0),p:v.paused,s:(v.currentSrc||'')}); };
  function gate(){ var words=['i am 18','i am over 18','i\'m 18','im 18','18 or older','over 18','enter','i agree','agree','continue','18+','yes','موافق','دخول','أنا فوق','عمري']; var els=[].slice.call(document.querySelectorAll('button,a,[role=button],.btn,input[type=button],input[type=submit],div[onclick],span[onclick]'));
    for(var i=0;i<els.length;i++){ var t=(els[i].innerText||els[i].value||'').trim().toLowerCase(); if(t.length>0&&t.length<70){ for(var j=0;j<words.length;j++){ if(t.indexOf(words[j])>=0 && t.indexOf('exit')<0 && t.indexOf('leave')<0 && t.indexOf('under')<0){ try{els[i].click();}catch(e){} return; } } } } }
  function playButton(){ var sel=['.fp-play','.vjs-big-play-button','.jw-display-icon-container','.play-button','.big-play','.fluid_initial_play','[class*=play-btn]','[class*=playBtn]','[aria-label*=Play]','[title*=Play]'];
    for(var i=0;i<sel.length;i++){ var e=document.querySelector(sel[i]); if(e){ try{e.click();}catch(x){} return true; } } return false; }
  window.__favTick = function(n){
    if(n===2||n===4||n===7||n===11) gate();
    var v=vid();
    if(v){ if(!released && (!filled || v.style.position!=='fixed')) __favFill();
      if(v.paused && n<12 && !v.__favStarted){ v.__favStarted=true; var p=v.play(); if(p&&p.catch)p.catch(function(){}); } return; }
    if(n>=3 && clicked<3){ clicked++; playButton(); return; }
    if(n>=7 && !promoted){ promoted=true; var fs=[].slice.call(document.querySelectorAll('iframe')), best=null, ba=0;
      fs.forEach(function(f){ var r=f.getBoundingClientRect(), a=r.width*r.height; if(a>ba && f.src && f.src.indexOf('http')===0){ba=a;best=f;} });
      if(best && ba>40000){ try{ FavHost && FavHost.allow(best.src); }catch(e){} location.href=best.src; } }
  };
})();
"""
