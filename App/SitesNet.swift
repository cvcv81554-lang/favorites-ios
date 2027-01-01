import Foundation
import FavCore

/// رابط فيديو مباشر من صفحة الموقع مع الترويسات اللي يبيها الـCDN.
struct SiteMedia: Hashable, Sendable {
    let url: URL
    let headers: [String: String]
    let quality: Int
    let hls: Bool
    /// التقطه المتصفح المخفي: كوكيز صفحته تروح مع الطلب (SiteEngine).
    var web = false
    /// القائمة الرئيسية لو [url] نسخة وحدة منها: نرجع لها لو الاتصال ما لحّق.
    var master: URL?
    /// لقطات الموقع على طول الفيديو، للسحب على الشريط.
    var story: [StoryFrame] = []
    var label: String { quality > 0 ? "\(quality)p" : (hls ? "تلقائي" : "") }
}

/// الموقع رفض (تحقق، حجب، جدار دولة): غير «ما وصلت له».
struct SiteBlockedError: Error { var why = "" }
struct SiteHTTPError: Error { let code: Int }

/// الوضع التجريبي: كل طلب لمكان حقيقي ينرفض قبل ما يطلع من الجهاز ([DemoWall]).
final class DemoWallProtocol: URLProtocol {
    static func `guard`(_ c: URLSessionConfiguration) { if DemoData.enabled { c.protocolClasses = [DemoWallProtocol.self] + (c.protocolClasses ?? []) } }
    override class func canInit(with request: URLRequest) -> Bool { !DemoWall.allows(request.url, demo: DemoData.enabled) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

/// الشبكة: جلسة خاصة بالمواقع (كوكيز بالذاكرة فقط، ما تلمس مفاتيحك ولا حساباتك)، البحث، وقراءة الرابط المباشر.
enum SitesNet {
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .always
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 25
        DemoWallProtocol.guard(c)
        c.httpAdditionalHeaders = ["User-Agent": desktopUA, "Accept-Language": "en-US,en;q=0.8"]
        // كوكيز العمر تنكتب مرة وحدة هنا قبل ما تبدأ الجلسة: كتابتها مع كل طلب من عدة خيوط كانت تطيّح التطبيق داخل CFNetwork (setCookie).
        for h in ageHosts { for k in ageCookies(for: h) { c.httpCookieStorage?.setCookie(k) } }
        return URLSession(configuration: c)
    }()

    /// المواقع اللي كوكيز عمرها في الجلسة. موقع انضاف بعدها ياخذها بالترويسة.
    private static let ageHosts: Set<String> = {
        var hosts = UserSite.readyHosts
        for d in SiteCatalog.all { hosts += d.domains; hosts.append(SiteCapture.host(d.base)) }
        return Set(hosts.map(SiteCatalog.baseDomain)).subtracting([""])
    }()

    /// كوكيز «عمري فوق 18» لدومين الموقع نفسه فقط.
    static func ageCookies(for host: String) -> [HTTPCookie] {
        let domain = "." + SiteCatalog.baseDomain(host)
        return ["age_verified", "accessAgeDisclaimerPH", "accessAgeDisclaimerUK", "accessPH", "over18", "agecheck"].compactMap {
            HTTPCookie(properties: [.domain: domain, .path: "/", .name: $0, .value: "1", .secure: "TRUE"])
        }
    }

    /// الرد كما رجع (أي رمز)؛ أخطاء الشبكة بس تنرمى.
    static func fetchRaw(_ urlString: String, referer: String? = nil, json: Bool = false, post: Data? = nil) async throws -> (code: Int, body: String, url: String) {
        guard let url = URL(string: urlString), let host = url.host else { throw URLError(.badURL) }
        guard DemoWall.allows(url, demo: DemoData.enabled) else { throw URLError(.notConnectedToInternet) }
        var req = URLRequest(url: url, timeoutInterval: 12)
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        if json { req.setValue("application/json", forHTTPHeaderField: "Accept") }
        if let post {
            req.httpMethod = "POST"; req.httpBody = post
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        }
        if !ageHosts.contains(SiteCatalog.baseDomain(host)) { req.setValue(ageCookies(for: host).map { "\($0.name)=1" }.joined(separator: "; "), forHTTPHeaderField: "Cookie") }
        let (data, resp) = try await session.data(for: req)
        guard data.count < 5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self), resp.url?.absoluteString ?? urlString)
    }

    /// رفض صريح (403…) أو فحص بوتات يرجع 200: الموقع ينترك، ما نتحايل عليه.
    static func checkCode(_ r: (code: Int, body: String, url: String)) throws {
        if [403, 429, 451, 503].contains(r.code) { throw SiteBlockedError(why: "\(r.code)") }
        if (200...299).contains(r.code), SiteParse.looksBlocked(r.body) { throw SiteBlockedError(why: "تحقق") }
    }

    static func get(_ urlString: String, referer: String? = nil, json: Bool = false) async throws -> String {
        try await getFinal(urlString, referer: referer, json: json).body
    }
    /// مثل get، ويرجّع كمان الرابط النهائي بعد التحويلات.
    static func getFinal(_ urlString: String, referer: String? = nil, json: Bool = false) async throws -> (body: String, url: String) {
        let r = try await fetchRaw(urlString, referer: referer, json: json)
        try checkCode(r)
        guard (200...299).contains(r.code) else { throw SiteHTTPError(code: r.code) }
        return (r.body, r.url)
    }

    static func classify(_ e: Error) -> SiteState {
        if e is SiteBlockedError { return .blocked }
        if let u = e as? URLError {
            switch u.code {
            case .timedOut: return .timeout
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .notConnectedToInternet, .networkConnectionLost,
                 .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .clientCertificateRejected:
                return .offline
            default: return .error
            }
        }
        return .error
    }
    /// سبب قصير على شريحة الموقع.
    static func why(_ e: Error) -> String {
        if let b = e as? SiteBlockedError { return b.why }
        if let h = e as? SiteHTTPError { return h.code > 0 ? "\(h.code)" : "رد غريب" }
        switch (e as? URLError)?.code {
        case .cannotFindHost, .dnsLookupFailed: return "DNS"
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate: return "شهادة"
        case .notConnectedToInternet: return "بدون نت"
        case .cannotConnectToHost, .networkConnectionLost: return "اتصال"
        default: return ""
        }
    }

    // MARK: البحث

    /// صيغة البحث اللي نجحت لكل موقع، ومتى آخر مرة جربنا كل صيغه (بالذاكرة).
    private final class Forms: @unchecked Sendable {
        private let lock = NSLock()
        private var working: [String: String] = [:], explored: [String: Date] = [:]
        func get(_ id: String) -> String? { lock.withLock { working[id] } }
        func set(_ id: String, _ f: String) { lock.withLock { working[id] = f } }
        func mayExplore(_ id: String) -> Bool {
            lock.withLock {
                if let d = explored[id], Date().timeIntervalSince(d) < 1800 { return false }
                explored[id] = Date(); return true
            }
        }
    }
    private static let forms = Forms()

    static func search(_ def: SiteDef, _ text: String, page: Int = 1) async throws -> [SiteHit] {
        if DemoData.enabled { await DemoData.wave(def.id); return page > 1 ? [] : SiteDemo.hits(text, site: def.id) }
        if def.kind == .html { return try await searchHTML(def, text, page) }
        guard let url = def.searchURL(text, page: page) else { return [] }
        let body = try await get(url.absoluteString, json: true)
        if (try? JSONValue.parse(body))?["videos"] == nil {
            if SiteParse.isApiEmpty(body) { return [] }
            throw SiteHTTPError(code: 0)
        }
        return SiteParse.parse(def, body)
    }

    /// صيغ رابط البحث بالدور: اللي بعدها لو ردت بخطأ أو صفحة بلا نتايج. الحجب وانقطاع الشبكة يوقف على طول.
    private static func searchHTML(_ def: SiteDef, _ text: String, _ page: Int) async throws -> [SiteHit] {
        var firstError: Error?, wall: String?, read = 0, walls = 0, none = 0, asks = 0
        for (i, form) in def.searchForms(page: page, working: forms.get(def.id)).enumerated() {
            try Task.checkCancellation()
            let asked = SiteDef.fill(form, text, page)
            let r = try await fetchRaw(asked)
            try checkCode(r)
            if r.code == 404, def.notFoundEmpty, SiteParse.isOwnPage(def, r.body) { return [] }
            asks += 1
            if r.code == 404, r.body.count > 20_000, SiteParse.isOwnPage(def, r.body) { none += 1 }   // صفحة «ما لقينا» حقته
            guard (200...299).contains(r.code) else { if firstError == nil { firstError = SiteHTTPError(code: r.code) }; continue }
            SiteCatalog.noteMirror(def, r.url)
            let hits = SiteParse.parse(def, r.body, at: r.url)
            read += 1
            if !hits.isEmpty { forms.set(def.id, form); return hits }
            if let w = SiteParse.wall(asked: asked, final: r.url, body: r.body) { walls += 1; wall = w }
            // «ما فيه نتايج» وصفحة ما نعرف نقراها شكلهم واحد: نجرب باقي الصيغ مرة كل نص ساعة
            if i == 0 && !forms.mayExplore(def.id) { break }
        }
        if read == 0, none > 0, none == asks { return [] }
        if read == 0, let firstError { throw firstError }
        if let wall, walls == read { throw SiteBlockedError(why: wall == "redirect" ? "تحويل" : wall == "region" ? "منطقة" : "تحقق العمر") }
        return []
    }

    /// صفحتها في الموقع. مو موجودة = ما فيه شي، والحجب وانقطاع الشبكة ينرمى.
    static func performerPage(_ def: SiteDef, _ name: String) async throws -> [SiteHit] {
        if DemoData.enabled { await DemoData.wave(def.id); return SiteDemo.hits(name, site: def.id) }
        guard let u = def.performerURL(name) else { return [] }
        let r = try await fetchRaw(u.absoluteString)
        try checkCode(r)
        guard (200...299).contains(r.code) else { return [] }
        let hits = SiteParse.parse(def, r.body, at: r.url)
        guard SiteParse.isHerPage(finalURL: r.url, body: r.body, name: name) else { return hits }
        return hits.map { var h = $0; h.credited = true; return h }
    }

    /// خطوة من بحث ممثلة ([SiteDef.steps]).
    static func performerStep(_ def: SiteDef, _ name: String, _ step: Int) async throws -> [SiteHit] {
        if step == 0 { return try await performerPage(def, name) }
        return try await search(def, name, page: step)
    }

    /// موقع واحد لعمل: صيغ البحث بالترتيب لين يطلع تطابق قوي.
    static func searchSite(_ def: SiteDef, _ q: SiteQuery) async throws -> [SiteHit] {
        var out: [SiteHit] = []
        var firstError: Error?
        for (i, v) in q.variants().enumerated() {
            do { out += try await search(def, v) } catch {
                if error is CancellationError { throw error }
                if firstError == nil { firstError = error }
                let st = classify(error)
                if st == .blocked || st == .offline { break }
            }
            if (out.map { SiteMatch.score(q, $0) }.max() ?? 0) >= 0.62 || i >= (q.credits.isEmpty ? 2 : 4) { break }
        }
        if out.isEmpty, let firstError { throw firstError }
        return out
    }

    /// كل طلبات المواقع في التطبيق تمر من هنا: خمسة بنفس الوقت بالكثير.
    static let slots = AsyncGate(5)

    /// طلب واحد بمهلة: الفشل يصير حالة وتنكتب صحة الموقع. [skipFailed]: موقع فشل قبل شوي ما ينسأل (state = nil).
    static func guarded(_ def: SiteDef, seconds: Double, skipFailed: Bool = false, _ f: @escaping @Sendable () async throws -> [SiteHit]) async -> (hits: [SiteHit], state: SiteState?) {
        guard await slots.enter() else { return ([], nil) }
        defer { slots.leave() }
        if skipFailed, await SitesPrefs.shared.recentlyFailed(def.id) { return ([], nil) }
        var hits: [SiteHit] = [], state: SiteState?, reason = ""
        do {
            // الواجهات الرسمية بطيئة مع الـVPN
            guard let r = try await withTimeout(def.official ? max(22, seconds) : seconds, f) else { throw URLError(.timedOut) }
            var seen = Set<String>()
            hits = SiteGate.clean(r.filter { !SiteMatch.isExcluded($0.title) && seen.insert($0.page).inserted })
        } catch {
            if Task.isCancelled || error is CancellationError { return ([], nil) }
            state = classify(error); reason = why(error)
        }
        if Task.isCancelled { return ([], nil) }
        let r = SiteResult(state ?? (hits.isEmpty ? .empty : .ok), count: hits.count, why: reason)
        await SitesPrefs.shared.note(def.id, r)
        return (hits, r.state)
    }

    /// كل المواقع المفعّلة لعمل واحد، مرتبة ومجموعة (نفس الفيديو بطاقة وحدة)، والحالة والنتايج توصل أول بأول.
    static func searchAll(_ asked: SiteQuery, sites: [SiteDef], onSite: @escaping @MainActor @Sendable (String, SiteResult) -> Void = { _, _ in },
                          onPartial: (@MainActor @Sendable ([SiteHit]) -> Void)? = nil) async -> [SiteHit] {
        guard !asked.variants().isEmpty else { return [] }
        let q = await SiteNames.fill(asked)
        let (order, stats, full) = await MainActor.run { (SitesPrefs.shared.order, SitesPrefs.shared.stats, SitesPrefs.shared.fullOnly) }
        func finish(_ l: [SiteHit]) -> [SiteHit] {
            var seen = Set<String>()
            return SiteChoice.group(SiteMatch.rank(l.filter { seen.insert($0.page).inserted }), fullOnly: full, order: order, stats: stats)
        }
        return await withTaskGroup(of: (SiteDef, [SiteHit], SiteState?).self) { g in
            for def in sites { g.addTask { let r = await guarded(def, seconds: 18) { try await searchSite(def, q) }; return (def, r.hits, r.state) } }
            var all: [SiteHit] = []
            for await (def, hits, state) in g {
                let r = await MainActor.run { SitesPrefs.shared.health[def.id] } ?? SiteResult(state ?? .empty, count: hits.count)
                await onSite(def.id, r)
                all += hits.prefix(60).map { var h = $0; h.score = SiteMatch.score(q, h); return h }
                if let onPartial, !hits.isEmpty { await onPartial(finish(all)) }
            }
            return finish(all)
        }
    }

    /// يقرا صفحة فيديو وحدة: أعلى دقة، المدة، الطاقم. nil = ما قدرنا الحين.
    static func readFact(_ h: SiteHit) async -> SiteFact? { await openPage(h).fact }

    /// وش عطى فتح صفحة فيديو. [fact] nil = ما قدرنا الحين (شبكة أو حجب)، [gone] = الموقع يقول إنه انحذف.
    struct Page: Sendable {
        var fact: SiteFact?
        var gone = false
        var html = "", url = ""
    }

    /// الصفحة نفسها معها: لمشابهاتها ([SimilarFinder]) وعشان نعرف هل هي باقية ([SiteRescue]).
    static func openPage(_ h: SiteHit) async -> Page {
        guard await slots.enter() else { return Page() }
        defer { slots.leave() }
        let page = SiteExtract.watchURL(h.page)
        guard let r = try? await withTimeout(12, { try await fetchRaw(page, referer: h.site.map { $0.base + "/" }) }), (try? checkCode(r)) != nil else { return Page() }
        if r.code == 404 || r.code == 410 { let f = SiteFact(d: -1, at: nowMs()); SiteFacts.shared.put(h.page, f); return Page(fact: f, gone: true) }
        guard (200...299).contains(r.code) else { return Page() }
        let cands = (try? await candidates(h.site, watch: r.url, html: r.body))?.cands ?? []
        if cands.isEmpty, RescueRules.removed(asked: page, final: r.url, html: r.body) { return Page(gone: true, url: r.url) }
        let site = h.siteId
        let f = SiteFact(h: cands.map(\.quality).max() ?? 0, d: HitRules.pageSeconds(r.body), cast: HitRules.cast(r.body), at: nowMs(),
                         tags: SiteTags.of("", tags: SiteTags.read(r.body)), channel: SiteChannels.read(r.body, page: r.url) { SiteCatalog.byHost($0)?.id == site })
        SiteFacts.shared.put(h.page, f)
        return Page(fact: f, html: r.body, url: r.url)
    }

    struct Channel: Sendable { var hits: [SiteHit] = []; var title = "" }
    /// أجدد فيديوهات قناة واسمها. nil = الموقع ما رد الحين.
    static func channel(_ def: SiteDef, _ url: String) async -> Channel? {
        if DemoData.enabled { let t = SiteChannels.slug(url); return Channel(hits: SiteDemo.hits(t, site: def.id), title: t) }
        guard await slots.enter() else { return nil }
        defer { slots.leave() }
        if await SitesPrefs.shared.recentlyFailed(def.id) { return nil }
        var answered = false
        for u in SiteChannels.lists(url) {
            guard let r = try? await withTimeout(15, { try await fetchRaw(u) }), (try? checkCode(r)) != nil else { return answered ? Channel() : nil }
            answered = true
            guard (200...299).contains(r.code) else { continue }
            let hits = SiteGate.clean(SiteParse.page(def, r.body, at: r.url).filter { !SiteMatch.isExcluded($0.title) })
            if hits.count >= 3 { return Channel(hits: hits, title: SiteParse.heading(r.body)) }
        }
        return Channel()
    }

    // MARK: الرابط المباشر

    static func headers(referer: String) -> [String: String] {
        let origin = URL(string: referer).map { "\($0.scheme ?? "https")://\($0.host ?? "")" } ?? ""
        return ["User-Agent": desktopUA, "Referer": referer, "Origin": origin]
    }

    /// كوكيز الجلسة للرابط (يحتاجها بعض الـCDN) — تروح للمشغّل مع الطلب.
    static func cookies(for url: URL) -> [HTTPCookie] { session.configuration.httpCookieStorage?.cookies(for: url) ?? [] }

    /// يقرأ صفحة الفيديو ويرجع أفضل رابط (≤ 1080p) مع لقطاته، أو ليش ما فيه ([fail] = الصفحة جدار أو محجوبة).
    static func resolve(_ page: String) async -> (media: SiteMedia?, fail: SiteCaptureFail?) {
        guard let host = URL(string: page)?.host, let def = SiteCatalog.byHost(host) else { return (nil, nil) }
        var fail: SiteCaptureFail?
        var pages = [SiteExtract.watchURL(page)]
        if pages[0] != page { pages.append(page) }
        for watch in pages {
            do {
                let r = try await fetchRaw(watch, referer: def.base + "/")
                if SiteCatalog.byHost(SiteCapture.host(r.url)) == nil, SiteCapture.looksLikeBlockHost(SiteCapture.host(r.url)) { return (nil, .blocked) }
                try checkCode(r)
                guard (200...299).contains(r.code) else { continue }
                let (cands, referer) = try await candidates(def, watch: r.url, html: r.body)
                guard let best = SiteExtract.pick(cands), let url = URL(string: SiteExtract.absolute(best.url, page: r.url)) else {
                    if fail == nil { fail = SiteCapture.classifyPage(title: SiteExtract.pageTitle(r.body), text: r.body.utf8.count < 400_000 ? SiteExtract.pageText(r.body) : "") }
                    continue
                }
                async let frames = story(r.body, page: r.url)
                var m = await sharpest(SiteMedia(url: url, headers: headers(referer: referer), quality: best.quality, hls: best.hls))
                m.story = await frames
                return (m, nil)
            } catch {
                DiagLog.shared.info("sites: extract failed \(def.id) \(classify(error).rawValue)")
                if classify(error) != .error { return (nil, nil) }
            }
        }
        return (nil, fail)
    }

    /// قائمة HLS رئيسية → أوضح نسخة فيها مباشرة: البداية تكون على أعلى جودة بدل ما تبدأ مضببة.
    static func sharpest(_ m: SiteMedia, cookies: [HTTPCookie] = []) async -> SiteMedia {
        guard m.hls, m.quality == 0 else { return m }
        var req = URLRequest(url: m.url, timeoutInterval: 6)
        for (k, v) in m.headers { req.setValue(v, forHTTPHeaderField: k) }
        if !cookies.isEmpty { req.setValue(HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], forHTTPHeaderField: "Cookie") }
        guard let (d, r) = try? await session.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 200_000,
              let v = SiteExtract.bestVariant(String(decoding: d, as: UTF8.self), base: r.url?.absoluteString ?? m.url.absoluteString), let u = URL(string: v.url) else { return m }
        var out = SiteMedia(url: u, headers: m.headers, quality: v.quality, hls: true, web: m.web)
        out.master = m.url; out.story = m.story
        return out
    }

    static func story(_ html: String, page: String) async -> [StoryFrame] {
        let l = SiteStory.inPage(html, page: page)
        guard l.isEmpty, let u = SiteStory.vttURL(html, page: page) else { return l }
        guard let r = try? await withTimeout(4, { try await fetchRaw(u, referer: page) }), r.code == 200 else { return [] }
        return SiteStory.vtt(r.body, base: u)
    }

    /// محلّل الموقع نفسه على HTML الصفحة (اللي قريناه، أو الصفحة الحيّة من المتصفح المخفي)، وبعده العام.
    static func candidates(_ def: SiteDef?, watch: String, html: String) async throws -> (cands: [SiteMediaCand], referer: String) {
        var cands: [SiteMediaCand] = []
        var referer = watch
        guard let def else { return (SiteExtract.generic(html), referer) }
        do {
            switch def.media {
            case .eporner:
                if let p = SiteExtract.epornerParams(html), let u = SiteExtract.epornerXhrURL(vid: p.vid, hash: p.hash) {
                    cands = SiteExtract.parseEpornerXhr(try await get(u.absoluteString, referer: watch, json: true))
                }
            case .phNetwork:
                var defs = SiteExtract.mediaDefinitions(html)
                if defs == nil, watch.contains("youporn.com"), let id = rx1Public(#"/watch/(\d+)"#, watch) {
                    defs = (try? JSONValue.parse(try await get("https://www.youporn.com/api/video/media_definitions/\(id)/", referer: watch, json: true)))?.array
                }
                let (direct, remote) = SiteExtract.phEntries(defs ?? [])
                cands = direct
                for r in remote.prefix(2) {
                    if let body = try? await get(SiteExtract.absolute(r, page: watch), referer: watch, json: true),
                       let list = (try? JSONValue.parse(body))?.array { cands += SiteExtract.phEntries(list).direct }
                }
            case .xvideos: cands = SiteExtract.xvideos(html)
            case .spankbang: cands = SiteExtract.spankbang(html)
            case .xhamster: cands = SiteExtract.xhamster(html)
            case .kvs: cands = SiteExtract.kvs(html)
            case .fourtube:
                if let p = SiteExtract.fourtubeParams(html) {
                    let r = try await fetchRaw("https://token.4tube.com/\(p.id)/desktop/\(p.qualities.joined(separator: "+"))", referer: watch, post: Data("{}".utf8))
                    if r.code == 200 { cands = SiteExtract.fourtube(r.body, p.qualities) }
                }
            case .iframe:
                if let src = SiteExtract.playerIframe(html, page: watch) {
                    referer = src
                    cands = SiteExtract.generic(try await get(src, referer: watch))
                }
            case .generic: break
            }
        }
        if cands.isEmpty { cands = SiteExtract.generic(html) }
        if cands.isEmpty { cands = SiteExtract.encodings(html) }
        if cands.isEmpty, let u = SiteExtract.configURL(watch, html: html) { cands = SiteExtract.configFiles(try await get(u, referer: watch, json: true)) }
        if cands.isEmpty, def.media == .generic, let src = SiteExtract.playerIframe(html, page: watch, own: true) {
            let inner = try await get(src, referer: watch)
            cands = SiteCatalog.byHost(SiteCapture.host(src))?.media == .phNetwork ? SiteExtract.phEntries(SiteExtract.mediaDefinitions(inner) ?? []).direct : SiteExtract.generic(inner)
            if !cands.isEmpty { referer = src }
        }
        return (cands, referer)
    }

    static func rx1Public(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}

