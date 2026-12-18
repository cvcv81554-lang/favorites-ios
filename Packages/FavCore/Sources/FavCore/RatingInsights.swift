import Foundation

// نظام التقييم 2.0 — المراحل 4 إلى 7 (المنطق): درجة الثقة، مراجعة التقييمات، الجلسات، المقارنات (Bradley-Terry)،
// الفترات، تحليلات الأعمال، الإحصائيات، وحمض الذوق للمعايير. ولا شي هنا يغيّر تقييم تلقائيًا.

// MARK: - درجة الثقة (0…100)

public struct RatingConfidence: Sendable, Equatable {
    public var score: Int
    public var reasons: [String]
    public init(score: Int, reasons: [String]) { self.score = score; self.reasons = reasons }
    public var level: String {
        score >= 90 ? "عالية جدًا" : score >= 75 ? "عالية" : score >= 50 ? "متوسطة" : score >= 25 ? "منخفضة" : "تحتاج تقييم"
    }
}

/// كم نقدر نثق بتقييمك لها. ما تأثر على النجوم.
/// العوامل: اكتمال المعايير (40)، أعمالها المقيّمة (15) والمشاهدة (10)، المقارنات (10)، حداثة التقييم (15)، رأيك بنفسك (±10)،
/// وتنقص مع التناقض (المقارنات تخالف النجوم) أو تقييم عام يدوي بعيد عن المعايير.
public func ratingConfidenceScore(_ p: Performer, works: [WorkGroup], comparisons: Int, contradiction: Bool, now: Int64 = nowMs()) -> RatingConfidence {
    var reasons: [String] = []
    guard p.rating > 0 || p.ratedCriteriaCount > 0 else { return RatingConfidence(score: 0, reasons: ["ما قيّمتها للحين"]) }
    var s = 0.0
    let n = p.ratedCriteriaCount
    if n == 0 { s += 8; reasons.append("قيّمتها بالنجوم بس، بدون معايير") }
    else {
        s += 40 * min(1, Double(n) / 16)
        if n < 16 { reasons.append("باقي \(16 - n) معايير ما قيّمتها") }
    }
    let mine = works.filter { $0.who.contains { $0.id == p.id } }
    let rated = mine.filter { $0.stars > 0 }.count, seen = mine.filter(\.seen).count
    s += 15 * min(1, Double(rated) / 5)
    s += 10 * min(1, Double(seen) / 10)
    if rated == 0 { reasons.append("ما قيّمت ولا عمل من أعمالها") } else if rated < 3 { reasons.append("ما قيّمت إلا \(rated) \(rated == 1 ? "عمل" : "أعمال") من أعمالها") }
    s += 10 * min(1, Double(comparisons) / 6)
    if comparisons == 0 { reasons.append("ما قارنتها بغيرها") }
    let last = p.ratingUpdated > 0 ? p.ratingUpdated : p.updated
    let days = last > 0 ? Double(now - last) / 86_400_000 : 9999
    if days < 180 { s += 15 } else if days < 365 { s += 10 } else if days < 730 { s += 5; reasons.append("آخر تقييم لك قبل أكثر من سنة") } else { reasons.append("آخر تقييم لك قبل أكثر من سنتين") }
    switch p.raw["rconf"]?.int ?? 0 {
    case 3: s += 10
    case 1: s -= 10; reasons.append("علّمت إنك مو متأكد من تقييمها")
    default: break
    }
    if contradiction { s -= 15; reasons.append("نتائج المقارنات تختلف عن تقييمك") }
    if p.ratingIsManual, let m = p.criteriaMean, abs(m - p.rating) >= 1 { s -= 10; reasons.append("تقييمها العام (\(p.rating.formatted())) بعيد عن متوسط معاييرها (\(m.formatted()))") }
    return RatingConfidence(score: Int(max(0, min(100, s)).rounded()), reasons: reasons)
}

// MARK: - المقارنات الثنائية

public enum CompareResult: String, Sendable, Codable { case a, b, tie, unsure }

