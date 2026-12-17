import Foundation

// MARK: - التوصيات الهجينة (على الجهاز)
// ثلاث إشارات: (1) ذوق الصفات الموثّقة (الموجود)، (2) شبكة التعاون «من عملت مع من» عبر Personalized PageRank
// تبدأ من مفضلاتك بوزن تقييمك، (3) تفاعلك (حفظ/إخفاء/تعلّم). الشبكة تعمل حتى حين تنقص بيانات الصفات،
// فلا تبقى «اكتشف» فارغة. بوابة +18 قبل أي شيء (rankRecs يستبعد غير البالغات).

/// Personalized PageRank على رسم غير موجّه موزون: احتمال وصول «مشّاء عشوائي» يعود لمفضلاتك بنسبة [alpha] في كل خطوة.
public func personalizedPageRank(_ adj: [String: [String: Double]], seeds: [String: Double], alpha: Double = 0.2, iterations: Int = 30) -> [String: Double] {
    let total = seeds.values.reduce(0, +)
    guard total > 0 else { return [:] }
    let s = seeds.mapValues { $0 / total }
    var deg: [String: Double] = [:]
    for (u, nb) in adj { deg[u] = nb.values.reduce(0, +) }
    var r = s
    for _ in 0..<iterations {
        var next: [String: Double] = s.mapValues { $0 * alpha }
        var dangling = 0.0
        for (u, ru) in r {
            guard ru > 0 else { continue }
            guard let nb = adj[u], let d = deg[u], d > 0 else { dangling += ru; continue }
            for (v, w) in nb { next[v, default: 0] += (1 - alpha) * ru * w / d }
        }
        // عقدة بلا جيران: تعود كتلتها إلى البذور (لا تضيع)
        if dangling > 0 { for (k, v) in s { next[k, default: 0] += (1 - alpha) * dangling * v } }
        r = next
    }
    return r
}

/// رسم التعاون: مكتبتك (من أعمالها المشتركة) + المرشحات (من عملن مع مفضلاتك في المصدرين).
public func collaborationGraph(lib: [Performer], works: [WorkGroup], pool: [RecCand]) -> (adj: [String: [String: Double]], alias: [String: String]) {
    var adj: [String: [String: Double]] = [:]
    var alias: [String: String] = [:]
    for p in lib { let n = "p:\(p.id)"; alias[p.id] = n; for s in p.stashIds { alias[s] = n }; for t in p.pdbIds { alias["tp:\(t)"] = n } }
    func link(_ a: String, _ b: String, _ w: Double) {
        guard a != b else { return }
        adj[a, default: [:]][b, default: 0] += w
        adj[b, default: [:]][a, default: 0] += w
    }
    // أعمال مشتركة داخل مكتبتك (حد 3 لكل ثنائي كي لا يطغى ثنائي واحد)
    var pairs: [String: Double] = [:]
    for g in works where g.who.count >= 2 && g.who.count <= 6 {
        let ids = g.who.map { "p:\($0.id)" }.sorted()
        for i in 0..<ids.count { for j in (i + 1)..<ids.count { pairs["\(ids[i])|\(ids[j])", default: 0] += 1 } }
    }
    for (k, v) in pairs { let ab = k.split(separator: "|").map(String.init); if ab.count == 2 { link(ab[0], ab[1], min(3, v)) } }
    for c in pool { for s in c.withSeeds { if let n = alias[s] { link(n, "c:\(c.id)", 1) } } }
    return (adj, alias)
}

/// ترتيب متنوع: لا تتتابع مرشحات من نفس البلد ولون الشعر (MMR مبسّط على أعلى [window]).
public func diversify(_ l: [Scored], feats: [String: Features], window: Int = 200) -> [Scored] {
    var rest = Array(l.prefix(window)), out: [Scored] = []
    func sig(_ s: Scored) -> String { "\(s.c.country.uppercased())|\(feats[s.id]?["hair_color"]?.str ?? "?")" }
    var recent: [String] = []
    while !rest.isEmpty {
        var best = 0, bestV = -Double.infinity
        for (i, s) in rest.prefix(40).enumerated() {
            let same = recent.suffix(8).filter { $0 == sig(s) }.count
            let v = s.score - 0.04 * Double(same)
            if v > bestV { bestV = v; best = i }
        }
        let pick = rest.remove(at: best)
        out.append(pick); recent.append(sig(pick))
    }
    return out + l.dropFirst(window)
}

