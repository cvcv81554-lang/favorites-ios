import SwiftUI
import WebKit
import FavCore

// «مقاطع الحسابات»: فيديوهات حسابات مفضلاتك في X وانستقرام، تُجلب من جوالك بجلستك أنت —
// التطبيق يفتح صفحة الحساب في متصفح مخفي داخله ويلتقط ما تحمّله الصفحة نفسها، ثم يضيف المقاطع لقسم «مقاطع».
// لا خادم ولا حاسوب، والطلبات بسرعة تصفح عادي.

/// الإعدادات (kv: social_cfg).
struct SocialCfg {
    var on = true, x = true, ig = true
    init(_ j: JSONValue?) { on = j?["on"]?.bool ?? true; x = j?["x"]?.bool ?? true; ig = j?["ig"]?.bool ?? true }
    var json: JSONValue { ["on": .bool(on), "x": .bool(x), "ig": .bool(ig)] }
    func enabled(_ p: SocialPlatform) -> Bool { p == .x ? x : ig }
}

/// الجلسات: تُحفظ في مخزن متصفح التطبيق (مثل Safari)، لا يرى التطبيق كلمة المرور.
@MainActor enum SocialSession {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    static func domains(_ p: SocialPlatform) -> [String] { p == .x ? ["x.com", "twitter.com"] : ["instagram.com"] }
    static func signedIn(_ p: SocialPlatform) async -> Bool {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let name = p == .x ? "auth_token" : "sessionid"
        return cookies.contains { c in c.name == name && domains(p).contains { c.domain.hasSuffix($0) } && (c.expiresDate.map { $0 > Date() } ?? true) }
    }
    static func signOut(_ p: SocialPlatform) async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let recs = await store.dataRecords(ofTypes: types).filter { r in domains(p).contains { r.displayName.contains($0) } }
        await store.removeData(ofTypes: types, for: recs)
    }
    static func loginURL(_ p: SocialPlatform) -> URL {
        URL(string: p == .x ? "https://x.com/i/flow/login" : "https://www.instagram.com/accounts/login/")!
    }
}