public struct Comparison: Sendable, Equatable, Codable {
    public var id: String
    public var a: String, b: String
    /// المعيار، أو "all" للعام.
    public var k: String
    public var r: CompareResult
    public var t: Int64
    public init(id: String, a: String, b: String, k: String, r: CompareResult, t: Int64) { self.id = id; self.a = a; self.b = b; self.k = k; self.r = r; self.t = t }
    init?(json: JSONValue) {
        guard let o = json.object, let id = o["id"]?.string, let a = o["a"]?.string, let b = o["b"]?.string,
              let r = CompareResult(rawValue: o["r"]?.string ?? "") else { return nil }
        self.id = id; self.a = a; self.b = b; k = o["k"]?.string ?? "all"; self.r = r; t = Int64(o["t"]?.number ?? 0)
    }
    public var json: JSONValue { .object(["id": .string(id), "a": .string(a), "b": .string(b), "k": .string(k), "r": .string(r.rawValue), "t": .int(t)]) }
}

public func comparisons(_ v: JSONValue?) -> [Comparison] { (v?.array ?? []).compactMap(Comparison.init(json:)) }

/// ترتيب Bradley-Terry من سجل المقارنات (التعادل = نص فوز لكل وحدة، «ما أقدر أحدد» ما تنحسب).
/// مستقل عن النجوم، ونفس السجل يعطي نفس الترتيب دايم (ما يتأثر بترتيب المقارنات).
/// يرجع قوة لكل ممثلة (المتوسط 1). فيه مقارنة افتراضية خفيفة مع «متوسط» لكل وحدة عشان اللي ما خسرت أبدًا ما تطير.
public func bradleyTerry(_ cmp: [Comparison], criterion: String = "all", iterations: Int = 200) -> [String: Double] {
    let l = cmp.filter { $0.k == criterion && $0.r != .unsure && $0.a != $0.b }
    guard !l.isEmpty else { return [:] }
    var ids = Set<String>(); for c in l { ids.insert(c.a); ids.insert(c.b) }
    var wins: [String: Double] = [:], games: [String: [String: Double]] = [:]
    for c in l {
        let wa: Double = c.r == .a ? 1 : c.r == .tie ? 0.5 : 0
        wins[c.a, default: 0] += wa; wins[c.b, default: 0] += 1 - wa
        games[c.a, default: [:]][c.b, default: 0] += 1; games[c.b, default: [:]][c.a, default: 0] += 1
    }
    var p = Dictionary(uniqueKeysWithValues: ids.map { ($0, 1.0) })
    let prior = 0.5   // نص فوز ونص خسارة مع «المتوسط» (قوته 1)
    for _ in 0..<iterations {
        var next: [String: Double] = [:]
        for i in ids {
            let w = (wins[i] ?? 0) + prior
            var den = prior * 2 / (p[i]! + 1)
            for (j, n) in games[i] ?? [:] { den += n / (p[i]! + p[j]!) }
            next[i] = w / max(den, 1e-9)
        }
        // تطبيع: المتوسط الهندسي = 1
        let lg = next.values.map { log($0) }.reduce(0, +) / Double(next.count)
        let g = exp(lg)
        var delta = 0.0
        for (k, v) in next { let nv = v / g; delta = max(delta, abs(nv - p[k]!)); p[k] = nv }
        if delta < 1e-7 { break }
    }
    return p
}

/// تناقض بين النجوم والمقارنات: تخسر غالبًا قدام ممثلات تقييمهن أقل (أو تفوز على اللي أعلى منها).
public struct RatingContradiction: Sendable, Equatable {
    public var id: String
    /// +1 النجوم أعلى من اختياراتك، −1 أقل.
    public var direction: Int
    public var count: Int
    public var text: String
}

