import SwiftUI
import WebKit
import FavCore

// «تعبئة المعلومات»: والتطبيق مفتوح على الواي فاي، يمر على ممثلاتك وحدة وحدة ويكمّل الناقص من IAFD وFreeOnes وBabepedia وWikidata.
// المنطق (هل هي نفسها، الدمج، المواعيد) في FavCore/Enrich.swift. هنا: المتصفح المخفي، الجولة، الحفظ، والتراجع.
// kv: enrich = {معرّفها: {s:{المصدر:{st,at,u,r}}, f:{الحقول المضافة}, fs:{الحقل: المصدر}, al, ph, bio, w, off}} · enrich_meta = {on, wall}

/// متصفح مخفي يقرأ صفحة عامة وحدة في المرة. بلا صور ولا فيديو، وبلا ضغط على شيء. صفحة التحقق = نتخطى الموقع.
@MainActor final class PageReader: NSObject, WKNavigationDelegate {
    enum Outcome { case ok(JSONObject), list([JSONValue]), none, wall, fail }
    private let web: WKWebView
    private let holder = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var failed = false
    private var host = ""

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6C0E7A52-0C0B-4B7E-9C5E-2F1B8E6A4D11")!)   // منفصل عن دخولك في الحسابات
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
        super.init()
        web.navigationDelegate = self
        web.isUserInteractionEnabled = false
        web.accessibilityElementsHidden = true
        holder.clipsToBounds = true; holder.isUserInteractionEnabled = false; holder.accessibilityElementsHidden = true; holder.alpha = 0.02
        holder.addSubview(web)
        let win = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        (win.first { $0.isKeyWindow } ?? win.first)?.insertSubview(holder, at: 0)
    }

    /// الصور والخطوط والوسائط ما نحتاجها: توفّر أغلب الحجم.
    func prepare() async {
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font","popup"]},"action":{"type":"block"}}]"#
        if let l = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "enrich", encodedContentRuleList: rules) { web.configuration.userContentController.add(l) }
    }

    func read(_ url: String, _ source: EnrichSource) async -> Outcome {
        guard let u = URL(string: url), u.scheme == "https" else { return .fail }
        failed = false; host = source.host
        web.load(URLRequest(url: u, timeoutInterval: 20))
        var sawWall = false
        let start = Date()
        while Date().timeIntervalSince(start) < 16, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 700_000_000)
            if failed { return .fail }
            guard web.url?.host?.hasSuffix(source.host) == true, let s = try? await web.evaluateJavaScript(EnrichScripts.page(source)) as? String,
                  let j = (try? JSONValue.parse(Data(s.utf8)))?.object else { continue }
            switch j["s"]?.string {
            case "ok": return .ok(j)
            case "list": return .list(j["list"]?.array ?? [])
            case "none": return .none
            case "wall": sawWall = true
            default: break
            }
        }
        return sawWall ? .wall : .fail
    }

    /// صورة من نفس الموقع ⇒ data URI (بحد 4 م.ب).
    func image(_ url: String) async -> String? {
        guard url.hasPrefix("https://"), URL(string: url)?.host?.hasSuffix(host) == true else { return nil }
        let js = """
        const r = await fetch(u); if (!r.ok) return null; const b = await r.blob();
        if (!/^image\\/(jpeg|png|webp)$/.test(b.type) || b.size < 8000 || b.size > 4000000) return null;
        return await new Promise(k => { const f = new FileReader(); f.onload = () => k(f.result); f.onerror = () => k(null); f.readAsDataURL(b) });
        """
        return try? await web.callAsyncJavaScript(js, arguments: ["u": url], in: nil, contentWorld: .defaultClient) as? String
    }

    func close() { web.stopLoading(); web.removeFromSuperview(); holder.removeFromSuperview() }

    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled { failed = true } }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { if (e as NSError).code != NSURLErrorCancelled { failed = true } }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // الصفحة الرئيسية تبقى في موقعها؛ النوافذ المنبثقة والتطبيقات الأخرى لا
        let u = a.request.url
        let https = u?.scheme?.lowercased() == "https" || u?.scheme == "about"
        guard let f = a.targetFrame else { decisionHandler(.cancel); return }
        decisionHandler(https && (!f.isMainFrame || u?.host?.hasSuffix(host) == true) ? .allow : .cancel)
    }
}