/// متصفح مخفي يفتح صفحة الحساب ويلتقط ردود الصفحة التي فيها فيديوهات (fetch و XHR).
@MainActor final class SocialFetcher: NSObject, WKNavigationDelegate {
    /// يستقبل الردود من الصفحة — منفصل حتى لا يمسك المتصفح بالجالب.
    final class Sink: NSObject, WKScriptMessageHandler {
        var texts: [String] = []
        var bytes = 0
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let d = m.body as? [String: Any], let b = d["b"] as? String, bytes < 40_000_000 else { return }
            texts.append(b); bytes += b.utf8.count
        }
    }

    /// يُحقن قبل أي سكربت في الصفحة: نسخة من كل رد يحتوي فيديو تُرسل للتطبيق، والصفحة تعمل كالمعتاد.
    static let hook = """
    (function(){
      if (window.__favSocial) return; window.__favSocial = 1;
      var want = /graphql|api\\/v1\\/|UserMedia|UserTweets/;
      function send(u, t) {
        try {
          if (t && t.length < 6000000 && (t.indexOf('video_versions') >= 0 || t.indexOf('video_info') >= 0))
            window.webkit.messageHandlers.favSocial.postMessage({u: String(u), b: t});
        } catch (e) {}
      }
      var of = window.fetch;
      if (of) window.fetch = function() {
        var a = arguments;
        return of.apply(this, a).then(function(r) {
          try { var u = (a[0] && a[0].url) || a[0]; if (want.test(String(u))) r.clone().text().then(function(t) { send(u, t); }).catch(function() {}); } catch (e) {}
          return r;
        });
      };
      var oo = XMLHttpRequest.prototype.open, os = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(m, u) { this.__favU = u; return oo.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function() {
        var x = this;
        x.addEventListener('load', function() {
          try { if (want.test(String(x.__favU)) && (x.responseType === '' || x.responseType === 'text')) send(x.__favU, x.responseText); } catch (e) {}
        });
        return os.apply(this, arguments);
      };
    })();
    """
    /// بيانات انستقرام المضمّنة في الصفحة نفسها (أول دفعة قد لا تمر عبر fetch).
    static let embedded = "(function(){var o=[];document.querySelectorAll('script[type=\"application/json\"]').forEach(function(s){var t=s.textContent||'';if(t.indexOf('video_versions')>=0&&t.length<6000000)o.push(t)});return o;})()"

    private let web: WKWebView
    private let sink: Sink
    private var loaded = false
    private var navFailed = false

    override init() {
        let s = Sink()
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        cfg.mediaTypesRequiringUserActionForPlayback = .all   // لا تشغيل فيديو في الخلفية
        cfg.allowsInlineMediaPlayback = true
        let uc = WKUserContentController()
        uc.add(s, name: "favSocial")
        uc.addUserScript(WKUserScript(source: Self.hook, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = uc
        let w = WKWebView(frame: CGRect(x: -3000, y: 0, width: 390, height: 844), configuration: cfg)
        w.customUserAgent = SocialSession.userAgent
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        sink = s; web = w
        super.init()
        w.navigationDelegate = self
        // داخل نافذة التطبيق (خارج الشاشة) حتى تعمل الصفحة بشكل طبيعي
        let win = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        (win.first { $0.isKeyWindow } ?? win.first)?.addSubview(w)
    }

    /// يفتح صفحة الحساب وينتظر ردود الفيديو (حتى ~14 ث)، ويمرر مرة لجلب دفعة ثانية.
    /// wall = الصفحة طلبت تسجيل الدخول (الجلسة انتهت).
    func fetch(_ t: SocialTarget) async -> (clips: [SocialClip], wall: Bool) {
        sink.texts = []; sink.bytes = 0; loaded = false; navFailed = false
        web.load(URLRequest(url: t.platform.mediaPage(t.handle)))
        let start = Date()
        var firstHit: Date?, scrolled = false
        while Date().timeIntervalSince(start) < 14 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if navFailed { break }
            if firstHit == nil && !sink.texts.isEmpty { firstHit = Date() }
            if let f = firstHit {
                let since = Date().timeIntervalSince(f)
                if !scrolled && since > 1.5 { scrolled = true; _ = try? await web.evaluateJavaScript("window.scrollTo(0, document.body.scrollHeight); 0") }
                if since > 4.5 { break }
            } else if loaded && Date().timeIntervalSince(start) > 9 { break }
        }
        if t.platform == .ig, let arr = try? await web.evaluateJavaScript(Self.embedded) as? [String] { sink.texts += arr }
        let url = web.url?.absoluteString ?? ""
        let wall = url.contains("/login") || url.contains("/accounts/") || url.contains("/i/flow/")
        let texts = sink.texts, pl = t.platform, h = t.handle
        let clips = await Task.detached(priority: .utility) { socialClips(texts, platform: pl, handle: h) }.value
        web.stopLoading()
        return (clips, wall && clips.isEmpty)
    }

    func close() {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "favSocial")
        web.removeFromSuperview()
    }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { loaded = true }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { navFailed = true }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { navFailed = true }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let s = a.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(s == "https" || s == "about" || s == "blob" ? .allow : .cancel)   // لا فتح تطبيقات أخرى
    }
}

extension AppModel {
    @MainActor static var socialRunning = false

