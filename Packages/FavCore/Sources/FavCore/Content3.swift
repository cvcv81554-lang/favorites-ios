import Foundation

// الدفعة الثالثة: الأرقام القياسية، خريطة النشاط، العمل الجاي، استوديو الشهر، البدايات، الألقاب، السلسلة والتحدي، خريطة الدول.

private func dn(_ s: String) -> Int? {
    guard s.count >= 10, let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.dropFirst(8).prefix(2)),
          let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
    return Int(date.timeIntervalSince1970 / 86400)
}
private func td(_ now: Date) -> Int { Int(now.timeIntervalSince1970 / 86400) }

// MARK: الأرقام القياسية

public struct LibraryRecord: Identifiable, Sendable {
    public let id: String, title: String, value: String, icon: String
    public let p: Performer?
}
public func libraryRecords(_ lib: [Performer], groups: [WorkGroup], now: Date = Date()) -> [LibraryRecord] {
    let ps = lib.filter { !$0.isMinor }
    let t = td(now)
    var out: [LibraryRecord] = []
    struct D { let p: Performer; let days: [Int] }
    let ds = ps.map { D(p: $0, days: careerDays($0).filter { $0 <= t }) }.filter { !$0.days.isEmpty }
    if let r = ds.max(by: { ($0.days.last! - $0.days.first!) < ($1.days.last! - $1.days.first!) }) {
        let y = (r.days.last! - r.days.first!) / 365
        out.append(.init(id: "career", title: "أطول مسيرة", value: "\(y) سنة (\(dayString(r.days.first!).prefix(4))–\(dayString(r.days.last!).prefix(4)))", icon: "hourglass", p: r.p))
    }
    if let r = ps.max(by: { $0.works.count < $1.works.count }), r.works.count > 0 {
        out.append(.init(id: "works", title: "أكثر أعمالًا", value: "\(r.works.count) عمل", icon: "film.stack", p: r))
    }
    var bestYear: (Performer, Int, Int)?
    for d in ds {
        var c: [Int: Int] = [:]; for x in d.days { c[Int(dayString(x).prefix(4)) ?? 0, default: 0] += 1 }
        if let m = c.max(by: { $0.value < $1.value }), m.value > (bestYear?.2 ?? 0) { bestYear = (d.p, m.key, m.value) }
    }
    if let b = bestYear { out.append(.init(id: "year", title: "أغزر سنة", value: "\(b.2) عمل في \(b.1)", icon: "flame", p: b.0)) }
    var gap: (Performer, Int)?
    for d in ds where d.days.count >= 2 { for i in 1..<d.days.count { let g = d.days[i] - d.days[i - 1]; if g > (gap?.1 ?? 0) { gap = (d.p, g) } } }
    if let g = gap, g.1 >= 365 { out.append(.init(id: "gap", title: "أطول غياب ثم عودة", value: "\(g.1 / 365) سنة و\(g.1 % 365 / 30) شهر", icon: "arrow.uturn.backward", p: g.0)) }
    var youngest: (Performer, Int)?
    for d in ds { if let a = ageAtWork(birth: d.p.birth, workDate: dayString(d.days.first!)), a < (youngest?.1 ?? 99) { youngest = (d.p, a) } }
    if let y = youngest { out.append(.init(id: "young", title: "أصغر بداية", value: "بدأت بعمر \(y.1)", icon: "sparkles", p: y.0)) }
    var oldestActive: (Performer, Int)?
    for d in ds where d.days.last! >= t - 365 { if let a = d.p.age, a > (oldestActive?.1 ?? 0) { oldestActive = (d.p, a) } }
    if let o = oldestActive { out.append(.init(id: "veteran", title: "أكبر نشطة", value: "\(o.1) سنة وما زالت تعمل", icon: "star.circle", p: o.0)) }
    var partners: [String: Set<String>] = [:]
    for g in groups { for p in g.who { for q in g.who where q.id != p.id { partners[p.id, default: []].insert(q.id) } } }
    if let m = partners.max(by: { $0.value.count < $1.value.count }), let p = ps.first(where: { $0.id == m.key }) {
        out.append(.init(id: "partners", title: "أكثر شريكات من مكتبتك", value: "\(m.value.count) ممثلة", icon: "person.3", p: p))
    }
    var watched: [String: (n: Int, sites: Int)] = [:]
    for g in groups where g.seen { for p in g.who { watched[p.id, default: (0, 0)].n += 1; if g.fromSite { watched[p.id]!.sites += 1 } } }
    if let m = watched.max(by: { ($0.value.n, $1.key) < ($1.value.n, $0.key) }), let p = ps.first(where: { $0.id == m.key }) {
        out.append(.init(id: "watched", title: "أكثر من شفت لها", value: "\(m.value.n) عمل" + (m.value.sites > 0 ? "، \(m.value.sites) من المواقع" : ""), icon: "eye", p: p))
    }
    var studios: [String: Set<String>] = [:]
    for d in ps { for w in d.works { let s = norm(w["s"]?.text ?? ""); if !s.isEmpty { studios[d.id, default: []].insert(s) } } }
    if let m = studios.max(by: { $0.value.count < $1.value.count }), let p = ps.first(where: { $0.id == m.key }) {
        out.append(.init(id: "studios", title: "أكثر تنقلًا بين الاستديوهات", value: "\(m.value.count) استديو", icon: "building.2", p: p))
    }
    return out
}

