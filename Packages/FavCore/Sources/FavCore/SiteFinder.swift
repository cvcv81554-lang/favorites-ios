import Foundation

// «أضف أي موقع»: يعرف كيف ينبحث في موقع فيديو من صفحاته نفسها. بلا شبكة (SiteFinderTests)؛ الطلبات في App/SitesUser.swift.
// ما فيه شي خاص بموقع: رابط البحث من نموذج الموقع أو OpenSearch أو JSON-LD أو الأشكال المشتركة، وروابط الفيديو من شكل بطاقات النتايج.
// نفس التلفزيون tv/.../sites/SiteFinder.kt.
public enum SiteFinder {
    private static let shared: Set<String> = ["co", "com", "net", "org", "gov", "edu", "ac"]

    /// ‎"https://www.Example.com/x?y" → "example.com"‎؛ nil لو مو عنوان موقع عام.
    public static func host(_ input: String) -> String? {
        var h = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = h.range(of: "://") { h = String(h[r.upperBound...]) }
        h = h.components(separatedBy: CharacterSet(charactersIn: "/?#"))[0]
        h = (h.components(separatedBy: "@").last ?? h).components(separatedBy: ":")[0]
        if h.hasPrefix("www.") { h.removeFirst(4) }
        while h.hasSuffix(".") { h.removeLast() }
        guard rxHas(#"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}$"#, h), h.count <= 100,
              ![".local", ".lan", ".internal"].contains(where: h.hasSuffix) else { return nil }
        let p = h.components(separatedBy: ".")
        // «example.co.uk»: التطبيق يميز المواقع بآخر جزئين، وهذا يصير «co.uk»
        if p.count >= 3, shared.contains(p[p.count - 2]), p[p.count - 1].count == 2 { return nil }
        return h
    }

    /// كل العناوين في نص ملصوق، ٢٠ بالكثير.
    public static func hosts(_ text: String) -> [String] {
        var out: [String] = []
        for w in text.components(separatedBy: CharacterSet(charactersIn: " ,;،\n\t\r")) { if let h = host(w), !out.contains(h) { out.append(h) } }
        return Array(out.prefix(20))
    }

    private static let refusedWords = ["preteen", "underage", "jailbait", "lolita", "shota", "deepfake", "leaked", "leaks", "hiddencam", "hidden cam", "voyeur", "torrent", "incest"]

    /// قواعد البيت، على العنوان واسم الصفحة: لا ياباني، ولا شي غير قانوني أو بدون رضا، ولا تورنت.
    public static func refused(_ host: String, _ title: String) -> Bool {
        let h = host.lowercased(), t = title.lowercased()
        if SiteMatch.isExcluded(title) || rxHas(#"(^|[.-])jav|jav([.-]|$)"#, h) || h.contains("japan") { return true }
        return refusedWords.contains { h.contains($0.replacingOccurrences(of: " ", with: "")) || t.contains($0) }
    }

    // MARK: رابط البحث

    static func attr(_ tag: String, _ name: String) -> String? {
        rxFirst(#"(?is)(?:^|\s)"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#, tag)?.groups.dropFirst().first { !$0.isEmpty }
    }

    static func absolute(_ u: String, base: String) -> String? {
        let x = SiteParse.unescape(u)
        if x.hasPrefix("https://") { return x }
        if x.hasPrefix("http://") { return "https://" + x.dropFirst(7) }
        if x.hasPrefix("//") { return "https:" + x }
        if x.hasPrefix("/") { return base + x }
        if x.isEmpty || x == "#" { return base + "/" }
        return x.contains(":") ? nil : base + "/" + x
    }
    private static func domain(_ u: String) -> String { SiteCatalog.baseDomain(SiteCapture.host(u.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: ""))) }

    /// روابط البحث اللي تعلنها الصفحة نفسها ({q} = النص). [base] = ‎"https://host"‎.
    public static func forms(_ html: String, base: String) -> [String] {
        let own = domain(base)
        var out: [String] = []
        func add(_ u: String) { if !out.contains(u) { out.append(u) } }
        for m in rxAll(#"(?is)<form\b([^>]*)>(.{0,6000}?)</form>"#, html) {
            let inputs = rxAll(#"(?is)<input\b([^>]*)>"#, m.groups[2]).map { $0.groups[1] }
            guard let text = inputs.first(where: { i in
                let n = (attr(i, "name") ?? "").lowercased()
                return ["text", "search"].contains((attr(i, "type") ?? "text").lowercased()) && !n.isEmpty && !rxHas("user|mail|login|pass|code", n)
            }), let name = attr(text, "name"), let action = absolute(attr(m.groups[1], "action") ?? "", base: base), domain(action) == own else { continue }
            let hidden: [String] = inputs.filter { (attr($0, "type") ?? "").lowercased() == "hidden" }.compactMap { i in
                guard let n = attr(i, "name"), let v = attr(i, "value"), !v.isEmpty, v.count <= 60, !rxHas("token|csrf|nonce", n.lowercased()) else { return nil }
                return formEncode(n) + "=" + formEncode(v)
            }
            let path = action.components(separatedBy: "#")[0]
            add(path + (path.contains("?") ? "&" : "?") + (hidden + [formEncode(name) + "={q}"]).joined(separator: "&"))
            // كثير منها ترسل النص لـ ‎«/search/the-words/»‎ بسكربت
            if path.contains("search"), !path.contains("?") { add((path.hasSuffix("/") ? String(path.dropLast()) : path) + "/{qd}/") }
        }
        for m in rxAll(#""(?:target|urlTemplate)"\s*:\s*"(https?:[^"]{5,300}\{[^}"]{2,40}\}[^"]{0,80})""#, html.replacingOccurrences(of: "\\/", with: "/")) {
            if let u = absolute(rxReplace(#"\{[^}]*\}"#, m.groups[1], "{q}"), base: base), domain(u) == own { add(u) }
        }
        return Array(out.filter(usable).prefix(5))
    }

    /// رابط وصف OpenSearch، لو الصفحة تسميه.
    public static func openSearchURL(_ html: String, base: String) -> String? {
        rxAll(#"(?is)<link\b([^>]*)>"#, html).map { $0.groups[1] }.first { (attr($0, "type") ?? "").contains("opensearchdescription") }
            .flatMap { attr($0, "href") }.flatMap { absolute($0, base: base) }
    }
    public static func openSearchForm(_ xml: String, base: String) -> String? {
        guard let t = rxAll(#"(?is)<(?:\w+:)?Url\b([^>]*)>"#, xml).map({ $0.groups[1] }).first(where: { (attr($0, "type") ?? "").contains("html") && attr($0, "template") != nil })
            .flatMap({ attr($0, "template") }) else { return nil }
        let u = rxReplace(#"&?[A-Za-z]+=\{[^}q]*\?\}"#, SiteParse.unescape(t).replacingOccurrences(of: "{searchTerms}", with: "{q}"), "")
        guard let a = absolute(u, base: base), usable(a), domain(a) == domain(base) else { return nil }
        return a
    }

    /// الأشكال المشتركة، الأكثر أول.
    public static func guesses(_ base: String) -> [String] {
        ["/search/{qd}/", "/search/?q={q}", "/search?q={q}", "/?s={q}", "/search/{q}/", "/search/videos/{qd}", "/search?query={q}", "/search/video/?s={q}"].map { base + $0 }
    }

    /// فيه {q}/{qd}، وقبله أكثر من الصفحة الرئيسية لحالها.
    private static func usable(_ u: String) -> Bool {
        guard u.count < 400, let i = u.range(of: "{q"), let s = u.range(of: "://"), s.upperBound < i.lowerBound else { return false }
        let head = u[s.upperBound..<i.lowerBound]
        guard let slash = head.firstIndex(of: "/") else { return false }
        return head.index(after: slash) < head.endIndex
    }

    // MARK: روابط الفيديو

    private static let nav: Set<String> = ["search", "categories", "category", "cat", "tags", "tag", "models", "model", "pornstars", "pornstar", "stars", "star",
        "actress", "actor", "actors", "channels", "channel", "sites", "studios", "studio", "login", "signup", "register", "upload", "albums", "album",
        "photos", "gallery", "galleries", "playlists", "playlist", "members", "user", "users", "profile", "profiles", "community", "page", "pages",
        "dmca", "privacy", "terms", "contact", "about", "blog", "live", "cams", "author", "feed", "static", "assets", "images", "wp-content"]

    private struct Part: Hashable { let kind: Character; let text: String }
    private static func kind(_ s: String) -> Character {
        let dashes = s.filter { $0 == "-" || $0 == "_" }.count, digit = s.contains(where: \.isNumber)
        if s.allSatisfy(\.isNumber) { return "N" }
        if dashes >= 2 || (s.contains("-") && digit) { return "S" }
        return (6...24).contains(s.count) && digit && s.contains(where: \.isLetter) ? "I" : "L"
    }

    /// المشترك بين صفحات نوع واحد: ‎"video/#/slug"‎ (nil = رابط قائمة).
    private static func shape(_ path: String) -> [Part]? {
        var p = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for e in [".html", ".htm"] where p.hasSuffix(e) { p.removeLast(e.count) }
        let segs = p.components(separatedBy: "/")
        guard segs.count <= 5, !segs.contains(""), !nav.contains(segs[0].lowercased()) else { return nil }
        let out = segs.map { s in let k = kind(s); return Part(kind: k, text: k == "L" ? s : "") }
        if out.allSatisfy({ $0.kind == "L" }) { return nil }
        if out.count == 1, (out[0].kind == "S" && segs[0].filter { $0 == "-" }.count < 3) || out[0].kind == "N" { return nil }
        return out
    }

    /// نمط روابط النتايج: من كل أشكال الروابط في الصفحة، اللي أكثرها فيها كلمات البحث [words] وصورة أو مدة. nil = ولا شكل له نتيجتين فيها الكلمات.
    public static func linkPattern(_ html: String, words: [String], own: (String) -> Bool) -> String? {
        let src = SiteParse.normalizeMarkup(html), ns = src as NSString
        var order: [(path: String, at: Int)] = [], seen = Set<String>()
        for m in rxAll(#"(?i)<a\b[^>]{0,600}?\bhref\s*=\s*["']([^"'#?\s]{2,300})"#, src) {
            let u = m.groups[1]
            let path: String
            if u.lowercased().hasPrefix("http") {
                guard own(SiteCapture.host(u)), let r = u.range(of: "://"), let s = u[r.upperBound...].firstIndex(of: "/") else { continue }
                path = String(u[s...])
            } else if u.hasPrefix("/"), !u.hasPrefix("//") { path = u } else { continue }
            if path.count > 2, seen.insert(path).inserted { order.append((path, m.end - 1)) }
            if order.count >= 900 { break }
        }
        struct G { var ext: String; var good = 0; var hit = 0 }
        var groups: [[Part]: G] = [:], keys: [[Part]] = []
        for (i, e) in order.enumerated() {
            guard let s = shape(e.path) else { continue }
            var g = groups[s] ?? { keys.append(s); return G(ext: rxFirst(#"\.html?$"#, e.path)?.groups[0] ?? "") }()
            let to = max(e.at, min(e.at + 1800, i + 1 < order.count ? order[i + 1].at : ns.length, ns.length))
            let block = ns.substring(with: NSRange(location: e.at, length: to - e.at))
            if rxHas(#"(?i)<img\b|data-(?:src|original|thumb|webp)|background-image"#, block) || rxHas(#"\b\d{1,2}:\d{2}(?::\d{2})?\b|\b\d{1,3}\s*(?:min|m)\b"#, block) { g.good += 1 }
            let text = rxReplace("<[^>]*>", rxReplace(#"<[^>]*(?:title|alt)="([^"]*)"[^>]*>"#, block, " $1 "), " ")
            if relevant(e.path.replacingOccurrences(of: "/", with: " ") + " " + text, words) { g.hit += 1 }
            groups[s] = g
        }
        var best: (parts: [Part], g: G)?
        for k in keys { if let g = groups[k], g.hit >= 2, g.good >= 2, best == nil || g.hit * 3 + g.good > best!.g.hit * 3 + best!.g.good { best = (k, g) } }
        guard let best else { return nil }
        let path = best.parts.map { p -> String in
            switch p.kind {
            case "N": return "[0-9]+"
            case "S": return best.parts.count == 1 ? "[A-Za-z0-9_]+(?:-[A-Za-z0-9_]+){3,}" : #"[^"?#/]+"#
            case "I": return "[A-Za-z0-9_-]+"
            default: return NSRegularExpression.escapedPattern(for: p.text)
            }
        }.joined(separator: "/")
        return #"href="((?:https?://[^/"]+)?/"# + path + best.g.ext.replacingOccurrences(of: ".", with: "\\.") + #"/?)""#
    }

    /// كل كلمات البحث في [text].
    public static func relevant(_ text: String, _ words: [String]) -> Bool { !words.isEmpty && Set(words).isSubset(of: SiteMatch.words(text)) }

    // MARK: صفحات الممثلات

    private static let people = "models?|pornstars?|porn-stars?|pornostars?|actress(?:es)?|stars?|performers?|babes?|girls?"

    /// رابط صفحات الممثلات ({slug})، من رابط لصفحة [name] في أي مكان. nil = ما فيه.
    public static func performerPath(_ html: String, name: String, base: String, own: (String) -> Bool) -> String? {
        let slug = SiteMatch.words(name).joined(separator: "-")
        guard !slug.isEmpty, let m = rxFirst(#"(?i)href=["']((?:https?:)?//[^/"']+)?(/(?:[a-z]{2}/)?(?:"# + people + ")/)" + NSRegularExpression.escapedPattern(for: slug)
            + #"(/|\.html)?["'?#]"#, SiteParse.normalizeMarkup(html)) else { return nil }
        let h = m.groups[1]
        if !h.isEmpty, !own(SiteCapture.host(h.hasPrefix("//") ? "https:" + h : h)) { return nil }
        return base + m.groups[2] + "{slug}" + m.groups[3]
    }
    public static func performerGuesses(_ base: String) -> [String] { ["/models/{slug}/", "/pornstars/{slug}/", "/pornstar/{slug}/"].map { base + $0 } }

    /// مشغّل الصفحة KVS (من المشغّلات اللي يقراها التطبيق بنفسه).
    public static func isKvs(_ html: String) -> Bool { html.contains("kt_player") || (html.contains("license_code") && html.contains("video_url")) }
}

// MARK: مواقع صاحب التطبيق

/// وش طلع من فحص موقع مضاف.
public enum SiteTest: String, Codable, Sendable {
    case new = "NEW", works = "WORKS", search = "SEARCH", page = "PAGE", blocked = "BLOCKED", offline = "OFFLINE", refused = "REFUSED"
    public var searchable: Bool { self == .works || self == .search }
    public var label: String {
        switch self {
        case .new: return "بانتظار الفحص"
        case .works: return "يشتغل داخل التطبيق"
        case .search: return "البحث شغّال، والفيديو من صفحة الموقع"
        case .page: return "يفتح صفحته بس، ما لقيت بحث ينقرا"
        case .blocked: return "محجوب عن شبكتك أو يطلب تحقق، شغّل الـVPN وأعد الفحص"
        case .offline: return "ما يفتح"
        case .refused: return "ما ينضاف: محتوى مستبعد"
        }
    }
}

/// موقع أضافه صاحب التطبيق، أو من الدفعة الجاهزة ونجح.
public struct UserSite: Codable, Hashable, Sendable, Identifiable {
    public var host: String
    public var name = ""
    public var base = ""
    public var search = ""
    public var link = ""
    public var kvs = false
    public var domains: [String] = []
    public var test = SiteTest.new
    public var ready = false
    public var at: Int64 = 0
    /// وقّفه التطبيق بعد فشل متكرر؛ ينجرّب مرة كل يوم.
    public var paused = false
    /// صفحات ممثلاته ({slug})، فاضي = ما لقينا.
    public var performer = ""
    /// أي نسخة من الفحص نجح فيها: الأقدم ينفحص من جديد لحاله.
    public var v = 0
    public var id: String { "u." + host }
    public init(host: String) { self.host = host }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        host = try c.decode(String.self, forKey: .host)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        base = (try? c.decodeIfPresent(String.self, forKey: .base)) ?? ""
        search = (try? c.decodeIfPresent(String.self, forKey: .search)) ?? ""
        link = (try? c.decodeIfPresent(String.self, forKey: .link)) ?? ""
        kvs = (try? c.decodeIfPresent(Bool.self, forKey: .kvs)) ?? false
        domains = (try? c.decodeIfPresent([String].self, forKey: .domains)) ?? []
        test = (try? c.decodeIfPresent(SiteTest.self, forKey: .test)) ?? .new
        ready = (try? c.decodeIfPresent(Bool.self, forKey: .ready)) ?? false
        at = (try? c.decodeIfPresent(Int64.self, forKey: .at)) ?? 0
        paused = (try? c.decodeIfPresent(Bool.self, forKey: .paused)) ?? false
        performer = (try? c.decodeIfPresent(String.self, forKey: .performer)) ?? ""
        v = (try? c.decodeIfPresent(Int.self, forKey: .v)) ?? 0
    }

    public var def: SiteDef? {
        guard test.searchable, !paused, !search.isEmpty, !link.isEmpty else { return nil }
        return SiteDef(id, name.isEmpty ? host : name, .html, search, link: link, base: base, performer: performer, media: kvs ? .kvs : .generic, domains: domains)
    }

    /// نتيجة فحص جديد فوق المعروف: موقع كان شغّال وما رد الحين ما يضيع اللي نعرفه عنه.
    public static func settle(old: UserSite?, new r: UserSite, ready: Bool, now: Int64) -> UserSite {
        if var o = old, o.test.searchable {
            if r.test == .page { o.v = testVersion; return o }
            if r.test == .blocked || r.test == .offline { o.paused = true; o.at = now; o.v = testVersion; return o }
        }
        var s = r
        s.ready = ready; s.at = now; s.v = testVersion
        return s
    }

    public static let testVersion = 2
    public static let maxAdded = 40

    /// دفعة جاهزة: مواقع فيديو إنجليزية معروفة، تنضاف بس لو نجح فحصها على شبكة صاحب التطبيق.
    public static let readyHosts: [String] = """
        pornone.com porndoe.com porn300.com pornoxo.com alphaporno.com anysex.com anyporn.com bravoporn.com bravotube.net fetishshrine.com hellporno.com wankoz.com
        sleazyneasy.com vikiporn.com pornicom.com katestube.com pornwhite.com sexvid.xxx crocotube.com fapster.xxx pornrabbit.com tubewolf.com zedporn.com befuck.com
        3movs.com finevids.xxx 4kporn.xxx porntop.com perfectgirls.xxx iceporn.com winporn.com ok.xxx xcafe.com pornky.com babestube.com pornzog.com extremetube.com
        keezmovies.com xxxbunker.com porngo.com xgroovy.com mylust.com pornid.xxx shameless.com deviants.com momvids.com xhand.com hello.porn pornhd.tube xxxi.porn
        hdsex.org porntn.com superporn.com porndr.com porngem.com trendyporn.com porndig.com alotporn.com hd-easyporn.com 24porn.com yeptube.com proporn.com pornve.com
        fpo.xxx wowxxx.to lesbian8.com faptor.com punishbang.com bigtitslust.com sexu.tv letmejerk.app pornwex.tv pornoflux.com pornlib.com onlyporn.tube pornbimbo.com
        rat.xxx pornheed.com fapcat.com xxxbule.com sexpester.com milfzr.com pornodoido.com pornoreino.com xbabe.com pornhex.com youcrazyx.com hdporno.tv hornybank.com
        jizzbunker.com megatube.xxx babesxworld.com hotsex.tv
        justporn.com hoes.tube momzr.com hd21.com tubeon.com vivatube.com viptube.com ah-me.com lesbify.com tukif.com pornoeggs.com
        playvids.com pornmonde.com serviporno.com xxxvogue.net theyarehuge.com lesbianbliss.com hqbang.com fapnado.com maturetubehere.com bigbumfun.com
        txxx.com hclips.com upornia.com hdzog.com hotmovs.com tubepornclassic.com vxxx.com inporn.com pornl.com beeg.com slutload.com gotporn.com
        porn.com pornhd.com yourlust.com sexu.com fuqer.com h2porn.com xcum.com cliphunter.com pervclips.com zbporn.com xtits.com xtits.xxx
        freshporno.net neporn.com porn7.xxx pornmaki.com bigporn.com hdporn.com pornburst.xxx pornktube.tv pornditt.com hdtube.porn sextvx.com whoreshub.com
        fullporner.com xxxfiles.com longvideos.xxx xxxdan.com heroero.com homemoviestube.com alohatube.com tubegalore.com madthumbs.com bellesa.co pornalin.com sexvid.porn
        hdpussy.xxx porngo.xxx pornstar.tube xfreehd.com hdbraze.com pornwild.to netfapx.com pornxp.com
        """.split(whereSeparator: \.isWhitespace).map(String.init)
}
