import Foundation

// محتوى جديد مبني على بيانات مكتبتك ومصادرها (StashDB / ThePornDB) — حسابات نقية قابلة للاختبار:
// حالة المسيرة، الخط الزمني، أرقام الممثلة، أعمال فاتتك، المخرجين، الجديد في مكتبتك، صفحة الاستوديو، ملف الذوق.

private func dayNum(_ s: String) -> Int? {
    guard s.count >= 10, let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.dropFirst(8).prefix(2)),
          let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
    return Int(date.timeIntervalSince1970 / 86400)
}
/// تاريخ العمل الكامل، أو منتصف السنة إن لم يُعرف إلا العام.
private func workDay(_ w: JSONObject) -> Int? {
    let d = w["d"]?.text ?? ""
    if let n = dayNum(d) { return n }
    if let y = Int(d.count >= 4 ? String(d.prefix(4)) : (w["y"]?.text ?? "")), y >= 1970 { return dayNum(String(format: "%04d-07-01", y)) }
    return nil
}
private func today(_ now: Date) -> Int { Int(now.timeIntervalSince1970 / 86400) }
public func dayString(_ n: Int) -> String { todayStr(Date(timeIntervalSince1970: Double(n) * 86400 + 43200)) }

// MARK: 1) حالة المسيرة

public enum CareerStatus: Equatable, Sendable {
    /// عمل خلال آخر 12 شهرًا.
    case active
    /// آخر عمل قبل 12–24 شهرًا.
    case quiet(lastDay: Int)
    /// لا عمل منذ أكثر من سنتين، أو المصدر يقول إنها اعتزلت.
    case stopped(lastDay: Int?)
    /// رجعت: عمل حديث بعد غياب سنتين أو أكثر.
    case returned(gapDays: Int, backDay: Int)
    case unknown

    public var label: String {
        switch self {
        case .active: return "نشطة"
        case .quiet: return "هادئة مؤخرًا"
        case .stopped(let d): return d.map { "متوقفة منذ \(dayString($0).prefix(4))" } ?? "اعتزلت"
        case .returned(let g, _): return "رجعت بعد غياب \(max(2, g / 365)) سنوات"
        case .unknown: return "غير معروف"
        }
    }
    public var key: String {
        switch self { case .active: return "active"; case .quiet: return "quiet"; case .stopped: return "stopped"; case .returned: return "returned"; case .unknown: return "unknown" }
    }
}

private let compilationWords = ["compilation", "best of", "collection", "anthology", "greatest", "highlights", "top 10", "top ten", "behind the scenes", "bts", "bloopers", "remaster", "re-release", "rerelease"]

/// تواريخ «حقيقية» لأعمالها: إعادة نشر نفس العنوان تأخذ أقدم تاريخ، والتجميعات (Best of / Compilation…) لا تُحسب.
public func careerDays(_ p: Performer) -> [Int] {
    var earliest: [String: Int] = [:]
    for w in p.works {
        let t = (w["t"]?.text ?? "").lowercased()
        if compilationWords.contains(where: { t.contains($0) }) { continue }
        guard let d = workDay(w) else { continue }
        let k = norm(t).isEmpty ? "\(d)" : norm(t)
        earliest[k] = min(earliest[k] ?? d, d)
    }
    return earliest.values.sorted()
}

