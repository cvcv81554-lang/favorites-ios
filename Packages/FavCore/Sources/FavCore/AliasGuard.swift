import Foundation

// أي أسماء الممثلة لها وحدها. اسم تستخدمه ممثلة ثانية (StashDB أو المكتبة) والاسم من كلمة وحدة ندوّر فيه بعد، بس ما يثبت شي لحاله.
// نفس التلفزيون tv/.../sites/AliasGuard.kt. الشبكة في App/SitesFeed.swift.
public enum AliasGuard {
    static let separators = CharacterSet(charactersIn: ",،;/|\n")
    static func aliases(_ p: Performer) -> [String] { p.aliases.components(separatedBy: separators).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    /// كل أسمائها، الأساسي أول، بلا تكرار.
    public static func names(_ p: Performer) -> [String] {
        var out: [String] = [], seen = Set<String>()
        for raw in [p.name] + aliases(p) {
            let v = (raw.hasPrefix("=") ? String(raw.dropFirst()) : raw).trimmingCharacters(in: .whitespaces)
            let t = PerformerMatcher.tokens(v)
            // كلمة وحدة: أربع حروف على الأقل («Mia» لحالها تلقى الكل)
            if t.isEmpty || (!out.isEmpty && t.count == 1 && t[0].count < 4) { continue }
            if seen.insert(normTitle(v)).inserted { out.append(v) }
        }
        return out
    }

    /// [taken]: أسماء تستخدمها غيرها، nil لو ما قدرنا نسأل أحد (وقتها الاسم الثاني ما يثبت لحاله). «=Name» لها دايمًا.
    public static func split(_ p: Performer, library: [Performer], taken: Set<String>?) -> HitRules.Her {
        let forced = Set(aliases(p).filter { $0.hasPrefix("=") }.map { normTitle(String($0.dropFirst())) })
        let me = PerformerMatcher.tokens(p.name)
        var others = Set<[String]>()
        for o in library where o.id != p.id && PerformerMatcher.tokens(o.name) != me {
            for a in [o.name] + aliases(o) { others.insert(PerformerMatcher.tokens(a)) }
        }
        var firm: [String] = [], loose: [String] = []
        for (i, n) in names(p).enumerated() {
            let t = PerformerMatcher.tokens(n), k = normTitle(n)
            let alone = taken.map { t.count >= 2 && !others.contains(t) && !$0.contains(k) && PerformerMatcher.acceptable(t, primary: false) } ?? false
            if i == 0 || forced.contains(k) || alone { firm.append(n) } else { loose.append(n) }
        }
        return HitRules.Her(firm, loose)
    }

    /// [wrong]: عناوين قال إنها مو لها. اسم ثاني ورا اثنين منها يوقف عن الإثبات.
    public static func misleading(_ p: Performer, wrong: [String]) -> Set<String> {
        if wrong.count < 2 { return [] }
        let t = wrong.map { " " + normTitle($0) + " " }
        return Set(names(p).dropFirst().map(normTitle).filter { n in t.filter { $0.contains(" \(n) ") }.count >= 2 })
    }

    /// أسماؤها اللي نسأل StashDB عنها.
    public static func toAsk(_ p: Performer) -> [String] { Array(names(p).dropFirst().filter { PerformerMatcher.tokens($0).count >= 2 }.prefix(24)) }

    public static func query(_ names: [String]) -> String {
        "query(" + names.indices.map { "$n\($0):String!" }.joined(separator: ",") + "){"
            + names.indices.map { "n\($0):searchPerformer(term:$n\($0),limit:10){id name aliases scene_count}" }.joined(separator: " ") + "}"
    }

    /// رد StashDB → اللي تستخدمها ممثلة ثانية لها أعمال. nil = مو رد مفهوم.
    public static func parse(_ raw: String, names: [String], mine: String) -> Set<String>? {
        guard let data = (try? JSONValue.parse(raw))?["data"]?.object else { return nil }
        return Set(names.enumerated().filter { i, n in
            let k = normTitle(n)
            return (data["n\(i)"]?.array ?? []).contains { o in
                guard o["id"]?.string != mine, (o["scene_count"]?.int ?? 0) >= 3 else { return false }
                return normTitle(o["name"]?.string ?? "") == k || (o["aliases"]?.array ?? []).contains { normTitle($0.string ?? "") == k }
            }
        }.map { normTitle($0.element) })
    }

    /// قبل أي بحث باسمها: الاسم لو مكرر في المكتبة، كلهن لازم يكن مؤكدات فوق 18، وإلا ما ندوّر أبدًا.
    public static func searchable(_ name: String, library: [Performer]) -> Performer? {
        let t = PerformerMatcher.tokens(name)
        let same = library.filter { PerformerMatcher.tokens($0.name) == t }
        return t.isEmpty || same.contains(where: \.isMinor) ? nil : same.first
    }
}

// MARK: الاسم المكتوب في العمل

/// ممثلة من مشهد: معرّفها واسمها في StashDB، والاسم المكتوب في هالمشهد ("" = نفسه).
public struct SceneCredit: Equatable, Sendable { public let id: String; public let name: String; public let credited: String }

/// StashDB يحفظ الاسم اللي استخدمته في كل مشهد، والمواقع تكتب العنوان فيه: البحث باسمها المعروف يفوته.
public enum SceneCredits {
    public static let query = "query($id:ID!){findScene(id:$id){performers{as performer{id name}}}}"
    public static func sceneId(_ url: String) -> String? {
        rx1(#"^https://stashdb\.org/scenes/([0-9a-fA-F-]{36})/?$"#, url.trimmingCharacters(in: .whitespaces))?.lowercased()
    }
    public static func parse(_ raw: String) -> [SceneCredit] {
        ((try? JSONValue.parse(raw))?["data"]?["findScene"]?["performers"]?.array ?? []).compactMap { r in
            guard let p = r["performer"], p.object != nil else { return nil }
            func s(_ v: JSONValue?) -> String { (v?.string ?? "").trimmingCharacters(in: .whitespaces) }
            return SceneCredit(id: s(p["id"]), name: s(p["name"]), credited: s(r["as"]))
        }
    }
    /// لكل ممثلة: اسمها الثاني في هالعمل، أو "".
    public static func pair(_ performers: [String], _ credits: [SceneCredit], idOf: (String) -> String) -> [String] {
        performers.map { n in
            let id = idOf(n)
            guard let c = credits.first(where: { !id.isEmpty && $0.id == id }) ?? credits.first(where: { normTitle($0.name) == normTitle(n) }) else { return "" }
            let used = c.credited.isEmpty ? c.name : c.credited
            let k = normTitle(used)
            return (3...60).contains(used.count) && !k.isEmpty && k != normTitle(n) ? used : ""
        }
    }
}

// MARK: بحث حر في المواقع (tv/.../watch/SiteSearch.kt)

public enum SiteSearchRules {
    /// ممثلات المكتبة اللي يسميهن النص: كلمات كاملة من اسمها أو اسم ثاني قوي، أو النص كله اسمها.
    /// فيها اللي مو مؤكد عمرهن بقصد: اللي ينادي يرفض أي بحث يسميهن.
    public static func named(_ q: String, _ ps: [Performer], matcher: PerformerMatcher? = nil) -> [Performer] {
        let nq = normTitle(watchFold(q))
        if nq.isEmpty { return [] }
        let by = Dictionary(ps.filter { !$0.id.isEmpty && !$0.name.isEmpty }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out = (matcher ?? PerformerMatcher(ps)).match(q).compactMap { by[$0] }
        for p in ps where normTitle(watchFold(p.name)) == nq && !out.contains(where: { $0.id == p.id }) { out.append(p) }
        return out
    }
    /// النص اللي ينرسل للموقع.
    public static func text(_ q: String) -> String { String(rxReplace(#"\s+"#, q, " ").trimmingCharacters(in: .whitespaces).prefix(100)) }

    /// ممثلات المكتبة في نتيجة بحث حر، أو nil لو فيها وحدة مو مؤكد إنها فوق 18 (النتيجة تنشال).
    public static func who(_ h: SiteHit, library: [String: Performer], matcher: PerformerMatcher) -> [String]? {
        let ids = matcher.match(h.title) + matcher.match(title: "", cast: h.names + h.weak)
        if ids.contains(where: { library[$0]?.isMinor != false }) { return nil }
        let cast = matcher.match(title: "", cast: h.names)
        var seen = Set<String>()
        return (cast.isEmpty ? matcher.match(h.title) : cast).filter { seen.insert($0).inserted }
    }
}
