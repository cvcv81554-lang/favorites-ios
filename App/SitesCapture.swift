import SwiftUI
import WebKit
import FavCore

/// نتيجة الالتقاط: روابط بالترتيب (الأفضل أول) مع كوكيز الصفحة، أو سبب ما فيه فيديو.
struct SiteCaptureResult: @unchecked Sendable {
    let media: [SiteMedia]
    let cookies: [HTTPCookie]
    let fail: SiteCaptureFail?
}

/// يفتح صفحة الموقع بمتصفح ما يشوفه أحد (ورا غطاء «أجهّز الفيديو…»)، يعدّي بوابة العمر، يكتم الصوت، يضغط تشغيل،
/// ويرصد كل رابط فيديو تلمسه الصفحة وإطاراتها (fetch و XHR ومصدر <video> وإعدادات المشغّل و HTML الصفحة الحيّة).
/// بعدها ينقفل المتصفح والرابط يشتغل بمشغّل الآيفون. سطر FavSites لكل خطوة (الدومين فقط، بدون روابط ولا كوكيز).
@MainActor final class SiteCapturer: NSObject, WKNavigationDelegate {
    static let mobileUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    let page: String
    let webView: WKWebView
    private(set) var progress = "أفتح الصفحة…"
    private var found: [SiteCaptured] = []
    private var story: [StoryFrame] = []
    private var seq = 0
    private var netFail: SiteCaptureFail?
    private var httpCode = 0
    private var blockRedirect = false
    private var loadedAt: Date?
    private var currentURL: String
    private let home: String
    private let brand: String
    private var allowed: Set<String>
    private let sink = SiteCapSink()
    private var destroyed = false

    init(page: String) {
        self.page = page
        currentURL = page
        let host = URL(string: page)?.host ?? ""
        home = SiteCatalog.baseDomain(host)
        brand = home.components(separatedBy: ".").first ?? ""
        allowed = Set(SiteCatalog.byHost(host)?.domains ?? [])
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = false
        cfg.userContentController.addUserScript(WKUserScript(source: Self.captureJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 760), configuration: cfg)
        super.init()
        cfg.userContentController.add(sink, name: "favcap")
        sink.onMessage = { [weak self] body in self?.receive(body) }
        webView.navigationDelegate = self
        webView.customUserAgent = Self.mobileUA
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.isUserInteractionEnabled = false
    }

    private func add(_ c: SiteCaptured?) {
        guard let c, found.count < 120 else { return }
        if found.contains(where: { $0.url == c.url && $0.src == c.src && $0.dur >= c.dur }) { return }
        found.append(c)
    }

    private func receive(_ body: Any) {
        guard let o = body as? [String: Any] else { return }
        if let a = o["a"] as? String, let h = URL(string: a)?.host { allowed.insert(SiteCatalog.baseDomain(h)); return }
        guard let u = o["u"] as? String, u.count < 4000 else { return }
        let src: SiteCapSrc = { switch o["s"] as? String { case "video": return .video; case "net": return .net; default: return .config } }()
        seq += 1
        let frame = o["r"] as? String ?? ""
        guard var c = SiteCapture.candidate(u, src, seq: seq, referer: frame == currentURL ? "" : frame, label: o["l"] as? String ?? "") else { return }
        if let d = o["d"] as? Double, d.isFinite { c.dur = d }
        add(c)
    }

    private func js(_ code: String) async -> Any? {
        guard !destroyed else { return nil }
        return await withCheckedContinuation { k in webView.evaluateJavaScript(code) { r, _ in k.resume(returning: r) } }
    }