/// [activeFlag]: حقل «النشاط» من المصدر ("yes"/"no")، و[endYear]: سنة نهاية المسيرة من StashDB إن وُجدت.
/// عمل واحد حديث بعد غياب طويل لا يكفي وحده (غالبًا إعادة نشر أو تاريخ خاطئ): نحتاج عملين حديثين، أو تأكيد المصدر.
public func careerStatus(_ p: Performer, activeFlag: String? = nil, endYear: Int? = nil, now: Date = Date(), useOverride: Bool = true) -> CareerStatus {
    // مراجعة البيانات: اختيارك اليدوي أو «معتزلة» من سجلها في المصدر يغلب تواريخ الأعمال (DataReview.swift)
    if useOverride, let forced = careerOverride(p, now: now) { return forced }
    let t = today(now)
    let days = careerDays(p)
    let cy = gregorian.component(.year, from: now)
    let flag = activeFlag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    let active = ["yes", "active", "true"].contains(flag)
    let ended = !active && (endYear.map { (1900..<cy).contains($0) } ?? false)
    // Older caches infer "no" even for an empty end year. Recent work takes precedence over that hint.
    let negative = ["no", "retired", "inactive", "false"].contains(flag)
    guard let last = days.last else { return ended ? .stopped(lastDay: nil) : .unknown }
    let recent = days.filter { $0 >= t - 365 && $0 <= t + 90 }
    let multipleDates = Set(recent).count >= 2
    if ended && !multipleDates {
        return .stopped(lastDay: last)
    }
    if !recent.isEmpty {
        let firstRecentIdx = days.firstIndex { $0 >= t - 548 } ?? days.count - recent.count
        let before = firstRecentIdx > 0 ? days[firstRecentIdx - 1] : nil
        let gap = before.map { days[firstRecentIdx] - $0 } ?? 0
        let recent18 = days.count - firstRecentIdx
        if gap >= 730 {
            // عودة بعد غياب: نصدقها بعملين حديثين أو بتأكيد المصدر؛ وإلا فالعمل الوحيد غالبًا إعادة نشر
            if (recent18 >= 2 && multipleDates) || active { return .returned(gapDays: gap, backDay: days[firstRecentIdx]) }
            return before.map { $0 < t - 730 ? .stopped(lastDay: $0) : .quiet(lastDay: $0) } ?? .unknown
        }
        // نشطة: عملان في آخر سنة، أو عمل حديث وقبله عمل خلال سنتين (مسيرة متصلة)
        if multipleDates || before.map({ days[firstRecentIdx] - $0 < 730 }) == true || active { return .active }
        // عمل واحد حديث بلا أي عمل قبله: بداية مسيرة
        return before == nil ? .active : .quiet(lastDay: last)
    }
    if last < t - 730 || (negative && last < t - 365) { return .stopped(lastDay: last) }
    return .quiet(lastDay: last)
}

// MARK: 2) الخط الزمني

public struct TimelineEvent: Identifiable, Sendable {
    public enum Kind: String, Sendable { case start, first, studio, milestone, peak, look, name, returned, last, upcoming }
    public let day: Int
    public let kind: Kind
    public let title: String
    public var detail = ""
    public var workKey = ""
    public var id: String { "\(kind.rawValue)|\(day)|\(title)" }
    public var date: String { dayString(day) }
}

