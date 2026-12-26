import Foundation

// `fx`: علامة خاصة يحطها على العمل مع التقييم، أكثر من مرة وكل مرة بوقتها (docs/RATING-WORKS.md). مخزن لحاله (kv `fx`)، مو في سجلات
// الممثلات: ما يدخل سجل التغييرات ولا لقطة المكتبة للتلفزيون، والتحديث من المصادر ما يوصله. نفس القواعد في التلفزيون data/Fx.kt ونفس الاختبارات.

public struct FxMarks: Equatable, Sendable {
    /// متى: وقت بالملّي ثانية؛ أو [undated] = ما ندري متى؛ أو سنة (1950…2200) = بهالسنة.
    public static let undated: Int64 = 1
    /// ضغطتين بنفس الوقت (أو على الجهازين لنفس المشاهدة) = وحدة.
    public static let gap: Int64 = 10 * 60_000
    public static let maxEach = 100, maxKeys = 5000
    /// ختم أكبر من كذا خربان: الزيادة عليه تطيّح التطبيق.
    static let top: UInt64 = 1 << 60

    /// مفتاح العمل ← متى ← ختم: موجب = موجودة، سالب = انشالت. ما ينحذف شي، والختم الأكبر يغلب (التعادل: الموجودة).
    public private(set) var marks: [String: [Int64: Int64]] = [:]
    public init() {}

    public init(_ v: JSONValue?) {
        for (k, m) in v?.object ?? [:] where !k.isEmpty && k.count <= 900 {
            var o: [Int64: Int64] = [:]
            for (t, s) in m.object ?? [:] { if let t = Int64(t), t > 0, t.magnitude < Self.top, let s = s.int64, s != 0, s.magnitude < Self.top { o[t] = s } }
            if !o.isEmpty { marks[k] = o }
        }
        cap()
    }
    public var json: JSONValue { .object(marks.mapValues { m in .object(Dictionary(uniqueKeysWithValues: m.map { (String($0.key), JSONValue.int($0.value)) })) }) }

    /// استعملها ولو مرة: قبلها ما ينعرض لها شي.
    public var used: Bool { marks.values.contains { $0.values.contains { $0 > 0 } } }
    public static func dated(_ t: Int64) -> Bool { t > 9_999 }
    private static func wins(_ new: Int64, _ old: Int64?) -> Bool { guard let old else { return true }; return abs(new) != abs(old) ? abs(new) > abs(old) : new > old }

    private func all(_ keys: [String]) -> [Int64: Int64] {
        if keys.count == 1 { return marks[keys[0]] ?? [:] }
        var out: [Int64: Int64] = [:]
        for k in Set(keys) { for (t, s) in marks[k] ?? [:] where Self.wins(s, out[t]) { out[t] = s } }
        return out
    }
    /// كل مرة وحدة، الأقدم أول (اللي بدون وقت قبل الكل).
    public func times(_ keys: [String]) -> [Int64] {
        var out: [Int64] = []
        for t in all(keys).filter({ $0.value > 0 }).keys.sorted() {
            if Self.dated(t), let l = out.last, Self.dated(l), t - l < Self.gap { continue }
            out.append(t)
        }
        return out
    }

    /// false = انحسبت قبل شوي.
    @discardableResult public mutating func add(_ key: String, _ when: Int64, also keys: [String] = [], now: Int64) -> Bool {
        guard !key.isEmpty, when > 0 else { return false }
        let near = times([key] + keys).contains { Self.dated($0) && Self.dated(when) ? abs($0 - when) < Self.gap : $0 == when }
        if near { return false }
        put(key, when, on: true, now)
        // كانت منشالة بمفتاح ثاني لنفس العمل: لازم هالختم أحدث منها
        for k in keys where marks[k]?[when] != nil { put(k, when, on: true, now) }
        cap()
        return true
    }
    /// يشيل المرة من كل مفاتيح العمل، ومعها اللي انحسبت معها وحدة.
    @discardableResult public mutating func remove(_ keys: [String], _ when: Int64, now: Int64) -> Bool {
        var hit = false
        for k in Set(keys) {
            for (t, s) in marks[k] ?? [:] where s > 0 && (t == when || (Self.dated(t) && Self.dated(when) && abs(t - when) < Self.gap)) { put(k, t, on: false, now); hit = true }
        }
        return hit
    }
    /// قال متى شافه بعد ما علّمها: نفس المرة بوقت ثاني.
    public mutating func move(_ keys: [String], from old: Int64, to new: Int64, now: Int64) {
        guard old != new, let key = keys.first(where: { (marks[$0]?[old] ?? 0) > 0 }) else { return }
        remove(keys, old, now: now)
        add(key, new, also: keys, now: now)
    }
    /// عمل اندمج في عمل: مراته معه. يرجّع اللي انضاف (للتراجع).
    @discardableResult public mutating func copy(_ keys: [String], to key: String, now: Int64) -> [Int64] {
        let l = times(keys).filter { (marks[key]?[$0] ?? 0) <= 0 }
        for t in l { put(key, t, on: true, now) }
        return l
    }
    private mutating func put(_ k: String, _ t: Int64, on: Bool, _ now: Int64) {
        let s = max(now, abs(marks[k]?[t] ?? 0) + 1)
        marks[k, default: [:]][t] = on ? s : -s
    }

