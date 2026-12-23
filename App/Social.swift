import SwiftUI
import WebKit
import FavCore

// «مقاطع الحسابات»: فيديوهات X وانستقرام وRedGIFs وBluesky، تُجلب من جوالك —
// X وانستقرام: التطبيق يفتح الصفحة بجلستك في متصفح مخفي ويلتقط ما تحمّله الصفحة نفسها.
// RedGIFs وBluesky: الواجهات البرمجية الرسمية. لا خادم ولا حاسوب، والطلبات بسرعة تصفح عادي.

/// هوية الطلبات (نفسها للمتصفح المخفي وواجهة RedGIFs ومشغّل الفيديو — RedGIFs يتحقق منها).
enum SocialUA { static let value = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1" }

/// الإعدادات (kv: social_cfg). المفاتيح القديمة (x, ig, xf, igf) كما هي.
struct SocialCfg {
    var on = true
    var enabledMap: [SocialPlatform: Bool] = [:]
    /// لكل منصة: «اللي أتابعهم بس» (true) أو كل المقاطع: المتابَعون + المقترح (false).
    var followingMap: [SocialPlatform: Bool] = [:]
    /// العرض في تبويب «الحسابات»: all أو اسم منصة.
    var show = "all"
    /// تشخيص: إظهار المتصفح المخفي في زاوية الشاشة أثناء الجلب.
    var debug = false
    /// كلمات مخفية: أي مقطع فيه واحدة منها لا يظهر.
    var muted: [String] = []
    /// إشعار حين تنزّل مفضلاتك مقاطع جديدة.
    var notify = true
    init(_ j: JSONValue?) {
        on = j?["on"]?.bool ?? true; show = j?["show"]?.string ?? "all"; debug = j?["dbg"]?.bool ?? false
        muted = (j?["mute"]?.array ?? []).compactMap(\.string); notify = j?["ntf"]?.bool ?? true
        for p in SocialPlatform.allCases {
            enabledMap[p] = j?[p.rawValue]?.bool ?? true
            followingMap[p] = j?[p.rawValue + "f"]?.bool ?? false
        }
    }
    var json: JSONValue {
        var o: JSONObject = ["on": .bool(on), "show": .string(show), "dbg": .bool(debug), "mute": .array(muted.map { .string($0) }), "ntf": .bool(notify)]
        for p in SocialPlatform.allCases { o[p.rawValue] = .bool(enabled(p)); o[p.rawValue + "f"] = .bool(followingOnly(p)) }
        return .object(o)
    }
    func enabled(_ p: SocialPlatform) -> Bool { enabledMap[p] ?? true }
    func followingOnly(_ p: SocialPlatform) -> Bool { followingMap[p] ?? false }
    var shown: Set<SocialPlatform> { SocialPlatform(rawValue: show).map { [$0] } ?? Set(SocialPlatform.allCases) }
    var followingSet: Set<SocialPlatform> { Set(SocialPlatform.allCases.filter(followingOnly)) }
}

/// الجلسات: تُحفظ في مخزن متصفح التطبيق (مثل Safari)، لا يرى التطبيق كلمة المرور.
@MainActor enum SocialSession {
    static let userAgent = SocialUA.value
    static func domains(_ p: SocialPlatform) -> [String] { p == .x ? ["x.com", "twitter.com"] : ["instagram.com"] }
    /// X وانستقرام: جلسة الموقع. RedGIFs: لا دخول (مفتاح مؤقت). Bluesky: كلمة مرور تطبيق (اختيارية — العام يعمل بدونها).
    static func signedIn(_ p: SocialPlatform) async -> Bool {
        if p == .rg { return true }
        if p == .bsky { return Bluesky.hasLogin }
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        let name = p == .x ? "auth_token" : "sessionid"
        return cookies.contains { c in c.name == name && domains(p).contains { c.domain.hasSuffix($0) } && (c.expiresDate.map { $0 > Date() } ?? true) }
    }
    static func signOut(_ p: SocialPlatform) async {
        if p == .bsky { Bluesky.logout(); return }
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let recs = await store.dataRecords(ofTypes: types).filter { r in domains(p).contains { r.displayName.contains($0) } }
        await store.removeData(ofTypes: types, for: recs)
    }
    static func loginURL(_ p: SocialPlatform) -> URL {
        URL(string: p == .x ? "https://x.com/i/flow/login" : "https://www.instagram.com/accounts/login/")!
    }
}

/// RedGIFs — الواجهة الرسمية v2 بمفتاح مؤقت (بلا حساب). الطلب والتشغيل بنفس الهوية.
enum RedGifs {
    actor TokenBox { var token: String?; var at = Date.distantPast
        func get() -> String? { Date().timeIntervalSince(at) < 20 * 3600 ? token : nil }
        func set(_ t: String?) { token = t; at = t == nil ? .distantPast : Date() } }
    static let box = TokenBox()