public func contradictions(_ cmp: [Comparison], ratings: [String: Double], minCount: Int = 3) -> [String: RatingContradiction] {
    var lossLow: [String: (n: Int, of: Int)] = [:], winHigh: [String: (n: Int, of: Int)] = [:]
    for c in cmp where c.k == "all" && c.r != .unsure && c.r != .tie {
        let ra = ratings[c.a] ?? 0, rb = ratings[c.b] ?? 0
        guard ra > 0, rb > 0 else { continue }
        let winner = c.r == .a ? c.a : c.b, loser = c.r == .a ? c.b : c.a
        let rw = ratings[winner]!, rl = ratings[loser]!
        // الخاسرة تقييمها أعلى بنص نجمة وأكثر
        if rl >= rw + 0.5 { lossLow[loser, default: (0, 0)].n += 1; winHigh[winner, default: (0, 0)].n += 1 }
        for x in [c.a, c.b] {
            let other = x == c.a ? c.b : c.a
            if (ratings[x] ?? 0) >= (ratings[other] ?? 0) + 0.5 { lossLow[x, default: (0, 0)].of += 1 }
            if (ratings[x] ?? 0) + 0.5 <= (ratings[other] ?? 0) { winHigh[x, default: (0, 0)].of += 1 }
        }
    }
    var out: [String: RatingContradiction] = [:]
    for (id, v) in lossLow where v.n >= minCount && Double(v.n) / Double(max(1, v.of)) >= 0.6 {
        out[id] = RatingContradiction(id: id, direction: 1, count: v.n, text: "تقييمها أعلى من اللي تختاره: خسرت \(v.n) مرات قدام ممثلات تقييمهن أقل")
    }
    for (id, v) in winHigh where v.n >= minCount && Double(v.n) / Double(max(1, v.of)) >= 0.6 && out[id] == nil {
        out[id] = RatingContradiction(id: id, direction: -1, count: v.n, text: "تقييمها أقل من اللي تختاره: فازت \(v.n) مرات على ممثلات تقييمهن أعلى")
    }
    return out
}

public enum CompareMode: String, Sendable, CaseIterable, Identifiable {
    case general, criterion, favorites, close, unrated, era, random
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .general: return "مقارنة عامة"
        case .criterion: return "حسب معيار"
        case .favorites: return "بين المفضلات"
        case .close: return "المتقاربات بالتقييم"
        case .unrated: return "اللي ما قيّمتهن"
        case .era: return "حسب الفترة"
        case .random: return "عشوائية"
        }
    }
}

/// يختار زوج للمقارنة: الأقل مقارنات أول، بدون تكرار نفس الزوج في آخر 60 مقارنة، والطرفين بترتيب عشوائي.
public func pickComparePair<G: RandomNumberGenerator>(_ pool: [Performer], mode: CompareMode, history: [Comparison], criterion: String = "all", using rng: inout G) -> (Performer, Performer)? {
    var l = pool.filter { !$0.isMinor }
    switch mode {
    case .favorites: l = l.filter(\.fav)
    case .unrated: l = l.filter { $0.rating == 0 }
    case .close, .general, .criterion, .era: l = l.filter { $0.rating > 0 || mode == .general }
    case .random: break
    }
    guard l.count >= 2 else { return nil }
    let recent = Set(history.suffix(60).map { [$0.a, $0.b].sorted().joined(separator: "|") })
    var count: [String: Int] = [:]; for c in history where c.k == criterion { count[c.a, default: 0] += 1; count[c.b, default: 0] += 1 }
    let sample = (0..<min(8, l.count)).map { _ in l.randomElement(using: &rng)! }
    let a = mode == .random ? sample[0] : sample.min { (count[$0.id] ?? 0) < (count[$1.id] ?? 0) }!
    var others = l.filter { $0.id != a.id && !recent.contains([a.id, $0.id].sorted().joined(separator: "|")) }
    if mode == .close { others = others.filter { abs($0.rating - a.rating) <= 0.5 } }
    guard !others.isEmpty else { return nil }
    let cand = (0..<min(10, others.count)).map { _ in others.randomElement(using: &rng)! }
    let b = mode == .random ? cand[0] : cand.min { x, y in
        let dx = abs(x.rating - a.rating) + Double(count[x.id] ?? 0) * 0.1, dy = abs(y.rating - a.rating) + Double(count[y.id] ?? 0) * 0.1
        return dx < dy
    }!
    return Bool.random(using: &rng) ? (a, b) : (b, a)
}

// MARK: - تقييم الفترات

