package com.favlib.tv.ui.sites

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Looper
import android.os.Message
import android.util.Log
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.SafeBrowsingResponse
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.sites.CapSignals
import com.favlib.tv.sites.CapSrc
import com.favlib.tv.sites.Capture
import com.favlib.tv.sites.CaptureFail
import com.favlib.tv.sites.Captured
import com.favlib.tv.sites.Extract
import com.favlib.tv.sites.NetFail
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.sites.Sites
import com.favlib.tv.vpn.AppVpn
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlin.coroutines.resume

/** What a capture gave: links to try in order (best first), or why there are none. */
internal class CaptureResult(val media: List<SiteMedia>, val fail: CaptureFail?)

/**
 * Loads a site page in a WebView nobody sees (it sits behind the «أجهّز الفيديو…» overlay, attached and full-size so the
 * page counts as visible and its player starts), lets it pass the age gate, mutes it, presses play, and records every
 * media link it touches (network requests, the <video>'s source, player config objects, the per-site parsers over the
 * live HTML). [run] returns the best links for the app's own player; the caller then calls [destroy] — the WebView never
 * plays to the user.
 *
 * One at a time (a new one destroys the previous: 2 GB TV), created and destroyed on the main thread only.
 * Its traffic is this app's own (Android WebView loads in the app's process/UID; only the renderer is a separate
 * sandboxed process without network), so the in-app VPN routes it like the app's OkHttp calls.
 * Logs one FavSites line per step, host only (no URLs, no cookies).
 */
@SuppressLint("SetJavaScriptEnabled")
internal class HeadlessCapture(ctx: Context, private val page: String) {
    val view: WebView
    private val found = CopyOnWriteArrayList<Captured>()
    private val seq = AtomicInteger()
    /** Sub-resource requests the page made (0 = its HTML never arrived). */
    private val requests = AtomicInteger()
    private val home = Sites.baseDomain(Uri.parse(page).host ?: "")
    private val brand = home.substringBefore('.')
    private val allowed = HashSet<String>().apply { Sites.byHost(Uri.parse(page).host ?: "")?.domains?.let { addAll(it) } }
    @Volatile private var netFail: CaptureFail? = null
    @Volatile private var httpCode = 0
    @Volatile private var blockRedirect = false
    @Volatile private var moved = ""            // the site's server sent the page to another domain (mirror / geo)
    @Volatile private var loadedAt = 0L
    @Volatile private var committedAt = 0L      // the document arrived and started drawing
    @Volatile private var mainErr = 0          // WebView error code of the page itself (0 = none)
    @Volatile private var mainErrDesc = ""
    @Volatile private var sslErr = false
    @Volatile private var safeBrowsing = false
    @Volatile private var rendererGone = false
    @Volatile private var lastTitle = ""
    @Volatile private var probe: NetFail? = null
    @Volatile private var probeDiag = ""
    @Volatile private var probeTrace = ""
    @Volatile private var probePage: CaptureFail? = null
    @Volatile private var probeAt = 0L
    @Volatile var currentUrl: String = page
        private set
    private var destroyed = false

    /** Progress line for the overlay. */
    @Volatile var progress: String = "أفتح الصفحة…"
        private set
    /** 0 = opening the page, 1 = looking for the video in it, 2 = found, getting it ready (the overlay's steps). */
    @Volatile var stage: Int = 0
        private set

    init {
        check(Looper.myLooper() == Looper.getMainLooper()) { "HeadlessCapture on the main thread only" }
        active?.destroy()
        runCatching { HeroPlayback.releaseAll() }      // 2 GB TV: no home preview decoder next to a WebView
        view = WebView(ctx)
        active = this
        setup()
    }