/// مهلة: nil لو ما خلص في وقته.
func withTimeout<T: Sendable>(_ seconds: Double, _ f: @escaping @Sendable () async throws -> T) async throws -> T? {
    try await withThrowingTaskGroup(of: T?.self) { g in
        g.addTask { try await f() }
        g.addTask { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)); return nil }
        defer { g.cancelAll() }
        return try await g.next() ?? nil
    }
}

/// بوابة: عدد محدود يشتغل بنفس الوقت، والباقي ينتظر بالدور. اللي ينلغي وهو ينتظر يطلع بدون ما ياخذ دور.
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var free: Int
    private var waiting: [(id: Int, go: CheckedContinuation<Bool, Never>)] = []
    private var next = 0
    init(_ n: Int) { free = n }

    /// false = انلغى وهو ينتظر (لا تنادي leave).
    func enter() async -> Bool {
        let id = lock.withLock { next += 1; return next }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { k in
                let now = lock.withLock { () -> Bool? in
                    if Task.isCancelled { return false }
                    if free > 0 { free -= 1; return true }
                    waiting.append((id, k)); return nil
                }
                if let now { k.resume(returning: now) }
            }
        } onCancel: {
            let k = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
                guard let i = waiting.firstIndex(where: { $0.id == id }) else { return nil }
                return waiting.remove(at: i).go
            }
            k?.resume(returning: false)
        }
    }
    func leave() {
        let k = lock.withLock { () -> CheckedContinuation<Bool, Never>? in
            if waiting.isEmpty { free += 1; return nil }
            return waiting.removeFirst().go
        }
        k?.resume(returning: true)
    }
}