public struct EraRating: Sendable, Equatable, Identifiable {
    public var from: Int, to: Int
    public var rating: Double
    public var note: String = ""
    public var t: Int64
    public var id: String { "\(from)-\(to)" }
    public var label: String { from == to ? "\(from)" : "\(from)–\(to)" }
    public init(from: Int, to: Int, rating: Double, note: String = "", t: Int64) { self.from = from; self.to = to; self.rating = rating; self.note = note; self.t = t }
    var json: JSONValue {
        var o: JSONObject = ["f": .int(Int64(from)), "to": .int(Int64(to)), "r": .double(rating), "t": .int(t)]
        if !note.isEmpty { o["n"] = .string(note) }
        return .object(o)
    }
    init?(json: JSONValue) {
        guard let o = json.object, let f = o["f"]?.int, let to = o["to"]?.int, let r = o["r"]?.number else { return nil }
        from = f; self.to = to; rating = r; note = o["n"]?.string ?? ""; t = Int64(o["t"]?.number ?? 0)
    }
}

public extension Performer {
    var eras: [EraRating] { (raw["eras"]?.array ?? []).compactMap(EraRating.init(json:)).sorted { $0.from < $1.from } }
    var pinnedEra: String { raw["eraPin"]?.string ?? "" }
    /// أول سنة يجوز نقيّمها (سنة ما صار عمرها 18 كاملة، مع ميلاد كامل). nil لو الميلاد ناقص.
    var firstAdultYear: Int? {
        guard matches(birth, #"^\d{4}-\d{2}-\d{2}"#), let y = Int(birth.prefix(4)) else { return nil }
        return birth.dropFirst(5).hasPrefix("01-01") ? y + 18 : y + 19
    }
}

/// يضيف/يعدّل تقييم فترة (الفترة لازم كلها بعد ما صار عمرها 18). nil = مرفوض.
public func setEra(_ p: Performer, _ e: EraRating) -> Performer? {
    guard let first = p.firstAdultYear, e.from >= first, e.to >= e.from, e.to <= ymd(Date()).0 + 1 else { return nil }
    var l = p.eras.filter { $0.id != e.id }
    var x = e; x.rating = halfStar(e.rating)
    if x.rating > 0 { l.append(x) }
    l.sort { $0.from < $1.from }
    return p.with(["eras": l.isEmpty ? .null : .array(l.map(\.json))])
}

public func bestEra(_ eras: [EraRating]) -> EraRating? { eras.max { $0.rating != $1.rating ? $0.rating < $1.rating : $0.from > $1.from } }

/// فترات مقترحة من سنوات أعمالها (كل 3 سنوات)، بس من سنة بلوغها.
public func suggestedEras(_ p: Performer) -> [(Int, Int)] {
    guard let first = p.firstAdultYear else { return [] }
    let ys = p.works.compactMap { Int(($0["d"]?.text ?? $0["y"]?.text ?? "").prefix(4)) }.filter { $0 >= first && $0 <= ymd(Date()).0 }
    guard let lo = ys.min(), let hi = ys.max() else { return [] }
    var out: [(Int, Int)] = []
    var y = lo
    while y <= hi { out.append((y, min(hi, y + 2))); y += 3 }
    return out
}

// MARK: - تقييم الممثلة مقابل أعمالها

public struct WorksAnalytics: Sendable {
    public var total = 0, seen = 0, rated = 0, favs = 0
    public var average = 0.0
    /// نسبة اللي أعجبتك (4 نجوم وفوق) من المقيّمة.
    public var likedShare = 0.0
    public var best: [WorkGroup] = [], worst: [WorkGroup] = []
    /// الانحراف المعياري للتقييمات.
    public var spread = 0.0
    public var studios: [(name: String, avg: Double, n: Int)] = []
    public var years: [(year: Int, avg: Double, n: Int)] = []
    public var bestYear: Int?
    public var consistency: String { rated < 3 ? "بيانات قليلة" : spread < 0.6 ? "مرتفع" : spread < 1.1 ? "متوسط" : "منخفض" }
    public init() {}
}

public func worksAnalytics(_ pid: String, _ works: [WorkGroup]) -> WorksAnalytics {
    var a = WorksAnalytics()
    let mine = works.filter { $0.who.contains { $0.id == pid } }
    a.total = mine.count; a.seen = mine.filter(\.seen).count; a.favs = mine.filter(\.fav).count
    let rated = mine.filter { $0.stars > 0 }
    a.rated = rated.count
    guard !rated.isEmpty else { return a }
    let rs = rated.map(\.stars)
    a.average = rs.reduce(0, +) / Double(rs.count)
    a.likedShare = Double(rs.filter { $0 >= 4 }.count) / Double(rs.count)
    a.spread = (rs.map { pow($0 - a.average, 2) }.reduce(0, +) / Double(rs.count)).squareRoot()
    let sorted = rated.sorted { $0.stars != $1.stars ? $0.stars > $1.stars : $0.date > $1.date }
    a.best = Array(sorted.prefix(3)); a.worst = Array(sorted.reversed().prefix(3)).filter { w in !a.best.contains { $0.key == w.key } }
    var st: [String: [Double]] = [:], yr: [Int: [Double]] = [:]
    for g in rated {
        if !g.s.isEmpty { st[g.s, default: []].append(g.stars) }
        if let y = Int(g.date.prefix(4)) { yr[y, default: []].append(g.stars) }
    }
    var studios: [(name: String, avg: Double, n: Int)] = []
    for (k, v) in st where v.count >= 2 {
        let avg: Double = v.reduce(0, +) / Double(v.count)
        studios.append((name: k, avg: avg, n: v.count))
    }
    studios.sort { x, y in x.avg != y.avg ? x.avg > y.avg : x.n > y.n }
    a.studios = studios
    var years: [(year: Int, avg: Double, n: Int)] = []
    for (k, v) in yr {
        let avg: Double = v.reduce(0, +) / Double(v.count)
        years.append((year: k, avg: avg, n: v.count))
    }
    years.sort { x, y in x.year < y.year }
    a.years = years
    var best: (year: Int, avg: Double)?
    for y in years where y.n >= 2 { if best == nil || y.avg > best!.avg || (y.avg == best!.avg && y.year > best!.year) { best = (y.year, y.avg) } }
    a.bestYear = best?.year
    return a
}

// MARK: - مراجعة التقييمات

public struct ReviewSuggestion: Sendable, Identifiable, Equatable {
    public var pid: String
    public var key: String
    public var text: String
    public var id: String { pid + "|" + key }
}

/// اقتراحات المراجعة لممثلة (بدون أي تعديل).
public func reviewSuggestions(_ p: Performer, works: [WorkGroup], confidence: RatingConfidence, contradiction: RatingContradiction?, now: Int64 = nowMs()) -> [ReviewSuggestion] {
    guard p.rating > 0 || p.ratedCriteriaCount > 0, !p.isMinor else { return [] }
    var out: [ReviewSuggestion] = []
    func add(_ k: String, _ t: String) { out.append(ReviewSuggestion(pid: p.id, key: k, text: t)) }
    let n = p.ratedCriteriaCount
    if n > 0 && n < 16 { add("incomplete", "تقييم ناقص: \(n) من 16 معيار") }
    let last = p.ratingUpdated > 0 ? p.ratingUpdated : p.updated
    if last > 0, now - last > 365 * 86_400_000 { add("old", "تقييم قديم: آخر مرة قبل \(max(1, Int((now - last) / (365 * 86_400_000)))) سنة وأكثر") }
    if confidence.score < 50 { add("lowconf", "الثقة بالتقييم \(confidence.level) (\(confidence.score)%)") }
    if let c = contradiction { add("contra", c.text) }
    let mine = works.filter { $0.who.contains { $0.id == p.id } }
    if last > 0 {
        let lastDay = todayStr(Date(timeIntervalSince1970: Double(last) / 1000))
        let fresh = mine.filter { !$0.date.isEmpty && $0.date > lastDay && $0.date <= todayStr() }.count
        if fresh >= 3 { add("newworks", "نزل لها \(fresh) أعمال جديدة من آخر تقييم") }
    }
    let wa = worksAnalytics(p.id, works)
    if wa.rated >= 3, p.rating > 0, abs(wa.average - p.rating) >= 1.5 {
        add("worksgap", "تقييمك لها \(p.rating.formatted())★ ومتوسط تقييمك لأعمالها \(String(format: "%.1f", wa.average))★")
    }
    if p.ratingIsManual, let m = p.criteriaMean, abs(m - p.rating) >= 1 { add("manual", "تقييمها العام يدوي (\(p.rating.formatted())) ومتوسط معاييرها \(m.formatted())") }
    if !matches(p.birth, #"^\d{4}-\d{2}-\d{2}"#) || (p.stashIds.isEmpty && p.pdbIds.isEmpty) { add("info", "معلوماتها ناقصة (تاريخ الميلاد أو الربط بمصدر)") }
    return out
}

// MARK: - الجلسات

public enum SessionKind: String, Sendable, CaseIterable, Identifiable {
    case unrated, incomplete, review, old, lowConfidence, recent, random, criterion, favorites, compare
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .unrated: return "ما قيّمتهن"
        case .incomplete: return "تقييمات ناقصة"
        case .review: return "تحتاج مراجعة"
        case .old: return "تقييمات قديمة"
        case .lowConfidence: return "ثقة منخفضة"
        case .recent: return "أضفتهن مؤخرًا"
        case .random: return "عشوائية"
        case .criterion: return "معيار واحد"
        case .favorites: return "إعادة تقييم المفضلات"
        case .compare: return "جلسة مقارنة"
        }
    }
    public var icon: String {
        switch self {
        case .unrated: return "star.slash"
        case .incomplete: return "circle.lefthalf.filled"
        case .review: return "exclamationmark.bubble"
        case .old: return "clock.arrow.circlepath"
        case .lowConfidence: return "gauge.with.dots.needle.33percent"
        case .recent: return "sparkles"
        case .random: return "shuffle"
        case .criterion: return "slider.horizontal.3"
        case .favorites: return "heart"
        case .compare: return "rectangle.split.2x1"
        }
    }
}

