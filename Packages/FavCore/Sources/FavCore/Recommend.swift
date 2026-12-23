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
    var rest = l.prefix(window).map { (s: $0, sig: "\($0.c.country.uppercased())|\(feats[$0.id]?["hair_color"]?.str ?? "?")") }, out: [Scored] = []
    var recent: [String] = []
    while !rest.isEmpty {
        var best = 0, bestV = -Double.infinity
        for (i, x) in rest.prefix(40).enumerated() {
            let same = recent.suffix(8).filter { $0 == x.sig }.count
            let v = x.s.score - 0.04 * Double(same)
            if v > bestV { bestV = v; best = i }
        }
        let pick = rest.remove(at: best)
        out.append(pick.s); recent.append(pick.sig)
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

// MARK: - «ذوقك» الصريح (اكتشف v2)
// ملف ذوق واضح من مكتبتك: لكل صفة (شعر، عرق، طول، عمر بالمشاهد، استوديو، وسم…) وزن من −1 إلى +1 = ما تقيّمه عالي
// مقابل ما تقيّمه منخفض أو تتخطاه. كل إشارة لها مصدر: تقييم، مفضلة، مشاهدة كاملة، تخطّي، إعجاب بمقطع.
// القاصرات (أو تاريخ ميلاد غير مقروء) لا يدخلن الحساب أبدًا، ولا أعمال فيها قاصر.

/// مشاهدة من سجل المشغّل: كمّلتها أو تخطيتها.
public struct TasteWatch: Sendable, Hashable {
    public let performerIds: [String]
    public let workKey: String?
    public let pos, len: Double
    public let done: Bool
    public let updated: Double
    public init(performerIds: [String], workKey: String?, pos: Double, len: Double, done: Bool, updated: Double) {
        self.performerIds = performerIds; self.workKey = workKey; self.pos = pos; self.len = len; self.done = done; self.updated = updated
    }
    /// تخطّي: بدأتها (10 ث+) وتركتها قبل 20٪ من فيديو أطول من 5 دقائق، وما رجعت لها 6 ساعات.
    public func skipped(now: Double) -> Bool { !done && len >= 300 && pos >= 10 && pos / len < 0.2 && now - updated > 6 * 3600 }
}

public struct TasteInputs: Sendable {
    public var performers: [Performer]
    public var works: [WorkGroup]
    public var feats: [String: Features]
    public var history: [TasteWatch]
    /// مفاتيح أعمال المقاطع اللي عجبتك (reels_sig: l = 1).
    public var clipLiked: Set<String>
    /// ميل المقاطع (reels_sig.aff): «pf:<id>» و«st:<استوديو>» من −2 إلى 2.
    public var clipAff: [String: Double]
    /// ما شغّله من المواقع (الجوال والتلفزيون): إشارة صغيرة محدودة ما تغلب تقييماته.
    public var played: [TastePlayed] = []
    public var now: Date
    public init(performers: [Performer], works: [WorkGroup], feats: [String: Features], history: [TasteWatch] = [],
                clipLiked: Set<String> = [], clipAff: [String: Double] = [:], now: Date = Date()) {
        self.performers = performers; self.works = works; self.feats = feats; self.history = history
        self.clipLiked = clipLiked; self.clipAff = clipAff; self.now = now
    }
}

/// فيديو موقع شغّله على التلفزيون أو الجوال (`siteData.played`).
public struct TastePlayed: Sendable, Equatable {
    public var who: [String]
    /// ثواني.
    public var watched: Double, dur: Double
    /// ثواني منذ 1970.
    public var at: Double
    public init(who: [String], watched: Double, dur: Double, at: Double) { self.who = who; self.watched = watched; self.dur = dur; self.at = at }
    /// من مصفوفة `played` في docs/PLAN-NEXT.md (`at` فيها ملي ثانية).
    public static func list(_ v: JSONValue?) -> [TastePlayed] {
        (v?.array ?? []).compactMap { o in
            let who = (o["who"]?.array ?? []).compactMap(\.string)
            guard !who.isEmpty, let w = o["watched"]?.number, w.isFinite, w >= 0 else { return nil }
            return TastePlayed(who: who, watched: w, dur: max(0, o["dur"]?.number ?? 0), at: (o["at"]?.number ?? 0) / 1000)
        }
    }
}

/// ميل صغير لكل ممثلة من اللي شغّله: كمّله أو أغلبه = موجب، قفله بسرعة = سالب. الأحدث أثقل، والمجموع بين −0.15 و+0.15.
public func playedBonus(_ l: [TastePlayed], now: Date = Date()) -> [String: Double] {
    var sum: [String: Double] = [:]
    let t = now.timeIntervalSince1970
    for x in l where !x.who.isEmpty {
        let f = x.dur > 0 ? min(1, x.watched / x.dur) : min(1, x.watched / 600)
        let v = x.watched < 45 && f < 0.1 ? -0.5 : f
        let age = max(0, t - x.at) / 86_400
        for p in Set(x.who) { sum[p, default: 0] += v * pow(0.5, age / 120) / Double(x.who.count) }
    }
    return sum.mapValues { min(0.15, max(-0.15, 0.04 * $0)) }.filter { abs($0.value) >= 0.005 }
}

/// صفة في ملف ذوقك: الوزن −1..+1 (موجب = تحبها، سالب = تقيّمها أقل)، وعدد الأدلة.
public struct TasteTrait: Identifiable, Sendable, Hashable {
    public let key: String
    public let label: String
    public let weight: Double
    public let n: Int
    public let pos: Double
    public let neg: Double
    public var id: String { key }
    /// الحقل: hair_color / ethnicity / … / st (استوديو) / tg (وسم).
    public var field: String {
        if key.hasPrefix("st:") { return "st" }
        if key.hasPrefix("tg:") { return "tg" }
        return String(key.split(separator: "=", maxSplits: 1).first ?? "")
    }
}

/// ممثلة من مكتبتك بإشارتها وصفاتها (لـ«تشبه فلانة»).
public struct TasteAnchor: Sendable {
    public let id, name: String
    public let signal: Double
    public let feats: Features
}

public struct TasteModel: Sendable {
    public var traits: [String: TasteTrait] = [:]
    /// إشارة كل ممثلة في مكتبتك (−1..+1).
    public var signals: [String: Double] = [:]
    public var anchors: [TasteAnchor] = []
    /// أقوى صفة محبوبة في كل حقل (لخصم «أغلب مفضلاتك شقراوات وهي لا»).
    public var topByField: [String: TasteTrait] = [:]
    /// متوسط تقييمك لأعمال كل استوديو («st:<اسم>»).
    public var studioAvg: [String: Double] = [:]
    public var ratedMean = 3.5, workMean = 3.5
    public var performersUsed = 0, worksUsed = 0, liked = 0, disliked = 0
    public init() {}
    /// يكفي للحكم: 3 ممثلات لهن إشارة، أو 6 أعمال مقيّمة/مشاهدة.
    public var sufficient: Bool { performersUsed >= 3 || worksUsed >= 6 }
    public var likes: [TasteTrait] {
        traits.values.filter { $0.weight >= 0.25 && $0.n >= 2 }
            .sorted { ($0.weight * tasteSupport($0.n), $1.key) > ($1.weight * tasteSupport($1.n), $0.key) }
    }
    public var dislikes: [TasteTrait] {
        traits.values.filter { $0.weight <= -0.15 && $0.n >= 2 }
            .sorted { ($0.weight * tasteSupport($0.n), $0.key) < ($1.weight * tasteSupport($1.n), $1.key) }
    }
}

func tasteSupport(_ n: Int) -> Double { min(1, Double(n) / 4) }

/// صفات الاكتشاف (قيمة واحدة لكل ممثلة في كل حقل).
public let discoverFields = ["ethnicity", "hair_color", "eye_color", "breast_type", "country", "tattoos", "piercings", "height", "cup", "sage"]
let discoverFieldWeight: [String: Double] = ["ethnicity": 1.2, "hair_color": 1.0, "eye_color": 0.4, "breast_type": 0.7, "country": 0.5,
                                             "tattoos": 0.5, "piercings": 0.3, "height": 0.6, "cup": 0.6, "sage": 0.8]

public func heightBand(_ h: Double) -> String { h < 155 ? "<155" : h < 162 ? "155–161" : h < 168 ? "162–167" : h < 174 ? "168–173" : "174+" }
public func cupBand(_ c: Double) -> String { c < 2.5 ? "S" : c < 4 ? "M" : "L" }
public func ageBand(_ a: Int) -> String { a <= 21 ? "18–21" : a <= 25 ? "22–25" : a <= 30 ? "26–30" : a <= 35 ? "31–35" : "36+" }

/// العمر في المشاهد: منتصف المسيرة (أو العمر الحالي بلا مسيرة معروفة). nil إن لم تُعرف سنة الميلاد أو كانت أقل من 18.
public func sceneAge(birth: String, careerStart: Int?, careerEnd: Int?, workYears: [Int] = [], now: Date = Date()) -> Int? {
    guard birth.count >= 4, let by = Int(birth.prefix(4)), by > 1900 else { return nil }
    let ny = ymd(now).0
    let ages = workYears.filter { $0 >= by + 18 && $0 <= ny }.map { $0 - by }.sorted()
    if !ages.isEmpty { return ages[ages.count / 2] }
    if let cs = careerStart, cs >= by + 18, cs <= ny {
        let end = min(ny, careerEnd.map { max(cs, $0) } ?? ny)
        return (cs + end) / 2 - by
    }
    guard let a = sdAge(birth, now: now).age, a >= 18 else { return nil }
    return a
}

/// بيانات إضافية للمرشحة (من سجلها): استوديوهاتها ووسوم مشاهدها ونهاية مسيرتها.
public struct CandExtra: Sendable, Hashable {
    public var studios: [String] = []
    public var tags: [String] = []
    public var careerEnd: Int?
    public var aliases: [String] = []
    public init(studios: [String] = [], tags: [String] = [], careerEnd: Int? = nil, aliases: [String] = []) {
        self.studios = studios; self.tags = tags; self.careerEnd = careerEnd; self.aliases = aliases
    }
}

/// من سجل StashDB (أو ThePornDB بصيغته): «studios» (PerformerStudio) أو «_st» المحفوظة، و«_tg» وسوم مشاهدها.
public func candExtraOf(_ a: JSONObject) -> CandExtra {
    var x = CandExtra()
    let ps = (a["studios"]?.array ?? []).compactMap { $0.object }
        .sorted { ($0["scene_count"]?.number ?? 0) > ($1["scene_count"]?.number ?? 0) }
        .compactMap { $0["studio"]?["name"]?.text }.filter { !$0.isEmpty }
    x.studios = Array((ps.isEmpty ? (a["_st"]?.array ?? []).map(\.text).filter { !$0.isEmpty } : ps).prefix(8))
    x.tags = Array((a["_tg"]?.array ?? []).map(\.text).filter { !$0.isEmpty }.prefix(12))
    if let e = a["career_end_year"]?.int, e > 1900 { x.careerEnd = e }
    x.aliases = (a["aliases"]?.array ?? []).map(\.text).filter { !$0.isEmpty }
    return x
}

/// مفاتيح الصفات الثابتة (attr + نطاقات الطول والصدر والعمر بالمشاهد) لممثلة أو مرشحة.
public func discoverTraitKeys(_ f: Features, sceneAge sa: Int?) -> [String: Double] {
    var out: [String: Double] = [:]
    for k in ["ethnicity", "hair_color", "eye_color", "breast_type", "country", "tattoos", "piercings"] {
        if let v = f[k]?.str, !v.isEmpty { out["\(k)=\(v)"] = 1 }
    }
    if let h = f["height"]?.num, h >= 120, h <= 215 { out["height=\(heightBand(h))"] = 1 }
    if let c = f["cup"]?.num, c > 0 { out["cup=\(cupBand(c))"] = 1 }
    if let a = sa, a >= 18 { out["sage=\(ageBand(a))"] = 1 }
    return out
}

/// اسم عربي للبلد (رمز ISO من حرفين)، وإلا الرمز نفسه.
public func countryNameAr(_ code: String) -> String {
    let c = code.trimmingCharacters(in: .whitespaces).uppercased()
    guard c.count == 2 else { return code }
    return Locale(identifier: "ar").localizedString(forRegionCode: c) ?? c
}

/// اسم مقروء لصفة في بطاقة «ذوقك».
public func tasteTraitLabel(_ key: String) -> String {
    let parts = key.split(separator: "=", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return key }
    let (k, v) = (parts[0], parts[1])
    switch k {
    case "height": return "الطول \(v) سم"
    case "cup": return v == "S" ? "صدر صغير" : v == "M" ? "صدر متوسط" : "صدر كبير"
    case "sage": return "أعمارهن بالمشاهد \(v)"
    case "country": return "من \(countryNameAr(v))"
    case "hair_color": return "شعر \(attrLabel(k, v))"
    case "eye_color": return "عيون \(attrLabel(k, v))"
    case "breast_type": return "صدر \(attrLabel(k, v))"
    default: return attrLabel(k, v)
    }
}

/// جملة السبب بلهجة خليجية («تحب الشقراوات»…). [label] للاستوديو/الوسم.
func likePhrase(_ key: String, _ label: String, studioHigh: Bool) -> String {
    if key.hasPrefix("st:") { return studioHigh ? "تقيّم أعمال \(label) عالي" : "تتابع أعمال \(label) كثير" }
    if key.hasPrefix("tg:") { return "تحب مشاهد «\(label)»" }
    let parts = key.split(separator: "=", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return "تحب \(label)" }
    let (k, v) = (parts[0], parts[1])
    let hair = ["BLONDE": "الشقراوات", "BRUNETTE": "صاحبات الشعر البني", "BLACK": "صاحبات الشعر الأسود", "RED": "صاحبات الشعر الأحمر", "AUBURN": "صاحبات الشعر الكستنائي"]
    let eth = ["CAUCASIAN": "القوقازيات", "LATIN": "اللاتينيات", "BLACK": "السمراوات", "ASIAN": "الآسيويات", "INDIAN": "الهنديات", "MIDDLE_EASTERN": "الشرق أوسطيات", "MIXED": "المختلطات"]
    switch k {
    case "hair_color": return "تحب " + (hair[v] ?? "الشعر \(attrLabel(k, v))")
    case "ethnicity": return "تحب " + (eth[v] ?? attrLabel(k, v))
    case "eye_color": return "تحب العيون ال\(attrLabel(k, v))"
    case "breast_type": return v == "NATURAL" ? "تحب الصدر الطبيعي" : "تحب الصدر المعزّز"
    case "tattoos": return v == "no" ? "تحب اللي بدون وشوم" : "ما تمانع الوشوم"
    case "piercings": return v == "no" ? "تحب اللي بدون ثقوب" : "ما تمانع الثقوب"
    case "country": return "تحب ممثلات \(countryNameAr(v))"
    case "height": return "تحب الطول \(v) سم"
    case "cup": return v == "S" ? "تحب الصدر الصغير" : v == "M" ? "تحب الصدر المتوسط" : "تحب الصدر الكبير"
    case "sage": return "تحب اللي أعمارهن \(v) بالمشاهد"
    default: return "تحب \(label)"
    }
}

/// متوسط التقييمات مقيّدًا (حتى لا يصير «عالي» كل شيء عند من يقيّم الكل 5).
func clampedMean(_ xs: [Double]) -> Double { xs.isEmpty ? 3.5 : min(4.2, max(2.5, xs.reduce(0, +) / Double(xs.count))) }

/// يبني ملف ذوقك الصريح من مكتبتك.
public func buildTasteModel(_ i: TasteInputs) -> TasteModel {
    var m = TasteModel()
    let now = i.now.timeIntervalSince1970
    let lib = i.performers.filter { !minorRec($0.raw, now: i.now) }
    let allowed = Set(lib.map(\.id))
    let works = i.works.filter { g in !g.who.isEmpty && g.who.allSatisfy { allowed.contains($0.id) } }
    m.ratedMean = clampedMean(lib.map(\.rating).filter { $0 > 0 })
    m.workMean = clampedMean(works.map(\.stars).filter { $0 > 0 })

    // سجل المشغّل: كمّلت / تخطيت (لكل عمل ولكل ممثلة)
    var doneW: [String: Int] = [:], skipW: [String: Int] = [:], doneP: [String: Int] = [:], skipP: [String: Int] = [:]
    for h in i.history {
        let skip = h.skipped(now: now)
        guard h.done || skip else { continue }
        if let k = h.workKey, !k.isEmpty { if h.done { doneW[k, default: 0] += 1 } else { skipW[k, default: 0] += 1 } }
        for p in Set(h.performerIds) where allowed.contains(p) { if h.done { doneP[p, default: 0] += 1 } else { skipP[p, default: 0] += 1 } }
    }

    var pos: [String: Double] = [:], neg: [String: Double] = [:], cnt: [String: Int] = [:], label: [String: String] = [:]
    func add(_ k: String, _ v: Double, _ l: String) {
        guard v != 0, v.isFinite else { return }
        if v > 0 { pos[k, default: 0] += v } else { neg[k, default: 0] += -v }
        cnt[k, default: 0] += 1
        if label[k] == nil { label[k] = l }
    }

    // الأعمال: تقييمك ⇒ أقوى إشارة؛ مشاهدة/مفضلة/مقطع عجبك ⇒ موجبة؛ تخطّي ⇒ سالبة
    var studioR: [String: [Double]] = [:]
    var worksByP: [String: [WorkGroup]] = [:]
    for g in works {
        for p in g.who { worksByP[p.id, default: []].append(g) }
        var s = 0.0
        if g.stars > 0 { s = (g.stars - m.workMean) / 1.5 }
        else {
            if g.seen { s += 0.3 }
            if g.fav { s += 0.6 }
            if g.q { s += 0.1 }
        }
        s += 0.2 * Double(min(2, doneW[g.key] ?? 0))
        s -= 0.4 * Double(min(2, skipW[g.key] ?? 0))
        if i.clipLiked.contains(g.key) { s += 0.4 }
        s = min(1, max(-1, s))
        let studio = g.s.trimmingCharacters(in: .whitespaces)
        if !studio.isEmpty && g.r > 0 { studioR["st:" + norm(studio), default: []].append(g.stars) }
        guard s != 0 else { continue }
        m.worksUsed += 1
        if !studio.isEmpty { add("st:" + norm(studio), s, studio) }
        for t in g.tg.prefix(10) {
            let tt = t.trimmingCharacters(in: .whitespaces)
            if !tt.isEmpty { add("tg:" + norm(tt), s * 0.7, tt) }
        }
    }
    m.studioAvg = studioR.mapValues { $0.reduce(0, +) / Double($0.count) }
    for (k, v) in i.clipAff where k.hasPrefix("st:") && v != 0 { add(k, 0.25 * min(2, max(-2, v)), label[k] ?? String(k.dropFirst(3))) }

    // الممثلات
    let playedBy = playedBonus(i.played, now: i.now)
    for p in lib {
        var s = 0.0
        if p.rating > 0 { s += (p.rating - m.ratedMean) / 1.5 }
        if p.fav { s += p.rating > 0 ? 0.25 : 0.6 }
        switch p.tier.uppercased() { case "S": s += 0.3; case "A": s += 0.15; case "C": s -= 0.15; case "D": s -= 0.3; default: break }
        let mine = worksByP[p.id] ?? []
        let rated = mine.map(\.stars).filter { $0 > 0 }
        if !rated.isEmpty { s += 0.3 * (rated.reduce(0, +) / Double(rated.count) - m.workMean) / 1.5 }
        s += min(0.25, 0.05 * Double(mine.filter(\.seen).count))
        s += min(0.2, 0.05 * Double(doneP[p.id] ?? 0))
        s -= min(0.4, 0.1 * Double(skipP[p.id] ?? 0))
        if let a = i.clipAff["pf:\(p.id)"] { s += 0.15 * min(2, max(-2, a)) }
        // اللي شغّله من المواقع: نصف الأثر لمن قيّمها، وما يقلب رأيه من تحب إلى ما تحب
        if let b = playedBy[p.id] { let n = s + (p.rating > 0 ? b / 2 : b); s = s != 0 && n * s < 0 ? 0 : n }
        s = min(1, max(-1, s))
        guard abs(s) >= 0.05 else { continue }
        m.signals[p.id] = s
        m.performersUsed += 1
        if s >= 0.3 { m.liked += 1 } else if s <= -0.2 { m.disliked += 1 }
        let f = i.feats[p.id] ?? [:]
        let years = mine.compactMap { Int($0.y) }
        let sa = sceneAge(birth: p.birth, careerStart: f["career_start_year"]?.num.map { Int($0) }, careerEnd: f["career_end_year"]?.num.map { Int($0) }, workYears: years, now: i.now)
        for (k, st) in discoverTraitKeys(f, sceneAge: sa) { add(k, s * st, tasteTraitLabel(k)) }
        if !f.isEmpty && abs(s) >= 0.3 { m.anchors.append(TasteAnchor(id: p.id, name: p.name, signal: s, feats: f)) }
    }
    m.anchors = Array(m.anchors.sorted { (abs($0.signal), $1.id) > (abs($1.signal), $0.id) }.prefix(60))

    for (k, n) in cnt {
        let p = pos[k] ?? 0, q = neg[k] ?? 0
        let w = (p - q) / (p + q + 2)
        m.traits[k] = TasteTrait(key: k, label: label[k] ?? k, weight: w, n: n, pos: p, neg: q)
    }
    for t in m.traits.values where t.weight > 0 && t.n >= 2 && t.field != "st" && t.field != "tg" {
        if let o = m.topByField[t.field], (o.weight, t.key) >= (t.weight, o.key) { continue }
        m.topByField[t.field] = t
    }
    return m
}

/// تقييم مرشحة واحدة مقابل ذوقك، مع السبب بالخليجي والتنبيهات.
public func discoverScore(_ c: RecCand, feats f: Features, extra x: CandExtra, model: TasteModel,
                          seeds: [String: (name: String, signal: Double)], feedback: [String: Double] = [:], now: Date = Date()) -> Scored {
    struct Part { let w: Double; let v: Double; let phrase: String?; let kind: Int }
    var parts: [Part] = [], warns: [String] = []
    let sa = sceneAge(birth: c.birth, careerStart: c.careerStart ?? f["career_start_year"]?.num.map { Int($0) }, careerEnd: x.careerEnd, now: now)
    let keys = discoverTraitKeys(f, sceneAge: sa)
    for field in discoverFields {
        guard let key = keys.keys.first(where: { $0.hasPrefix(field + "=") }) else { continue }
        let fw = discoverFieldWeight[field] ?? 0.5
        if let t = model.traits[key] {
            parts.append(Part(w: fw, v: t.weight, phrase: t.weight >= 0.3 && t.n >= 2 ? likePhrase(key, t.label, studioHigh: false) : nil, kind: 0))
            if t.weight <= -0.2 && t.n >= 2 { warns.append("\(tasteTraitLabel(key)) — غالبًا تقيّمها أقل") }
        } else if let top = model.topByField[field], top.weight >= 0.4 {
            parts.append(Part(w: fw, v: -0.25 * top.weight, phrase: nil, kind: 0))
        }
    }
    // الاستوديوهات والوسوم: مزيج موزون بترتيبها عندها
    func group(_ prefix: String, _ names: [String], _ fw: Double) {
        var known: [(TasteTrait, Double)] = []
        for (i, n) in names.enumerated() { if let t = model.traits[prefix + norm(n)] { known.append((t, 1 / Double(i + 1))) } }
        guard !known.isEmpty else { return }
        let tot = known.reduce(0) { $0 + $1.1 }
        let v = known.reduce(0) { $0 + $1.0.weight * $1.1 } / tot
        let best = known.max { ($0.0.weight * $0.1, $1.0.key) < ($1.0.weight * $1.1, $0.0.key) }!.0
        let high = prefix == "st:" && (model.studioAvg[best.key] ?? 0) >= model.workMean + 0.4
        parts.append(Part(w: fw, v: v, phrase: best.weight >= 0.3 && best.n >= 2 ? likePhrase(best.key, best.label, studioHigh: high) : nil, kind: 0))
        if v <= -0.2, let worst = known.min(by: { $0.0.weight < $1.0.weight })?.0 {
            warns.append(prefix == "st:" ? "أغلب أعمالها مع \(worst.label) — وتقيّمها أقل" : "مشاهدها فيها «\(worst.label)» — غالبًا تقيّمها أقل")
        }
    }
    group("st:", x.studios, 1.0)
    group("tg:", x.tags, 0.8)
    // اشتغلت مع مفضلاتك
    var partners: [(name: String, signal: Double)] = []
    var seenNames = Set<String>()
    for s in c.withSeeds.sorted() { if let p = seeds[s], seenNames.insert(p.name).inserted { partners.append(p) } }
    partners.sort { ($0.signal, $1.name) > ($1.signal, $0.name) }
    let good = partners.filter { $0.signal >= 0.2 }
    if let top = good.first {
        parts.append(Part(w: 1.2, v: min(1, top.signal + 0.1 * Double(good.count - 1)),
                          phrase: "اشتغلت مع \(good.prefix(2).map { $0.name }.joined(separator: " و")) من مفضلاتك", kind: 1))
    }
    // تشبه ممثلات تحبهن (من الصفات الموثّقة فقط)
    if f.count >= 2 && !model.anchors.isEmpty {
        let sims = model.anchors.map { ($0, pairSimilarity(f, $0.feats)) }.filter { $0.1.evidence >= 2.5 }
        let liked = sims.filter { $0.0.signal >= 0.4 && $0.1.match >= 0.78 }.sorted { ($0.1.match * $0.0.signal, $1.0.id) > ($1.1.match * $1.0.signal, $0.0.id) }
        if let a = liked.first {
            parts.append(Part(w: 0.8, v: (a.1.match - 0.5) * 2 * a.0.signal, phrase: "تشبه " + liked.prefix(2).map { $0.0.name }.joined(separator: " و"), kind: 2))
        }
        if let d = sims.filter({ $0.0.signal <= -0.3 && $0.1.match >= 0.85 }).max(by: { $0.1.match < $1.1.match }) {
            parts.append(Part(w: 0.5, v: -0.6, phrase: nil, kind: 0))
            warns.append("تشبه \(d.0.name) اللي قيّمتها منخفض")
        }
    }
    // تعلّم من إضافاتك وإخفاءاتك السابقة
    var adj = 0.0
    for (k, v) in f { if let s = v.str { adj += feedback["\(k)=\(s)"] ?? 0 } }
    if adj != 0 { parts.append(Part(w: 0.6, v: min(1, max(-1, adj)), phrase: nil, kind: 0)) }

    let wsum = parts.reduce(0) { $0 + $1.w }
    let raw = wsum == 0 ? 0 : parts.reduce(0) { $0 + $1.w * $1.v } / max(wsum, 3)
    let match = wsum == 0 || !model.sufficient ? -1 : 0.5 + 0.5 * tanh(2 * raw)
    let heads = parts.filter { $0.kind == 0 && $0.phrase != nil && $0.v > 0 }.sorted { $0.w * $0.v > $1.w * $1.v }.compactMap(\.phrase)
    var why: [String] = []
    if let a = heads.first { why.append("لأنك " + a + (heads.count > 1 ? " و" + heads[1] : "")) }
    for p in parts where p.kind != 0 { if let t = p.phrase, p.v > 0 { why.append(t) } }
    if why.isEmpty { why = c.reasons.isEmpty ? [c.id.hasPrefix("tp:") ? "وجه جديد من ThePornDB" : "وجه جديد من StashDB"] : c.reasons }
    let pop = c.scenes.map { min(1, log(1 + Double($0)) / log(400)) } ?? 0
    let score = (match < 0 ? 0.3 + 0.2 * c.score : match) + 0.04 * pop
    return Scored(c: c, score: score, confidence: min(1, wsum / 5), why: why, diff: warns, match: match)
}

/// يحذف من فيها حروف يابانية (قاعدة البيت: لا محتوى ياباني).
public func looksJapanese(_ s: String) -> Bool { s.range(of: #"[\u3040-\u30ff]"#, options: .regularExpression) != nil }

/// ترتيب «اكتشف»: يستبعد مكتبتك ومن أخفيتهن والقاصرات (تاريخ ناقص/غير مقروء = مستبعدة)، ثم يقيّم كل مرشحة بذوقك.
public func discoverRank(pool: [RecCand], lib: [Performer], model: TasteModel, feats: [String: Features], extra: [String: CandExtra],
                         feedback: [String: Double] = [:], hidden: Set<String> = [], now: Date = Date()) -> [Scored] {
    let ranked = rankRecs(pool, lib, hidden: hidden).filter { c in
        adultOk(["birth": .string(c.birth)], now: now) && !looksJapanese(c.name) && !(extra[c.id]?.aliases ?? []).contains(where: looksJapanese)
    }
    var seeds: [String: (name: String, signal: Double)] = [:]
    for p in lib where !p.isMinor {
        let s = model.signals[p.id] ?? (p.fav ? 0.5 : 0)
        for k in [p.id] + p.stashIds + p.pdbIds.map({ "tp:" + $0 }) { seeds[k] = (p.name, s) }
    }
    let out = ranked.map { discoverScore($0, feats: feats[$0.id] ?? [:], extra: extra[$0.id] ?? CandExtra(), model: model, seeds: seeds, feedback: feedback, now: now) }
        .sorted { ($0.score, $1.id) > ($1.score, $0.id) }
    return diversify(out, feats: feats)
}

/// قسم «من 18 إلى 21»: تاريخ ميلاد كامل فقط والعمر اليوم بين 18 و21 (الناقص أو المجهول مستبعد، ولا أقل من 18 أبدًا).
public func discoverYoung(_ l: [Scored], now: Date = Date()) -> [Scored] {
    l.filter { verifiedYoungAdult($0.c.birth, now: now) != nil }
}