// MARK: خريطة النشاط (سنة × شهر)

public func activityGrid(_ p: Performer) -> [(year: Int, months: [Int])] {
    var c: [Int: [Int]] = [:]
    for d in careerDays(p) {
        let s = dayString(d); guard let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)) else { continue }
        var row = c[y] ?? Array(repeating: 0, count: 12); row[m - 1] += 1; c[y] = row
    }
    guard let lo = c.keys.min(), let hi = c.keys.max() else { return [] }
    return (lo...hi).map { ($0, c[$0] ?? Array(repeating: 0, count: 12)) }
}

// MARK: العمل الجاي

public struct NextRelease: Sendable { public let expectedDay: Int; public let gapDays: Int; public let overdue: Bool; public let upcoming: Bool }
/// من وتيرة آخر أعمالها (الوسيط بين آخر 10): متى يُتوقع الجديد، وهل تأخر.
public func nextRelease(_ p: Performer, now: Date = Date()) -> NextRelease? {
    let t = td(now)
    let all = careerDays(p)
    if let u = all.first(where: { $0 > t }) { return NextRelease(expectedDay: u, gapDays: 0, overdue: false, upcoming: true) }
    let past = all.filter { $0 <= t }
    guard past.count >= 5, let last = past.last, last >= t - 400 else { return nil }
    let recent = Array(past.suffix(11))
    let gaps = zip(recent.dropFirst(), recent).map { $0 - $1 }.filter { $0 > 0 }.sorted()
    guard !gaps.isEmpty else { return nil }
    let med = gaps[gaps.count / 2]
    let exp = last + max(3, med)
    return NextRelease(expectedDay: exp, gapDays: med, overdue: t > exp + max(14, med), upcoming: false)
}

// MARK: استوديو الشهر

public struct StudioMonth: Identifiable, Sendable { public let name: String; public let works: [WorkGroup]; public let favs: Int; public var id: String { norm(name) } }
public func studiosOfMonth(_ groups: [WorkGroup], days: Int = 30, now: Date = Date()) -> [StudioMonth] {
    let t = td(now)
    var by: [String: (String, [WorkGroup])] = [:]
    for g in groups where !g.s.isEmpty { if let d = dn(g.date), d <= t, d >= t - days { by[norm(g.s), default: (g.s, [])].1.append(g) } }
    return by.values.map { v in StudioMonth(name: v.0, works: v.1.sorted { $0.date > $1.date }, favs: v.1.filter { $0.who.contains { $0.fav } }.count) }
        .sorted { ($0.favs, $0.works.count) > ($1.favs, $1.works.count) }
}

// MARK: البدايات

public struct Debut: Identifiable, Sendable { public let p: Performer; public let g: WorkGroup; public let age: Int?; public var id: String { p.id } }
public func debuts(_ groups: [WorkGroup], now: Date = Date()) -> [Debut] {
    var first: [String: (Performer, WorkGroup)] = [:]
    let today = todayStr(now)
    for g in groups where !g.date.isEmpty && g.date <= today {
        for p in g.who where !p.isMinor && (Int(g.date.prefix(4)) ?? 0) >= (Int(p.birth.prefix(4)) ?? 1900) + 18 { if let f = first[p.id], f.1.date <= g.date { continue }; first[p.id] = (p, g) }
    }
    return first.values.map { Debut(p: $0.0, g: $0.1, age: ageAtWork(birth: $0.0.birth, workDate: $0.1.d)) }.sorted { $0.g.date > $1.g.date }
}