public struct RatingSession: Sendable, Equatable {
    public var id: String
    public var kind: SessionKind
    public var ids: [String]
    public var index = 0
    /// للجلسة «معيار واحد».
    public var criterion = ""
    public var started: Int64
    public var done: [String] = []
    public var title: String { kind == .criterion && !criterion.isEmpty ? "معيار: \(criterionLabel(criterion))" : kind.label }
    public var finished: Bool { index >= ids.count }
    public init(id: String, kind: SessionKind, ids: [String], criterion: String = "", started: Int64) {
        self.id = id; self.kind = kind; self.ids = ids; self.criterion = criterion; self.started = started
    }
    public var json: JSONValue {
        .object(["id": .string(id), "k": .string(kind.rawValue), "ids": .array(ids.map { .string($0) }), "i": .int(Int64(index)),
                 "c": .string(criterion), "t": .int(started), "d": .array(done.map { .string($0) })])
    }
    public init?(json: JSONValue?) {
        guard let o = json?.object, let id = o["id"]?.string, let k = SessionKind(rawValue: o["k"]?.string ?? "") else { return nil }
        self.id = id; kind = k; ids = (o["ids"]?.array ?? []).compactMap { $0.string }; index = o["i"]?.int ?? 0
        criterion = o["c"]?.string ?? ""; started = Int64(o["t"]?.number ?? 0); done = (o["d"]?.array ?? []).compactMap { $0.string }
    }
}