/// أحداث مسيرتها مرتبة زمنيًا: أول عمل، أول عمل مع كل استوديو رئيسي، الأرقام (10/25/50/100…)، سنة الذروة،
/// تغييرات المظهر والأسماء (من سجل التغييرات)، العودة بعد غياب، آخر عمل والقادم.
public func performerTimeline(_ p: Performer, newsLog: [JSONObject] = [], now: Date = Date()) -> [TimelineEvent] {
    let t = today(now)
    let ws = p.works.compactMap { w -> (Int, JSONObject)? in workDay(w).map { ($0, w) } }.sorted { $0.0 < $1.0 }
    var out: [TimelineEvent] = []
    func title(_ w: JSONObject) -> String { w["t"]?.text ?? "" }
    if let cs = p.raw["cs"]?.int, cs >= 1970, let d = dayNum(String(format: "%04d-01-01", cs)), ws.first.map({ $0.0 > d + 365 }) ?? true {
        out.append(TimelineEvent(day: d, kind: .start, title: "بداية المسيرة (حسب المصدر)", detail: "\(cs)"))
    }
    let past = ws.filter { $0.0 <= t }
    if let f = past.first {
        let st = f.1["s"]?.text ?? ""
        out.append(TimelineEvent(day: f.0, kind: .first, title: "أول عمل", detail: title(f.1) + (st.isEmpty ? "" : " · \(st)")))
    }
    // أول عمل مع أكثر 5 استوديوهات
    var studioCount: [String: Int] = [:], studioName: [String: String] = [:]
    for (_, w) in past { let s = (w["s"]?.text ?? "").trimmingCharacters(in: .whitespaces); if s.isEmpty { continue }; studioCount[norm(s), default: 0] += 1; studioName[norm(s)] = studioName[norm(s)] ?? s }
    let topStudios = Set(studioCount.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(5).map(\.key))
    var seenStudio = Set<String>()
    for (i, (d, w)) in past.enumerated() {
        let s = norm(w["s"]?.text ?? "")
        if topStudios.contains(s), seenStudio.insert(s).inserted, i > 0 {
            out.append(TimelineEvent(day: d, kind: .studio, title: "أول عمل مع \(studioName[s] ?? s)", detail: "\(studioCount[s] ?? 0) عمل معهم", workKey: title(w)))
        }
    }
    for m in [10, 25, 50, 100, 150, 200, 300, 500] where past.count >= m {
        let (d, w) = past[m - 1]
        out.append(TimelineEvent(day: d, kind: .milestone, title: "العمل رقم \(m)", detail: title(w)))
    }
    let c = careerOf(p, now: now)
    if let pk = c.peak, c.years.count >= 3, let n = c.years.first(where: { $0.year == pk })?.count, let d = dayNum(String(format: "%04d-12-31", pk)) {
        out.append(TimelineEvent(day: min(d, t), kind: .peak, title: "سنة الذروة \(pk)", detail: "\(n) عمل"))
    }
    if case .returned(let gap, let back) = careerStatus(p, now: now) {
        out.append(TimelineEvent(day: back, kind: .returned, title: "رجعت بعد غياب", detail: "\(gap / 30) شهرًا بلا أعمال"))
    }
    for e in newsLog where e["p"]?.string == p.id {
        guard let d = dayNum(e["at"]?.string ?? "") else { continue }
        let k = e["kind"]?.string ?? ""
        let txt = e["txt"]?.string ?? ""
        if k == "look" { out.append(TimelineEvent(day: d, kind: .look, title: "تغيّر في المظهر", detail: txt)) }
        else if k == "name" { out.append(TimelineEvent(day: d, kind: .name, title: "اسم جديد", detail: txt)) }
    }
    if let l = past.last, past.count > 1 { out.append(TimelineEvent(day: l.0, kind: .last, title: "آخر عمل", detail: title(l.1))) }
    if let u = ws.first(where: { $0.0 > t }) { out.append(TimelineEvent(day: u.0, kind: .upcoming, title: "قادم", detail: title(u.1))) }
    // ترتيب زمني، والأحداث في نفس اليوم: الأول ثم الاستوديو ثم الأرقام
    let order: [TimelineEvent.Kind] = [.start, .first, .studio, .milestone, .returned, .look, .name, .peak, .last, .upcoming]
    return out.sorted { $0.day != $1.day ? $0.day < $1.day : (order.firstIndex(of: $0.kind) ?? 0) < (order.firstIndex(of: $1.kind) ?? 0) }
}

// MARK: 3) أرقامها