// MARK: الألقاب

/// ألقاب تلقائية من بياناتك: ملكة إنتاج السنة، العائدة، نجمة استوديو، صاعدة، صاحبة الشراكات.
public func performerTitles(_ lib: [Performer], groups: [WorkGroup], now: Date = Date()) -> [String: [String]] {
    var out: [String: [String]] = [:]
    let cy = gregorian.component(.year, from: now), t = td(now)
    let race = yearRace(lib, year: cy)
    for r in race.prefix(3) where r.now >= 3 { out[r.p.id, default: []].append("ملكة إنتاج \(cy)") }
    for p in lib where !p.isMinor {
        if case .returned = careerStatus(p, now: now) { out[p.id, default: []].append("العائدة") }
        var sc: [String: (String, Int)] = [:]
        for w in p.works { let s = (w["s"]?.text ?? "").trimmingCharacters(in: .whitespaces); if !s.isEmpty { sc[norm(s)] = (s, (sc[norm(s)]?.1 ?? 0) + 1) } }
        if p.works.count >= 8, let top = sc.values.max(by: { $0.1 < $1.1 }), Double(top.1) / Double(p.works.count) >= 0.4 { out[p.id, default: []].append("نجمة \(top.0)") }
        let days = careerDays(p).filter { $0 <= t }
        if let f = days.first, f >= t - 548, days.count >= 5 { out[p.id, default: []].append("صاعدة") }
    }
    var partners: [String: Set<String>] = [:]
    for g in groups { for p in g.who { for q in g.who where q.id != p.id { partners[p.id, default: []].insert(q.id) } } }
    if let m = partners.max(by: { $0.value.count < $1.value.count }), m.value.count >= 5 { out[m.key, default: []].append("ملكة الشراكات") }
    return out
}

// MARK: السلسلة والتحدّي

/// أيام متتالية شاهدت فيها عملًا (حتى اليوم أو أمس)، وأطول سلسلة.
public func watchStreak(_ groups: [WorkGroup], now: Date = Date()) -> (current: Int, best: Int) {
    let days = Set(groups.compactMap { $0.wd.isEmpty ? nil : dn(String($0.wd.prefix(10))) })
    guard !days.isEmpty else { return (0, 0) }
    let sorted = days.sorted()
    var best = 1, run = 1
    for i in 1..<max(1, sorted.count) where sorted.count > 1 { run = sorted[i] == sorted[i - 1] + 1 ? run + 1 : 1; best = max(best, run) }
    let t = td(now)
    var cur = 0, d = days.contains(t) ? t : t - 1
    while days.contains(d) { cur += 1; d -= 1 }
    return (cur, best)
}

public struct WeeklyChallenge: Identifiable, Sendable {
    public let id: String, title: String, icon: String
    public let goal: Int, done: Int
    public var complete: Bool { done >= goal }
}
/// تحديات الأسبوع (تتغير كل أسبوع) — التقدّم يُحسب من بياناتك.
public func weeklyChallenges(_ lib: [Performer], groups: [WorkGroup], now: Date = Date()) -> [WeeklyChallenge] {
    let wd = gregorian.component(.weekday, from: now)            // 1 = الأحد
    let start = td(now) - (wd - 1)                                // بداية الأسبوع (الأحد)
    let watched = groups.filter { g in dn(String(g.wd.prefix(10))).map { $0 >= start } ?? false }
    let added = lib.filter { $0.added > 0 && Int($0.added / 1000 / 86400) >= start }
    var rng = SplitMix(UInt64(weekSeed(now)))
    let pool: [WeeklyChallenge] = [
        .init(id: "watch3", title: "شاهد 3 أعمال هالأسبوع", icon: "play.circle", goal: 3, done: watched.count),
        .init(id: "fav", title: "شاهد عملين لمفضلاتك", icon: "heart", goal: 2, done: watched.filter { $0.who.contains { $0.fav } }.count),
        .init(id: "new", title: "أضف ممثلة جديدة لمكتبتك", icon: "person.badge.plus", goal: 1, done: added.count),
        .init(id: "rate", title: "قيّم 3 أعمال شاهدتها", icon: "star", goal: 3, done: watched.filter { $0.r > 0 }.count),
        .init(id: "studio", title: "شاهد من 3 استديوهات مختلفة", icon: "building.2", goal: 3, done: Set(watched.map { norm($0.s) }.filter { !$0.isEmpty }).count),
    ]
    return Array(pool.shuffled(using: &rng).prefix(3))
}