/// يبني قائمة الجلسة. [review]: ممثلات عندها اقتراح مراجعة. [lowConf]: درجتها أقل من 50.
public func buildSession<G: RandomNumberGenerator>(_ kind: SessionKind, lib: [Performer], count: Int, criterion: String = "",
                                                  review: Set<String> = [], lowConf: Set<String> = [], now: Int64 = nowMs(), using rng: inout G) -> [String] {
    let l = lib.filter { !$0.isMinor }
    var pick: [Performer]
    switch kind {
    case .unrated: pick = l.filter { $0.rating == 0 && $0.ratedCriteriaCount == 0 }.shuffled(using: &rng)
    case .incomplete: pick = l.filter { $0.ratedCriteriaCount > 0 && $0.ratedCriteriaCount < 16 }.sorted { $0.ratedCriteriaCount > $1.ratedCriteriaCount }
    case .review: pick = l.filter { review.contains($0.id) }.shuffled(using: &rng)
    case .old: pick = l.filter { p in let t = p.ratingUpdated > 0 ? p.ratingUpdated : p.updated; return p.rating > 0 && t > 0 && now - t > 365 * 86_400_000 }
        .sorted { ($0.ratingUpdated > 0 ? $0.ratingUpdated : $0.updated) < ($1.ratingUpdated > 0 ? $1.ratingUpdated : $1.updated) }
    case .lowConfidence: pick = l.filter { lowConf.contains($0.id) }.shuffled(using: &rng)
    case .recent: pick = l.sorted { $0.added > $1.added }.filter { $0.added > 0 }
    case .random, .compare: pick = l.shuffled(using: &rng)
    case .criterion: pick = l.filter { $0.rating > 0 && ($0.criteriaValues[criterion] ?? $0.bodyValues[criterion] ?? 0) == 0 }.shuffled(using: &rng)
        + l.filter { $0.rating > 0 && ($0.criteriaValues[criterion] ?? $0.bodyValues[criterion] ?? 0) > 0 }.shuffled(using: &rng)
    case .favorites: pick = l.filter(\.fav).shuffled(using: &rng)
    }
    return Array(pick.prefix(max(1, count)).map(\.id))
}