    /// روابطها الرسمية ونبذتها من StashDB / ThePornDB (لا تغيّر «آخر تعديل»).
    /// [search]: إن لم تكن مربوطة بالمصدر، تُبحث بالاسم (مطابقة تامة + ميلاد غير متعارض، وإلا لا شيء).
    /// النتيجة: nil = تعذّر الوصول للمصدرين (يُعاد لاحقًا)، true = وُجد لها حساب X أو انستقرام.
    @discardableResult @MainActor func fetchLinks(_ p: Performer, search: Bool = false) async -> Bool? {
        let now = Date().timeIntervalSince1970
        var sid = p.stashIds.first, tid = p.pdbIds.first, reached = false
        if search && sid == nil, let l = try? await StashDB.search(p.name) { reached = true; sid = pickByName(p, l)?.id }
        if search && tid == nil, let l = try? await TPDB.search(p.name) { reached = true; tid = pickByName(p, l)?.id }
        let s: JSONObject? = sid != nil ? await StashDB.performerLinks(sid!) : nil
        let tp: JSONObject? = tid != nil ? (try? await TPDB.performer(tid!)) ?? nil : nil
        if s != nil || tp != nil { reached = true }
        guard reached else { return nil }
        if let tp, !adultOk(["birth": tpdbAsStash(tp)["birth_date"] ?? .null]) { return false }   // بوابة +18
        var ch: JSONObject = ["linksAt": .double(now), "socAt": .double(now)]
        let links = officialLinks(stash: s, tpdb: tp)
        if !links.isEmpty { ch["links"] = .array(links.map { .object($0) }) }
        let social = socialFromSources(stash: s, tpdb: tp)
        if !social.isEmpty { ch["social"] = .array(social.map { .object(["p": .string($0.0.rawValue), "h": .string($0.1)]) }) }
        if let bio = tp?["bio"]?.text, !bio.isEmpty, (p.raw["bio"]?.text ?? "").isEmpty { ch["bio"] = .string(String(bio.prefix(3000))) }
        guard let cur = performer(p.id) else { return nil }
        save(cur.with(ch, touch: false))
        return !socialHandles(cur.with(ch, touch: false)).isEmpty
    }

    /// جولة جلب: روابط مفضلات بلا روابط ← الحسابات المستحقة واحدًا واحدًا (بفاصل 1.5–3.5 ث) ← حفظ.
    @MainActor func refreshSocial(manual: Bool = false, progress: ((String) -> Void)? = nil) async -> String {
        if DemoData.enabled { return "" }
        let cfg = SocialCfg(store.kv("social_cfg"))
        guard cfg.on else { return "مقاطع الحسابات متوقفة" }
        guard !Self.socialRunning else { return "الجلب يعمل الآن…" }
        Self.socialRunning = true; defer { Self.socialRunning = false }

        // مفضلات بلا حساب معروف: روابطها الرسمية (أو بحث بالاسم إن لم تكن مربوطة)، مرة كل 7 أيام
        let now0 = Date().timeIntervalSince1970
        let need = performers.filter { $0.fav && !$0.isMinor && socialHandles($0).isEmpty && now0 - ($0.raw["socAt"]?.number ?? 0) > 7 * 86400 }
            .sorted { $0.rating > $1.rating }.prefix(manual ? 60 : 15)
        var found = 0, none = 0, failed = 0
        for (i, p) in need.enumerated() {
            progress?("البحث عن حسابات \(p.name) (\(i + 1)/\(need.count))…")
            switch await fetchLinks(p, search: true) { case true?: found += 1; case false?: none += 1; case nil: failed += 1 }
        }
        let linkNote = need.isEmpty ? "" : "روابط \(need.count) ممثلة: لها حسابات \(found)، بلا حسابات \(none)" + (failed > 0 ? "، تعذّر \(failed) (المصادر لم تستجب)" : "")

        var platforms = Set<SocialPlatform>()
        for p in SocialPlatform.allCases where cfg.enabled(p) { if await SocialSession.signedIn(p) { platforms.insert(p) } }
        if platforms.isEmpty { return "سجّل الدخول في X أو انستقرام أولًا" + (linkNote.isEmpty ? "" : "\n" + linkNote) }
        let now = Date().timeIntervalSince1970
        var checked = (store.kv("social_checked")?.object ?? [:]).compactMapValues { $0.number }
        let queue = socialQueue(performers, checked: checked, platforms: platforms, now: now, every: manual ? 3600 : 6 * 3600, limit: manual ? 30 : 12)
        if queue.isEmpty {
            let known = performers.contains { $0.fav && !socialHandles($0).isEmpty }
            var m = known ? "كل الحسابات فُحصت مؤخرًا" : "لا حسابات X أو انستقرام معروفة لمفضلاتك — أضفها من «تعديل ← الحسابات»"
            if !linkNote.isEmpty { m += "\n" + linkNote }
            try? store.setKV("social_status", ["at": .double(now), "msg": .string(m)])
            return m
        }
        var cache = store.kv("social_cache")?.object ?? [:]
        let fetcher = SocialFetcher()
        var added = 0, hit = 0, walls = Set<SocialPlatform>()
        for (i, t) in queue.enumerated() {
            if walls.contains(t.platform) { continue }
            progress?("\(t.platform.name) · @\(t.handle) (\(i + 1)/\(queue.count))")
            let r = await fetcher.fetch(t)
            if r.wall { walls.insert(t.platform); continue }
            checked[t.stateKey] = now
            let old = (cache[t.pid]?.array ?? []).compactMap(SocialClip.init)
            let oldKeys = Set(old.map(\.key))
            added += r.clips.filter { !oldKeys.contains($0.key) }.count
            if !r.clips.isEmpty { hit += 1 }
            cache[t.pid] = .array(mergeClips(old, r.clips, keep: 40, now: now).map(\.json))
            if i + 1 < queue.count { try? await Task.sleep(nanoseconds: UInt64.random(in: 1_500_000_000...3_500_000_000)) }
        }
        fetcher.close()
        try? store.setKV("social_cache", .object(cache))
        try? store.setKV("social_checked", .object(checked.mapValues { .double($0) }))
        var m = added > 0 ? "\(added) مقطع جديد من \(hit) حساب" : "لا مقاطع جديدة (\(queue.count - walls.count) حساب فُحص)"
        for p in walls { m += " · انتهت جلستك في \(p.name) — سجّل الدخول من جديد" }
        if !linkNote.isEmpty { m += "\n" + linkNote }
        try? store.setKV("social_status", ["at": .double(now), "msg": .string(m), "n": .int(Int64(added))])
        return m
    }
}