// MARK: خريطة الدول

/// مراكز تقريبية للدول (رمز ISO) — للخريطة.
public let countryCentroids: [String: (Double, Double)] = [
    "US": (39.8, -98.6), "CA": (56.1, -106.3), "MX": (23.6, -102.5), "BR": (-14.2, -51.9), "AR": (-38.4, -63.6), "CO": (4.6, -74.3), "VE": (6.4, -66.6),
    "CL": (-35.7, -71.5), "PE": (-9.2, -75.0), "EC": (-1.8, -78.2), "CU": (21.5, -77.8), "DO": (18.7, -70.2), "PR": (18.2, -66.6), "JM": (18.1, -77.3),
    "GB": (55.4, -3.4), "IE": (53.4, -8.2), "FR": (46.2, 2.2), "DE": (51.2, 10.5), "ES": (40.5, -3.7), "PT": (39.4, -8.2), "IT": (41.9, 12.6),
    "NL": (52.1, 5.3), "BE": (50.5, 4.5), "CH": (46.8, 8.2), "AT": (47.5, 14.6), "CZ": (49.8, 15.5), "SK": (48.7, 19.7), "HU": (47.2, 19.5),
    "PL": (51.9, 19.1), "RO": (45.9, 24.9), "BG": (42.7, 25.5), "RS": (44.0, 21.0), "HR": (45.1, 15.2), "SI": (46.2, 14.9), "UA": (48.4, 31.2),
    "RU": (61.5, 105.3), "BY": (53.7, 27.95), "LT": (55.2, 23.9), "LV": (56.9, 24.6), "EE": (58.6, 25.0), "FI": (61.9, 25.7), "SE": (60.1, 18.6),
    "NO": (60.5, 8.5), "DK": (56.3, 9.5), "GR": (39.1, 21.8), "TR": (38.96, 35.2), "MD": (47.4, 28.4), "AL": (41.2, 20.2), "BA": (43.9, 17.7),
    "ME": (42.7, 19.4), "MK": (41.6, 21.7), "CY": (35.1, 33.4), "MT": (35.9, 14.4), "IS": (64.96, -19.0), "LU": (49.8, 6.1),
    "IL": (31.0, 34.9), "LB": (33.9, 35.9), "EG": (26.8, 30.8), "MA": (31.8, -7.1), "TN": (33.9, 9.5), "DZ": (28.0, 1.7), "ZA": (-30.6, 22.9),
    "NG": (9.1, 8.7), "KE": (-0.02, 37.9), "GH": (7.9, -1.0), "ET": (9.1, 40.5), "AU": (-25.3, 133.8), "NZ": (-40.9, 174.9),
    "IN": (20.6, 79.0), "TH": (15.9, 100.99), "VN": (14.1, 108.3), "PH": (12.9, 121.8), "ID": (-0.8, 113.9), "MY": (4.2, 101.98), "SG": (1.35, 103.8),
    "CN": (35.9, 104.2), "KR": (35.9, 127.8), "TW": (23.7, 121.0), "HK": (22.3, 114.2), "KZ": (48.0, 66.9), "GE": (42.3, 43.4), "AM": (40.1, 45.0),
    "AZ": (40.1, 47.6), "IR": (32.4, 53.7), "PK": (30.4, 69.3), "AE": (23.4, 53.8), "SA": (23.9, 45.1), "UZ": (41.4, 64.6), "KG": (41.2, 74.8),
    "CR": (9.7, -83.8), "PA": (8.5, -80.8), "GT": (15.8, -90.2), "HN": (15.2, -86.2), "SV": (13.8, -88.9), "NI": (12.9, -85.2), "BO": (-16.3, -63.6),
    "PY": (-23.4, -58.4), "UY": (-32.5, -55.8), "TT": (10.7, -61.2), "HT": (18.97, -72.3), "BS": (25.0, -77.4),
]
public struct CountryCount: Identifiable, Sendable { public let code: String; public let count: Int; public let lat: Double; public let lon: Double; public var id: String { code } }
public func countryCounts(_ lib: [Performer]) -> [CountryCount] {
    var c: [String: Int] = [:]
    for p in lib where !p.isMinor { let k = p.country.uppercased(); if k.count == 2 { c[k, default: 0] += 1 } }
    return c.compactMap { k, n in countryCentroids[k].map { CountryCount(code: k, count: n, lat: $0.0, lon: $0.1) } }.sorted { $0.count > $1.count }
}