    @discardableResult public mutating func merge(_ o: FxMarks) -> Bool {
        let before = self
        for (k, m) in o.marks { for (t, s) in m where Self.wins(s, marks[k]?[t]) { marks[k, default: [:]][t] = s } }
        cap()
        return self != before
    }
    /// نفس الحد على الجهازين: آخر ما انلمس يبقى.
    private mutating func cap() {
        for (k, m) in marks where m.count > Self.maxEach {
            marks[k] = Dictionary(uniqueKeysWithValues: m.sorted { abs($0.value) != abs($1.value) ? abs($0.value) > abs($1.value) : $0.key < $1.key }.prefix(Self.maxEach).map { ($0.key, $0.value) })
        }
        guard marks.count > Self.maxKeys else { return }
        func last(_ m: [Int64: Int64]) -> Int64 { m.values.map(abs).max() ?? 0 }
        let keep = marks.map { ($0.key, last($0.value)) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(Self.maxKeys)
        marks = Dictionary(uniqueKeysWithValues: keep.map { ($0.0, marks[$0.0]!) })
    }

    /// وقت المرة الجديدة: انشغل قدامه أو شافه بيوم ⇒ الحين؛ أول مرة لعمل «من زمان» ⇒ سنته أو بدون وقت (ما تدخل هالشهر).
    public static func when(old wo: String, had: [Int64], now: Int64) -> Int64 {
        guard let w = SeenWhen(wo: wo) else { return now }
        let t: Int64
        if case .year(let y) = w { t = Int64(y) } else { t = undated }
        return had.contains(where: { !dated($0) }) ? now : t
    }
}

/// كل المفاتيح اللي ممكن انكتبت بها: مثل [playKeys]، ومفتاح العنوان (قبل ما ينربط العمل بمصدر).
public func fxKeys(_ g: WorkGroup, linked: [String] = []) -> [String] {
    var out = playKeys(g)
    for r in g.refs {
        guard let p = g.who.first(where: { $0.id == r.performerId }), let l = p.raw["works"]?.array, r.index < l.count, let o = l[r.index].object else { continue }
        let k = wKeyOf(o)
        if !out.contains(k) { out.append(k) }
    }
    return out + linked.map(SiteWorks.key)
}

public struct FxRow: Identifiable, Sendable {
    public let g: WorkGroup
    /// الأقدم أول.
    public let times: [Int64]
    /// «كم يثيرك»، 0 = ما قال.
    public var heat = 0.0
    public var id: String { g.key }
    public var last: Int64 { times.last ?? 0 }
}

public enum FxSort: String, CaseIterable, Sendable {
    case most, newest, best, heat
    public var title: String {
        switch self {
        case .most: return "الأكثر"
        case .newest: return "الأحدث"
        case .best: return "الأقوى"
        case .heat: return "كم يثيرك"
        }
    }
}

/// أعماله اللي عليها علامة. كل علامة لعمل واحد، والعمل صف واحد مهما كان عدد ممثلاته. [linked]: صفحات مواقع هي أعمال في المكتبة.
public func fxRows(_ works: [WorkGroup], _ marks: FxMarks, linked: [String: [String]] = [:]) -> [FxRow] {
    let keys = ownersOf(Set(marks.marks.keys), works, linked: linked)
    return works.compactMap { g in keys[g.key].map { FxRow(g: g, times: marks.times($0)) } }.filter { !$0.times.isEmpty }
}

/// كل مفتاح محفوظ ← العمل اللي هو له: عمل ← مفاتيحه الموجودة.
func ownersOf(_ stored: Set<String>, _ works: [WorkGroup], linked: [String: [String]]) -> [String: [String]] {
    var left = stored
    if left.isEmpty { return [:] }
    let shown = works.filter { !$0.who.contains(where: \.isMinor) }
    var keys: [String: [String]] = [:]   // عمل ← مفاتيحه الموجودة
    func claim(_ g: WorkGroup, _ l: [String]) { for k in l where left.remove(k) != nil { keys[g.key, default: []].append(k) } }
    let byKey = Dictionary(shown.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    for k in left { if let g = byKey[k] { claim(g, [k]) } }
    for (k, pages) in linked { if let g = byKey[k] { claim(g, pages.map(SiteWorks.key)) } }
    for g in shown where g.site != nil && !left.isEmpty { claim(g, playKeys(g)) }
    // الباقي انكتب بمفتاح ثاني للعمل: نفتح السجلات. المعرّفات أول، والعنوان آخر شي (ممكن عملين بنفس العنوان)
    if !left.isEmpty { for g in shown where g.site == nil { claim(g, playKeys(g)) } }
    if !left.isEmpty { for g in shown where g.site == nil { claim(g, fxKeys(g)) } }
    return keys
}

public func fxSorted(_ l: [FxRow], _ s: FxSort) -> [FxRow] {
    l.sorted { a, b in
        if s == .heat, a.heat != b.heat { return a.heat > b.heat }
        let n = a.times.count != b.times.count, d = a.last != b.last, r = a.g.stars != b.g.stars
        switch s {
        case .most: if n { return a.times.count > b.times.count }; if d { return a.last > b.last }
        case .newest: if d { return a.last > b.last }; if n { return a.times.count > b.times.count }
        case .best, .heat: if r { return a.g.stars > b.g.stars }; if n { return a.times.count > b.times.count }; if d { return a.last > b.last }
        }
        return a.g.key < b.g.key
    }
}

public struct FxStats: Sendable {
    public var total = 0, works = 0, month = 0
    /// من كل اللي شافه (0…1).
    public var share = 0.0
    /// آخر 12 شهر، القديم أول ("2026-03", العدد).
    public var months: [(key: String, count: Int)] = []
    public var performers: [(p: Performer, count: Int)] = []
    public var tags: [(name: String, count: Int)] = [], studios: [(name: String, count: Int)] = []
    public init() {}
}

/// اللي بدون وقت يدخل في المجموع، وما يدخل في أي شهر.
public func fxStats(_ rows: [FxRow], seen: Int, now: Date = Date(), calendar: Calendar = .current, top: Int = 8) -> FxStats {
    var o = FxStats()
    let rows = rows.filter { !$0.times.isEmpty }
    var byP: [String: (Performer, Int)] = [:], byT: [String: Int] = [:], byS: [String: Int] = [:], byM: [String: Int] = [:], unseen = 0
    for r in rows {
        let n = r.times.count
        o.total += n
        if !r.g.seen { unseen += 1 }
        for p in r.g.who { byP[p.id] = (p, (byP[p.id]?.1 ?? 0) + n) }
        for t in Set(r.g.tg) { byT[t, default: 0] += n }
        if !r.g.s.isEmpty { byS[r.g.s, default: 0] += n }
        for t in r.times where FxMarks.dated(t) { byM[String(PlayHistory.day(t, calendar).prefix(7)), default: 0] += 1 }
    }
    o.works = rows.count
    let all = seen + unseen
    o.share = all > 0 ? min(1, Double(rows.count) / Double(all)) : 0
    var g = Calendar(identifier: .gregorian); g.timeZone = calendar.timeZone
    let c = g.dateComponents([.year, .month], from: now), base = (c.year ?? 2026) * 12 + (c.month ?? 1) - 1
    o.months = (0..<12).map { i in let m = base - 11 + i, k = ymKey(m / 12, m % 12 + 1); return (key: k, count: byM[k] ?? 0) }
    o.month = o.months.last?.count ?? 0
    func ranked(_ m: [String: Int]) -> [(name: String, count: Int)] {
        m.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(top).map { (name: $0.key, count: $0.value) }
    }
    let hers = byP.values.sorted { (a: (Performer, Int), b: (Performer, Int)) -> Bool in a.1 != b.1 ? a.1 > b.1 : a.0.id < b.0.id }
    o.performers = hers.prefix(top).map { (p: $0.0, count: $0.1) }
    o.tags = ranked(byT); o.studios = ranked(byS)
    return o
}

/// «مرة»، «مرتين»، «5 مرات».
public func fxCount(_ n: Int) -> String {
    switch n {
    case 1: return "مرة"
    case 2: return "مرتين"
    case 3...10: return "\(n) مرات"
    default: return "\(n) مرة"
    }
}