@MainActor @Observable final class Enricher {
    static let shared = Enricher()
    private(set) var status = ""
    private(set) var rev = 0
    private(set) var sessionFilled = 0
    @ObservationIgnored private var data: JSONObject = [:]
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var dirty: Set<String> = []
    @ObservationIgnored private var pending: [String: JSONObject] = [:]
    @ObservationIgnored private var fails: [EnrichSource: Int] = [:]
    @ObservationIgnored private var reader: PageReader?

    // MARK: الحالة
    private func load(_ m: AppModel) {
        guard !loaded else { return }
        data = m.store.kv("enrich")?.object ?? [:]; loaded = true
        // مرة وحدة: اللي ميلادهن «1 يناير» كانت المصادر تنرفض لهن، فنسألها من جديد عن التاريخ الصحيح
        guard m.store.kv("enrich_meta")?["jan1"] == nil else { return }
        for p in m.performers where p.birth.count >= 10 && yearOnly(p) { if var e = data[p.id]?.object { e["s"] = nil; data[p.id] = .object(e) } }
        setMeta("jan1", .bool(true), m)
    }
    /// نعرف سنة ميلادها بس.
    private func yearOnly(_ p: Performer) -> Bool { p.birth.count == 4 || (p.birth.count >= 10 && !birthDayKnown(p.birth)) }
    static func on(_ m: AppModel) -> Bool { m.store.kv("enrich_meta")?["on"]?.bool ?? true }
    func setOn(_ v: Bool, _ m: AppModel) { setMeta("on", .bool(v), m); status = v ? "" : "متوقفة"; rev += 1 }
    private func setMeta(_ k: String, _ v: JSONValue, _ m: AppModel) { var o = m.store.kv("enrich_meta")?.object ?? [:]; o[k] = v; try? m.store.setKV("enrich_meta", .object(o)) }
    /// الموقع طلب تحقق أو تعطّل: ما نسأله لين هالوقت.
    private func blockedUntil(_ s: EnrichSource, _ m: AppModel) -> Double { m.store.kv("enrich_meta")?["wall"]?[s.rawValue]?.number ?? 0 }
    private func block(_ s: EnrichSource, hours: Double, _ m: AppModel) {
        var w = m.store.kv("enrich_meta")?["wall"]?.object ?? [:]
        w[s.rawValue] = .double(Date().timeIntervalSince1970 + hours * 3600); setMeta("wall", .object(w), m)
    }
    func entry(_ id: String, _ m: AppModel) -> JSONObject { load(m); return data[id]?.object ?? [:] }

    struct Totals { var done = 0, filled = 0, fields = 0; var sources: [(EnrichSource, String)] = [] }
    func totals(_ m: AppModel) -> Totals {
        load(m); var t = Totals(); let now = Date().timeIntervalSince1970
        var per: [EnrichSource: Int] = [:]
        for p in m.performers {
            guard let e = data[p.id]?.object else { continue }
            if !(e["s"]?.object ?? [:]).isEmpty { t.done += 1 }
            let n = (e["f"]?.object?.count ?? 0) + (e["al"]?.array?.count ?? 0) + (e["bio"] == nil ? 0 : 1) + (e["ph"]?.array?.count ?? 0)
            if n > 0 { t.filled += 1; t.fields += n }
            for s in EnrichSource.allCases where e["s"]?[s.rawValue]?["st"]?.string == "ok" { per[s, default: 0] += 1 }
        }
        t.sources = EnrichSource.allCases.map { s in (s, blockedUntil(s, m) > now ? "موقف مؤقتًا (طلب تحقق أو ما رد)" : "\(per[s] ?? 0) ممثلة") }
        return t
    }

    // MARK: الجولة
    /// متى نشتغل: التطبيق قدامك، على الواي فاي، بلا توفير طاقة ولا حرارة، ومو فاتح مشغّل أو نافذة فوق الشاشة.
    private var ready: Bool {
        let app = UIApplication.shared, info = ProcessInfo.processInfo
        guard app.applicationState == .active, !DataSaver.expensive, !info.isLowPowerModeEnabled, info.thermalState.rawValue < ProcessInfo.ThermalState.serious.rawValue else { return false }
        let win = app.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
        return win?.rootViewController?.presentedViewController == nil
    }