/// التوصيات الهجينة: نسبة التطابق المعروضة = مزيج الصفات (60٪) وقرب الشبكة من مفضلاتك (40٪)،
/// كلٌّ بقدر توفّره. مرشحة بلا أي دليل تبقى في آخر الترتيب بنسبة ‎-1 (غير محكوم عليها).
public func hybridRecommend(pool: [RecCand], lib: [Performer], works: [WorkGroup], feats: [String: Features], profile: TasteProfile,
                            feedback: [String: Double] = [:], fieldWeights: [String: Double] = [:], hidden: Set<String> = []) -> [Scored] {
    let ranked = rankRecs(pool, lib, hidden: hidden)
    guard !ranked.isEmpty else { return [] }
    let attr = scoreCandidates(ranked, feats: feats, profile: profile, feedback: feedback, fieldWeights: fieldWeights)
    let g = collaborationGraph(lib: lib, works: works, pool: ranked)
    var seeds: [String: Double] = [:]
    for p in lib where (p.fav || p.rating >= 4) && !p.isMinor { seeds["p:\(p.id)"] = max(0.1, seedWeight(p)) }
    let pr = personalizedPageRank(g.adj, seeds: seeds)
    let raw = ranked.map { pr["c:\($0.id)"] ?? 0 }
    let maxRaw = raw.max() ?? 0
    var gn: [String: Double] = [:]
    if maxRaw > 0 { for (i, c) in ranked.enumerated() where raw[i] > 0 { gn[c.id] = (raw[i] / maxRaw).squareRoot() } }
    let out: [Scored] = attr.map { s in
        let m = s.match, graph = gn[s.id] ?? 0
        var num = 0.0, den = 0.0
        if m >= 0 { num += 0.6 * m; den += 0.6 }
        if graph > 0 { num += 0.4 * (0.55 + 0.45 * graph); den += 0.4 }
        let fit = den > 0 ? num / den : -1
        let score = fit >= 0 ? 0.8 * fit + 0.2 * s.c.score : 0.5 * s.c.score
        var why = s.why
        if let known = s.c.withSeeds.compactMap({ g.alias[$0] }).sorted().first,
           let p = lib.first(where: { "p:" + $0.id == known && ($0.fav || $0.rating >= 4) }) {
            why.insert("اشتغلت مع " + p.name + " من مفضلاتك", at: 0)
        }
        if why.isEmpty { why = s.c.reasons }
        if why.isEmpty { why = [s.id.hasPrefix("tp:") ? "اقتراح جديد من ThePornDB" : "اقتراح جديد من StashDB"] }
        if graph >= 0.5 && s.c.withSeeds.isEmpty { why.append("قريبة من شبكة مفضلاتك (عبر من عملن معهن)") }
        let conf = min(1, s.confidence + (graph > 0 ? 0.25 : 0))
        return Scored(c: s.c, score: score, confidence: conf, why: why, diff: s.diff, match: fit)
    }.sorted { $0.score > $1.score }
    return diversify(out, feats: feats)
}

/// تبريد التكرار: مرشحة ظهرت [limit] مرات أو أكثر بلا أي تفاعل منك ترتاح [days] يومًا.
public func cooledDown(_ seen: [String: [String: Double]], interacted: Set<String>, now: Double = Date().timeIntervalSince1970, limit: Int = 3, days: Double = 14) -> Set<String> {
    Set(seen.compactMap { id, v in
        guard !interacted.contains(id), Int(v["n"] ?? 0) >= limit, now - (v["t"] ?? 0) < days * 86400 else { return nil }
        return id
    })
}

// MARK: - 18–21: تحقق من مصدرين

/// تاريخا ميلاد كاملان من مصدرين: متفقان ⇒ true، مختلفان ⇒ false، أحدهما ناقص/غائب ⇒ nil (مصدر واحد).
public func birthAgreement(_ a: String, _ b: String) -> Bool? {
    func full(_ s: String) -> String? { let t = String(s.prefix(10)); return t.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? t : nil }
    guard let x = full(a), let y = full(b) else { return nil }
    return x == y
}
