import SwiftUI
import WebKit
import AVKit
import FavCore

/// تشغيل فيديو من موقع داخل التطبيق:
/// 1. المستخرج السريع ياخذ ٣ ثواني، وبنفس الوقت الصفحة تنفتح بمتصفح مخفي يرصد الرابط اللي يحمّله مشغّلها (لحد ٢٠ ث).
/// 2. المتصفح ينقفل والرابط يشتغل بمشغّل الآيفون (AVPlayer مع ترويسات الصفحة وكوكيزها).
/// 3. لو فشل: الرابط اللي بعده، ثم نفس العمل من موقع ثاني (لحد ٣ نتايج) مع رسالة قصيرة.
/// 4. ما زبط شي ⇒ السبب بكلام واضح، وصفحة الموقع ما تنفتح إلا لو اخترت «افتح صفحة الموقع».
struct SitePlayerView: View {
    let item: SitePlayItem
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.resolving
    @State private var started = false
    @State private var tries: [SitePlayItem] = []
    @State private var idx = 0
    @State private var round = 0
    @State private var queue: [SiteMedia] = []
    @State private var cookies: [HTTPCookie] = []
    @State private var fromQuick = false
    @State private var skipQuick = false
    @State private var fail = SiteCaptureFail.noVideo
    @State private var capturer: SiteCapturer?
    @State private var progress = "أفتح الصفحة…"
    @State private var note = ""
    @State private var sniffed: [SiteMediaCand] = []
    enum Mode { case resolving, native, failed, web }