    func loop(_ m: AppModel) async {
        guard !running, !DemoData.enabled else { return }
        running = true; defer { running = false }
        try? await Task.sleep(nanoseconds: 60_000_000_000)   // ما نزاحم فتح التطبيق
        load(m)
        var since = 0
        while !Task.isCancelled {
            guard Self.on(m) else { await flush(m); drop(); try? await Task.sleep(nanoseconds: 30_000_000_000); continue }
            guard ready else { status = "بانتظار الواي فاي أو رجوعك للتطبيق"; await flush(m); drop(); try? await Task.sleep(nanoseconds: 15_000_000_000); continue }
            guard let p = next(m) else { status = "كل ممثلاتك مراجعة، ونعيد الفحص كل فترة"; await flush(m); drop(); try? await Task.sleep(nanoseconds: 600_000_000_000); continue }
            status = "الحين: \(p.name)"
            await one(p, m)
            since += 1
            if since >= 8 { await flush(m); since = 0 }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        }
    }
    private func drop() { reader?.close(); reader = nil }

    private func open(_ m: AppModel) -> [EnrichSource] { let now = Date().timeIntervalSince1970; return EnrichSource.allCases.filter { blockedUntil($0, m) <= now } }
    /// الجديدة أول، ثم مفضلاتك، ثم الأعلى تقييمًا. القاصر أو بلا تاريخ ميلاد ما يُطلب عنها شيء أبدًا.
    private func next(_ m: AppModel) -> Performer? {
        let now = Date().timeIntervalSince1970, src = open(m)
        guard !src.isEmpty else { return nil }
        func key(_ p: Performer) -> (Int, Int, Double) { (data[p.id] == nil && now * 1000 - Double(p.added) < 2 * 86_400_000 ? 1 : 0, p.fav ? 1 : 0, p.rating) }
        return m.performers.filter { p in !p.isMinor && !isOff(p.id) && src.contains { enrichDue(data[p.id]?["s"]?[$0.rawValue], now: now) } }.max { key($0) < key($1) }
    }
    private func isOff(_ id: String) -> Bool { data[id]?["off"]?.array?.contains { $0.string == "*" } == true }

    private func one(_ p: Performer, _ m: AppModel) async {
        let now = Date().timeIntervalSince1970
        var e = data[p.id]?.object ?? [:], s = e["s"]?.object ?? [:]
        var links: [EnrichSource: String] = [:]
        if let sid = p.stashIds.first { links = enrichLinks(await StashDB.performerLinks(sid)) }
        var photo: String?
        for x in open(m) where enrichDue(s[x.rawValue], now: now) {
            if !ready { break }   // طلعت من التطبيق: نكمل الباقي بعدين
            let (st, rec, raw) = await fetch(p, x, link: links[x])
            var o: JSONObject = ["st": .string(st.rawValue), "at": .double(now)]
            if let rec, var raw {
                // العناوين والنبذة ما تنحفظ مرتين: تروح لسجلها على طول
                raw["titles"] = nil; raw["bio"] = nil; raw["s"] = nil
                o["u"] = .string(rec.url); o["l"] = .bool(rec.viaLink); o["r"] = .object(raw)
                extras(p, rec, &e)
                if photo == nil, x.viaPage, rec.viaLink, p.photos.count < 2, e["ph"] == nil, !rec.photo.isEmpty { photo = await reader?.image(rec.photo) }
            } else if st == .fail || st == .wall, let old = s[x.rawValue]?.object, old["r"] != nil {
                o = old; o["at"] = .double(now); o["st"] = .string(st.rawValue)   // اللي عرفناه يبقى
            }
            s[x.rawValue] = .object(o)
            note(x, st, m)
        }
        e["s"] = .object(s)
        if let photo, let ref = m.store.storeImage(photo, id: p.id, index: 900) { e["ph"] = [.string(ref)]; add(p.id, "ph", .string(ref)) }
        data[p.id] = .object(e)
        merge(p, m)
    }