/// اللي انعرض من النتايج (بالذاكرة بس): البدائل لمن تفشل نتيجة، صورتها، ممثلاتها، و«التالي».
/// بوابة +18 لكل نتايج المواقع: فيديو فيه ممثلة من مكتبته عمرها مو مؤكد ما يوصل لأي شاشة ولا قائمة تشغيل.
enum SiteGate {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var matcher: PerformerMatcher?
    static func set(_ unverified: [Performer]) { let m = unverified.isEmpty ? nil : PerformerMatcher(unverified); lock.withLock { matcher = m } }
    static func clean(_ l: [SiteHit]) -> [SiteHit] {
        guard let m = lock.withLock({ matcher }) else { return l }
        return l.filter { m.matchSite($0.title, $0.names + $0.weak).isEmpty }
    }
    /// فيديو موقع محفوظ عندنا بعنوانه بس (لحظة، مرة مشاهدة، تذكير).
    static func allows(_ title: String) -> Bool { !clean([SiteHit(siteId: "", title: title, page: "")]).isEmpty }
}

@MainActor enum SitePlayQueue {
    private static var lists: [[SiteHit]] = []
    private static var seen: [String: SiteHit] = [:]
    private static var people: [String: [String]] = [:]
    private static var line: [SiteHit] = []