public struct PerformerNumbers: Sendable {
    public var total = 0, seen = 0, upcoming = 0
    public var perYear = 0.0
    public var activeYears = 0
    public var topTags: [(String, Int)] = []
    public var avgDuration = 0
    public var avgRating = 0.0
    public var lastDay: Int?
}
public func performerNumbers(_ p: Performer, now: Date = Date()) -> PerformerNumbers {
    var o = PerformerNumbers()
    let t = today(now)
    let ws = p.works
    o.total = ws.count
    o.seen = ws.filter { $0["w"]?.isOn == true }.count
    let days = ws.compactMap(workDay)
    o.upcoming = days.filter { $0 > t }.count
    let past = days.filter { $0 <= t }
    if let a = past.min(), let b = past.max() { o.activeYears = max(1, (b - a) / 365 + 1); o.perYear = Double(past.count) / Double(o.activeYears); o.lastDay = b }
    var tags: [String: (String, Int)] = [:]
    for w in ws { for x in w["tg"]?.array ?? [] { if let s = x.string, !s.isEmpty { let k = norm(s); tags[k] = (tags[k]?.0 ?? s, (tags[k]?.1 ?? 0) + 1) } } }
    o.topTags = tags.values.sorted { $0.1 > $1.1 }.prefix(6).map { ($0.0, $0.1) }
    let du = ws.compactMap { $0["du"]?.int }.filter { $0 > 0 }
    o.avgDuration = du.isEmpty ? 0 : du.reduce(0, +) / du.count
    let rs = ws.compactMap { $0["r"]?.number }.filter { $0 > 0 }
    o.avgRating = rs.isEmpty ? 0 : rs.reduce(0, +) / Double(rs.count)
    return o
}

// MARK: 4) أعمال فاتتك

public struct MissedWork: Identifiable, Sendable {
    public let g: WorkGroup
    public let score: Double
    public let why: [String]
    public var id: String { g.key }
}

/// أعمال صدرت (ليست قادمة) لممثلات تهمك، لم تشاهدها ولم تضعها في «للمشاهدة» أو قائمة.
/// الترتيب: أهمية الممثلة (مفضلة/تقييم) + حداثة العمل + تشابهه مع ما أحببته (وسوم واستوديو) + تقييمه إن وُجد.
public func missedWorks(_ groups: [WorkGroup], now: Date = Date(), limit: Int = 200) -> [MissedWork] {
    let t = today(now)
    // ما أحببته: أعمال شاهدتها بتقييم ≥ 4، أو لممثلات مفضلة
    var tagW: [String: Double] = [:], studioW: [String: Double] = [:]
    for g in groups where g.seen && (g.r >= 4 || g.fav) {
        for x in g.tg { tagW[norm(x), default: 0] += 1 }
        if !g.s.isEmpty { studioW[norm(g.s), default: 0] += 1 }
    }
    let tagMax = max(1, tagW.values.max() ?? 1), studioMax = max(1, studioW.values.max() ?? 1)
    var out: [MissedWork] = []
    for g in groups {
        if g.seen || g.q || !g.ls.isEmpty || g.isUpcoming(now: now) { continue }
        guard let d = dayNum(g.date), d <= t else { continue }
        let star = g.who.map { ($0.fav ? 2.0 : 0) + $0.rating / 2.5 }.max() ?? 0
        if star < 1.6 { continue }   // ممثلة تهمك: مفضلة أو تقييمها 4 فما فوق
        var why: [String] = []
        if let best = g.who.max(by: { ($0.fav ? 10 : 0) + $0.rating < ($1.fav ? 10 : 0) + $1.rating }) { why.append(best.fav ? "من مفضلاتك: \(best.name)" : "\(best.name) (\(Int(best.rating))★)") }
        let favCount = g.who.filter(\.fav).count
        if favCount >= 2 { why.append("\(favCount) من مفضلاتك معًا") }
        let age = Double(t - d)
        let fresh = exp(-age / 240)
        if age <= 60 { why.append("صدر قبل \(Int(age)) يومًا") }
        let tagScore = g.tg.isEmpty ? 0 : g.tg.map { (tagW[norm($0)] ?? 0) / tagMax }.reduce(0, +) / Double(g.tg.count)
        if tagScore > 0.35, let top = g.tg.max(by: { (tagW[norm($0)] ?? 0) < (tagW[norm($1)] ?? 0) }) { why.append("يشبه ما أحببته (#\(top))") }
        let st = studioW[norm(g.s)].map { $0 / studioMax } ?? 0
        if st > 0.3 { why.append("من \(g.s) الذي تحب أعماله") }
        let score = star + Double(favCount - 1 > 0 ? favCount - 1 : 0) * 0.8 + fresh * 1.5 + tagScore * 1.5 + st + Double(g.r) * 0.2
        out.append(MissedWork(g: g, score: score, why: why))
    }
    return Array(out.sorted { $0.score > $1.score }.prefix(limit))
}