    private func note(_ x: EnrichSource, _ st: EnrichState, _ m: AppModel) {
        switch st {
        case .wall: block(x, hours: 24, m); DiagLog.shared.info("enrich: \(x.rawValue) wall")
        case .fail:
            fails[x, default: 0] += 1
            if fails[x]! >= 4 { fails[x] = 0; block(x, hours: 6, m); DiagLog.shared.info("enrich: \(x.rawValue) 4 fails") }
        default: fails[x] = 0
        }
    }

    // MARK: القراءة
    private func fetch(_ p: Performer, _ x: EnrichSource, link: String?) async -> (EnrichState, EnrichRecord?, JSONObject?) {
        if x == .wikidata { return await wikidata(p, link: link) }
        if reader == nil { let r = PageReader(); reader = r; await r.prepare() }
        guard let reader else { return (.fail, nil, nil) }
        var urls = [link ?? enrichSearchURL(x, p.name)], listed = false, i = 0
        var state = EnrichState.none
        while i < urls.count, i < 3 {
            let u = urls[i]; i += 1
            if i > 1 { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            switch await reader.read(u, x) {
            case .ok(let raw):
                guard let r = enrichRecord(x, url: raw["url"]?.string ?? u, viaLink: link != nil, raw: raw) else { continue }
                if enrichAccepts(p, r) { return (.ok, r, raw) }
                state = .other
            case .list(let l): if !listed { listed = true; urls += enrichPick(p, l, source: x) }
            case .none: continue
            case .wall: return (.wall, nil, nil)
            case .fail: return (.fail, nil, nil)
            }
        }
        return (state, nil, nil)
    }

    private func json(_ url: String) async -> JSONValue? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 15)
        r.setValue("FavoritesApp/3.0 (personal library)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200, d.count < 4_000_000 else { return nil }
        return try? JSONValue.parse(d)
    }
    private func wikidata(_ p: Performer, link: String?) async -> (EnrichState, EnrichRecord?, JSONObject?) {
        var ids = link.map { [String($0.split(separator: "/").last ?? "")] } ?? []
        if ids.isEmpty {
            guard let j = await json(enrichSearchURL(.wikidata, p.name)) else { return (.fail, nil, nil) }
            ids = (j["search"]?.array ?? []).filter { norm($0["match"]?["text"]?.text ?? $0["label"]?.text ?? "") == norm(p.name) }.compactMap { $0["id"]?.string }.prefix(3).map { $0 }
        }
        var state = EnrichState.none
        for id in ids where id.range(of: #"^Q\d+$"#, options: .regularExpression) != nil {
            guard let j = await json("https://www.wikidata.org/wiki/Special:EntityData/\(id).json") else { return (.fail, nil, nil) }
            guard let ent = j["entities"]?[id] ?? j["entities"]?.object?.values.first, let r = wikidataRecord(ent, id: id, viaLink: link != nil) else { continue }
            if enrichAccepts(p, r) { return (.ok, r, ["name": .string(r.name), "aliases": .array(r.aliases.map { .string($0) }), "birth": .string(r.birth), "facts": .object(r.facts)]) }
            state = .other
        }
        return (state, nil, nil)
    }

    /// السجل المحفوظ ⇒ كما كان وقت القراءة.
    private func record(_ x: EnrichSource, _ o: JSONValue?) -> EnrichRecord? {
        guard let raw = o?["r"]?.object, var r = enrichRecord(x, url: o?["u"]?.string ?? "", viaLink: o?["l"]?.bool ?? false, raw: raw) else { return nil }
        if let f = raw["facts"]?.object { r.facts = f }
        return r
    }

    // MARK: الدمج والحفظ
    /// ما يروح لسجلها نفسه (نبذة وأعمال): مرة وحدة، وبس إذا ناقصة.
    private func extras(_ p: Performer, _ r: EnrichRecord, _ e: inout JSONObject) {
        let off = Set((e["off"]?.array ?? []).compactMap(\.string))
        if !r.bio.isEmpty, e["bio"] == nil, !off.contains("bio"), (p.raw["bio"]?.text ?? "").isEmpty { e["bio"] = .string(r.source.name); pending[p.id, default: [:]]["bio"] = .string(r.bio) }
        // قائمة أفلامها: بس لمن ما عندنا لها أعمال تقريبًا. اللي لها أعمال من StashDB تتكرر عندها المشاهد والأفلام
        if !r.titles.isEmpty, e["w"] == nil, !off.contains("w"), p.works.count < 5 { e["w"] = .int(Int64(r.titles.count)); pending[p.id, default: [:]]["w"] = .array(r.titles.map { .object($0) }) }
    }
    private func add(_ id: String, _ k: String, _ v: JSONValue) { var o = pending[id] ?? [:]; o[k] = .array((o[k]?.array ?? []) + [v]); pending[id] = o }