    static func note(_ hits: [SiteHit]) {
        if seen.count > 1500 { seen = [:] }
        for h in hits where !h.page.isEmpty { seen[h.page] = h }
    }
    /// من شاشة نتايج عمل (صف الممثلة فيديوهات مختلفة، ما ينعرض).
    static func offer(_ q: SiteQuery, _ hits: [SiteHit]) {
        note(hits)
        guard !q.title.trimmingCharacters(in: .whitespaces).isEmpty, hits.count >= 2 else { return }
        lists.removeAll { $0.first?.page == hits.first?.page }
        lists.insert(Array(hits.prefix(60)), at: 0)
        if lists.count > 6 { lists.removeLast(lists.count - 6) }
    }
    static func hit(_ page: String) -> SiteHit? { seen[page] ?? lists.lazy.compactMap { $0.first { $0.page == page } }.first }
    static func who(_ page: String) -> [String] { people[page] ?? [] }
    static func setWho(_ page: String, _ ids: [String]) { if people.count > 600 { people = [:] }; people[page] = ids }

    /// كل نسخ نفس الفيديو في المواقع المفعّلة.
    static func options(_ page: String) -> [SiteHit] { hit(page)?.copies.filter { SitesPrefs.shared.isOn($0.siteId) } ?? [] }
    /// اختار نسخة بعينها: الباقي يصير احتياطها.
    static func select(_ h: SiteHit, _ choice: SiteHit) {
        var c = choice
        c.others = h.copies.filter { $0.page != choice.page }.map { var x = $0; x.others = []; return x }
        seen[c.page] = c
        setWho(c.page, who(h.page))
    }

    static func alternatives(_ page: String, max: Int = SiteCapture.maxTries - 1) -> [SiteHit] {
        let group = options(page).filter { $0.page != page }
        if !group.isEmpty { return Array(group.prefix(max)) }
        for l in lists { if let h = l.first(where: { $0.page == page }) { return SiteCapture.alternatives(h, in: l.filter { SitesPrefs.shared.isOn($0.siteId) }, max: max) } }
        return []
    }

    /// القائمة اللي بدا منها الفيديو (نتايج ممثلة وحدة): «التالي» منها.
    static func setLine(_ l: [SiteHit]) { line = Array(l.prefix(400)) }
    static func next(_ page: String) -> SiteHit? {
        guard let i = line.firstIndex(where: { h in h.copies.contains { $0.page == page } }) else { return nil }
        let m = SiteStore.shared.marks
        let n = line[(i + 1)...].first { SitesPrefs.shared.isOn($0.siteId) && !m.seen.contains($0.page) && !m.hidden.contains($0.page) }
        if let n { note([n]) }
        return n
    }
}
