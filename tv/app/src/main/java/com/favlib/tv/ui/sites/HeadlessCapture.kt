package com.favlib.tv.ui.sites

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.os.Message
import android.util.Log
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import com.favlib.tv.sites.CapSrc
import com.favlib.tv.sites.Capture
import com.favlib.tv.sites.CaptureFail
import com.favlib.tv.sites.Captured
import com.favlib.tv.sites.Extract
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.sites.Sites
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.resume

/** What a capture gave: links to try in order (best first), or why there are none. */
internal class CaptureResult(val media: List<SiteMedia>, val fail: CaptureFail?)

/**
 * Loads a site page in a WebView nobody sees (it sits behind the «أجهّز الفيديو…» overlay), lets it pass the age gate,
 * mutes it, presses play, and records every media link it touches (network requests, the <video>'s source, player
 * config objects, the per-site parsers over the live HTML). [run] returns the best links for the app's own player;
 * the caller then calls [destroy] — the WebView never plays to the user.
 * Logs one FavSites line per step, host only (no URLs, no cookies).
 */
@SuppressLint("SetJavaScriptEnabled")
internal class HeadlessCapture(ctx: Context, private val page: String) {
    val view: WebView = WebView(ctx)
    private val found = CopyOnWriteArrayList<Captured>()
    private val seq = AtomicInteger()
    private val home = Sites.baseDomain(Uri.parse(page).host ?: "")
    private val brand = home.substringBefore('.')
    private val allowed = HashSet<String>().apply { Sites.byHost(Uri.parse(page).host ?: "")?.domains?.let { addAll(it) } }
    @Volatile private var netFail: CaptureFail? = null
    @Volatile private var httpCode = 0
    @Volatile private var blockRedirect = false
    @Volatile private var loadedAt = 0L
    @Volatile private var mainErr = 0          // WebView error code of the page itself (0 = none)
    @Volatile private var lastTitle = ""
    @Volatile var currentUrl: String = page
        private set
    private var destroyed = false

    /** Progress line for the overlay. */
    @Volatile var progress: String = "أفتح الصفحة…"
        private set

    init { setup() }

    private fun add(c: Captured?) {
        if (c == null || found.size >= 120) return
        if (found.none { it.url == c.url && it.src == c.src && it.dur >= c.dur }) found.add(c)
    }

    private fun setup() {
        val w = view
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(w, true)
        w.setBackgroundColor(android.graphics.Color.BLACK)
        w.isFocusable = false
        w.isFocusableInTouchMode = false
        w.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        with(w.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            mediaPlaybackRequiresUserGesture = false
            userAgentString = Sites.DESKTOP_UA       // desktop pages carry the fullest player data
            loadWithOverviewMode = true
            useWideViewPort = true
            setSupportMultipleWindows(true)          // + onCreateWindow = false → popups are swallowed
            javaScriptCanOpenWindowsAutomatically = false
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            cacheMode = WebSettings.LOAD_DEFAULT
            blockNetworkImage = true                 // no thumbnails/ads pictures: less memory on a 2 GB TV
        }
        w.addJavascriptInterface(object {
            @android.webkit.JavascriptInterface
            fun found(u: String, src: String, label: String) {
                val s = when (src) { "video" -> CapSrc.VIDEO; "net" -> CapSrc.NET; else -> CapSrc.CONFIG }
                add(Capture.candidate(u, s, seq.incrementAndGet(), label = label))
            }
            @android.webkit.JavascriptInterface
            fun allow(u: String) { Uri.parse(u).host?.let { synchronized(allowed) { allowed.add(Sites.baseDomain(it)) } } }
        }, "FavCap")
        w.webChromeClient = object : WebChromeClient() {
            override fun onCreateWindow(view: WebView?, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message?): Boolean = false
        }
        w.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                if (!request.isForMainFrame) return false
                val host = request.url.host ?: return true
                val d = Sites.baseDomain(host)
                if (request.isRedirect && brand.length >= 4 && d.startsWith(brand)) return false
                val ok = d == home || synchronized(allowed) { d in allowed }
                if (!ok && request.isRedirect && Capture.looksLikeBlockHost(host)) blockRedirect = true
                return !ok
            }

