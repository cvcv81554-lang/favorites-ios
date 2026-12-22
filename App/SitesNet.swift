import Foundation
import Observation
import FavCore

/// تفضيلات «من المواقع»: المواقع المفعّلة، المشغّل المفضّل، آخر اختيار، مكان الوقوف لكل فيديو، وحالة كل موقع (بالذاكرة).
@MainActor @Observable final class SitesPrefs {
    static let shared = SitesPrefs()
    private let d = UserDefaults.standard

    private(set) var off: Set<String>
    /// true = جرّب مشغّل الآيفون أول (رابط مباشر من الصفحة)، false = صفحة الموقع دائمًا.
    var preferNative: Bool { didSet { d.set(preferNative, forKey: "sites_native") } }
    /// «rd» أو «sites» — الاختيار الأخير في سؤال التشغيل.
    var lastChoice: String { didSet { d.set(lastChoice, forKey: "sites_choice") } }
    /// آخر رد لكل موقع: الصفوف ما تسأل موقع فشل قبل شوي.
    var health: [String: SiteResult] = [:]

    private init() {
        off = Set(d.stringArray(forKey: "sites_off") ?? [])
        preferNative = d.object(forKey: "sites_native") as? Bool ?? true
        lastChoice = d.string(forKey: "sites_choice") ?? "rd"
    }

    var enabled: [SiteDef] { SiteCatalog.all.filter { !off.contains($0.id) } }
    func isOn(_ id: String) -> Bool { !off.contains(id) }
    func set(_ id: String, on: Bool) {
        if on { off.remove(id) } else { off.insert(id) }
        d.set(Array(off).sorted(), forKey: "sites_off")
    }
    func recentlyFailed(_ id: String) -> Bool {
        guard let r = health[id] else { return false }
        return r.failed && Date().timeIntervalSince(r.at) < 15 * 60
    }

    func position(_ page: String) -> Double { (d.dictionary(forKey: "sites_pos")?[page] as? Double) ?? 0 }
    func savePosition(_ page: String, _ t: Double, dur: Double) {
        guard dur > 60, t > 20 else { return }
        var all = d.dictionary(forKey: "sites_pos") ?? [:]
        all[page] = t > dur - 45 ? 0 : t
        if all.count > 300 { for k in all.keys.prefix(all.count - 300) { all.removeValue(forKey: k) } }
        d.set(all, forKey: "sites_pos")
    }
}

/// رابط فيديو مباشر من صفحة الموقع مع الترويسات اللي يبيها الـCDN.
struct SiteMedia: Hashable, Sendable {
    let url: URL
    let headers: [String: String]
    let quality: Int
    let hls: Bool
    /// التقطه المتصفح المخفي: كوكيز صفحته تروح مع الطلب (SiteAVPlayer.extraCookies).
    var web = false
    var label: String { quality > 0 ? "\(quality)p" : (hls ? "تلقائي" : "") }
}

struct SiteBlockedError: Error {}
struct SiteHTTPError: Error { let code: Int }