// MARK: 6) المخرجون

public struct DirectorStat: Identifiable, Sendable {
    public let name: String
    public var works: [WorkGroup] = []
    public var seen = 0, rated = 0
    public var avgRating = 0.0
    public var favShare = 0.0
    public var performers: [String] = []
    public var id: String { norm(name) }
    /// «تحب شغله»: متوسط تقييمك لأعماله المقيّمة، ونسبة مفضلاتك فيها.
    public var affinity: Double { (rated > 0 ? avgRating / 5 : 0) * min(1, Double(rated) / 3) + favShare * 0.6 + min(1, Double(seen) / 5) * 0.3 }
}

public func directorNames(_ raw: String) -> [String] {
    raw.split(whereSeparator: { $0 == "," || $0 == "،" || $0 == "/" || $0 == "&" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 2 }
}

public func directorStats(_ groups: [WorkGroup]) -> [DirectorStat] {
    var by: [String: DirectorStat] = [:]
    for g in groups where !g.dr.isEmpty {
        for n in directorNames(g.dr) {
            var s = by[norm(n)] ?? DirectorStat(name: n)
            s.works.append(g)
            by[norm(n)] = s
        }
    }
    return by.values.map { s0 in
        var s = s0
        s.seen = s.works.filter(\.seen).count
        let rs = s.works.map(\.r).filter { $0 > 0 }
        s.rated = rs.count; s.avgRating = rs.isEmpty ? 0 : Double(rs.reduce(0, +)) / Double(rs.count)
        let withFav = s.works.filter { $0.who.contains(where: \.fav) }.count
        s.favShare = s.works.isEmpty ? 0 : Double(withFav) / Double(s.works.count)
        var pc: [String: Int] = [:]; for g in s.works { for p in g.who { pc[p.name, default: 0] += 1 } }
        s.performers = pc.sorted { $0.value > $1.value }.prefix(5).map(\.key)
        s.works.sort { $0.date > $1.date }
        return s
    }.sorted { $0.works.count > $1.works.count }
}

// MARK: 8) الجديد في مكتبتك (الرائج عندك)

public struct FreshWork: Identifiable, Sendable {
    public let g: WorkGroup; public let score: Double; public let why: String
    public var id: String { g.key }
}
/// ما صدر في آخر [days] يومًا لممثلات مكتبتك، مرتبًا بما يهمك: عدد مفضلاتك فيه، تقييماتهن، والاستوديوهات التي تتابعها.
public func freshInLibrary(_ groups: [WorkGroup], followedStudios: Set<String> = [], days: Int = 14, now: Date = Date()) -> [FreshWork] {
    let t = today(now)
    var out: [FreshWork] = []
    for g in groups {
        guard let d = dayNum(g.date), d <= t, d >= t - days else { continue }
        let favs = g.who.filter(\.fav)
        let best = g.who.map(\.rating).max() ?? 0
        let follow = followedStudios.contains(norm(g.s))
        let score = Double(favs.count) * 2 + best / 2 + (follow ? 1.5 : 0) + Double(g.who.count) * 0.2 + exp(-Double(t - d) / 7)
        var why: [String] = []
        if favs.count >= 2 { why.append("\(favs.count) من مفضلاتك") } else if let f = favs.first { why.append("\(f.name) من مفضلاتك") }
        if follow { why.append("استوديو تتابعه") }
        if why.isEmpty, let p = g.who.max(by: { $0.rating < $1.rating }) { why.append(p.name) }
        out.append(FreshWork(g: g, score: score, why: why.joined(separator: " · ")))
    }
    return out.sorted { $0.score > $1.score }
}

// MARK: 9) صفحة الاستوديو

public struct StudioStats: Sendable {
    public var works: [WorkGroup] = []
    public var seen = 0, upcoming = 0
    public var avgRating = 0.0
    public var firstYear: Int?, lastYear: Int?
    public var topPerformers: [(Performer, Int)] = []
    public var topTags: [(String, Int)] = []
    public var directors: [(String, Int)] = []
}
public func studioStats(_ name: String, _ groups: [WorkGroup], now: Date = Date()) -> StudioStats {
    var o = StudioStats()
    let k = norm(name)
    o.works = groups.filter { norm($0.s) == k }.sorted { $0.date > $1.date }
    o.seen = o.works.filter(\.seen).count
    o.upcoming = o.works.filter { $0.isUpcoming(now: now) }.count
    let rs = o.works.map(\.r).filter { $0 > 0 }; o.avgRating = rs.isEmpty ? 0 : Double(rs.reduce(0, +)) / Double(rs.count)
    let ys = o.works.compactMap { Int($0.date.prefix(4)) }.filter { $0 >= 1970 }
    o.firstYear = ys.min(); o.lastYear = ys.max()
    var pc: [String: (Performer, Int)] = [:]
    for g in o.works { for p in g.who where !p.isMinor { pc[p.id] = (p, (pc[p.id]?.1 ?? 0) + 1) } }
    o.topPerformers = pc.values.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.rating > $1.0.rating }.prefix(12).map { ($0.0, $0.1) }
    var tg: [String: (String, Int)] = [:]
    for g in o.works { for x in g.tg { tg[norm(x)] = (tg[norm(x)]?.0 ?? x, (tg[norm(x)]?.1 ?? 0) + 1) } }
    o.topTags = tg.values.sorted { $0.1 > $1.1 }.prefix(8).map { ($0.0, $0.1) }
    var dr: [String: Int] = [:]
    for g in o.works { for n in directorNames(g.dr) { dr[n, default: 0] += 1 } }
    o.directors = dr.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
    return o
}