    /// لحد [SiteCapture.timeout]؛ إلغاء المهمة يوقفه (زر الإغلاق).
    func run() async -> SiteCaptureResult {
        let host = SiteCapture.host(page).replacingOccurrences(of: "www.", with: "")
        DiagLog.shared.info("FavSites: capture start host=\(host)")
        guard let url = URL(string: page) else { return SiteCaptureResult(media: [], cookies: [], fail: .noVideo) }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        for c in SitesNet.ageCookies(for: url.host ?? "") {
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in store.setCookie(c) { k.resume() } }
        }
        // لازم تكون داخل نافذة: WKWebView برا النافذة ما يشغّل مؤقتات الصفحة ولا الفيديو، فما يطلع رابط.
        // نحطها ورا كل شي وشبه شفافة، فما تنشاف.
        if webView.window == nil,
           let win = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            webView.frame = win.bounds
            webView.alpha = 0.011
            win.insertSubview(webView, at: 0)
        }
        if DemoWall.allows(url, demo: DemoData.enabled) { webView.load(URLRequest(url: url)) }
        let t0 = Date()
        var firstGood: Date?
        var htmlReads = 0
        var pageFail: SiteCaptureFail?
        while Date().timeIntervalSince(t0) < SiteCapture.timeout {
            try? await Task.sleep(nanoseconds: 600_000_000)
            if Task.isCancelled || destroyed { break }
            let elapsed = Date().timeIntervalSince(t0)
            if netFail == .blocked && found.isEmpty { break }
            if loadedAt != nil { progress = found.isEmpty ? "أدوّر على الفيديو في الصفحة…" : "لقيت الفيديو — أجهّزه…" }
            if !found.isEmpty { _ = await js("window.__favHave=1") }
            if let st = await js("window.__favCapState ? __favCapState() : ''") as? String, let d = st.data(using: .utf8),
               let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
                pageFail = SiteCapture.classifyPage(title: o["title"] as? String ?? "", text: o["text"] as? String ?? "")
                // Cloudflare يحل نفسه أحيانًا خلال ثواني؛ صفحة الحجب لا
                if pageFail == .blocked || pageFail == .ageWall, found.isEmpty, elapsed > 4 { break }
                if pageFail == .challenge && found.isEmpty && elapsed > 12 { break }
            }
            if let at = loadedAt, pageFail == nil,
               (htmlReads == 0 && Date().timeIntervalSince(at) > 1.2) || (htmlReads == 1 && found.isEmpty && elapsed > 9) {
                htmlReads += 1
                await readHTML()
            }
            if !found.isEmpty && firstGood == nil { firstGood = Date() }
            if let fg = firstGood, SiteCapture.ready(found, sinceFirstGood: Date().timeIntervalSince(fg), elapsed: Date().timeIntervalSince(t0)) { break }
        }
        // مشغّل الآيفون ما يشغّل DASH ولا webm
        let ranked = SiteCapture.rank(found).filter { $0.kind != .dash && !$0.url.lowercased().components(separatedBy: "?")[0].hasSuffix(".webm") }.prefix(4)
        guard !ranked.isEmpty else {
            let f: SiteCaptureFail
            if netFail == .blocked || blockRedirect { f = .blocked }
            else if let pageFail { f = pageFail }
            else if httpCode == 403 || httpCode == 451 { f = .blocked }
            else if httpCode == 429 || httpCode == 503 { f = .challenge }
            else { f = .noVideo }
            let title = (try? await webView.evaluateJavaScript("document.title")) as? String ?? ""
            let vids = (try? await webView.evaluateJavaScript("document.querySelectorAll('video').length")) as? Int ?? -1
            let frames = (try? await webView.evaluateJavaScript("Array.from(document.querySelectorAll('iframe')).map(f=>{try{return new URL(f.src).host}catch(e){return ''}}).filter(Boolean).slice(0,4).join(',')")) as? String ?? ""
            let d = "host=\(host) · http=\(httpCode) · candidates=\(found.count) · videos=\(vids) · iframes=\(frames) · title=\(String(title.prefix(40)))"
            SiteCapDiag.last = d
            DiagLog.shared.info("FavSites: capture fail reason=\(f.rawValue) " + d)
            return SiteCaptureResult(media: [], cookies: [], fail: f)
        }
        let all: [HTTPCookie] = await withCheckedContinuation { k in store.getAllCookies { k.resume(returning: $0) } }
        let pageHost = URL(string: currentURL)?.host ?? url.host ?? ""
        let media: [SiteMedia] = ranked.compactMap { c in
            guard let u = URL(string: c.url) else { return nil }
            let ref = c.referer.isEmpty ? currentURL : c.referer
            let origin = URL(string: ref).map { "\($0.scheme ?? "https")://\($0.host ?? "")" } ?? ""
            return SiteMedia(url: u, headers: ["User-Agent": Self.mobileUA, "Referer": ref, "Origin": origin], quality: c.quality, hls: c.kind == .hls, web: true, story: story)
        }
        let hosts = Set(media.compactMap { $0.url.host } + [pageHost])
        let cookies = all.filter { ck in
            let d = ck.domain.hasPrefix(".") ? String(ck.domain.dropFirst()) : ck.domain
            return hosts.contains { $0 == d || $0.hasSuffix("." + d) }
        }
        let top = ranked.first!
        DiagLog.shared.info("FavSites: capture ok host=\(host) media=\(media.first?.url.host ?? "") kind=\(top.kind.rawValue) src=\(top.src.rawValue) q=\(top.quality) n=\(found.count) s=\(Int(Date().timeIntervalSince(t0)))")
        return SiteCaptureResult(media: media, cookies: cookies, fail: nil)
    }

    private func readHTML() async {
        guard let html = await js("(function(){try{var h=document.documentElement.outerHTML;return h.length>2500000?h.slice(0,2500000):h;}catch(e){return ''}})()") as? String,
              html.count > 200 else { return }
        let at = currentURL
        if story.isEmpty { story = await SitesNet.story(html, page: at) }
        let def = SiteCatalog.byHost(URL(string: at)?.host ?? "") ?? SiteCatalog.byHost(URL(string: page)?.host ?? "")
        guard let r = try? await SitesNet.candidates(def, watch: SiteExtract.watchURL(at), html: html) else { return }
        let cands = r.cands
        for c in cands {
            seq += 1
            guard var x = SiteCapture.candidate(SiteExtract.absolute(c.url, page: at), .html, seq: seq, label: c.quality > 0 ? "\(c.quality)p" : "") else { continue }
            if c.hls && x.kind == .file { x.kind = .hls }
            add(x)
        }
        DiagLog.shared.info("FavSites: capture html host=\(SiteCapture.host(at)) cands=\(cands.count)")
    }

    /// يوقف ويفك المتصفح (قبل ما يبدأ مشغّل الآيفون).
    func destroy() {
        guard !destroyed else { return }
        destroyed = true
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "favcap")
        webView.navigationDelegate = nil
        webView.stopLoading()
        webView.loadHTMLString("", baseURL: nil)
        webView.removeFromSuperview()
    }

    // MARK: التنقّل

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = a.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { decisionHandler(.allow); return }
        guard url.scheme == "https" || url.scheme == "http" else { decisionHandler(.cancel); return }
        guard a.targetFrame?.isMainFrame == true else { decisionHandler(a.targetFrame == nil ? .cancel : .allow); return }
        let h = url.host ?? ""
        let d = SiteCatalog.baseDomain(h)
        let ok = d == home || allowed.contains(d) || (brand.count >= 4 && d.hasPrefix(brand))
        if !ok && SiteCapture.looksLikeBlockHost(h) { blockRedirect = true }
        decisionHandler(ok ? .allow : .cancel)
    }

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if r.isForMainFrame, let http = r.response as? HTTPURLResponse { httpCode = http.statusCode }
        decisionHandler(.allow)
    }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError error: Error) {
        let e = error as NSError
        guard e.domain == NSURLErrorDomain else { return }
        switch e.code {
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorSecureConnectionFailed,
             NSURLErrorNetworkConnectionLost, NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet:
            netFail = .blocked
        default: break
        }
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        loadedAt = Date()
        if let u = w.url?.absoluteString, u.hasPrefix("http") { currentURL = u }
    }

    /// يرصد من كل إطار قبل سكربتات الصفحة: fetch و XHR ومصدر <video>/<source> وإعدادات المشغّلات، يكتم الصوت،
    /// يضغط بوابة العمر وزر التشغيل، ولو ما فيه فيديو بعد ~8 ث يفتح إطار المشغّل كصفحة.
    static let captureJS = #"""
    (function(){
      if (window.__favCapOn) return; window.__favCapOn = 1;
      var isTop = (window.top === window), seen = {};
      function post(o){ try { window.webkit.messageHandlers.favcap.postMessage(o); } catch (e) {} }
      function abs(u){ u = String(u||''); if(!u || u.indexOf('blob:')===0 || u.indexOf('data:')===0) return '';
        if(u.indexOf('//')===0) return location.protocol+u; if(u.charAt(0)==='/') return location.origin+u;
        if(u.indexOf('http')!==0){ try{ return new URL(u, location.href).href; }catch(e){ return ''; } } return u; }
      function media(u){ var l=u.toLowerCase(), p=l.split('?')[0];
        return /\.(m3u8|mpd|mp4|m4v|webm|mov)(\/|$)/.test(p) || p.indexOf('/get_file/')>=0 || l.indexOf('format=m3u8')>=0; }
      function rep(u, src, label){ try{ u=abs(u); if(!u || !media(u)) return; var k=src+'|'+u; if(seen[k]) return; seen[k]=1;
        post({u:u, s:src, l:String(label||''), r:location.href}); }catch(e){} }
      try{ var P=HTMLMediaElement.prototype, op=P.play;
        P.play=function(){ try{ this.muted=true; this.volume=0; }catch(e){} return op.apply(this, arguments); };
        [HTMLMediaElement.prototype, HTMLSourceElement.prototype].forEach(function(proto){
          var d=Object.getOwnPropertyDescriptor(proto,'src');
          if(d && d.set) Object.defineProperty(proto,'src',{configurable:true, enumerable:d.enumerable, get:d.get,
            set:function(v){ rep(v,'video'); return d.set.call(this, v); }}); });
        var sa=Element.prototype.setAttribute;
        Element.prototype.setAttribute=function(n,v){ try{ if(String(n).toLowerCase()==='src' && /^(VIDEO|SOURCE|AUDIO)$/.test(this.tagName)) rep(v,'video'); }catch(e){} return sa.apply(this, arguments); };
      }catch(e){}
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
      function configs(){ var b={n:5000};
        try{ if(window.jwplayer){ var j=jwplayer(); if(j && j.getPlaylist) walk(j.getPlaylist(),0,b); } }catch(e){}
        try{ if(window.videojs && videojs.getPlayers){ var ps=videojs.getPlayers(); for(var k in ps){ var p=ps[k]; if(p && p.currentSources) walk(p.currentSources(),0,b); } } }catch(e){}
        try{ if(window.flowplayer){ var f=flowplayer(); if(f && f.video) walk(f.video,0,b); } }catch(e){}
        try{ var ks=Object.keys(window); for(var i=0;i<ks.length;i++){ var k=ks[i];
          if(/flashvars|initials|stream_data|mediadefinition|playerconf|player_conf|videoconf|video_conf|playerobj|html5player|xplayer|__initial|sources|videodata|video_data/i.test(k)){ try{ walk(window[k],0,b); }catch(e){} } } }catch(e){}
      }
      function vids(){ return [].slice.call(document.querySelectorAll('video')); }
      function big(){ var best=null, ba=-1; vids().forEach(function(v){ var r=v.getBoundingClientRect(), a=r.width*r.height+(v.duration>0?1e9:0); if(a>ba){ ba=a; best=v; } }); return best; }
      function gate(){ var words=['i am 18','i am over 18',"i'm 18",'im 18','18 or older','over 18','enter','i agree','agree','continue','18+','yes','موافق','دخول'];
        var els=[].slice.call(document.querySelectorAll('button,a,[role=button],.btn,input[type=button],input[type=submit],div[onclick],span[onclick]'));
        for(var i=0;i<els.length;i++){ var t=(els[i].innerText||els[i].value||'').trim().toLowerCase();
          if(t.length>0 && t.length<70){ for(var j=0;j<words.length;j++){ if(t.indexOf(words[j])>=0 && t.indexOf('exit')<0 && t.indexOf('leave')<0 && t.indexOf('under')<0){ try{ els[i].click(); }catch(e){} return; } } } } }
      function playButton(){ var sel=['.fp-play','.vjs-big-play-button','.jw-display-icon-container','.jw-icon-display','.play-button','.big-play','.fluid_initial_play',
          '.mgp_playIcon','.xplayer-start-button','[class*=play-btn]','[class*=playBtn]','[class*=play_button]','[aria-label*=Play]','[title*=Play]'];
        for(var i=0;i<sel.length;i++){ var e=document.querySelector(sel[i]); if(e){ try{ e.click(); }catch(x){} return true; } } return false; }
      var n=0, clicked=0, promoted=false;
      setInterval(function(){ n++; try{
        vids().forEach(function(v){ try{ v.muted=true; v.volume=0; }catch(e){}
          var s=v.currentSrc||v.src; rep(s,'video');
          if(s && !v.__favDur && isFinite(v.duration) && v.duration>0){ var a=abs(s); if(a){ v.__favDur=1; post({u:a, s:'video', d:v.duration, r:location.href}); } }
          [].forEach.call(v.querySelectorAll('source'), function(x){ rep(x.src,'config', x.getAttribute('size')||x.getAttribute('label')||x.getAttribute('res')||x.getAttribute('title')||x.getAttribute('data-res')||''); }); });
        if(n%3===1) configs();
        if(n===2||n===5||n===9||n===14) gate();
        var v=big();
        if(v && v.paused && !v.__favTried){ v.__favTried=1; try{ v.muted=true; var p=v.play(); if(p && p.catch) p.catch(function(){ playButton(); }); }catch(e){} }
        if((!v || v.paused) && n>=4 && n%2===0 && clicked<4){ clicked++; playButton(); }
        if(isTop && !v && !window.__favHave && n>=12 && !promoted){ promoted=true; var fs=[].slice.call(document.querySelectorAll('iframe')), best=null, ba=0;
          fs.forEach(function(f){ var r=f.getBoundingClientRect(), a=r.width*r.height; if(a>ba && f.src && f.src.indexOf('http')===0){ ba=a; best=f; } });
          if(best && ba>40000){ var to=best.src; post({a:to}); setTimeout(function(){ location.href=to; }, 120); } }
      }catch(e){} }, 700);
      if(isTop) window.__favCapState=function(){ var txt=''; try{ txt=(document.body && document.body.innerText || '').slice(0,1500); }catch(e){}
        return JSON.stringify({title:document.title||'', text:txt}); };
    })();
    """#
}

/// يستقبل رسائل الصفحة — منفصل عشان المتصفح ما يمسك الملتقط.
final class SiteCapSink: NSObject, WKScriptMessageHandler {
    var onMessage: ((Any) -> Void)?
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { onMessage?(m.body) }
}

/// يحط متصفح الالتقاط بالشاشة (لازم يكون بنافذة عشان المشغّل يشتغل)، والغطاء فوقه.
struct SiteCaptureHost: UIViewRepresentable {
    let capturer: SiteCapturer
    func makeUIView(context: Context) -> WKWebView { capturer.webView }
    func updateUIView(_ w: WKWebView, context: Context) {}
}


/// آخر محاولة فاشلة (مواقع وأعداد بس، بلا روابط) — تنعرض صغيرة في شاشة الفشل عشان المالك يصوّرها.
@MainActor enum SiteCapDiag { static var last = "" }