    static func request(_ path: String) async -> (Data?, String?) {
        func call(_ token: String?) async -> (Data?, Int, String?) {
            var r = URLRequest(url: URL(string: "https://api.redgifs.com" + path)!, timeoutInterval: 20)
            r.setValue(SocialUA.value, forHTTPHeaderField: "User-Agent")
            if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            do { let (d, res) = try await URLSession.shared.data(for: r); return (d, (res as? HTTPURLResponse)?.statusCode ?? 0, nil) }
            catch { return (nil, 0, error.localizedDescription) }
        }
        var token = await box.get()
        if token == nil {
            let (d, code, err) = await call(nil)
            if let err { return (nil, "RedGIFs لا يستجيب على شبكتك (\(err)) — قد يحتاج VPN") }
            guard code == 200, let d, let t = (try? JSONSerialization.jsonObject(with: Data(d)) as? [String: Any])?["token"] as? String else { return (nil, "RedGIFs: تعذّر المفتاح المؤقت (\(code))") }
            await box.set(t); token = t
        }
        var (d, code, err) = await call(token)
        if code == 401 {   // انتهى المفتاح ⇒ مرة أخرى بمفتاح جديد
            await box.set(nil)
            let (d2, c2, _) = await call(nil)
            if c2 == 200, let d2, let t = (try? JSONSerialization.jsonObject(with: d2) as? [String: Any])?["token"] as? String { await box.set(t); (d, code, err) = await call(t) }
        }
        if let err { return (nil, "RedGIFs لا يستجيب على شبكتك (\(err)) — قد يحتاج VPN") }
        return code == 200 ? (d, nil) : (nil, "RedGIFs: خطأ \(code)")
    }
    static func account(_ name: String) async -> ([SocialClip], String?) {
        let (d, e) = await request("/v2/users/\(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name)/search?order=new&count=40&type=g")
        return (d.map { parseRedGifs($0, handle: name) } ?? [], e)
    }
    /// «المقترح»: الرائج الآن.
    static func trending() async -> ([SocialClip], String?) {
        let (d, e) = await request("/v2/gifs/search?order=trending&count=80&type=g")
        return (d.map { parseRedGifs($0, handle: nil) } ?? [], e)
    }
}

/// Bluesky — بروتوكول AT الرسمي. العام (حسابات ممثلاتك) بلا دخول؛ «من تتابعهم» و«المقترح» بكلمة مرور تطبيق.
enum Bluesky {
    static let pub = "https://public.api.bsky.app/xrpc/"
    static var hasLogin: Bool { !Keychain.get("bsky_id").isEmpty && !Keychain.get("bsky_pw").isEmpty }
    static func logout() { Keychain.set("bsky_id", ""); Keychain.set("bsky_pw", ""); Keychain.set("bsky_jwt", "") }