    /** What the app's own fetch of the page said (it runs next to the WebView); a dead route ends the wait early. */
    fun hint(q: Extract.Quick) {
        probe = q.net
        probeDiag = q.diag + "/" + (q.ms / 100) / 10.0 + "s"
        probeTrace = q.trace
        probePage = q.pageFail
        probeAt = System.currentTimeMillis()
    }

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
                if (ok) return false
                if (request.isRedirect) {
                    // the page's own server moved it (3xx): a filter page = blocked; another domain = a mirror / geo site.
                    // (Ad jumps are script navigations, not server redirects — those stay blocked below.)
                    if (Capture.looksLikeBlockHost(host)) { blockRedirect = true; return true }
                    // only while the page itself is loading: once it is up, a hop to another domain is an ad click-out
                    // (/out?… → 302 → ad server), whose video must never be taken for the work
                    if (committed()) return true
                    synchronized(allowed) { allowed.add(d) }
                    moved = d
                    return false
                }
                return true
            }

            // Noticed, never changed (any thread).
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse? {
                val u = request.url?.toString() ?: return null
                if (!u.startsWith("http") || request.isForMainFrame) return null
                requests.incrementAndGet()
                val h = request.requestHeaders ?: emptyMap()
                fun hdr(n: String) = h.entries.firstOrNull { it.key.equals(n, true) }?.value.orEmpty()
                add(Capture.candidate(u, CapSrc.NET, seq.incrementAndGet(), referer = hdr("Referer"),
                    range = hdr("Range").isNotEmpty(), accept = hdr("Accept")))
                return null
            }

            override fun onPageStarted(view: WebView, url: String?, favicon: Bitmap?) { if (url != null) currentUrl = url }

            override fun onPageCommitVisible(view: WebView, url: String?) {
                if (committedAt == 0L && url != null && url.startsWith("http")) committedAt = System.currentTimeMillis()
            }

            override fun onPageFinished(view: WebView, url: String?) {
                if (destroyed) return
                if (url != null && url.startsWith("http")) currentUrl = url
                loadedAt = System.currentTimeMillis()
                view.evaluateJavascript(CAPTURE_JS, null)
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (!request.isForMainFrame) return
                mainErr = error.errorCode
                mainErrDesc = error.description?.toString().orEmpty().removePrefix("net::").take(40)
                netFail = Capture.mainError(error.errorCode, mainErrDesc)
            }

            // A certificate that doesn't match (a filter's server answering for the site) used to fail silently.
            override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
                handler.cancel()
                val h = runCatching { Uri.parse(error.url).host }.getOrNull().orEmpty()
                if (Sites.baseDomain(h) == home || h == runCatching { Uri.parse(currentUrl).host }.getOrNull()) sslErr = true
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, errorResponse: WebResourceResponse) {
                if (request.isForMainFrame) httpCode = errorResponse.statusCode
            }

            @RequiresApi(27)
            override fun onSafeBrowsingHit(view: WebView, request: WebResourceRequest, threatType: Int, callback: SafeBrowsingResponse) {
                if (request.isForMainFrame) safeBrowsing = true
                callback.backToSafety(false)
            }

            // The renderer died (killed for memory on a 2 GB TV, or crashed). Not handling this kills the whole app.
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                rendererGone = true
                Log.w(TAG, "capture renderer gone host=${siteHost(page)} crash=${detail.didCrash()}")
                destroy()
                return true
            }
        }
    }

    private suspend fun js(code: String): String? = if (destroyed) null else withTimeoutOrNull(2_500) {
        suspendCancellableCoroutine { k -> view.evaluateJavascript(code) { r -> if (k.isActive) k.resume(r) } }
    }

    private fun committed() = committedAt > 0L || requests.get() > 0

    /** Main thread. Up to [Capture.TIMEOUT_MS] (longer for a slow page); cancel the coroutine to stop (Back). */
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
        while (!destroyed) {
            delay(600)
            if (destroyed) break
            tick++
            val now = System.currentTimeMillis()
            val el = now - t0
            // how long to keep going: the normal window; a slow page gets up to 40 s to arrive, a loaded one 12 s to show a video
            val keep = el < Capture.TIMEOUT_MS ||
                (loadedAt == 0L && netFail == null && el < 40_000L) ||
                (loadedAt > 0L && found.isEmpty() && now - loadedAt < 12_000L && el < 45_000L)
            if (!keep) break
            if (found.isEmpty()) {
                if (netFail == CaptureFail.BLOCKED || blockRedirect) break
                if (sslErr && !committed() && el > 2_000) break
                // the page's HTML never came: the network drops it (filters often do this silently)
                if (!committed() && el > Capture.NO_ANSWER_MS) break
                // the app's own fetch already failed to reach the site the same way
                val p = probe
                if (p != null && !committed() && (p.unreachable && now - probeAt > 2_500 || p == NetFail.TIMEOUT && el > 14_000)) break
            }
            progress = when {
                loadedAt == 0L && !committed() && el > 8_000 -> "الموقع ما رد للحين…"
                loadedAt == 0L -> "أفتح الصفحة…"
                found.isEmpty() && tapped > 0 -> "أضغط تشغيل في مشغّل الصفحة…"
                found.isEmpty() -> "أدوّر على الفيديو في الصفحة…"
                else -> "لقيت الفيديو — أجهّزه…"
            }
            stage = when { found.isNotEmpty() -> 2; loadedAt > 0L || committed() -> 1; else -> 0 }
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
                if (pageFail == CaptureFail.BLOCKED && found.isEmpty() && el > 4_000) break
                if (pageFail == CaptureFail.CHALLENGE && found.isEmpty() && el > 12_000) break
                if (pageFail == CaptureFail.AGE_WALL && found.isEmpty() && el > 15_000) break
            }
            // the live page through the per-site parsers (it passed the age gate / challenge, with its cookies)
            if (loadedAt > 0 && pageFail == null && (htmlReads == 0 && now - loadedAt > 1_200 || htmlReads == 1 && found.isEmpty() && el > 9_000)) {
                htmlReads++
                readHtml()
            }
            // nothing plays yet: a real tap in the player area (players that only start on a user gesture)
            // (embed players often show only a poster until clicked: the middle of the player, then a little higher)
            if (!destroyed && found.isEmpty() && loadedAt > 0 && (tick == 6 || tick == 11 || tick == 17) && tapped < 3 && view.width > 0) {
                tapped++
                tap(view, view.width / 2f, view.height * (if (tapped == 2) 0.4f else 0.5f))
            }
            if (found.isNotEmpty() && firstGood == 0L) firstGood = now
            if (found.isNotEmpty() && Capture.ready(found, now - firstGood, el)) break
        }
        val ranked = Capture.rank(found.toList()).take(4)
        if (ranked.isEmpty()) {
            val f = if (rendererGone) CaptureFail.NO_VIDEO else Capture.verdict(CapSignals(
                mainErr = mainErr, mainErrDesc = mainErrDesc, ssl = sslErr, blockRedirect = blockRedirect, httpCode = httpCode,
                pageFail = pageFail, committed = committed(), requests = requests.get(), probe = probe, safeBrowsing = safeBrowsing,
                probePage = probePage))
            val secs = (System.currentTimeMillis() - t0) / 1000
            val diag = "host=$host · vpn=${vpnText()} · net=${probeDiag.ifEmpty { "-" }} · loaded=${loadedAt > 0} · commit=${committed()} · " +
                "err=$mainErr${if (mainErrDesc.isNotEmpty()) "($mainErrDesc)" else ""}" +
                (if (sslErr) " · ssl=bad" else "") + (if (safeBrowsing) " · safebrowsing" else "") +
                (if (rendererGone) " · renderer=gone" else "") + (if (moved.isNotEmpty()) " · moved=$moved" else "") +
                " · http=$httpCode · requests=${requests.get()} · candidates=${found.size} · ${secs}s · " +
                "page=${runCatching { Uri.parse(currentUrl).host }.getOrNull().orEmpty()} · title=${lastTitle.take(40)}" +
                (if (probeTrace.isNotEmpty()) " · fetch=$probeTrace" else "")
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
        val raw = js("(function(){try{var h=document.documentElement.outerHTML;return h.length>1500000?h.slice(0,1500000):h;}catch(e){return ''}})()")
            ?: return
        val url = currentUrl
        val def = Sites.byHost(Uri.parse(url).host ?: "") ?: Sites.byHost(Uri.parse(page).host ?: "")
        // decoding + the parsers' regexes over ~1 MB: off the main thread (the overlay and the remote stay smooth)
        val cands = withContext(Dispatchers.Default) {
            val html = runCatching { org.json.JSONTokener(raw).nextValue() as? String }.getOrNull().orEmpty()
            if (html.length < 200) return@withContext emptyList()
            try { Extract.candidates(def, url, html) } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
        }
        if (destroyed) return
        for (c in cands) add(Capture.candidate(Extract.absolute(c.url, url), CapSrc.HTML, seq.incrementAndGet(),
            label = if (c.quality > 0) "${c.quality}p" else "")?.let { if (c.hls && it.kind == com.favlib.tv.sites.CapKind.FILE) it.copy(kind = com.favlib.tv.sites.CapKind.HLS) else it })
        Log.i(TAG, "capture html host=${siteHost(url)} cands=${cands.size}")
    }

    /** Stops and frees the WebView (before the native player starts: one decoder at a time on a 2 GB TV). Main thread. */
    fun destroy() {
        if (destroyed) return
        destroyed = true
        if (active === this) active = null
        runCatching {
            view.stopLoading()
            view.webChromeClient = null
            view.webViewClient = WebViewClient()
            view.removeJavascriptInterface("FavCap")
            (view.parent as? ViewGroup)?.removeView(view)
            if (!rendererGone) view.loadUrl("about:blank")
            view.onPause()
            view.removeAllViews()
            view.destroy()
        }
        found.clear()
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

    companion object {
        private const val TAG = "FavSites"
        /** The one capture WebView alive (main thread only). */
        private var active: HeadlessCapture? = null

        fun vpnText() = when (AppVpn.state.value) { AppVpn.State.On -> "on"; AppVpn.State.Connecting -> "connecting"; else -> "off" }

        /** Diag line when the app's own fetch already showed the site can't be reached (no WebView was opened). */
        fun quickDiag(page: String, q: Extract.Quick) =
            "host=${siteHost(page)} · vpn=${vpnText()} · net=${q.diag}/${(q.ms / 100) / 10.0}s · webview=no" +
                (if (q.trace.isNotEmpty()) " · fetch=${q.trace}" else "")
    }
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
      '.mgp_playIcon','.mgp_bigPlay','.xplayer-start-button','[class*=play-btn]','[class*=playBtn]','[class*=play_button]','[class*=bigPlay]',
      '[class*=big-play]','[class*=playIcon]','button[class*=play]','[aria-label*=Play]','[aria-label*=play]','[title*=Play]'];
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