// MARK: 10) ملف الذوق — ما لا يغطيه TasteProfile: العمر وقت التصوير، الاستوديوهات، الوسوم، المدة

public struct TasteExtras: Sendable {
    /// توزيع عمرها وقت تصوير الأعمال التي أحببتها (شاهدتها بتقييم ≥ 4 أو لمفضلة).
    public var ageBuckets: [(String, Double)] = []
    public var studios: [(String, Double)] = []
    public var tags: [(String, Double)] = []
    public var avgDuration = 0
    public var basis = 0
}
public func tasteExtras(_ groups: [WorkGroup]) -> TasteExtras {
    var o = TasteExtras()
    let liked = groups.filter { ($0.seen && $0.r >= 4) || ($0.seen && $0.who.contains(where: \.fav)) || $0.fav }
    o.basis = liked.count
    guard !liked.isEmpty else { return o }
    let buckets = [(18, 20, "18–20"), (21, 23, "21–23"), (24, 26, "24–26"), (27, 30, "27–30"), (31, 35, "31–35"), (36, 120, "36+")]
    var ac: [String: Double] = [:], an = 0.0
    for g in liked {
        guard let wd = dayNum(g.date) else { continue }
        for p in g.who {
            guard let bd = dayNum(p.birth) else { continue }
            let age = (wd - bd) / 365
            guard age >= 18, let b = buckets.first(where: { age >= $0.0 && age <= $0.1 }) else { continue }
            ac[b.2, default: 0] += 1; an += 1
        }
    }
    o.ageBuckets = buckets.compactMap { b in ac[b.2].map { (b.2, $0 / max(1, an)) } }
    var st: [String: (String, Double)] = [:], tg: [String: (String, Double)] = [:]
    for g in liked {
        if !g.s.isEmpty { st[norm(g.s)] = (st[norm(g.s)]?.0 ?? g.s, (st[norm(g.s)]?.1 ?? 0) + 1) }
        for x in g.tg { tg[norm(x)] = (tg[norm(x)]?.0 ?? x, (tg[norm(x)]?.1 ?? 0) + 1) }
    }
    let n = Double(liked.count)
    o.studios = st.values.sorted { $0.1 > $1.1 }.prefix(6).map { ($0.0, $0.1 / n) }
    o.tags = tg.values.sorted { $0.1 > $1.1 }.prefix(10).map { ($0.0, $0.1 / n) }
    let du = liked.map(\.du).filter { $0 > 0 }; o.avgDuration = du.isEmpty ? 0 : du.reduce(0, +) / du.count
    return o
}