/// الشبكة: جلسة خاصة بالمواقع (كوكيز بالذاكرة فقط، ما تلمس مفاتيحك ولا حساباتك)، البحث، وقراءة الرابط المباشر.
enum SitesNet {
    static let desktopUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .always
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 25
        c.httpAdditionalHeaders = ["User-Agent": desktopUA, "Accept-Language": "en-US,en;q=0.8"]
        // كوكيز العمر تنكتب مرة وحدة هنا قبل ما تبدأ الجلسة: كتابتها مع كل طلب من عدة خيوط كانت تطيّح التطبيق داخل CFNetwork (setCookie).
        let hosts = Set(SiteCatalog.all.flatMap { $0.domains + [URL(string: $0.base)?.host ?? ""] }.map(SiteCatalog.baseDomain)).subtracting([""])
        for h in hosts { for k in ageCookies(for: h) { c.httpCookieStorage?.setCookie(k) } }
        return URLSession(configuration: c)
    }()

    /// كوكيز «عمري فوق 18» لدومين الموقع نفسه فقط.
    static func ageCookies(for host: String) -> [HTTPCookie] {
        let domain = "." + SiteCatalog.baseDomain(host)
        return ["age_verified", "accessAgeDisclaimerPH", "accessAgeDisclaimerUK", "accessPH", "over18", "agecheck"].compactMap {
            HTTPCookie(properties: [.domain: domain, .path: "/", .name: $0, .value: "1", .secure: "TRUE"])
        }
    }

    static func get(_ urlString: String, referer: String? = nil, json: Bool = false) async throws -> String {
        try await getFinal(urlString, referer: referer, json: json).body
    }

    /// مثل get، ويرجّع كمان الرابط النهائي بعد التحويلات.
    static func getFinal(_ urlString: String, referer: String? = nil, json: Bool = false) async throws -> (body: String, url: URL?) {
        guard let url = URL(string: urlString), url.host != nil else { throw URLError(.badURL) }
        var req = URLRequest(url: url, timeoutInterval: 12)
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
        if json { req.setValue("application/json", forHTTPHeaderField: "Accept") }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if [403, 429, 451, 503].contains(code) { throw SiteBlockedError() }
        guard (200...299).contains(code) else { throw SiteHTTPError(code: code) }
        guard data.count < 5_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
        let body = String(decoding: data, as: UTF8.self)
        if SiteParse.looksBlocked(body) { throw SiteBlockedError() }
        return (body, resp.url)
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

    static func search(_ def: SiteDef, _ text: String, page: Int = 1) async throws -> [SiteHit] {
        guard let url = def.searchURL(text, page: page) else { return [] }
        let body = try await get(url.absoluteString, json: def.official)
        if def.official, (try? JSONValue.parse(body))?["videos"] == nil {
            if SiteParse.isApiEmpty(body) { return [] }
            throw SiteHTTPError(code: 0)
        }
        return SiteParse.parse(def, body)
    }

    /// موقع واحد: صفحة الممثلة أول (لو البحث باسمها)، ثم صيغ البحث بالترتيب لين يطلع تطابق قوي.
    static func searchSite(_ def: SiteDef, _ q: SiteQuery, deep: Bool) async throws -> [SiteHit] {
        var out: [SiteHit] = []
        var firstError: Error?
        if q.performerOnly, let name = q.performers.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }), let u = def.performerURL(name) {
            do {
                let res = try await getFinal(u.absoluteString)
                let hits = SiteParse.html(def, res.body)
                // ننسبها لها بس لو الموقع ما حوّلنا لصفحة ثانية واسمها مو كلمة وحدة
                let slug = SiteMatch.words(name).joined(separator: "-")
                let sure = (res.url?.absoluteString.lowercased().contains(slug) ?? false) && SiteMatch.words(name).count >= 2
                out += sure ? hits.map { h in var h = h; if !h.names.contains(name) { h.names.append(name) }; return h } : hits
            } catch { firstError = error }
            if out.count >= 8 && !deep { return out }
        }
        for (i, v) in q.variants().enumerated() {
            do {
                let hits = try await search(def, v)
                out += hits
                // «كل الأعمال»: صفحات نتايج زيادة ما دام الموقع يرجّع صفحات كاملة
                if deep && q.performerOnly && hits.count >= 20 {
                    for pg in 2...4 {
                        let more = (try? await search(def, v, page: pg)) ?? []
                        let fresh = more.filter { m in !out.contains { $0.page == m.page } }
                        out += fresh
                        if more.count < 20 || fresh.isEmpty { break }
                    }
                }
            } catch {
                if firstError == nil { firstError = error }
                let st = classify(error)
                if st == .blocked || st == .offline { break }
            }
            let best = out.map { SiteMatch.score(q, $0) }.max() ?? 0
            if (!deep && (best >= 0.62 || (q.performerOnly && out.count >= 10))) || i >= 2 { break }
        }
        if out.isEmpty, let firstError { throw firstError }
        return out
    }

    /// كل المواقع المفعّلة (4 بنفس الوقت)، والحالة توصل أول بأول.
    static func searchAll(_ q: SiteQuery, sites: [SiteDef], deep: Bool = false,
                          onSite: @escaping @MainActor @Sendable (String, SiteResult) -> Void = { _, _ in }) async -> [SiteHit] {
        guard !q.variants().isEmpty else { return [] }
        let groups = await boundedMap(sites, limit: 4) { def -> [SiteHit] in
            var state: SiteState? = nil
            var hits: [SiteHit] = []
            do { hits = try await searchSite(def, q, deep: deep) } catch { state = classify(error) }
            var seen = Set<String>()
            hits = hits.filter { !SiteMatch.isExcluded($0.title) && seen.insert($0.page).inserted }
            let r = SiteResult(state ?? (hits.isEmpty ? .empty : .ok), count: hits.count)
            await MainActor.run { SitesPrefs.shared.health[def.id] = r; onSite(def.id, r) }
            return Array(hits.prefix(deep ? 200 : 60))
        }
        var seen = Set<String>()
        let scored = groups.flatMap { $0 }.map { h -> SiteHit in var h = h; h.score = SiteMatch.score(q, h); return h }
            .filter { seen.insert($0.page).inserted }
        return SiteMatch.rank(scored)
    }

    // MARK: الرابط المباشر

    static func headers(referer: String) -> [String: String] {
        let origin = URL(string: referer).map { "\($0.scheme ?? "https")://\($0.host ?? "")" } ?? ""
        return ["User-Agent": desktopUA, "Referer": referer, "Origin": origin]
    }

    /// كوكيز الجلسة للرابط (يحتاجها بعض الـCDN) — تروح للمشغّل مع الطلب.
    static func cookies(for url: URL) -> [HTTPCookie] { session.configuration.httpCookieStorage?.cookies(for: url) ?? [] }

    /// يقرأ صفحة الفيديو ويرجع أفضل رابط (≤ 1080p)، أو nil ⇒ صفحة الموقع.
    static func resolve(_ page: String) async -> SiteMedia? {
        guard let host = URL(string: page)?.host, let def = SiteCatalog.byHost(host) else { return nil }
        let watch = SiteExtract.watchURL(page)
        do {
            let html = try await get(watch, referer: def.base + "/")
            let (cands, referer) = try await candidates(def, watch: watch, html: html)
            guard let best = SiteExtract.pick(cands), let url = URL(string: SiteExtract.absolute(best.url, page: watch)) else { return nil }
            return SiteMedia(url: url, headers: headers(referer: referer), quality: best.quality, hls: best.hls)
        } catch {
            DiagLog.shared.info("sites: extract failed \(def.id) \(classify(error).rawValue)")
            return nil
        }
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
            case .iframe:
                if let src = SiteExtract.playerIframe(html, page: watch) {
                    referer = src
                    cands = SiteExtract.generic(try await get(src, referer: watch))
                }
            case .generic: break
            }
        }
        if cands.isEmpty { cands = SiteExtract.generic(html) }
        return (cands, referer)
    }

    static func rx1Public(_ pattern: String, _ s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }
}

