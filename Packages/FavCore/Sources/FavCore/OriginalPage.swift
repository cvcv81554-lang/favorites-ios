import Foundation

/// صفحة العمل في موقعه الأصلي (موقع الاستديو): عنوانه ومدته كما كتبهم صاحبه.
public enum OriginalPage {
    public struct Facts: Equatable, Sendable { public var title = "", sec = 0; public init(title: String = "", sec: Int = 0) { self.title = title; self.sec = sec } }

    /// مواقع تجمع عن الأعمال أو تعرضها: مو صفحتها الأصلية.
    private static let notOriginal = ["stashdb.org", "theporndb.net", "metadataapi.net", "iafd.com", "data18.com", "indexxx.com", "babepedia.com", "freeones.com", "imdb.com", "themoviedb.org",
        "adultempire.com", "adultdvdempire.com", "wikidata.org", "wikipedia.org", "twitter.com", "x.com", "instagram.com", "reddit.com", "redgifs.com", "youtube.com", "fansdb.cc", "javlibrary.com"]
    public static func isOriginal(_ url: String) -> Bool {
        guard let u = URL(string: url), u.scheme == "https", let h = u.host?.lowercased(), u.path.count > 1 else { return false }
        if notOriginal.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return false }
        return SiteCatalog.byHost(h) == nil
    }

    /// وش تقول الصفحة. [known] عنوان العمل عندنا، و[names] أسماء ممثلاته: عنوان ما يشبه الأول ولا فيه وحدة منهن ما نصدقه.
    public static func read(_ html: String, known: String, names: [String], studio: String) -> Facts {
        var f = Facts(sec: seconds(html))
        for raw in titles(html) {
            let t = clean(raw, studio: studio)
            if believable(t, known: known, names: names) { f.title = t; break }
        }
        return f
    }

    static func titles(_ html: String) -> [String] {
        var out: [String] = []
        // بيانات الفيديو المنظمة: أدق مكان
        for m in rxAll(#"(?s)<script[^>]{0,120}application/ld\+json[^>]{0,60}>(.{2,20000}?)</script>"#, html) {
            guard let v = try? JSONValue.parse(Data(m.groups[1].utf8)) else { continue }
            func look(_ x: JSONValue, _ depth: Int) {
                guard depth < 4 else { return }
                if let l = x.array { l.forEach { look($0, depth + 1) }; return }
                guard let o = x.object else { return }
                let kinds = o["@type"]?.array?.map(\.text) ?? [o["@type"]?.text ?? ""]
                if kinds.contains(where: { ["VideoObject", "Movie", "Clip", "Episode"].contains($0) }), let n = o["name"]?.string { out.append(n) }
                if let g = o["@graph"] { look(g, depth + 1) }
                if let g = o["video"] { look(g, depth + 1) }
            }
            look(v, 0)
        }
        for p in [#"(?i)<meta[^>]{0,80}og:title["'][^>]{0,40}content=["']([^"']{2,300})"#, #"(?i)<meta[^>]{0,20}content=["']([^"']{2,300})["'][^>]{0,40}og:title"#, #"(?is)<h1[^>]{0,200}>(.{2,400}?)</h1>"#, #"(?is)<title[^>]{0,60}>(.{2,300}?)</title>"#] {
            if let t = rx1(p, html) { out.append(t) }
        }
        return out
    }

    static func clean(_ raw: String, studio: String) -> String {
        var t = SiteParse.unescape(rxReplace("(?s)<[^>]*>", raw, " ")).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        t = rxReplace(#"(?i)^(?:watch|scene|video|new)\s*[:\-–|]\s*"#, t, "")
        // «العنوان | اسم الموقع»
        let site = normTitle(studio).replacingOccurrences(of: " ", with: "")
        while let r = t.range(of: #"\s+[|\-–—:·]\s+[^|\-–—:·]{2,40}$"#, options: .regularExpression) {
            let tail = normTitle(String(t[r]))
            let bare = tail.replacingOccurrences(of: " ", with: "")
            guard (!site.isEmpty && (bare.contains(site) || site.contains(bare))) || rxFirst(#"\b(com|porn|videos?|official|network|trailer|hd|4k)\b"#, tail) != nil else { break }
            t = String(t[..<r.lowerBound])
        }
        return String(t.prefix(300)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func believable(_ t: String, known: String, names: [String]) -> Bool {
        let a = normTitle(t), b = normTitle(known)
        guard a.count >= 3, t.contains(where: \.isLetter) else { return false }
        if ["join", "sign up", "login", "log in", "age verification", "home", "tour", "page not found", "404", "are you 18", "warning"].contains(where: { a == $0 || a.hasPrefix($0 + " ") }) { return false }
        let wa = Set(a.split(separator: " ").filter { $0.count > 2 }), wb = Set(b.split(separator: " ").filter { $0.count > 2 })
        if wa.isEmpty { return a == b }
        let share = wb.isEmpty ? 0 : Double(wa.intersection(wb).count) / Double(min(wa.count, wb.count))
        if share >= 0.5 { return true }
        // عنواننا رقم أو اسمها بس: صفحة فيها اسمها تكفي
        let weak = wb.isEmpty || names.contains { normTitle($0) == b }
        return weak && names.contains { let n = normTitle($0); return n.count > 4 && (" " + a + " ").contains(" " + n + " ") }
    }

    /// مدة العمل الكامل بالثواني؛ 0 = ما قالت. الإعلان القصير (تحت 4 دقايق) ما ينحسب.
    static func seconds(_ html: String) -> Int {
        let ok = 240...(6 * 3600)
        let s = HitRules.pageSeconds(html)
        if ok.contains(s) { return s }
        let text = rxReplace("(?s)<(?:script|style)[^>]*>.*?</(?:script|style)>", html, " ")
        let bare = rxReplace(#"\s+"#, rxReplace("(?s)<[^>]*>", text, " "), " ")
        if let g = rxFirst(#"(?i)\b(?:length|duration|runtime|running time|video time)\b[^0-9a-z]{0,12}(?:(\d{1,2}):)?(\d{1,3}):(\d{2})\b"#, bare)?.groups {
            let v = (Int(g[1]) ?? 0) * 3600 + (Int(g[2]) ?? 0) * 60 + (Int(g[3]) ?? 0)
            if ok.contains(v) { return v }
        }
        if let g = rxFirst(#"(?i)\b(?:length|duration|runtime|running time|video time)\b[^0-9a-z]{0,12}(\d{1,3})\s*(?:min|minutes|mins)\b"#, bare)?.groups {
            let v = (Int(g[1]) ?? 0) * 60
            if ok.contains(v) { return v }
        }
        return 0
    }

    /// يكتب اللي عرفناه في العمل: «od» الثواني، و«ot» العنوان الأصلي، والمدة بالدقايق تتصحح. عنوانه «t» ما يتغير (هو هويته).
    public static func apply(_ f: Facts, to w: inout JSONObject) {
        if f.sec > 0 { w["od"] = .int(Int64(f.sec)); w["du"] = .int(Int64((f.sec + 30) / 60)) }
        if !f.title.isEmpty, f.title != w["t"]?.text { w["ot"] = .string(f.title) }
    }

    /// روابط مشهد من رد StashDB.
    public static func stashURLs(_ raw: String) -> [String] {
        guard let v = try? JSONValue.parse(Data(raw.utf8)) else { return [] }
        return (v["data"]?["findScene"]?["urls"]?.array ?? []).compactMap { $0["url"]?.string }.filter(isOriginal)
    }
    public static let stashQuery = "query($id:ID!){findScene(id:$id){urls{url}}}"

    /// متى ينقرا: تنتظر المشاهدة أول، ثم اللي بلا مدة، ثم الأحدث. [done] = مفتاحه ← متى نعيده.
    public static func next(_ works: [WorkGroup], after: [String: Int64], now: Int64, today: String) -> WorkGroup? {
        func rank(_ g: WorkGroup) -> Int { (g.q ? 0 : 2) + (g.du == 0 ? 0 : 1) }
        var best: WorkGroup?
        for g in works where !g.fromSite && !g.u.isEmpty && (after[g.key] ?? 0) <= now && !g.date.isEmpty && g.date <= today && !g.who.isEmpty && g.who.allSatisfy({ !$0.isMinor }) {
            guard let b = best else { best = g; continue }
            let (x, y) = (rank(g), rank(b))
            if x < y || (x == y && g.date > b.date) { best = g }
        }
        return best
    }
}