            // Noticed, never changed (any thread).
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val u = request.url?.toString() ?: return null
                if (!u.startsWith("http") || request.isForMainFrame) return null
                val h = request.requestHeaders ?: emptyMap()
                fun hdr(n: String) = h.entries.firstOrNull { it.key.equals(n, true) }?.value.orEmpty()
                add(Capture.candidate(u, CapSrc.NET, seq.incrementAndGet(), referer = hdr("Referer"),
                    range = hdr("Range").isNotEmpty(), accept = hdr("Accept")))
                return null
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) { if (url != null) currentUrl = url }

            override fun onPageFinished(view: WebView, url: String?) {
                if (url != null && url.startsWith("http")) currentUrl = url
                loadedAt = System.currentTimeMillis()
                view.evaluateJavascript(CAPTURE_JS, null)
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!request.isForMainFrame) return
                mainErr = error.errorCode
                netFail = when (error.errorCode) {
                    ERROR_HOST_LOOKUP, ERROR_CONNECT, ERROR_TIMEOUT, ERROR_FAILED_SSL_HANDSHAKE, ERROR_IO, ERROR_PROXY_AUTHENTICATION,
                    ERROR_REDIRECT_LOOP -> CaptureFail.BLOCKED
                    else -> CaptureFail.NO_VIDEO
                }
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
                if (request.isForMainFrame) httpCode = errorResponse.statusCode
            }
        }
    }

    private suspend fun js(code: String): String? = if (destroyed) null else withTimeoutOrNull(2_500) {
        suspendCancellableCoroutine { k -> view.evaluateJavascript(code) { r -> if (k.isActive) k.resume(r) } }
    }

    /** Main thread. Up to [Capture.TIMEOUT_MS]; cancel the coroutine to stop (Back). */
    suspend fun run(): CaptureResult {
        val host = siteHost(page)
        Log.i(TAG, "capture start host=$host")
        presetAgeCookies(page)
        view.loadUrl(page)
        val t0 = System.currentTimeMillis()
        var firstGood = 0L
        var htmlReads = 0
        var pageFail: CaptureFail? = null
        var tick = 0
        var tapped = 0
        // a slow network may take long just to deliver the page: wait up to 40 s for it, then the normal window
        while (System.currentTimeMillis() - t0 < Capture.TIMEOUT_MS ||
            (loadedAt == 0L && netFail == null && System.currentTimeMillis() - t0 < 40_000L) ||
            (loadedAt > 0L && found.isEmpty() && System.currentTimeMillis() - loadedAt < 12_000L && System.currentTimeMillis() - t0 < 45_000L)) {
            delay(600)
            tick++
            val now = System.currentTimeMillis()
            if (netFail == CaptureFail.BLOCKED && found.isEmpty()) break
            if (loadedAt > 0) progress = if (found.isEmpty()) "أدوّر على الفيديو في الصفحة…" else "لقيت الفيديو — أجهّزه…"
            // keep the page muted and pressing play; read its videos and page text
            val raw = js(CAPTURE_JS + ";window.__favCapTick&&__favCapTick($tick,${found.isNotEmpty()});window.__favCapState?__favCapState():'{}'")
            val st = parseState(raw)
            if (st != null) {
                for (v in st.videos) if (v.src.startsWith("http")) {
                    Capture.candidate(v.src, CapSrc.VIDEO, seq.incrementAndGet())?.let { add(it.copy(dur = v.dur)) }
                }
                lastTitle = st.title
                pageFail = Capture.classifyPage(st.title, st.text)
                // Cloudflare often solves itself in a few seconds; a block page doesn't
                if (pageFail == CaptureFail.BLOCKED && found.isEmpty() && now - t0 > 4_000) break
                if (pageFail == CaptureFail.CHALLENGE && found.isEmpty() && now - t0 > 12_000) break
            }
            // the live page through the per-site parsers (it passed the age gate / challenge, with its cookies)
            if (loadedAt > 0 && pageFail == null && (htmlReads == 0 && now - loadedAt > 1_200 || htmlReads == 1 && found.isEmpty() && now - t0 > 9_000)) {
                htmlReads++
                readHtml()
            }
            // nothing plays yet: a real tap in the player area (players that only start on a user gesture)
            if (found.isEmpty() && loadedAt > 0 && (tick == 9 || tick == 16) && tapped < 2 && view.width > 0) {
                tapped++
                tap(view, view.width / 2f, view.height * 0.4f)
            }
            if (found.isNotEmpty() && firstGood == 0L) firstGood = now
            if (found.isNotEmpty() && Capture.ready(found, now - firstGood, now - t0)) break
        }
        val ranked = Capture.rank(found.toList()).take(4)
        if (ranked.isEmpty()) {
            val f = when {
                netFail == CaptureFail.BLOCKED || blockRedirect -> CaptureFail.BLOCKED
                pageFail != null -> pageFail
                httpCode == 403 || httpCode == 451 -> CaptureFail.BLOCKED
                httpCode == 429 || httpCode == 503 -> CaptureFail.CHALLENGE
                else -> CaptureFail.NO_VIDEO
            }
            val secs = (System.currentTimeMillis() - t0) / 1000
            val diag = "host=$host · loaded=${loadedAt > 0} · err=$mainErr · http=$httpCode · requests=${seq.get()} · candidates=${found.size} · ${secs}s · page=${runCatching { android.net.Uri.parse(currentUrl).host }.getOrNull().orEmpty()} · title=${lastTitle.take(40)}"
            Capture.lastDiag = diag
            Log.i(TAG, "capture fail reason=$f $diag")
            return CaptureResult(emptyList(), f)
        }
        CookieManager.getInstance().flush()
        val referer = currentUrl
        val media = ranked.map { c ->
            SiteMedia(c.url, Capture.headers(c, referer, Sites.DESKTOP_UA, ""), c.quality,
                hls = c.kind == com.favlib.tv.sites.CapKind.HLS, web = true)
        }
        Log.i(TAG, "capture ok host=$host media=${siteHost(media[0].url)} kind=${ranked[0].kind} src=${ranked[0].src} " +
            "q=${ranked[0].quality} n=${found.size} ms=${System.currentTimeMillis() - t0}")
        return CaptureResult(media, null)
    }

    private suspend fun readHtml() {
        val raw = js("(function(){try{var h=document.documentElement.outerHTML;return h.length>2500000?h.slice(0,2500000):h;}catch(e){return ''}})()")
            ?: return
        val html = runCatching { org.json.JSONTokener(raw).nextValue() as? String }.getOrNull().orEmpty()
        if (html.length < 200) return
        val url = currentUrl
        val def = Sites.byHost(Uri.parse(url).host ?: "") ?: Sites.byHost(Uri.parse(page).host ?: "")
        val cands = try { Extract.candidates(def, url, html) } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
        for (c in cands) add(Capture.candidate(Extract.absolute(c.url, url), CapSrc.HTML, seq.incrementAndGet(),
            label = if (c.quality > 0) "${c.quality}p" else "")?.let { if (c.hls && it.kind == com.favlib.tv.sites.CapKind.FILE) it.copy(kind = com.favlib.tv.sites.CapKind.HLS) else it })
        Log.i(TAG, "capture html host=${siteHost(url)} cands=${cands.size}")
    }

    /** Stops and frees the WebView (before the native player starts: one decoder at a time on a 2 GB TV). */
    fun destroy() {
        if (destroyed) return
        destroyed = true
        runCatching {
            view.stopLoading()
            view.loadUrl("about:blank")
            (view.parent as? ViewGroup)?.removeView(view)
            view.removeJavascriptInterface("FavCap")
            view.destroy()
        }
    }

    private class VState(val src: String, val dur: Double)
    private class PState(val title: String, val text: String, val videos: List<VState>)

    private fun parseState(raw: String?): PState? = runCatching {
        val s = org.json.JSONTokener(raw ?: return null).nextValue() as? String ?: return null
        val o = JSONObject(s)
        val arr = o.optJSONArray("v")
        val vids = (0 until (arr?.length() ?: 0)).mapNotNull { i ->
            val v = arr!!.optJSONObject(i) ?: return@mapNotNull null
            val d = v.optDouble("d", 0.0).let { if (it.isNaN() || it.isInfinite()) 0.0 else it }
            VState(v.optString("s", ""), d)
        }
        PState(o.optString("title", ""), o.optString("text", ""), vids)
    }.getOrNull()

    private companion object { const val TAG = "FavSites" }
}