// MARK: - الإحصائيات

public struct RatingStats: Sendable {
    public var rated = 0, unrated = 0, complete = 0
    public var average = 0.0
    /// توزيع النجوم: 0.5…5 ⇒ العدد.
    public var distribution: [Double: Int] = [:]
    public var criterionAverage: [String: Double] = [:]
    public var criterionCount: [String: Int] = [:]
    public var needsReview = 0
    public var comparisons = 0
    /// متوسط التقييمات الجديدة لكل شهر (من السجل).
    public var monthly: [(month: String, avg: Double, n: Int)] = []
    public var improved: [(id: String, delta: Double)] = []
    public var declined: [(id: String, delta: Double)] = []
}

public func ratingStats(_ lib: [Performer], comparisons: Int = 0, needsReview: Int = 0) -> RatingStats {
    var s = RatingStats()
    let l = lib.filter { !$0.isMinor }
    let rated = l.filter { $0.rating > 0 }
    s.rated = rated.count; s.unrated = l.count - rated.count
    s.complete = l.filter { $0.ratedCriteriaCount >= 16 }.count
    s.average = rated.isEmpty ? 0 : rated.map(\.rating).reduce(0, +) / Double(rated.count)
    for p in rated { s.distribution[halfStar(p.rating), default: 0] += 1 }
    var sums: [String: (Double, Int)] = [:]
    for p in l {
        for (k, v) in p.criteriaValues where v > 0 { sums[k, default: (0, 0)].0 += v; sums[k, default: (0, 0)].1 += 1 }
        for (k, v) in p.bodyValues where v > 0 { sums[k, default: (0, 0)].0 += v; sums[k, default: (0, 0)].1 += 1 }
    }
    for (k, v) in sums { s.criterionAverage[k] = v.0 / Double(v.1); s.criterionCount[k] = v.1 }
    s.comparisons = comparisons; s.needsReview = needsReview
    var months: [String: (Double, Int)] = [:]
    var deltas: [(String, Double)] = []
    for p in l {
        let h = p.ratingHistory
        for e in h where e.source != .base && e.rating > 0 {
            let m = String(todayStr(Date(timeIntervalSince1970: Double(e.t) / 1000)).prefix(7))
            months[m, default: (0, 0)].0 += e.rating; months[m, default: (0, 0)].1 += 1
        }
        if let first = h.first(where: { $0.rating > 0 }), let last = h.last, last.rating > 0, h.count >= 2 { deltas.append((p.id, last.rating - first.rating)) }
    }
    var monthly: [(month: String, avg: Double, n: Int)] = []
    for (k, v) in months { let avg: Double = v.0 / Double(v.1); monthly.append((month: k, avg: avg, n: v.1)) }
    monthly.sort { x, y in x.month < y.month }
    s.monthly = monthly
    let up: [(String, Double)] = deltas.filter { $0.1 > 0 }.sorted { x, y in x.1 > y.1 }
    let down: [(String, Double)] = deltas.filter { $0.1 < 0 }.sorted { x, y in x.1 < y.1 }
    s.improved = up.prefix(10).map { x in (id: x.0, delta: x.1) }
    s.declined = down.prefix(10).map { x in (id: x.0, delta: x.1) }
    return s
}