// MARK: 5) الأفلام الكاملة (ThePornDB)

public struct MovieItem: Identifiable, Sendable, Equatable {
    public let id: String
    public var title = "", date = "", studio = "", poster = "", details = "", url = "", trailer = ""
    public var duration = 0, scenes = 0
    public var performers: [String] = [], performerIds: [String] = [], directors: [String] = []
    public init(id: String) { self.id = id }

    public init?(tpdb m: JSONObject) {
        guard let id = m["id"]?.text, !id.isEmpty, let t = m["title"]?.text, !t.isEmpty else { return nil }
        self.id = id; title = t.trimmingCharacters(in: .whitespaces)
        date = String((m["date"]?.text ?? "").prefix(10))
        studio = m["site"]?["name"]?.text ?? m["studio"]?["name"]?.text ?? ""
        poster = firstText([m["posters"]?["large"], m["poster"], m["image"], m["background"]?["large"]])
        if !safeHttps(.string(poster)) { poster = "" }
        details = cut(m["description"]?.text ?? "", 400)
        if let u = m["url"], safeHttps(u) { url = u.text }
        trailer = trailerOf(m)
        if let du = m["duration"]?.number, du > 0 { duration = Int((du > 600 ? du / 60 : du).rounded()) }
        scenes = m["scenes"]?.array?.count ?? m["scene_count"]?.int ?? 0
        let ps = (m["performers"]?.array ?? []).compactMap { $0.object }
        // بوابة +18: أي مشاركة تاريخها يقول أقل من 18 ⇒ الفيلم كله يُستبعد
        for p in ps { let b = p["extras"]?["birthday"] ?? p["birthday"] ?? .null; if !adultOk(["birth": b]) { return nil } }
        performers = ps.compactMap { $0["name"]?.text }.filter { !$0.isEmpty }
        performerIds = ps.compactMap { ($0["parent"]?["id"] ?? $0["id"])?.text }
        directors = (m["directors"]?.array ?? []).compactMap { $0["name"]?.text ?? $0.string }.filter { !$0.isEmpty }
    }

    public var json: JSONValue {
        .object(["id": .string(id), "t": .string(title), "d": .string(date), "s": .string(studio), "p": .string(poster), "ds": .string(details),
                 "u": .string(url), "tr": .string(trailer), "du": .int(Int64(duration)), "sc": .int(Int64(scenes)),
                 "pf": .array(performers.map { .string($0) }), "pi": .array(performerIds.map { .string($0) }), "dr": .array(directors.map { .string($0) })])
    }
    public init?(_ v: JSONValue) {
        guard let o = v.object, let id = o["id"]?.text, !id.isEmpty else { return nil }
        self.id = id; title = o["t"]?.text ?? ""; date = o["d"]?.text ?? ""; studio = o["s"]?.text ?? ""; poster = o["p"]?.text ?? ""
        details = o["ds"]?.text ?? ""; url = o["u"]?.text ?? ""; trailer = o["tr"]?.text ?? ""; duration = o["du"]?.int ?? 0; scenes = o["sc"]?.int ?? 0
        performers = (o["pf"]?.array ?? []).compactMap(\.string); performerIds = (o["pi"]?.array ?? []).compactMap(\.string); directors = (o["dr"]?.array ?? []).compactMap(\.string)
    }
}