/**
 * Capture helpers in the page: hooks the media element / XHR / fetch to report links, walks player config objects,
 * keeps every video muted, clicks the age gate and the play button, and (no video after ~7 s) opens the player
 * iframe as the page. Idempotent: evaluated on every tick.
 */
internal const val CAPTURE_JS = """
(function(){
  if (window.__favCapOn) return; window.__favCapOn = 1;
  var seen = {};
  function abs(u){ u = String(u||''); if(!u || u.indexOf('blob:')===0 || u.indexOf('data:')===0) return '';
    if(u.indexOf('//')===0) return location.protocol+u; if(u.charAt(0)==='/') return location.origin+u;
    if(u.indexOf('http')!==0){ try{ return new URL(u, location.href).href; }catch(e){ return ''; } } return u; }
  function media(u){ var l=u.toLowerCase(), p=l.split('?')[0];
    return /\.(m3u8|mpd|mp4|m4v|webm|mov)(\/|$)/.test(p) || p.indexOf('/get_file/')>=0 || l.indexOf('format=m3u8')>=0; }
  function rep(u, src, label){ try{ u=abs(u); if(!u || !media(u)) return; var k=src+'|'+u; if(seen[k]) return; seen[k]=1;
    FavCap.found(u, src, String(label||'')); }catch(e){} }
  try{ var P=HTMLMediaElement.prototype, op=P.play;
    P.play=function(){ try{ this.muted=true; this.volume=0; }catch(e){} return op.apply(this, arguments); };
    var d=Object.getOwnPropertyDescriptor(P,'src');
    if(d && d.set) Object.defineProperty(P,'src',{configurable:true, enumerable:d.enumerable, get:d.get,
      set:function(v){ rep(v,'video'); return d.set.call(this, v); }}); }catch(e){}
  try{ var xo=XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open=function(m,u){ rep(u,'net'); return xo.apply(this, arguments); }; }catch(e){}
  try{ if(window.fetch){ var of=window.fetch; window.fetch=function(i){ try{ rep(typeof i==='string'?i:(i&&i.url),'net'); }catch(e){} return of.apply(this, arguments); }; } }catch(e){}
  function walk(o, depth, b, label){
    if(o==null || depth>6 || b.n<=0) return; b.n--;
    if(typeof o==='string'){ if(o.length<3000) rep(o.replace(/\\\//g,'/'),'config',label); return; }
    if(typeof o!=='object' || o.nodeType || o===window) return;
    var lab=label; try{ var q=o.label||o.quality||o.res||o.height||o.size||o.format; if(q!=null && typeof q!=='object') lab=String(q); }catch(e){}
    var ks; try{ ks=Object.keys(o); }catch(e){ return; }
    for(var i=0;i<ks.length && i<300;i++){ var v; try{ v=o[ks[i]]; }catch(e){ continue; } if(typeof v!=='function') walk(v, depth+1, b, lab); }
  }
  window.__favConfigs=function(){ var b={n:5000};
    try{ if(window.jwplayer){ var j=jwplayer(); if(j && j.getPlaylist) walk(j.getPlaylist(),0,b); } }catch(e){}
    try{ if(window.videojs && videojs.getPlayers){ var ps=videojs.getPlayers(); for(var k in ps){ var p=ps[k]; if(p && p.currentSources) walk(p.currentSources(),0,b); } } }catch(e){}
    try{ if(window.flowplayer){ var f=flowplayer(); if(f && f.video) walk(f.video,0,b); } }catch(e){}
    try{ var ks=Object.keys(window); for(var i=0;i<ks.length;i++){ var k=ks[i];
      if(/flashvars|initials|stream_data|mediadefinition|playerconf|player_conf|videoconf|video_conf|playerobj|html5player|xplayer|__initial|sources|videodata|video_data/i.test(k)){ try{ walk(window[k],0,b); }catch(e){} } } }catch(e){}
  };
  function vids(){ return [].slice.call(document.querySelectorAll('video')); }
  function big(){ var best=null, ba=-1; vids().forEach(function(v){ var r=v.getBoundingClientRect(), a=r.width*r.height+(v.duration>0?1e9:0); if(a>ba){ ba=a; best=v; } }); return best; }
  function gate(){ var words=['i am 18','i am over 18',"i'm 18",'im 18','18 or older','over 18','enter','i agree','agree','continue','18+','yes','موافق','دخول'];
    var els=[].slice.call(document.querySelectorAll('button,a,[role=button],.btn,input[type=button],input[type=submit],div[onclick],span[onclick]'));
    for(var i=0;i<els.length;i++){ var t=(els[i].innerText||els[i].value||'').trim().toLowerCase();
      if(t.length>0 && t.length<70){ for(var j=0;j<words.length;j++){ if(t.indexOf(words[j])>=0 && t.indexOf('exit')<0 && t.indexOf('leave')<0 && t.indexOf('under')<0){ try{ els[i].click(); }catch(e){} return; } } } } }
  function playButton(){ var sel=['.fp-play','.vjs-big-play-button','.jw-display-icon-container','.jw-icon-display','.play-button','.big-play','.fluid_initial_play',
      '.mgp_playIcon','.xplayer-start-button','[class*=play-btn]','[class*=playBtn]','[class*=play_button]','[aria-label*=Play]','[title*=Play]'];
    for(var i=0;i<sel.length;i++){ var e=document.querySelector(sel[i]); if(e){ try{ e.click(); }catch(x){} return true; } } return false; }
  var clicked=0, promoted=false;
  window.__favCapTick=function(n, have){
    vids().forEach(function(v){ try{ v.muted=true; v.volume=0; }catch(e){} rep(v.currentSrc||v.src,'video');
      [].forEach.call(v.querySelectorAll('source'), function(s){ rep(s.src,'config', s.getAttribute('size')||s.getAttribute('label')||s.getAttribute('res')||s.getAttribute('title')||s.getAttribute('data-res')||''); }); });
    if(n%3===1) __favConfigs();
    if(n===2||n===5||n===9||n===14) gate();
    var v=big();
    if(v && v.paused && !v.__favTried){ v.__favTried=1; try{ var p=v.play(); if(p && p.catch) p.catch(function(){ playButton(); }); }catch(e){} }
    if((!v || v.paused) && n>=4 && n%2===0 && clicked<4){ clicked++; playButton(); }
    if(!v && !have && n>=12 && !promoted){ promoted=true; var fs=[].slice.call(document.querySelectorAll('iframe')), best=null, ba=0;
      fs.forEach(function(f){ var r=f.getBoundingClientRect(), a=r.width*r.height; if(a>ba && f.src && f.src.indexOf('http')===0){ ba=a; best=f; } });
      if(best && ba>40000){ try{ FavCap.allow(best.src); }catch(e){} window.__favCapOn=0; location.href=best.src; } }
  };
  window.__favCapState=function(){ var out=[]; vids().forEach(function(v){ out.push({s:v.currentSrc||'', d:(isFinite(v.duration)?v.duration:0)}); });
    var txt=''; try{ txt=(document.body && document.body.innerText || '').slice(0,1500); }catch(e){}
    return JSON.stringify({title:document.title||'', text:txt, v:out}); };
})();
"""