/// صفوف «فلانة من المواقع»: كاش نص ساعة (الصفحة تفتح صفوف كثيرة)، وموقعين بحد أقصى بنفس الوقت.
actor SitesRowCache {
    static let shared = SitesRowCache()
    private var cache: [String: (Date, [SiteHit])] = [:]
    private var running = 0

    /// [limit] 20 لصفوف الممثلات؛ تبويب «من المواقع» يطلب أكثر، والمواقع متداخلة عشان ما يغطّي موقع واحد الكل.
    /// يدوّر بكل أسمائها مرة وحدة (كل موقع يكتبها باسم)، ويدمج النتائج.
    func hits(for name: String, aliases: String = "", sites: [SiteDef], limit: Int = 20, deep: Bool = false) async -> [SiteHit] {
        let names = siteSearchNames(name: name, aliases: aliases)
        let key = "\(limit)|\(deep)|" + names.joined(separator: "|").lowercased()
        guard !key.isEmpty else { return [] }
        if let c = cache[key], Date().timeIntervalSince(c.0) < 30 * 60 { return c.1 }
        while running >= 2 { try? await Task.sleep(nanoseconds: 300_000_000); if Task.isCancelled { return [] } }
        running += 1
        // الأسماء وحدة ورا الثانية (مو كلها مرة وحدة) عشان ما ينضغط الجهاز
        var found: [SiteHit] = []
        for n in names {
            if Task.isCancelled { break }
            found += await SitesNet.searchAll(SiteQuery(title: "", performers: [n]), sites: sites, deep: deep)
        }
        running -= 1
        let nameWords = names.map { SiteMatch.words($0) }.filter { !$0.isEmpty }
        var pages = Set<String>()
        let hits = found.filter { pages.insert($0.page).inserted }.filter { h in
            let w = Set(SiteMatch.words(h.title + " " + h.names.joined(separator: " ")))
            return nameWords.contains { ws in ws.allSatisfy { w.contains($0) } }
        }.sorted { ($0.durSec >= 300 ? 1 : 0) > ($1.durSec >= 300 ? 1 : 0) }
        var bySite: [String: [SiteHit]] = [:]; var order: [String] = []
        for h in hits { if bySite[h.siteId] == nil { order.append(h.siteId) }; bySite[h.siteId, default: []].append(h) }
        var mixed: [SiteHit] = []
        var i = 0
        while mixed.count < min(limit, hits.count) { for s in order where i < (bySite[s]?.count ?? 0) { mixed.append(bySite[s]![i]) }; i += 1; if i > hits.count { break } }
        let picked = Array(mixed.prefix(limit))
        cache[key] = (Date(), picked)
        if cache.count > 40, let oldest = cache.min(by: { $0.value.0 < $1.value.0 })?.key { cache.removeValue(forKey: oldest) }
        return picked
    }
}

/// قوائم النتائج اللي انعرضت (بالذاكرة فقط)، عشان لين فشلت نتيجة ننتقل لنفس العمل في موقع ثاني.
@MainActor enum SitePlayQueue {
    private static var lists: [[SiteHit]] = []

    /// من شاشة نتايج عمل (صف الممثلة فيديوهات مختلفة، ما ينعرض).
    static func offer(_ q: SiteQuery, _ hits: [SiteHit]) {
        guard !q.title.trimmingCharacters(in: .whitespaces).isEmpty, hits.count >= 2 else { return }
        lists.removeAll { $0.first?.page == hits.first?.page }
        lists.insert(Array(hits.prefix(60)), at: 0)
        if lists.count > 6 { lists.removeLast(lists.count - 6) }
    }

    static func alternatives(_ page: String) -> [SiteHit] {
        for l in lists { if let h = l.first(where: { $0.page == page }) { return SiteCapture.alternatives(h, in: l) } }
        return []
    }
}
