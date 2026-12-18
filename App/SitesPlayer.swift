import SwiftUI
import WebKit
import AVKit
import FavCore

/// تشغيل فيديو من موقع: أول شي رابط مباشر من صفحة الموقع بمشغّل الآيفون (AVPlayer مع ترويسات الموقع)،
/// ولو ما فيه أو فشل ⇒ صفحة الموقع نفسها (WKWebView). وأثناء صفحة الموقع، أول ما يحمّل مشغّلها الفيديو يظهر زر
/// «شغّله بمشغّل الآيفون».
struct SitePlayerView: View {
    let item: SitePlayItem
    @Environment(\.dismiss) private var dismiss
    @State private var mode = Mode.resolving
    @State private var media: SiteMedia?
    @State private var note = ""
    @State private var sniffed: [SiteMediaCand] = []
    enum Mode { case resolving, native, web }

    var host: String { (URL(string: item.page)?.host ?? "").replacingOccurrences(of: "www.", with: "") }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            switch mode {
            case .resolving:
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("أجهّز الفيديو من \(host)…").font(Theme.font(15, .semibold)).foregroundStyle(.white)
                    if !item.title.isEmpty { Text(item.title).font(Theme.font(12.5)).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            case .native:
                if let media {
                    SiteAVPlayer(media: media, page: item.page) {
                        note = "ما اشتغل بمشغّل الآيفون — فتحت صفحة الموقع"
                        self.media = nil
                        mode = .web
                    }.ignoresSafeArea()
                }
            case .web:
                SiteWebView(page: item.page, sniffed: $sniffed).padding(.top, 52).ignoresSafeArea(edges: .bottom)
            }
            topBar
        }
        .preferredColorScheme(.dark)
        .task { await start() }
        .task(id: note) {
            guard !note.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            note = ""
        }
    }

    var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).padding(10).background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("إغلاق")
                VStack(alignment: .leading, spacing: 1) {
                    Text(host).font(Theme.font(12, .semibold)).foregroundStyle(Theme.gold)
                    if mode == .native, let q = media?.label, !q.isEmpty { Text("مشغّل الآيفون · \(q)").font(Theme.font(11)).foregroundStyle(.white.opacity(0.7)) }
                }
                Spacer()
                if mode == .web, let c = SiteExtract.fromSniffed(sniffed), let u = URL(string: c.url) {
                    Button {
                        media = SiteMedia(url: u, headers: SitesNet.headers(referer: item.page), quality: c.quality, hls: c.hls)
                        mode = .native
                    } label: {
                        Label("شغّله بمشغّل الآيفون", systemImage: "play.rectangle.fill").font(Theme.font(12.5, .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.gold, in: Capsule()).foregroundStyle(.black)
                    }
                }
            }
            if !note.isEmpty {
                Text(note).font(Theme.font(12.5, .semibold)).padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.gold, in: Capsule()).foregroundStyle(.black)
            }
        }
        .padding(.horizontal, 12).padding(.top, 4)
        .opacity(mode == .native && note.isEmpty ? 0.85 : 1)
    }

    func start() async {
        let prefs = SitesPrefs.shared
        guard !item.browse, prefs.preferNative, SiteCatalog.byHost(URL(string: item.page)?.host ?? "") != nil else { mode = .web; return }
        if let m = await SitesNet.resolve(item.page) { media = m; mode = .native }
        else { note = "ما لقيت رابط مباشر — فتحت صفحة الموقع"; mode = .web }
    }
}

// MARK: مشغّل الآيفون

/// AVPlayerViewController (صورة داخل صورة وAirPlay) مع ترويسات الموقع وكوكيز جلسته، ويكمل من آخر مكان.
struct SiteAVPlayer: UIViewControllerRepresentable {
    let media: SiteMedia
    let page: String
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        var opts: [String: Any] = ["AVURLAssetHTTPHeaderFieldsKey": media.headers]
        let cookies = SitesNet.cookies(for: media.url)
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
        c.status = item.observe(\.status, options: [.new]) { it, _ in
            DispatchQueue.main.async {
                if it.status == .failed {
                    if !c.failed { c.failed = true; fail() }
                } else if it.status == .readyToPlay && !c.started {
                    c.started = true
                    let d = it.duration.seconds
                    if start > 30 && (!d.isFinite || start < d - 60) { player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
                }
            }
        }
        c.timeObs = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 10, preferredTimescale: 1), queue: .main) { [weak player] t in
            guard let d = player?.currentItem?.duration.seconds, d.isFinite else { return }
            MainActor.assumeIsolated { SitesPrefs.shared.savePosition(page, t.seconds, dur: d) }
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
