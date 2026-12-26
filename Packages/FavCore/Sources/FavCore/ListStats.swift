import Foundation

/// إحصائيات أي قائمة (قوائمه، الذكية، الأعمال): أرقام من بياناته فقط، والناقص مكتوب إنه ناقص.
public struct ListStats: Sendable {
    public struct Row: Sendable, Identifiable, Equatable {
        public let label: String, n: Int
        public var id: String { label }
        public init(_ label: String, _ n: Int) { self.label = label; self.n = n }
    }
    public var count = 0
    public var rated = 0
    public var average = 0.0
    /// عدد كل تقييم (5، 4.5، …)، الأعلى أول.
    public var ratings: [Row] = []
    public var ages: [Row] = []
    public var averageAge = 0.0
    public var countries: [Row] = []
    public var studios: [Row] = []
    public var years: [Row] = []
    public var tags: [Row] = []
    public var works = 0, seen = 0, unseen = 0, minutes = 0
    /// منها من المواقع.
    public var sites = 0
    public var bestPerformers: [Performer] = []
    public var bestWorks: [WorkGroup] = []
    public init() {}
}

private func top(_ m: [String: Int], _ limit: Int) -> [ListStats.Row] {
    m.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(limit).map { ListStats.Row($0.key, $0.value) }
}

private func scores(_ xs: [Double], into s: inout ListStats) {
    let r = xs.filter { $0 > 0 }
    s.rated = r.count
    s.average = r.isEmpty ? 0 : r.reduce(0, +) / Double(r.count)
    var c: [Double: Int] = [:]
    for x in r { c[halfStar(x), default: 0] += 1 }
    s.ratings = c.sorted { $0.key > $1.key }.map { ListStats.Row($0.key.formatted(.number.locale(Locale(identifier: "en"))), $0.value) }
}

private func fill(_ works: [WorkGroup], into s: inout ListStats, now: Date) {
    var st: [String: (String, Int)] = [:], tg: [String: (String, Int)] = [:], yr: [String: Int] = [:]
    for g in works where !g.isUpcoming(now: now) {
        if g.fromSite { s.sites += 1 }
        s.works += 1; s.minutes += max(0, g.du)
        if g.seen { s.seen += 1 } else { s.unseen += 1 }
        if !g.s.isEmpty { st[norm(g.s)] = (st[norm(g.s)]?.0 ?? g.s, (st[norm(g.s)]?.1 ?? 0) + 1) }
        for t in Set(g.tg.map(norm)) where !t.isEmpty { tg[t] = (tg[t]?.0 ?? t, (tg[t]?.1 ?? 0) + 1) }
        if g.y.count == 4 { yr[g.y, default: 0] += 1 }
    }
    func rows(_ m: [String: (String, Int)], _ n: Int) -> [ListStats.Row] { top(Dictionary(m.values.map { ($0.0, $0.1) }, uniquingKeysWith: +), n) }
    s.studios = rows(st, 8); s.tags = rows(tg, 12)
    s.years = yr.sorted { $0.key > $1.key }.prefix(15).map { ListStats.Row($0.key, $0.value) }
    s.bestWorks = Array(works.filter { $0.stars > 0 }.sorted { $0.stars != $1.stars ? $0.stars > $1.stars : $0.key < $1.key }.prefix(5))
}

/// قائمة ممثلات. القاصر ما تدخل. [allWorks]: كل أعمال المكتبة (نأخذ أعمالهن منها، والعمل المشترك مرة وحدة).
public func listStats(_ performers: [Performer], works allWorks: [WorkGroup], now: Date = Date()) -> ListStats {
    let ps = performers.filter { !minorRec($0.raw, now: now) }
    var s = ListStats()
    s.count = ps.count
    scores(ps.map(\.rating), into: &s)
    var ages: [String: Int] = [:], cc: [String: Int] = [:], known: [Int] = []
    for p in ps {
        if let a = sdAge(p.raw["birth"], now: now).age { known.append(a); ages[ageBand(a), default: 0] += 1 }
        let c = p.country.trimmingCharacters(in: .whitespaces)
        if !c.isEmpty { cc[countryNameAr(c), default: 0] += 1 }
    }
    s.averageAge = known.isEmpty ? 0 : Double(known.reduce(0, +)) / Double(known.count)
    s.ages = ["18–21", "22–25", "26–30", "31–35", "36+"].compactMap { b in ages[b].map { ListStats.Row(b, $0) } }
    s.countries = top(cc, 10)
    let ids = Set(ps.map(\.id))
    fill(allWorks.filter { g in !g.fromSite && g.who.contains { ids.contains($0.id) } }, into: &s, now: now)
    s.bestPerformers = Array(ps.filter { $0.rating > 0 }.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.name < $1.name }.prefix(5))
    return s
}

/// قائمة أعمال: الأعمار = أعمارهن وقت العمل (بتواريخ كاملة فقط).
public func listStats(works: [WorkGroup], now: Date = Date()) -> ListStats {
    let ws = works.filter { !$0.who.contains { minorRec($0.raw, now: now) } }
    var s = ListStats()
    s.count = ws.count
    scores(ws.map(\.stars), into: &s)
    var ages: [String: Int] = [:], known: [Int] = [], people: [String: Performer] = [:], cc: [String: Int] = [:]
    for g in ws { for p in g.who {
        people[p.id] = p
        if let a = exactAgeAtWork(birth: p.birth, workDate: g.d) { known.append(a); ages[ageBand(a), default: 0] += 1 }
    } }
    for p in people.values where !p.country.isEmpty { cc[countryNameAr(p.country), default: 0] += 1 }
    s.averageAge = known.isEmpty ? 0 : Double(known.reduce(0, +)) / Double(known.count)
    s.ages = ["18–21", "22–25", "26–30", "31–35", "36+"].compactMap { b in ages[b].map { ListStats.Row(b, $0) } }
    s.countries = top(cc, 10)
    fill(ws, into: &s, now: now)
    s.bestPerformers = Array(people.values.filter { $0.rating > 0 }.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : $0.name < $1.name }.prefix(5))
    return s
}