    struct Session { let pds: String; let jwt: String }
    /// جلسة: من الذاكرة إن كانت حديثة (90 دقيقة)، وإلا تسجيل دخول جديد بكلمة مرور التطبيق.
    static func session(fresh: Bool = false) async -> (Session?, String?) {
        let id = Keychain.get("bsky_id"), pw = Keychain.get("bsky_pw")
        guard !id.isEmpty, !pw.isEmpty else { return (nil, nil) }
        let cached = Keychain.get("bsky_jwt").split(separator: "|").map(String.init)
        if !fresh, cached.count == 3, let t = Double(cached[0]), Date().timeIntervalSince1970 - t < 90 * 60 { return (Session(pds: cached[1], jwt: cached[2]), nil) }
        var r = URLRequest(url: URL(string: "https://bsky.social/xrpc/com.atproto.server.createSession")!, timeoutInterval: 20)
        r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["identifier": id, "password": pw])
        guard let (d, res) = try? await URLSession.shared.data(for: r) else { return (nil, "Bluesky لا يستجيب") }
        let code = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let jwt = j["accessJwt"] as? String else {
            return (nil, code == 401 ? "Bluesky: اسم المستخدم أو كلمة مرور التطبيق غير صحيحة" : "Bluesky: خطأ دخول \(code)")
        }
        let services = ((j["didDoc"] as? [String: Any])?["service"] as? [[String: Any]]) ?? []
        let pds = (services.first { ($0["id"] as? String)?.hasSuffix("atproto_pds") == true }?["serviceEndpoint"] as? String) ?? "https://bsky.social"
        Keychain.set("bsky_jwt", "\(Date().timeIntervalSince1970)|\(pds)|\(jwt)")
        return (Session(pds: pds, jwt: jwt), nil)
    }
    static func get(_ method: String, _ q: String, auth: Session?) async -> (Data?, Int) {
        let base = auth.map { $0.pds + "/xrpc/" } ?? pub
        var r = URLRequest(url: URL(string: base + method + "?" + q)!, timeoutInterval: 20)
        if let auth { r.setValue("Bearer \(auth.jwt)", forHTTPHeaderField: "Authorization") }
        guard let (d, res) = try? await URLSession.shared.data(for: r) else { return (nil, 0) }
        return (d, (res as? HTTPURLResponse)?.statusCode ?? 0)
    }
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s }

    static func account(_ handle: String) async -> ([SocialClip], String?) {
        let (s, _) = await session()
        var (d, code) = await get("app.bsky.feed.getAuthorFeed", "actor=\(enc(handle))&filter=posts_with_video&limit=50", auth: s)
        if code == 401, s != nil { (d, code) = await get("app.bsky.feed.getAuthorFeed", "actor=\(enc(handle))&filter=posts_with_video&limit=50", auth: nil) }
        guard code == 200, let d else { return ([], code == 0 ? "Bluesky لا يستجيب" : "Bluesky: خطأ \(code)") }
        return (parseBluesky(d, handle: handle), nil)
    }
    /// «من تتابعهم» (getTimeline، فيديوهات فقط) + «المقترح» (خلاصة الفيديو الرسمية).
    static func feed(followingOnly: Bool) async -> ([SocialClip], String?) {
        let (s0, e) = await session()
        guard var s = s0 else { return ([], e ?? "سجّل الدخول في Bluesky لترى من تتابعهم والمقترح") }
        var (d, code) = await get("app.bsky.feed.getTimeline", "limit=100", auth: s)
        if code == 401, let s2 = await session(fresh: true).0 { s = s2; (d, code) = await get("app.bsky.feed.getTimeline", "limit=100", auth: s) }
        var out = code == 200 ? (d.map { parseBluesky($0, handle: nil, following: true) } ?? []) : []
        var note: String? = code == 200 ? nil : "Bluesky: خطأ \(code)"
        if !followingOnly {
            let feedURI = "at://did:plc:z72i7hdynmk6r22z27h6tvur/app.bsky.feed.generator/thevids"
            let (v, c2) = await get("app.bsky.feed.getFeed", "feed=\(enc(feedURI))&limit=60", auth: s)
            if c2 == 200, let v { out += parseBluesky(v, handle: nil) } else if note == nil { note = "Bluesky: المقترح غير متاح (\(c2))" }
        }
        return (out, note)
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

    /// حاوية بحجم نقطة واحدة خلف كل واجهة التطبيق: الصفحة «ظاهرة» للمتصفح فتعمل طبيعيًا، لكنها لا تُرى أبدًا.
    private let holder = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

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
        let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
        w.customUserAgent = SocialSession.userAgent
        w.isUserInteractionEnabled = false
        w.accessibilityElementsHidden = true
        w.isOpaque = false; w.backgroundColor = .clear
        sink = s; web = w
        super.init()
        w.navigationDelegate = self
        holder.clipsToBounds = true
        holder.isUserInteractionEnabled = false
        holder.accessibilityElementsHidden = true
        holder.alpha = 0.02
        holder.addSubview(w)
        // تحت كل شيء في النافذة (واجهة التطبيق تغطيه بالكامل)؛ بلا نافذة (في الخلفية) تعمل الصفحة بدونها
        let win = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        (win.first { $0.isKeyWindow } ?? win.first)?.insertSubview(holder, at: 0)
    }

    /// يمرر الصفحة وكل حاوية قابلة للتمرير (الريلز تمرَّر داخل حاوية لا النافذة).
    static let scroll = "(function(){window.scrollBy(0,4000);document.querySelectorAll('div').forEach(function(e){if(e.scrollHeight>e.clientHeight+200){var o=getComputedStyle(e).overflowY;if(o=='auto'||o=='scroll'){e.scrollTop+=4000}}});return 0})()"
    static func tab(_ i: Int) -> String { "(function(){var t=document.querySelectorAll('[role=\"tab\"]');if(t.length>\(i)){t[\(i)].click()}return t.length})()" }

    /// يفتح [url] وينتظر أول ردود فيها فيديو (حتى ~14 ث)، ثم ينفذ مراحل [phases] بالترتيب (3 ث بعد كل خطوة).
    /// يعيد مقاطع كل مرحلة منفصلة (المرحلة الأولى تشمل التحميل الأول). [handle] = nil ⇒ كل الحسابات.
    /// wall = الصفحة طلبت تسجيل الدخول.
    private(set) var responses = 0
    func capture(_ url: URL, platform: SocialPlatform, handle: String?, phases: [[String]]) async -> (phases: [[SocialClip]], wall: Bool) {
        sink.texts = []; sink.bytes = 0; loaded = false; navFailed = false
        web.load(URLRequest(url: url))
        let start = Date()
        while Date().timeIntervalSince(start) < 14 {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if navFailed || !sink.texts.isEmpty { break }
            if loaded && Date().timeIntervalSince(start) > 9 { break }
        }
        var cuts: [Int] = []
        if !sink.texts.isEmpty {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            for (i, steps) in phases.enumerated() {
                if i > 0 { cuts.append(sink.texts.count) }
                for js in steps {
                    _ = try? await web.evaluateJavaScript(js)
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
        if platform == .ig, let arr = try? await web.evaluateJavaScript(Self.embedded) as? [String] { sink.texts.insert(contentsOf: arr, at: 0); cuts = cuts.map { $0 + arr.count } }
        let u = web.url?.absoluteString ?? ""
        let wall = u.contains("/login") || u.contains("/accounts/") || u.contains("/i/flow/")
        let texts = sink.texts
        responses += texts.count
        var bounds = [0] + cuts + [texts.count]
        bounds = bounds.map { min($0, texts.count) }
        let slices = (0..<(bounds.count - 1)).map { Array(texts[bounds[$0]..<max(bounds[$0], bounds[$0 + 1])]) }
        let out = await Task.detached(priority: .utility) { slices.map { socialClips($0, platform: platform, handle: handle) } }.value
        web.stopLoading()
        return (out, wall && out.allSatisfy(\.isEmpty))
    }

    /// فيديوهات حساب واحد (صفحة الوسائط في X، الريلز في انستقرام).
    func fetch(_ t: SocialTarget) async -> (clips: [SocialClip], wall: Bool) {
        let r = await capture(t.platform.mediaPage(t.handle), platform: t.platform, handle: t.handle, phases: [[Self.scroll]])
        return (r.phases.flatMap { $0 }, r.wall)
    }

    /// الخلاصة: من تتابعهم + ما تقترحه المنصة.
    /// X: الرئيسية «لك» ثم «متابَعون» (ثم تُعاد كما كانت). انستقرام: الرئيسية ثم الريلز.
    /// [followingOnly]: لا يُفتح المقترح أصلًا (أقل طلبات).
    func feed(_ p: SocialPlatform, followingOnly: Bool) async -> (clips: [SocialClip], wall: Bool) {
        func mark(_ l: [SocialClip]) -> [SocialClip] { l.map { var c = $0; c.following = true; return c } }
        if p == .x {
            // المرحلة 2 = تبويب «متابَعون»: كل ما فيه لحسابات تتابعها
            let phases: [[String]] = [followingOnly ? [] : [Self.scroll], [Self.tab(1), Self.scroll], [Self.tab(0)]]
            let r = await capture(URL(string: "https://x.com/home")!, platform: .x, handle: nil, phases: phases)
            let p = r.phases + Array(repeating: [], count: max(0, 3 - r.phases.count))
            let all = (followingOnly ? [] : p[0] + p[2]) + mark(p[1])
            return (all, r.wall)
        }
        let home = await capture(URL(string: "https://www.instagram.com/")!, platform: .ig, handle: nil, phases: [[Self.scroll]])
        if home.wall || followingOnly { return (home.phases.flatMap { $0 }, home.wall) }
        let reels = await capture(URL(string: "https://www.instagram.com/reels/")!, platform: .ig, handle: nil, phases: [[Self.scroll, Self.scroll]])
        return (home.phases.flatMap { $0 } + reels.phases.flatMap { $0 }, reels.wall)
    }

    func close() {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "favSocial")
        web.removeFromSuperview(); holder.removeFromSuperview()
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
        save(cur.with(ch, touch: false), by: .source)
        return !socialHandles(cur.with(ch, touch: false)).isEmpty
    }

    @MainActor static var socialFeedRunning = false

    /// المفاتيح تغيّرت (فيديو X يُعرف بمعرّفه لا بالتغريدة) ⇒ تفريغ مرة واحدة ليُجلب من جديد بلا تكرار.
    @MainActor func socialMigrate() {
        guard (store.kv("social_ver")?.int ?? 0) < 2 else { return }
        for k in ["social_feed", "social_cache", "social_checked"] { try? store.setKV(k, k == "social_feed" ? .array([]) : .object([:])) }
        try? store.setKV("social_feed_at", .double(0)); try? store.setKV("social_ver", .int(2))
    }

    /// خلاصة «الحسابات» (kv: social_feed): من تتابعهم + المقترح في X وانستقرام. مرة كل 30 دقيقة ما لم يُطلب.
    @MainActor func refreshSocialFeed(force: Bool = false) async -> String {
        if DemoData.enabled { return "" }
        let cfg = SocialCfg(store.kv("social_cfg"))
        guard cfg.on else { return "مقاطع الحسابات متوقفة" }
        let now = Date().timeIntervalSince1970
        socialMigrate()
        guard force || now - (store.kv("social_feed_at")?.number ?? 0) > 1800 else { return "" }
        if Self.socialFeedRunning {   // جلب آخر يعمل: انتظر نتيجته بدل التجاهل
            for _ in 0..<150 where Self.socialFeedRunning { try? await Task.sleep(nanoseconds: 400_000_000) }
            return Self.socialFeedRunning ? "الجلب يعمل الآن…" : "تم"
        }
        Self.socialFeedRunning = true; defer { Self.socialFeedRunning = false }
        var platforms: [SocialPlatform] = []
        // X وانستقرام تُجلب بصفحة ويب مخفية — iOS يوقف WebKit والتطبيق في الخلفية، فتُترك للمرة القادمة التي يُفتح فيها
        let webOK = UIApplication.shared.applicationState == .active
        for p in SocialPlatform.allCases where cfg.enabled(p) && (webOK || !p.viaWeb) && !SourceHealth.paused(self, p) {
            // RedGIFs «حسابات ممثلاتي بس» = لا خلاصة عامة (حساباتهن تُجلب في جولة الحسابات)
            if p == .rg && cfg.followingOnly(p) { continue }
            if await SocialSession.signedIn(p) { platforms.append(p) }
        }
        if platforms.isEmpty { return "سجّل الدخول في X أو انستقرام أولًا" }
        try? store.setKV("social_feed_at", .double(now))
        var fetcher: SocialFetcher?
        let old = (store.kv("social_feed")?.array ?? []).compactMap(SocialClip.init)
        let oldKeys = Set(old.map(\.key))
        var got: [SocialClip] = [], notes: [String] = [], diag: [String] = []
        for p in platforms {
            var clips: [SocialClip] = [], line = ""
            if p.viaWeb {
                let f = fetcher ?? SocialFetcher(); fetcher = f
                let before = f.responses
                let r = await f.feed(p, followingOnly: cfg.followingOnly(p))
                if r.wall { notes.append("انتهت جلستك في \(p.name) — سجّل الدخول من جديد") }
                clips = r.clips; line = "\(f.responses - before) رد، " + (r.wall ? "يطلب الدخول، " : "")
            } else {
                let r: ([SocialClip], String?)
                if p == .rg { r = await RedGifs.trending() } else { r = await Bluesky.feed(followingOnly: cfg.followingOnly(p)) }
                clips = r.0; if let e = r.1 { notes.append(e); line = e + "، " }
            }
            let failed = (p.viaWeb && line.contains("يطلب الدخول")) || (!p.viaWeb && clips.isEmpty && !line.isEmpty)
            SourceHealth.record(self, p, ok: !failed, err: failed ? (p.viaWeb ? "انتهت جلستك — سجّل الدخول من جديد" : line.replacingOccurrences(of: "، ", with: "")) : "")
            let new = Set(clips.map(\.key)).subtracting(oldKeys).count
            diag.append("\(p.name): " + line + "\(clips.count) مقطع، \(new) جديد")
            got += clips
        }
        fetcher?.close()
        let added = Set(got.map(\.key)).subtracting(oldKeys).count
        try? store.setKV("social_feed", .array(mergeClips(old, got, keep: 600, now: now).map(\.json)))
        try? store.setKV("social_diag", ["at": .double(now), "lines": .array(diag.map { .string($0) })])
        return ([added > 0 ? "\(added) مقطع جديد" : "لا مقاطع جديدة"] + notes).joined(separator: "، ")
    }

    /// جولة جلب: روابط مفضلات بلا روابط ← الحسابات المستحقة واحدًا واحدًا (بفاصل 1.5–3.5 ث) ← حفظ.
    @MainActor func refreshSocial(manual: Bool = false, progress: ((String) -> Void)? = nil) async -> String {
        if DemoData.enabled { return "" }
        let cfg = SocialCfg(store.kv("social_cfg"))
        guard cfg.on else { return "مقاطع الحسابات متوقفة" }
        guard !Self.socialRunning else { return "الجلب يعمل الآن…" }
        Self.socialRunning = true; defer { Self.socialRunning = false }
        socialMigrate()

        // مفضلات بلا حساب معروف: روابطها الرسمية (أو بحث بالاسم إن لم تكن مربوطة)، مرة كل 7 أيام
        let now0 = Date().timeIntervalSince1970
        let need = performers.filter { !$0.isMinor && socialHandles($0).isEmpty && now0 - ($0.raw["socAt"]?.number ?? 0) > 7 * 86400 }
            .sorted { $0.fav != $1.fav ? $0.fav : $0.rating > $1.rating }.prefix(manual ? 60 : 15)
        var found = 0, none = 0, failed = 0
        for (i, p) in need.enumerated() {
            progress?("البحث عن حسابات \(p.name) (\(i + 1)/\(need.count))…")
            switch await fetchLinks(p, search: true) { case true?: found += 1; case false?: none += 1; case nil: failed += 1 }
        }
        let linkNote = need.isEmpty ? "" : "روابط \(need.count) ممثلة: لها حسابات \(found)، بلا حسابات \(none)" + (failed > 0 ? "، تعذّر \(failed) (المصادر لم تستجب)" : "")

        var platforms = Set<SocialPlatform>()
        let webOK = UIApplication.shared.applicationState == .active
        for p in SocialPlatform.allCases where cfg.enabled(p) && (webOK || !p.viaWeb) {
            if !p.viaWeb || p == .bsky { platforms.insert(p); continue }   // RedGIFs وBluesky العامة بلا دخول
            if await SocialSession.signedIn(p) { platforms.insert(p) }
        }
        if platforms.isEmpty { return "شغّل منصة واحدة على الأقل" + (linkNote.isEmpty ? "" : "\n" + linkNote) }
        let now = Date().timeIntervalSince1970
        var checked = (store.kv("social_checked")?.object ?? [:]).compactMapValues { $0.number }
        let queue = socialQueue(performers, checked: checked, platforms: platforms, now: now, every: manual ? 3600 : 6 * 3600, limit: manual ? 30 : 12)
        if queue.isEmpty {
            let known = performers.contains { !socialHandles($0).isEmpty }
            var m = known ? "كل الحسابات فُحصت مؤخرًا" : "لا حسابات معروفة لممثلاتك — أضفها من «تعديل ← الحسابات»"
            if !linkNote.isEmpty { m += "\n" + linkNote }
            try? store.setKV("social_status", ["at": .double(now), "msg": .string(m)])
            return m
        }
        var cache = store.kv("social_cache")?.object ?? [:]
        var fetcher: SocialFetcher?
        var added = 0, hit = 0, walls = Set<SocialPlatform>(), down = Set<String>()
        for (i, t) in queue.enumerated() {
            if walls.contains(t.platform) || down.contains(t.platform.rawValue) { continue }
            progress?("\(t.platform.name)، @\(t.handle) (\(i + 1)/\(queue.count))")
            var r: (clips: [SocialClip], wall: Bool)
            if t.platform.viaWeb {
                let f = fetcher ?? SocialFetcher(); fetcher = f
                r = await f.fetch(t)
            } else {
                let x: ([SocialClip], String?)
                if t.platform == .rg { x = await RedGifs.account(t.handle) } else { x = await Bluesky.account(t.handle) }
                if let e = x.1, x.0.isEmpty, e.contains("لا يستجيب") { down.insert(t.platform.rawValue); walls.insert(t.platform); continue }
                r = (x.0, false)
            }
            if r.wall { walls.insert(t.platform); continue }
            checked[t.stateKey] = now
            let old = (cache[t.pid]?.array ?? []).compactMap(SocialClip.init)
            let oldKeys = Set(old.map(\.key))
            added += r.clips.filter { !oldKeys.contains($0.key) }.count
            if !r.clips.isEmpty { hit += 1 }
            cache[t.pid] = .array(mergeClips(old, r.clips, keep: 40, now: now).map(\.json))
            if i + 1 < queue.count { try? await Task.sleep(nanoseconds: UInt64.random(in: 1_500_000_000...3_500_000_000)) }
        }
        fetcher?.close()
        try? store.setKV("social_cache", .object(cache))
        try? store.setKV("social_checked", .object(checked.mapValues { .double($0) }))
        var m = added > 0 ? "\(added) مقطع جديد من \(hit) حساب" : "لا مقاطع جديدة (\(queue.count - walls.count) حساب فُحص)"
        for p in walls { m += p.viaWeb ? "، انتهت جلستك في \(p.name) — سجّل الدخول من جديد" : "، \(p.name) لا يستجيب على شبكتك (قد يحتاج VPN)" }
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
                        .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).padding(10).frame(maxWidth: .infinity).background(.bar)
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

/// إحصاءات المقاطع المحفوظة لكل منصة (الخلاصة + حسابات ممثلاتك).
@MainActor func socialCounts(_ store: Store) -> (total: Int, by: [SocialPlatform: Int]) {
    var keys = Set<String>(), by: [SocialPlatform: Int] = [:]
    let all = (store.kv("social_feed")?.array ?? []) + (store.kv("social_cache")?.object ?? [:]).values.flatMap { $0.array ?? [] }
    for v in all { if let c = SocialClip(v), clipAlive(c), keys.insert(c.key).inserted { by[c.platform, default: 0] += 1 } }
    return (keys.count, by)
}

/// «مقاطع الحسابات»: لوحة واحدة — ملخص وتحديث، المنصات (كل منصة لها صفحتها)، العرض، حسابات ممثلاتك، ومتقدم.
struct SocialAccountsView: View {
    @Environment(AppModel.self) private var model
    @State private var cfg = SocialCfg(nil)
    @State private var signed: [SocialPlatform: Bool] = [:]
    @State private var progress = ""
    @State private var running = false
    @State private var counts: (total: Int, by: [SocialPlatform: Int]) = (0, [:])
    @State private var newWord = ""
    var faceState: String {
        let n = (model.store.kv("face_prof")?.object ?? [:]).count
        return !FaceEngine.ready ? "نزّل النموذج" : n == 0 ? "جهّز البصمات" : "جاهز، \(n) ممثلة"
    }

    var body: some View {
        FormList {
            Section { summary }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            Section {
                ForEach(SocialPlatform.allCases) { p in
                    NavigationLink { SocialPlatformView(p: p).themedScreen() } label: { platformRow(p) }
                }
            } header: { Text("المنصات") } footer: { Text("اضغط على منصة لتسجيل الدخول واختيار ما يطلع لك منها.") }
            Section("العرض في تبويب «الحسابات»") {
                Picker("المنصات الظاهرة", selection: Binding(get: { cfg.show }, set: { cfg.show = $0; save() })) {
                    Text("الكل").tag("all")
                    ForEach(SocialPlatform.allCases) { p in Text("\(p.name) بس").tag(p.rawValue) }
                }
                Text("تقدر تبدّل بسرعة من شريط المنصات أعلى التبويب نفسه.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Section {
                NavigationLink { SocialHandlesView().themedScreen() } label: {
                    Label { VStack(alignment: .leading, spacing: 2) { Text("حسابات ممثلاتك"); Text(handlesSummary).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) } }
                        icon: { Image(systemName: "person.crop.rectangle.stack.fill").foregroundStyle(Theme.muted) }
                }
            }
            Section {
                Toggle("إشعار بمقاطع مفضلاتك الجديدة", isOn: Binding(get: { cfg.notify }, set: { cfg.notify = $0; save() }))
                NavigationLink(value: Route.faces) {
                    HStack {
                        Text("التعرّف على ممثلاتك بالوجه")
                        Spacer()
                        Text(faceState).font(Theme.font(TextSize.note)).foregroundStyle(faceState.hasPrefix("جاهز") ? Theme.ok : Theme.gold)
                    }
                }
            } header: { Text("ذكاء التبويب") } footer: {
                Text("الإشعار للمفضلات في RedGIFs وBluesky (يعمل في الخلفية حين يسمح iOS، بنص عام بلا أسماء). التعرّف بالوجه على جهازك: مقطع من حساب غريب لممثلة من مكتبتك يُنسب لها (تطابق قوي فقط). نفس المقطع على أكثر من منصة يظهر مرة واحدة.")
            }
            Section("كلمات مخفية") {
                ForEach(cfg.muted, id: \.self) { w in Text(w) }
                    .onDelete { cfg.muted.remove(atOffsets: $0); save() }
                HStack {
                    TextField("أضف كلمة أو وسمًا", text: $newWord).textInputAutocapitalization(.never)
                    Button("إضافة") { let w = newWord.trimmingCharacters(in: .whitespaces); if !w.isEmpty && !cfg.muted.contains(w) { cfg.muted.append(w); save() }; newWord = "" }
                        .disabled(newWord.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section("متقدم") {
                Toggle("تشغيل مقاطع الحسابات", isOn: Binding(get: { cfg.on }, set: { cfg.on = $0; save() }))
                if let d = model.store.kv("social_diag"), let lines = d["lines"]?.array, !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("آخر جلب للخلاصات").font(Theme.font(12.5, .semibold))
                        ForEach(lines.map(\.text), id: \.self) { Text($0).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.muted) }
                    }
                }
                Text("تلقائيًا: الخلاصات كل 30 دقيقة، وحسابات ممثلاتك عند فتح التطبيق (كل حساب كل 6 ساعات، حتى 12 حسابًا بفاصل ثوانٍ). X وانستقرام بطريقة غير رسمية: قد تتوقف إن غيّروا مواقعهم، والإكثار قد يقيّد الحساب — لذلك الحساب الثانوي أسلم.")
                    .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
        }
        .navigationTitle("مقاطع الحسابات")
        .task { cfg = SocialCfg(model.store.kv("social_cfg")); counts = socialCounts(model.store); await refreshStatus() }
    }

    var summary: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(counts.total)").font(Theme.font(34, .bold))
                    Text("مقطع جاهز في تبويب «الحسابات»").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
                Spacer()
                HStack(spacing: -6) { ForEach(SocialPlatform.allCases.filter { cfg.enabled($0) }) { PlatformBadge(p: $0, size: 26) } }
            }
            HStack(spacing: 8) {
                ForEach(SocialPlatform.allCases) { p in
                    VStack(spacing: 3) {
                        Text("\(counts.by[p] ?? 0)").font(Theme.font(TextSize.body, .semibold))
                        Text(p.name).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .top) { Capsule().fill(p.brand).frame(width: 18, height: 3).offset(y: 4) }
                }
            }
            Button {
                Task {
                    running = true; progress = "الخلاصات والمقترح…"
                    let f = await model.refreshSocialFeed(force: true)
                    let a = await model.refreshSocial(manual: true) { progress = $0 }
                    progress = ["الخلاصات: " + f, "الحسابات: " + a].joined(separator: "\n")
                    counts = socialCounts(model.store); running = false
                }
            } label: {
                HStack { if running { ProgressView().tint(.black) } else { Image(systemName: "arrow.clockwise") }; Text(running ? "جارٍ الجلب…" : "تحديث الآن") }
                    .font(Theme.font(TextSize.body, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(Theme.primary, in: Capsule()).foregroundStyle(Theme.onPrimary)
            }.buttonStyle(.plain).disabled(running || !cfg.on)
            if !progress.isEmpty { Text(progress).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            else if let st = model.store.kv("social_status"), let at = st["at"]?.number {
                Text("آخر جلب \(agoText(at)) — \(st["msg"]?.text ?? "")").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted).lineLimit(3)
            }
        }
        .padding(Space.page)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        
        .padding(.vertical, 4)
    }

    func platformRow(_ p: SocialPlatform) -> some View {
        let on = cfg.enabled(p), ok = signed[p] == true
        let state: (String, Color) = !on ? ("متوقف", Theme.muted) : ok ? (p == .rg ? "جاهز" : "متصل", Theme.ok) : (p == .bsky ? "العام فقط" : "سجّل الدخول", Theme.gold)
        return HStack(spacing: 12) {
            PlatformBadge(p: p, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.name).font(Theme.font(TextSize.body, .semibold))
                Text(cfg.followingOnly(p) ? (p == .rg ? "حسابات ممثلاتي بس" : "اللي أتابعهم بس") : "كل المقاطع").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(state.0).font(Theme.font(11.5, .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                .background(state.1.opacity(0.15), in: Capsule()).foregroundStyle(state.1)
        }.padding(.vertical, 2)
    }

    var handlesSummary: String {
        var n: [SocialPlatform: Int] = [:]
        for p in model.performers where !p.isMinor { for h in socialHandles(p) { n[h.0, default: 0] += 1 } }
        let parts = SocialPlatform.allCases.compactMap { p in n[p].map { "\(p.name) \($0)" } }
        return parts.isEmpty ? "لا حسابات معروفة بعد" : parts.joined(separator: "، ")
    }

    func save() { try? model.store.setKV("social_cfg", cfg.json) }
    @MainActor func refreshStatus() async { for p in SocialPlatform.allCases { signed[p] = await SocialSession.signedIn(p) } }
}

/// صفحة منصة: التشغيل، ما يطلع لك، الدخول، والإحصاء.
struct SocialPlatformView: View {
    @Environment(AppModel.self) private var model
    let p: SocialPlatform
    @State private var cfg = SocialCfg(nil)
    @State private var signed = false
    @State private var login = false
    @State private var bskyId = ""
    @State private var bskyPw = ""
    @State private var bskyMsg = ""

    var body: some View {
        FormList {
            Section {
                HStack(spacing: 14) {
                    PlatformBadge(p: p, size: 54)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.name).font(Theme.font(22, .bold))
                        Text(about).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                }.padding(.vertical, 6)
                Toggle("جلب مقاطع \(p.name)", isOn: Binding(get: { cfg.enabled(p) }, set: { cfg.enabledMap[p] = $0; save() }))
            }
            Section {
                Picker("يطلع لي", selection: Binding(get: { cfg.followingOnly(p) }, set: { cfg.followingMap[p] = $0; save() })) {
                    Text("كل المقاطع").tag(false); Text(p == .rg ? "حسابات ممثلاتي بس" : "اللي أتابعهم بس").tag(true)
                }.pickerStyle(.inline).labelsHidden()
            } header: { Text("يطلع لي") } footer: { Text(explain) }
            Section("الحساب") {
                switch p {
                case .rg:
                    Label("بلا تسجيل دخول — يستخدم الواجهة الرسمية بمفتاح مؤقت.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ok).font(Theme.font(13))
                    Text("محجوب على بعض الشبكات؛ إن لم يستجب شغّل VPN من تطبيق تختاره ثم حدّث.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                case .bsky:
                    if signed {
                        HStack { Text("مسجّل باسم"); Spacer(); Text(Keychain.get("bsky_id")).foregroundStyle(Theme.muted) }
                        Button("تسجيل الخروج", role: .destructive) { Bluesky.logout(); signed = false }
                    } else {
                        TextField("اسم المستخدم (مثل name.bsky.social)", text: $bskyId).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("كلمة مرور التطبيق (App Password)", text: $bskyPw)
                        Button("دخول") { Task { await bskyLogin() } }.disabled(bskyId.isEmpty || bskyPw.isEmpty)
                        Text("من Bluesky: الإعدادات ← الخصوصية والأمان ← كلمات مرور التطبيقات ← أضف واحدة. لا تستخدم كلمة مرورك الأساسية. بدون دخول تظهر حسابات ممثلاتك فقط.")
                            .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                    }
                    if !bskyMsg.isEmpty { Text(bskyMsg).font(Theme.font(TextSize.note)).foregroundStyle(bskyMsg.hasPrefix("✓") ? Theme.ok : Theme.rose) }
                default:
                    HStack { Text("الجلسة"); Spacer(); Text(signed ? "مسجّل ✓" : "غير مسجّل").foregroundStyle(signed ? Theme.ok : Theme.muted) }
                    if signed { Button("تسجيل الخروج", role: .destructive) { Task { await SocialSession.signOut(p); signed = await SocialSession.signedIn(p) } } }
                    else { Button("تسجيل الدخول") { login = true } }
                    Text("ادخل باسم المستخدم وكلمة المرور داخل صفحة \(p.name) الرسمية. الأفضل حساب ثانوي.").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                }
            }
            if let line = diagLine {
                Section("آخر جلب") { Text(line).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.muted) }
            }
        }
        .navigationTitle(p.name).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $login) { SocialLoginView(platform: p) { Task { signed = await SocialSession.signedIn(p) } } }
        .task { cfg = SocialCfg(model.store.kv("social_cfg")); signed = await SocialSession.signedIn(p) }
    }

    var about: String {
        switch p {
        case .x: return "من تتابعهم والمقترح وحسابات ممثلاتك — بجلستك."
        case .ig: return "الرئيسية والريلز وحسابات ممثلاتك — بجلستك."
        case .rg: return "الرائج وحسابات ممثلاتك — بلا حساب."
        case .bsky: return "حسابات ممثلاتك علنًا، ومن تتابعهم والمقترح بدخول."
        }
    }
    var explain: String {
        switch p {
        case .rg: return cfg.followingOnly(p) ? "مقاطع حسابات ممثلاتك في RedGIFs فقط." : "الرائج في RedGIFs + حسابات ممثلاتك."
        case .bsky: return cfg.followingOnly(p) ? "مقاطع اللي تتابعهم في Bluesky فقط (يحتاج دخول)." : "اللي تتابعهم + خلاصة الفيديو المقترحة (بدخول) + حسابات ممثلاتك."
        default: return cfg.followingOnly(p) ? "مقاطع الحسابات اللي تتابعها في \(p.name) فقط — والمقترح لا يُفتح أصلًا." : "اللي تتابعهم + اللي يقترحه \(p.name) + حسابات ممثلاتك."
        }
    }
    var diagLine: String? { (model.store.kv("social_diag")?["lines"]?.array ?? []).map(\.text).first { $0.hasPrefix(p.name + ":") } }
    func save() { try? model.store.setKV("social_cfg", cfg.json) }
    @MainActor func bskyLogin() async {
        let id = bskyId.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        Keychain.set("bsky_id", id); Keychain.set("bsky_pw", bskyPw.trimmingCharacters(in: .whitespaces)); Keychain.set("bsky_jwt", "")
        bskyMsg = "جارٍ الدخول…"
        let (s, e) = await Bluesky.session(fresh: true)
        if s != nil { bskyMsg = "✓ تم الدخول"; bskyPw = ""; signed = true } else { bskyMsg = e ?? "تعذّر الدخول"; Bluesky.logout(); signed = false }
    }
}

/// حسابات ممثلاتك المعروفة: بحث وتصفية بالمنصة وعدد المقاطع.
struct SocialHandlesView: View {
    @Environment(AppModel.self) private var model
    @State private var q = ""
    @State private var only: SocialPlatform?

    struct Row: Identifiable { let id: String; let pid: String; let name: String; let platform: SocialPlatform; let handle: String; let clips: Int }

    var rows: [Row] {
        let cache = model.store.kv("social_cache")?.object ?? [:]
        let nq = norm(q)
        return model.performers.filter { !$0.isMinor && (nq.isEmpty || norm($0.name).contains(nq)) }
            .sorted { $0.fav != $1.fav ? $0.fav : $0.rating > $1.rating }.flatMap { p in
                let clips = (cache[p.id]?.array ?? []).compactMap(SocialClip.init)
                return socialHandles(p).filter { only == nil || $0.0 == only }.map { h in
                    Row(id: "\(p.id):\(h.0.rawValue):\(h.1)", pid: p.id, name: p.name, platform: h.0, handle: h.1,
                        clips: clips.filter { $0.platform == h.0 && $0.handle.lowercased() == h.1.lowercased() }.count)
                }
            }
    }

    var body: some View {
        let all = model.performers.filter { !$0.isMinor }
        let r = rows
        ThemedList {
            Section {
                Picker("المنصة", selection: $only) {
                    Text("الكل").tag(SocialPlatform?.none)
                    ForEach(SocialPlatform.allCases) { p in Text(p.name).tag(Optional(p)) }
                }
                Text("الممثلات \(all.count)، لها حساب \(Set(r.map(\.pid)).count)، مربوطة بالمصادر \(all.filter { !$0.stashIds.isEmpty || !$0.pdbIds.isEmpty }.count)")
                    .font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
            } footer: { Text("«تحديث الآن» يبحث عن حساباتهن في StashDB وThePornDB (حتى 60 ممثلة في كل مرة). تقدر تضيف حسابًا بنفسك من ملفها ← تعديل ← الحسابات.") }
            Section {
                if r.isEmpty { Text("لا حسابات").foregroundStyle(Theme.muted) }
                ForEach(r) { row in
                    NavigationLink(value: Route.performer(row.pid)) {
                        HStack(spacing: 12) {
                            if let p = model.performer(row.pid) { Avatar(p: p, size: 48).overlay(alignment: .bottomTrailing) { PlatformBadge(p: row.platform, size: 15).offset(x: 2, y: 2) } }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.name).font(Theme.font(TextSize.body, .semibold))
                                Text("@\(row.handle)").font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(row.clips > 0 ? "\(row.clips)" : "—").font(Theme.font(13, .semibold)).foregroundStyle(row.clips > 0 ? .primary : Theme.muted)
                        }
                    }
                }
            }
        }
        .searchable(text: $q, prompt: "ابحث باسم الممثلة")
        .navigationTitle("حسابات ممثلاتك").navigationBarTitleDisplayMode(.inline)
    }
}