// MARK: الواجهة

/// تسجيل الدخول داخل التطبيق (صفحة الموقع الرسمية نفسها).
struct SocialLoginView: View {
    let platform: SocialPlatform
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            SocialLoginWeb(url: SocialSession.loginURL(platform))
                .safeAreaInset(edge: .top) {
                    Text("ادخل باسم المستخدم وكلمة المرور (الدخول عبر Google أو Apple قد لا يعمل هنا). الأفضل حساب ثانوي، لا حسابك الأساسي.")
                        .font(Theme.font(12)).foregroundStyle(Theme.muted).padding(10).frame(maxWidth: .infinity).background(.bar)
                }
                .navigationTitle("دخول \(platform.name)").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { onDone(); dismiss() } } }
        }
    }
}

struct SocialLoginWeb: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration(); cfg.websiteDataStore = .default()
        let w = WKWebView(frame: .zero, configuration: cfg)
        w.customUserAgent = SocialSession.userAgent
        w.load(URLRequest(url: url))
        return w
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}

/// «مقاطع الحسابات»: الدخول، التشغيل، التحديث، وحسابات مفضلاتك المعروفة.
struct SocialAccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var cfg = SocialCfg(nil)
    @State private var signed: [SocialPlatform: Bool] = [:]
    @State private var login: SocialPlatform?
    @State private var progress = ""
    @State private var running = false

    struct Row: Identifiable { let id: String; let name: String; let platform: SocialPlatform; let handle: String; let clips: Int }

    var rows: [Row] {
        let cache = model.store.kv("social_cache")?.object ?? [:]
        return model.performers.filter { $0.fav && !$0.isMinor }.sorted { $0.rating > $1.rating }.flatMap { p in
            let clips = (cache[p.id]?.array ?? []).compactMap(SocialClip.init)
            return socialHandles(p).map { h in
                Row(id: "\(p.id):\(h.0.rawValue):\(h.1)", name: p.name, platform: h.0, handle: h.1,
                    clips: clips.filter { $0.platform == h.0 && $0.handle.lowercased() == h.1.lowercased() }.count)
            }
        }
    }

    var body: some View {
        List {
            Section {
                Toggle("جلب مقاطع حسابات مفضلاتك", isOn: Binding(get: { cfg.on }, set: { cfg.on = $0; save() }))
                Text("التطبيق يفتح صفحة حساب كل ممثلة في X وانستقرام بجلستك، في الخلفية، ويضيف فيديوهاتها لقسم «مقاطع». كل شيء من جوالك — لا خادم ولا حاسوب.")
                    .font(Theme.font(12)).foregroundStyle(Theme.muted)
            }
            ForEach(SocialPlatform.allCases) { p in
                Section(p.name) {
                    HStack { Text("الجلسة"); Spacer(); Text(signed[p] == true ? "مسجّل ✓" : "غير مسجّل").foregroundStyle(signed[p] == true ? Theme.ok : Theme.muted) }
                    Toggle("جلب مقاطع \(p.name)", isOn: Binding(get: { cfg.enabled(p) }, set: { if p == .x { cfg.x = $0 } else { cfg.ig = $0 }; save() }))
                    if signed[p] == true { Button("تسجيل الخروج", role: .destructive) { Task { await SocialSession.signOut(p); await refreshStatus() } } }
                    else { Button("تسجيل الدخول") { login = p } }
                }
            }
            Section("الجلب") {
                Button(running ? "جارٍ الجلب…" : "تحديث الآن") {
                    Task { running = true; progress = await model.refreshSocial(manual: true) { progress = $0 }; running = false }
                }.disabled(running || !cfg.on)
                if !progress.isEmpty { Text(progress).font(Theme.font(12.5)) }
                if let st = model.store.kv("social_status"), let at = st["at"]?.number, !running {
                    Text("آخر جلب: \(Date(timeIntervalSince1970: at).formatted(date: .abbreviated, time: .shortened)) — \(st["msg"]?.text ?? "")").font(Theme.font(12)).foregroundStyle(Theme.muted)
                }
                Text("تلقائيًا عند فتح التطبيق (مرة كل ساعة على الأكثر): كل حساب يُفحص مرة كل 6 ساعات، حتى 12 حسابًا في كل مرة، بفاصل ثوانٍ بينها كأنك تتصفح.")
                    .font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
            Section("حسابات مفضلاتك (\(rows.count))") {
                let favs = model.performers.filter { $0.fav && !$0.isMinor }
                Text("المفضلات \(favs.count) · لها حساب معروف \(Set(rows.map { $0.id.split(separator: ":").first ?? "" }).count) · مربوطة بالمصادر \(favs.filter { !$0.stashIds.isEmpty || !$0.pdbIds.isEmpty }.count)")
                    .font(Theme.font(12)).foregroundStyle(Theme.muted)
                if rows.isEmpty {
                    Text("لا حسابات معروفة بعد. «تحديث الآن» يبحث عن حساباتها في StashDB وThePornDB (حتى 60 ممثلة في كل ضغطة)، أو أضفها بنفسك من ملفها ← تعديل ← الحسابات.").font(Theme.font(12.5)).foregroundStyle(Theme.muted)
                }
                ForEach(rows) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) { Text(r.name).font(Theme.font(14)); Text("\(r.platform.name) · @\(r.handle)").font(Theme.font(12)).foregroundStyle(Theme.muted) }
                        Spacer()
                        Text(r.clips > 0 ? "\(r.clips) مقطع" : "—").font(Theme.font(12)).foregroundStyle(Theme.muted)
                    }
                }
            }
            Section {
                Text("هذه الطريقة غير رسمية: إن غيّر X أو انستقرام مواقعهم قد تتوقف حتى تُحدَّث، والإكثار منها قد يقيّد الحساب المستخدم — لذلك الحساب الثانوي أسلم.")
                    .font(Theme.font(11.5)).foregroundStyle(Theme.muted)
            }
        }
        .navigationTitle("مقاطع الحسابات")
        .sheet(item: $login) { p in SocialLoginView(platform: p) { Task { await refreshStatus() } } }
        .task { cfg = SocialCfg(model.store.kv("social_cfg")); await refreshStatus() }
    }

    func save() { try? model.store.setKV("social_cfg", cfg.json) }
    @MainActor func refreshStatus() async { for p in SocialPlatform.allCases { signed[p] = await SocialSession.signedIn(p) } }
}