/// قيمة معيار لممثلة (الأساسي أو تفصيل الجسم).
public func criterionValue(_ p: Performer, _ k: String) -> Double { p.criteriaValues[k] ?? p.bodyValues[k] ?? 0 }

// MARK: - حمض الذوق للمعايير

/// ارتباط كل معيار بالتقييم العام (Pearson على الممثلات اللي مقيّم لها المعيار، ≥5). يوضّح أي المعايير «تحرّك» تقييمك.
/// هذا وصف لاختياراتك، مو وزن — طريقة حساب النجوم ما تتغير.
public func criteriaInfluence(_ lib: [Performer], minN: Int = 5) -> [(key: String, r: Double, n: Int)] {
    var out: [(String, Double, Int)] = []
    for k in ratingCriteriaOrder {
        let pts = lib.filter { $0.rating > 0 && !$0.isMinor }.compactMap { p -> (Double, Double)? in let v = criterionValue(p, k); return v > 0 ? (v, p.rating) : nil }
        guard pts.count >= minN else { continue }
        let mx = pts.map(\.0).reduce(0, +) / Double(pts.count), my = pts.map(\.1).reduce(0, +) / Double(pts.count)
        var sxy = 0.0, sxx = 0.0, syy = 0.0
        for (x, y) in pts { sxy += (x - mx) * (y - my); sxx += (x - mx) * (x - mx); syy += (y - my) * (y - my) }
        guard sxx > 0, syy > 0 else { continue }
        out.append((k, sxy / (sxx * syy).squareRoot(), pts.count))
    }
    let sorted: [(String, Double, Int)] = out.sorted { x, y in x.1 > y.1 }
    return sorted.map { x in (key: x.0, r: x.1, n: x.2) }
}

/// أقوى معاييرك عند أعلى [top] ممثلات (متوسط المعيار عندهن مقابل متوسطه عند الكل).
public func topCriteriaTraits(_ lib: [Performer], top: Int = 10) -> [(key: String, topAvg: Double, allAvg: Double)] {
    let rated = lib.filter { $0.rating > 0 && !$0.isMinor }.sorted { $0.rating > $1.rating }
    let best = Array(rated.prefix(top))
    guard best.count >= 3 else { return [] }
    var out: [(String, Double, Double)] = []
    for k in ratingCriteriaOrder {
        let a = best.map { criterionValue($0, k) }.filter { $0 > 0 }, b = rated.map { criterionValue($0, k) }.filter { $0 > 0 }
        guard a.count >= 2, b.count >= 3 else { continue }
        out.append((k, a.reduce(0, +) / Double(a.count), b.reduce(0, +) / Double(b.count)))
    }
    let sorted: [(String, Double, Double)] = out.sorted { x, y in (x.1 - x.2) > (y.1 - y.2) }
    return sorted.map { x in (key: x.0, topAvg: x.1, allAvg: x.2) }
}

/// أقرب ممثلات لها في تقييماتك (المعايير المشتركة ≥4، المسافة المتوسطة).
public func similarByRatings(_ p: Performer, _ lib: [Performer], limit: Int = 5) -> [(id: String, distance: Double, shared: Int)] {
    let mine = ratingCriteriaOrder.reduce(into: [String: Double]()) { $0[$1] = criterionValue(p, $1) }.filter { $0.value > 0 }
    guard mine.count >= 4 else { return [] }
    var out: [(String, Double, Int)] = []
    for o in lib where o.id != p.id && !o.isMinor {
        var d = 0.0, n = 0
        for (k, v) in mine { let x = criterionValue(o, k); if x > 0 { d += abs(x - v); n += 1 } }
        if n >= 4 { out.append((o.id, d / Double(n), n)) }
    }
    let sorted: [(String, Double, Int)] = out.sorted { x, y in x.1 != y.1 ? x.1 < y.1 : x.2 > y.2 }
    return sorted.prefix(limit).map { x in (id: x.0, distance: x.1, shared: x.2) }
}