    private func merge(_ p: Performer, _ m: AppModel) {
        var e = data[p.id]?.object ?? [:]
        let recs = EnrichSource.allCases.compactMap { x in record(x, e["s"]?[x.rawValue]) }.filter { enrichAccepts(p, $0) }
        var have = m.store.kv("attr_cache")?[p.id]?["d"]?.object ?? [:]
        if let h = p.height { have["height"] = .double(h) }
        if !p.country.isEmpty { have["country"] = .string(p.country) }
        for (k, w) in [("cs", "career_start_year"), ("ce", "career_end_year")] { if let v = p.raw[k], !v.text.isEmpty { have[w] = v } }
        let off = Set((e["off"]?.array ?? []).compactMap(\.string))
        let r = enrichMerge(recs, have: have, off: off)
        e["f"] = .object(r.facts); e["fs"] = .object(r.src.mapValues { .string($0) })
        // اسم أضفناه وشلته أنت من التعديل = ما يرجع
        let mine = Set(([p.name] + p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/"))).map(norm))
        var gone = Set((e["ra"]?.array ?? []).compactMap(\.string)), kept: [String] = []
        for a in (e["al"]?.array ?? []).compactMap(\.string) { if mine.contains(norm(a)) || pending[p.id]?["al"]?.array?.contains(.string(a)) == true { kept.append(a) } else { gone.insert(norm(a)) } }
        if !off.contains("al") {
            let queued = (pending[p.id]?["al"]?.array ?? []).compactMap(\.string).map(norm)
            for a in enrichAliases(p, recs, taken: enrichTaken(m.performers, except: p.id), removed: gone.union(queued)) where kept.count < 12 { kept.append(a); add(p.id, "al", .string(a)) }
        }
        e["al"] = .array(kept.map { .string($0) }); e["ra"] = .array(gone.sorted().map { .string($0) })
        // سنة ميلاد بس عندك، ومصدرين متفقين على نفس التاريخ الكامل ونفس السنة ⇒ نكمّله. غير كذا الميلاد ما يُمس
        if yearOnly(p), !off.contains("birth") {
            let full = Dictionary(grouping: recs.filter { birthDayKnown($0.birth) && $0.birth.hasPrefix(p.birth.prefix(4)) }, by: \.birth).filter { $0.value.count >= 2 }.keys
            if full.count == 1, let b = full.first { pending[p.id, default: [:]]["birth"] = .string(b); e["bd"] = .string(p.birth) }
        }
        data[p.id] = .object(e); dirty.insert(p.id)
    }

    /// كل 8 ممثلات مرة: حفظ واحد وتحديث واحد للواجهة.
    func flush(_ m: AppModel) async {
        guard !dirty.isEmpty else { return }
        let ids = dirty, work = pending; dirty = []; pending = [:]
        let snapshot = JSONValue.object(data), store = m.store
        await Task.detached(priority: .utility) { try? store.setKV("enrich", snapshot) }.value
        let changed: [Performer] = work.compactMap { id, o in
            guard let p = m.performer(id) else { return nil }
            var ch: JSONObject = [:]
            let al = (o["al"]?.array ?? []).compactMap(\.string)
            if !al.isEmpty { ch["aliases"] = .string(([p.aliases] + al).filter { !$0.isEmpty }.joined(separator: ", ")) }
            if let b = o["bio"], (p.raw["bio"]?.text ?? "").isEmpty { ch["bio"] = b }
            if let b = o["birth"], yearOnly(p) { ch["birth"] = b }
            let ph = (o["ph"]?.array ?? []).filter { !p.photos.contains($0.string ?? "") }
            if !ph.isEmpty { ch["photos"] = .array(p.photos.map { .string($0) } + ph) }
            if let w = o["w"]?.array { ch["works"] = .array(mergeWorks(p.works, w.compactMap(\.object)).list.map { .object($0) }) }
            return ch.isEmpty ? nil : p.with(ch, touch: false)
        }
        if !changed.isEmpty { m.save(changed, by: .enrich) }
        m.enrichedChanged(ids)
        sessionFilled += ids.filter { !(data[$0]?["f"]?.object ?? [:]).isEmpty }.count
        rev += 1
    }

    // MARK: التراجع
    /// يشيل حقلًا أضفناه وما يرجّعه. [key] = "*" ⇒ كل المضاف لها، وما نعبّي عنها شيئًا بعدها.
    func undo(_ id: String, _ key: String, _ m: AppModel) async {
        await flush(m)
        load(m)
        guard var e = data[id]?.object, let p = m.performer(id) else { return }
        let all = key == "*"
        var off = Set((e["off"]?.array ?? []).compactMap(\.string)); off.insert(key)
        var ch: JSONObject = [:], f = e["f"]?.object ?? [:], fs = e["fs"]?.object ?? [:]
        let sizes = ["band_size", "cup_size", "waist_size", "hip_size"]
        if all { f = [:]; fs = [:] } else { for k in key == "cup_size" ? sizes : [key] { f[k] = nil; fs[k] = nil } }
        if all || key == "al" {
            let mine = Set((e["al"]?.array ?? []).compactMap(\.string).map(norm))
            ch["aliases"] = .string(p.aliases.components(separatedBy: CharacterSet(charactersIn: ",،;/")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !mine.contains(norm($0)) }.joined(separator: ", "))
            e["al"] = nil
        }
        if all || key == "bio", e["bio"] != nil { ch["bio"] = ""; e["bio"] = nil }
        if all || key == "ph", let ph = e["ph"]?.array { ch["photos"] = .array(p.photos.map { .string($0) }.filter { !ph.contains($0) }); e["ph"] = [] }
        if all || key == "w", e["w"] != nil {   // اللي قيّمته أو شفته من القائمة يبقى
            ch["works"] = .array(p.works.filter { w in w["src"]?.string != "iafd" || w["w"]?.isOn == true || workRating(w) > 0 || w["fav"]?.isOn == true || w["q"]?.isOn == true }.map { .object($0) }); e["w"] = nil
        }
        if all || key == "birth", let b = e["bd"] { ch["birth"] = b; e["bd"] = nil }
        e["f"] = .object(f); e["fs"] = .object(fs); e["off"] = .array(off.sorted().map { .string($0) })
        data[id] = .object(e)
        try? m.store.setKV("enrich", .object(data))
        if !ch.isEmpty { m.save(p.with(ch, touch: false), by: .undo) }
        m.enrichedChanged([id]); rev += 1
    }
}

// MARK: - الواجهة

/// أسماء الحقول المضافة في البطاقة ⇒ مفتاحها.
let enrichLabels: [(label: String, key: String)] = [("العرق", "ethnicity"), ("الشعر", "hair_color"), ("العيون", "eye_color"), ("الطول", "height"), ("القياسات", "cup_size"), ("الصدر", "breast_type"),
                                                    ("الوشوم", "tattoos"), ("الثقوب", "piercings"), ("بداية المسيرة", "career_start_year"), ("نهاية المسيرة", "career_end_year"), ("البلد", "country")]

/// «معلومات مضافة»: كل معلومة ومصدرها، وتشيل اللي ما تبيه.
struct EnrichedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let id: String
    private var en: Enricher { .shared }
    var body: some View {
        let _ = en.rev
        let e = en.entry(id, model), f = e["f"]?.object ?? [:], src = e["fs"]?.object ?? [:]
        let facts = Dictionary(officialFacts(f).map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
        ThemedList {
            Section {
                ForEach(enrichLabels.filter { f[$0.key] != nil || ($0.key == "cup_size" && f["waist_size"] != nil) }, id: \.key) { l in
                    line(l.label, facts[l.label] ?? value(l.key, f), src[l.key]?.string ?? src["waist_size"]?.string ?? "", l.key)
                }
                if let al = e["al"]?.array, !al.isEmpty { line("أسماء بديلة", al.map(\.text).joined(separator: "، "), "", "al") }
                if let b = e["bio"]?.string { line("النبذة", "في بطاقة «نبذة»", b, "bio") }
                if let ph = e["ph"]?.array, !ph.isEmpty { line("صورة", "\(ph.count)", "", "ph") }
                if let w = e["w"]?.int { line("أفلام", "\(w)", "IAFD", "w") }
                if e["bd"] != nil { line("تاريخ الميلاد", model.performer(id)?.birth ?? "", "مصدرين متفقين", "birth") }
            } header: { ListHeader("معلومات مضافة") } footer: { Text("أضفناها لأنها كانت ناقصة. اللي كتبته بيدك ما يتغير.").font(Theme.font(TextSize.note)) }
            PageSection("المصادر") {
                ForEach(EnrichSource.allCases, id: \.self) { s in
                    let o = e["s"]?[s.rawValue]
                    Button { if let u = o?["u"]?.string.flatMap(URL.init(string:)) { openURL(u) } } label: {
                        HStack { Text(s.name).foregroundStyle(Theme.text); Spacer(); Text(state(o)).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
                    }.disabled(o?["u"] == nil)
                }
            }
            Section {
                Button(role: .destructive) { Task { await en.undo(id, "*", model) } } label: { Label("شيل كل المضاف", systemImage: "arrow.uturn.backward") }
            } footer: { Text("ما نعبّي عنها شيئًا بعدها.").font(Theme.font(TextSize.note)) }
        }
        .navigationTitle(model.performer(id)?.name ?? "معلومات مضافة")
    }
    private func value(_ k: String, _ f: JSONObject) -> String { k == "country" ? countryNameAr(f[k]?.text ?? "") : f[k]?.text ?? "" }
    private func state(_ o: JSONValue?) -> String {
        switch EnrichState(rawValue: o?["st"]?.string ?? "") {
        case .ok: "لقيناها"
        case .none?: "ما لها صفحة"
        case .other: "نفس الاسم، وما تأكدنا إنها هي"
        case .fail: "ما رد، ونعيد المحاولة"
        case .wall: "طلب تحقق، ونعيد بعدين"
        case nil: "للحين ما فحصناه"
        }
    }
    private func line(_ k: String, _ v: String, _ s: String, _ key: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(k).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted)
                Text(v).font(Theme.font(15))
                if !s.isEmpty { Text(s).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
            }
            Spacer()
            Button { Task { await en.undo(id, key, model) } } label: { Image(systemName: "xmark.circle").font(.system(size: 18)).foregroundStyle(Theme.muted).frame(width: 44, height: 44) }
                .buttonStyle(.borderless).accessibilityLabel("شيل \(k)")
        }
    }
}

/// في «اكتمال مكتبتك»: التشغيل والحالة.
struct EnrichSection: View {
    @Environment(AppModel.self) private var model
    private var en: Enricher { .shared }
    @State private var on = true
    @State private var t = Enricher.Totals()
    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { on }, set: { on = $0; en.setOn($0, model) })) { Text("تعبئة المعلومات من المواقع").font(Theme.font(TextSize.body, .semibold)) }
            row("راجعنا", "\(t.done) من \(model.performers.count)")
            row("كمّلنا", "\(t.filled) ممثلة، \(t.fields) معلومة")
            ForEach(t.sources, id: \.0) { s in row(s.0.name, s.1) }
            row("عناوين الأعمال ومددها من مواقعها الأصلية", OriginalPages.shared.status)
            if !en.status.isEmpty { Text(en.status).font(Theme.font(TextSize.note)).foregroundStyle(Theme.muted) }
        } footer: { Text("تشتغل لحالها والتطبيق مفتوح على الواي فاي، وتبدأ بمفضلاتك. تضيف الناقص بس، ومصدر كل معلومة مكتوب جنبها.").font(Theme.font(TextSize.note)) }
        .task(id: en.rev) { on = Enricher.on(model); t = en.totals(model) }
    }
    private func row(_ k: String, _ v: String) -> some View { HStack { Text(k); Spacer(); Text(v).foregroundStyle(Theme.muted) }.font(Theme.font(13.5)) }
}
