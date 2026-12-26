import Foundation

// «سنتك قصة»: اللي ما في «الإحصائيات وملخص السنة» (الأعداد والوقت والشهور تجي من هناك، وما تنحسب هنا مرة ثانية).

public struct YearBadge: Equatable, Sendable, Identifiable {
    public let icon: String, title: String
    public var id: String { title }
}

public struct YearExtras: Sendable {
    public var performers: [(p: Performer, count: Int)] = []
    public var studio: (name: String, count: Int)?
    public var repeated: [Repeated] = []
    /// أول مرة يشوف لها كانت هالسنة، وعجبته أكثر من غيرها.
    public var discovery: (p: Performer, count: Int)?
    public var activeDays = 0
    public var bestDay = "", bestDayCount = 0
    public var streak = 0
    public var badges: [YearBadge] = []
}

public func yearExtras(_ works: [WorkGroup], plays: Plays, year: Int, linked: [String: [String]] = [:]) -> YearExtras {
    let key = "\(year)-"
    let seen = works.filter { $0.seen && $0.wd.hasPrefix(key) && !$0.who.contains(where: \.isMinor) }
    var byP: [String: (Performer, Int)] = [:], byS: [String: Int] = [:], byDay: [String: Int] = [:], months = Set<String>()
    for g in seen {
        for p in g.who { byP[p.id] = (p, (byP[p.id]?.1 ?? 0) + 1) }
        if !g.s.isEmpty { byS[g.s, default: 0] += 1 }
        if g.wd.count == 10 { byDay[g.wd, default: 0] += 1; months.insert(String(g.wd.prefix(7))) }
    }
    var o = YearExtras()
    let ranked = byP.values.sorted { (a: (Performer, Int), b: (Performer, Int)) -> Bool in
        if a.1 != b.1 { return a.1 > b.1 }
        return a.0.rating != b.0.rating ? a.0.rating > b.0.rating : a.0.id < b.0.id
    }
    o.performers = ranked.prefix(5).map { (p: $0.0, count: $0.1) }
    if let s = byS.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).first { o.studio = (name: s.key, count: s.value) }
    o.repeated = Array(mostRepeated(works, plays, year: year, linked: linked).prefix(3))
    // مشاهدة بلا تاريخ ممكن تكون قبل السنة: صاحبتها ما نقول عنها اكتشاف
    var before = Set<String>()
    for g in works where g.seen && (g.isOldWatch ? OldWatch.before(g.wo, year: year) : g.wd.count < 4 || g.wd < key) { for p in g.who { before.insert(p.id) } }
    func liked(_ x: (Performer, Int)) -> Double { (x.0.fav ? 3 : 0) + x.0.rating + Double(Swift.min(x.1, 6)) * 0.4 }
    let new = ranked.filter { !before.contains($0.0.id) }
    if let best = new.map(liked).max(), let d = new.first(where: { liked($0) == best }) { o.discovery = (p: d.0, count: d.1) }
    o.activeDays = byDay.count
    if let b = byDay.sorted(by: { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }).first { o.bestDay = b.key; o.bestDayCount = b.value }
    o.streak = streaks(Array(byDay.keys)).best
    let rated = seen.filter { $0.r > 0 }.count, studios = byS.count
    func badge(_ on: Bool, _ icon: String, _ t: String) { if on { o.badges.append(YearBadge(icon: icon, title: t)) } }
    badge(seen.count >= 100, "film.stack.fill", "\(seen.count / 100 * 100) عمل وأكثر")
    badge(o.streak >= 3, "flame.fill", "\(o.streak) \(o.streak <= 10 ? "أيام" : "يوم") ورا بعض")
    badge(months.count == 12, "calendar", "ولا شهر فاتك")
    badge(rated >= 20, "star.fill", "قيّمت \(rated) عمل")
    badge(o.bestDayCount >= 4, "bolt.fill", "\(o.bestDayCount) \(o.bestDayCount <= 10 ? "أعمال" : "عمل") في يوم واحد")
    badge(studios >= 15, "building.2.fill", "\(studios) استديو مختلف")
    badge(o.repeated.count >= 3, "repeat", "وفي للي يعجبك")
    return o
}

/// السنوات اللي فيها مشاهدة بتاريخ، الأحدث أول.
public func storyYears(_ works: [WorkGroup]) -> [Int] {
    Set(works.lazy.filter { $0.seen && $0.wd.count >= 4 }.compactMap { Int($0.wd.prefix(4)) }.filter { (1990...2200).contains($0) }).sorted(by: >)
}

/// من 20 ديسمبر لين 15 يناير تطلع القصة في الرئيسية: سنة ديسمبر، حتى لو صرنا في يناير.
public func storySeason(_ now: Date = Date()) -> Int? {
    let t = ymd(now)
    if t.1 == 12, t.2 >= 20 { return t.0 }
    if t.1 == 1, t.2 <= 15 { return t.0 - 1 }
    return nil
}