    var current: SitePlayItem { tries.indices.contains(idx) ? tries[idx] : item }
    var media: SiteMedia? { queue.first }
    var host: String { (URL(string: current.page)?.host ?? "").replacingOccurrences(of: "www.", with: "") }
    var taskKey: String { "\(mode == .resolving)|\(idx)|\(round)" }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            switch mode {
            case .resolving:
                ZStack {
                    if let capturer { SiteCaptureHost(capturer: capturer).ignoresSafeArea() }
                    // غطاء: الصفحة ما تنشاف ولا تنسمع (فيديوهاتها مكتومة)
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text("أجهّز الفيديو من \(host)…").font(Theme.font(15, .semibold)).foregroundStyle(.white)
                        if !current.title.isEmpty { Text(current.title).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                        Text(progress + (tries.count > 1 ? " · نتيجة \(idx + 1) من \(tries.count)" : ""))
                            .font(Theme.font(12.5)).foregroundStyle(Theme.gold)
                        Button { capturer?.destroy(); mode = .web } label: {
                            Label("افتح صفحة الموقع", systemImage: "globe").font(Theme.font(12.5, .semibold))
                        }.tint(.white.opacity(0.8)).padding(.top, 6)
                    }.padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .native:
                if let media {
                    SiteAVPlayer(media: media, page: current.page, extraCookies: cookies, historyPage: item.page, title: item.title, poster: item.thumb) { playerFailed() }
                        .id(media.url)
                        .ignoresSafeArea()
                }
            case .failed:
                failedView
            case .web:
                SiteWebView(page: current.page, sniffed: $sniffed).padding(.top, 52).ignoresSafeArea(edges: .bottom)
            }
            topBar
        }
        .preferredColorScheme(.dark)
        .task(id: taskKey) {
            if !started {
                started = true
                tries = [item] + SitePlayQueue.alternatives(item.page).map { SitePlayItem(page: $0.page, title: $0.title, thumb: $0.thumb) }
                if item.browse || !SitesPrefs.shared.preferNative || SiteCapture.isBrowsePage(item.page) { mode = .web; return }
            }
            if mode == .resolving { await capture() }
        }
        .task(id: note) {
            guard !note.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            note = ""
        }
    }

    var failedView: some View {
        VStack(spacing: 14) {
            Image(systemName: fail == .blocked ? "wifi.exclamationmark" : "play.slash").font(.system(size: 34)).foregroundStyle(Theme.gold)
            Text(SiteCapture.message(fail)).font(Theme.font(15, .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
            if !SiteCapDiag.last.isEmpty {
                Text("تفاصيل (صوّرها وأرسلها): " + SiteCapDiag.last).font(Theme.font(11)).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center).textSelection(.enabled)
            }
            Text(host + (tries.count > 1 ? " · جرّبت \(tries.count) نتايج من مواقع مختلفة" : "")).font(Theme.font(12)).foregroundStyle(.white.opacity(0.65))
            Button {
                idx = 0; skipQuick = false; queue = []; note = ""; round += 1; mode = .resolving
            } label: {
                Text("جرّب مرة ثانية").font(Theme.font(14, .semibold)).padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Theme.gold, in: Capsule()).foregroundStyle(.black)
            }
            Button { mode = .web } label: { Label("افتح صفحة الموقع", systemImage: "globe").font(Theme.font(13, .semibold)) }.tint(.white)
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { capturer?.destroy(); dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).padding(10).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("إغلاق")
                VStack(alignment: .leading, spacing: 1) {
                    Text(host).font(Theme.font(12, .semibold)).foregroundStyle(Theme.gold)
                    if mode == .native, let q = media?.label, !q.isEmpty { Text("مشغّل الآيفون · \(q)").font(Theme.font(11)).foregroundStyle(.white.opacity(0.7)) }
                }
                Spacer()
                if mode == .web, let c = SiteExtract.fromSniffed(sniffed), let u = URL(string: c.url) {
                    Button {
                        queue = [SiteMedia(url: u, headers: SitesNet.headers(referer: current.page), quality: c.quality, hls: c.hls)]
                        cookies = []; fromQuick = false
                        mode = .native
                    } label: {
                        Label("شغّله بمشغّل الآيفون", systemImage: "play.rectangle.fill").font(Theme.font(12.5, .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.gold, in: Capsule()).foregroundStyle(.black)
                    }
                }
            }
            if !note.isEmpty {
                Text(note).font(Theme.font(12.5, .semibold)).padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.gold, in: Capsule()).foregroundStyle(.black).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 12).padding(.top, 4)
        .opacity(mode == .native && note.isEmpty ? 0.85 : 1)
    }

    /// الرابط ما اشتغل: اللي بعده من نفس الصفحة، أو التقاط الصفحة نفسها (لو كان من المستخرج)، أو النتيجة اللي بعدها.
    @MainActor func playerFailed() {
        let rest = Array(queue.dropFirst())
        if !rest.isEmpty { queue = rest; note = "أجرّب رابط ثاني من نفس الصفحة…" }
        else if fromQuick { fromQuick = false; skipQuick = true; queue = []; round += 1; mode = .resolving }
        else { next(.player) }
    }

    @MainActor func next(_ f: SiteCaptureFail) {
        if idx + 1 < tries.count {
            idx += 1
            DiagLog.shared.info("FavSites: try next n=\(idx + 1) host=\(host) after=\(f.rawValue)")
            note = SiteCapture.message(f) + " — أجرّب نتيجة ثانية (\(idx + 1) من \(tries.count))"
            skipQuick = false; queue = []; mode = .resolving
        } else { fail = f; mode = .failed }
    }

    @MainActor final class QuickBox { var done = false; var value: SiteMedia? }

    @MainActor func capture() async {
        let page = current.page
        let cap = SiteCapturer(page: page)
        capturer = cap
        progress = cap.progress
        defer { cap.destroy(); if capturer === cap { capturer = nil } }
        let box = QuickBox()
        let quick: Task<Void, Never>? = (!skipQuick && SiteCatalog.byHost(URL(string: page)?.host ?? "") != nil)
            ? Task { @MainActor in box.value = await SitesNet.resolve(page); box.done = true } : nil
        if quick == nil { box.done = true }
        let capTask = Task { @MainActor in await cap.run() }
        let ticker = Task { @MainActor in
            while !Task.isCancelled { progress = cap.progress; try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        defer { ticker.cancel(); quick?.cancel() }
        let t0 = Date()
        while !box.done && Date().timeIntervalSince(t0) < SiteCapture.quick && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if Task.isCancelled { capTask.cancel(); return }
        if let m = box.value {
            DiagLog.shared.info("FavSites: extractor ok host=\(host)")
            capTask.cancel()
            queue = [m]; cookies = []; fromQuick = true; mode = .native
            return
        }
        let r = await withTaskCancellationHandler { await capTask.value } onCancel: { capTask.cancel() }
        if Task.isCancelled { return }
        if !r.media.isEmpty { queue = r.media; cookies = r.cookies; fromQuick = false; mode = .native }
        else { next(r.fail ?? .noVideo) }
    }
}

// MARK: مشغّل الآيفون

/// AVPlayerViewController (صورة داخل صورة وAirPlay) مع ترويسات الموقع وكوكيز جلسته، ويكمل من آخر مكان.
/// رابط ما جهز خلال ٢٠ ث، أو مقطع ملتقط أقصر من ٤٥ ث (إعلان) ⇒ onFail.
struct SiteAVPlayer: UIViewControllerRepresentable {
    let media: SiteMedia
    let page: String
    /// كوكيز صفحة الموقع من المتصفح المخفي (فوق كوكيز جلسة البحث).
    var extraCookies: [HTTPCookie] = []
    /// للسجل («كمّل المشاهدة»): صفحة العمل اللي اختاره المستخدم وعنوانه.
    var historyPage = ""
    var title = ""
    var poster = ""
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        var opts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": media.headers]
        var cookies = SitesNet.cookies(for: media.url)
        for c in extraCookies { cookies.removeAll { $0.name == c.name && $0.domain == c.domain }; cookies.append(c) }
        if !cookies.isEmpty { opts[AVURLAssetHTTPCookiesKey] = cookies }
        let item = AVPlayerItem(asset: AVURLAsset(url: media.url, options: opts))
        let player = AVPlayer(playerItem: item)
        // صوت وPiP حتى والجوال على الصامت
        ReelAudio.ensure()
        try? AVAudioSession.sharedInstance().setActive(true)
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        let c = context.coordinator
        c.player = player
        c.page = page
        let start = SitesPrefs.shared.position(page)
        let fail = onFail
        let web = media.web
        let host = media.url.host ?? ""
        c.status = item.observe(\.status, options: [.new]) { it, _ in
            DispatchQueue.main.async {
                if it.status == .failed {
                    if !c.failed {
                        c.failed = true
                        DiagLog.shared.info("FavSites: player fail host=\(host) why=failed")
                        fail()
                    }
                } else if it.status == .readyToPlay && !c.started {
                    c.started = true
                    let d = it.duration.seconds
                    if web && d.isFinite && d > 0 && d <= 45 && !c.failed {
                        c.failed = true
                        DiagLog.shared.info("FavSites: player fail host=\(host) why=short")
                        fail(); return
                    }
                    if start > 30 && (!d.isFinite || start < d - 60) { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            guard c.player != nil, !c.started, !c.failed else { return }
            c.failed = true
            DiagLog.shared.info("FavSites: player fail host=\(host) why=stall")
            fail()
        }
        c.timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak player] t in
            guard let d = player?.currentItem?.duration.seconds, d.isFinite else { return }
            let hp = historyPage.isEmpty ? page : historyPage, ttl = title, pic = poster
            MainActor.assumeIsolated {
                SitesPrefs.shared.savePosition(page, t.seconds, dur: d)
                // يطلع في «كمّل المشاهدة» ويتزامن مع التلفزيون (المفتاح site:<الصفحة>)
                if d > 60, t.seconds > 20 {
                    // الصورة: صورة العمل من نتائج الموقع، أو اللي انحفظت أول مرة (لو رجع من «كمّل المشاهدة»)
                    let old = WatchHistory.shared.entry("site:" + hp)?.item
                    let img = pic.isEmpty ? (old?.poster ?? "") : pic
                    let it = WatchItem(key: "site:" + hp, title: ttl.isEmpty ? (old?.title ?? "") : ttl, date: "", poster: img, performerIds: [], metas: [], workKey: nil)
                    WatchHistory.shared.progress(it, pos: t.seconds, len: d, stream: nil)
                }
            }
        }
        player.play()
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coordinator) { coordinator.stop() }

    final class Coordinator {
        var status: NSKeyValueObservation?
        var timeObs: Any?
        var player: AVPlayer?
        var page = ""
        var failed = false
        var started = false

        @MainActor func stop() {
            if let p = player {
                if let d = p.currentItem?.duration.seconds, d.isFinite { SitesPrefs.shared.savePosition(page, p.currentTime().seconds, dur: d) }
                if let o = timeObs { p.removeTimeObserver(o) }
                p.pause()
                p.replaceCurrentItem(with: nil)
            }
            status?.invalidate()
            status = nil
            timeObs = nil
            player = nil
        }
    }
}

// MARK: صفحة الموقع

/// صفحة الموقع داخل التطبيق: تبقى على الموقع (الإعلانات اللي تنقلك لموقع ثاني تنمنع، والنوافذ المنبثقة ما تفتح)،
/// تأكيد العمر يتضغط تلقائيًا، وطلبات الفيديو اللي يسويها مشغّل الصفحة تنرصد لزر مشغّل الآيفون.
struct SiteWebView: UIViewRepresentable {
    let page: String
    @Binding var sniffed: [SiteMediaCand]

    func makeCoordinator() -> Coordinator { Coordinator(page: page, sniffed: $sniffed) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.allowsPictureInPictureMediaPlayback = true
        let uc = cfg.userContentController
        uc.add(context.coordinator.sink, name: "fav")
        uc.addUserScript(WKUserScript(source: Self.sniffJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        uc.addUserScript(WKUserScript(source: Self.gateJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.isOpaque = false
        w.backgroundColor = .black
        w.navigationDelegate = context.coordinator
        w.allowsBackForwardNavigationGestures = true
        w.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        guard let url = URL(string: page) else { return w }
        // كوكيز «فوق 18» لدومين الموقع قبل التحميل، عشان أغلب بوابات العمر ما تطلع أصلًا
        let store = cfg.websiteDataStore.httpCookieStore
        let cookies = SitesNet.ageCookies(for: url.host ?? "")
        let group = DispatchGroup()
        for c in cookies { group.enter(); store.setCookie(c) { group.leave() } }
        group.notify(queue: .main) { [weak w] in w?.load(URLRequest(url: url)) }
        return w
    }

    func updateUIView(_ w: WKWebView, context: Context) {}

    static func dismantleUIView(_ w: WKWebView, coordinator: Coordinator) {
        w.configuration.userContentController.removeScriptMessageHandler(forName: "fav")
        w.navigationDelegate = nil
        w.stopLoading()
        w.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let home: String
        let brand: String
        let allowed: Set<String>
        let sink = Sink()

        init(page: String, sniffed: Binding<[SiteMediaCand]>) {
            let host = URL(string: page)?.host ?? ""
            home = SiteCatalog.baseDomain(host)
            brand = home.components(separatedBy: ".").first ?? ""
            allowed = Set(SiteCatalog.byHost(host)?.domains ?? [])
            super.init()
            sink.onURL = { u in
                guard let c = SiteExtract.sniffed(u), !sniffed.wrappedValue.contains(where: { $0.url == c.url }), sniffed.wrappedValue.count < 40 else { return }
                sniffed.wrappedValue.append(c)
            }
        }

        /// يبقى على الموقع ومراياه؛ أي انتقال للصفحة كاملة لموقع ثاني (إعلان) ينمنع. الإطارات الداخلية (المشغّل) مسموحة.
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = a.request.url else { decisionHandler(.cancel); return }
            if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { decisionHandler(.allow); return }
            guard url.scheme == "https" || url.scheme == "http" else { decisionHandler(.cancel); return }
            guard a.targetFrame?.isMainFrame == true else { decisionHandler(a.targetFrame == nil ? .cancel : .allow); return }
            let d = SiteCatalog.baseDomain(url.host ?? "")
            let ok = d == home || allowed.contains(d) || (brand.count >= 4 && d.hasPrefix(brand))
            decisionHandler(ok ? .allow : .cancel)
        }
    }

    /// يستقبل الروابط من الصفحة — منفصل عشان ما يمسك المتصفح بالمنسّق.
    final class Sink: NSObject, WKScriptMessageHandler {
        var onURL: ((String) -> Void)?
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let u = m.body as? String, u.count < 4000 else { return }
            onURL?(u)
        }
    }

    /// قبل سكربتات الصفحة: ينسخ روابط الفيديو اللي يطلبها مشغّلها (XHR و fetch و <video>) — الصفحة تشتغل عادي.
    static let sniffJS = #"""
    (function(){
      if (window.__favSniff) return; window.__favSniff = true;
      var seen = {};
      function tell(u){ try {
        if (!u) return; u = String(u);
        if (u.indexOf('blob:') === 0 || u.indexOf('data:') === 0) return;
        if (!/\.m3u8|\.mp4|\/get_file\//i.test(u)) return;
        if (u.indexOf('//') === 0) u = location.protocol + u; else if (u.indexOf('/') === 0) u = location.origin + u;
        if (seen[u]) return; seen[u] = 1;
        window.webkit.messageHandlers.fav.postMessage(u);
      } catch (e) {} }
      var o = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(m, u){ tell(u); return o.apply(this, arguments); };
      var f = window.fetch;
      if (f) window.fetch = function(i){ try { tell(typeof i === 'string' ? i : (i && i.url)); } catch (e) {} return f.apply(this, arguments); };
      setInterval(function(){
        var vs = document.querySelectorAll('video');
        for (var i = 0; i < vs.length; i++) { tell(vs[i].currentSrc || vs[i].src); var ss = vs[i].querySelectorAll('source'); for (var j = 0; j < ss.length; j++) tell(ss[j].src); }
      }, 1500);
    })();
    """#

    /// يضغط «عمري فوق 18 / Enter» لو طلعت بوابة العمر (نفس كلمات التلفزيون).
    static let gateJS = #"""
    (function(){
      var words = ['i am 18','i am over 18',"i'm 18",'im 18','18 or older','over 18','enter','i agree','agree','continue','18+','yes'];
      function gate(){
        var els = [].slice.call(document.querySelectorAll('button,a,[role=button],.btn,input[type=button],input[type=submit]'));
        for (var i = 0; i < els.length; i++) {
          var t = (els[i].innerText || els[i].value || '').trim().toLowerCase();
          if (t.length > 0 && t.length < 70) for (var j = 0; j < words.length; j++) {
            if (t.indexOf(words[j]) >= 0 && t.indexOf('exit') < 0 && t.indexOf('leave') < 0 && t.indexOf('under') < 0) { try { els[i].click(); } catch (e) {} return; }
          }
        }
      }
      [1500, 4000, 8000].forEach(function(ms){ setTimeout(gate, ms); });
    })();
    """#
}
