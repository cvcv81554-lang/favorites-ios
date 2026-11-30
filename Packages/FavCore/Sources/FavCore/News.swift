import Foundation

/// «آخر الأخبار»: ما جدّ عند ممثلاتك — من بياناتك والمصادر الرسمية فقط، لا أخبار مخترعة.
public struct NewsItem: Identifiable, Sendable {
    public enum Kind: String, Sendable { case released, found, upcoming, birthday }
    public let kind: Kind
    /// تاريخ الحدث yyyy-mm-dd (الإصدار، أو تاريخ اكتشافه، أو عيد الميلاد).
    public let date: String
    public let title: String
    public let detail: String
    public let performerIds: [String]
    public let image: String
    public let workKey: String?
    public var id: String { "\(kind.rawValue)|\(workKey ?? performerIds.joined(separator: ","))|\(date)" }
}

/// سجل ما اكتُشف عند تحديث الأعمال (kv: news_log): عمل جديد ظهر في المصدر لأول مرة.
public func newsLogEntry(performerId: String, work w: JSONObject, now: Date = Date()) -> JSONObject {
    ["at": .string(todayStr(now)), "p": .string(performerId), "t": w["t"] ?? .string(""), "s": w["s"] ?? .string(""),
     "d": w["d"] ?? .string(""), "y": w["y"] ?? .string(""), "img": w["p"] ?? .string(""), "k": .string(wKeyOf(w))]
}

/// يبني الأخبار: أعمال صدرت حديثًا، أعمال اكتُشفت عند آخر تحديث، الإصدارات القادمة، وأعياد الميلاد القريبة.
/// [following]: من تتابعهن (المفضلات وتقييم 4+). القاصر لا تظهر أبدًا.
public func newsFeed(works: [WorkGroup], lib: [Performer], log: [JSONObject], now: Date = Date(), days: Int = 45) -> [NewsItem] {
    let following = lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) }
    let ids = Set(following.map(\.id))
    let today = todayStr(now)
    let since = todayStr(gregorian.date(byAdding: .day, value: -days, to: now) ?? now)
    var out: [NewsItem] = []
    var seenKeys = Set<String>()
    for g in works {
        let who = g.who.filter { ids.contains($0.id) }
        guard !who.isEmpty else { continue }
        let names = who.prefix(3).map(\.name).joined(separator: " و")
        if g.isUpcoming(now: now) && !g.d.isEmpty {
            out.append(NewsItem(kind: .upcoming, date: g.d, title: g.t, detail: "\(names) · \(g.s.isEmpty ? "" : g.s + " · ")يصدر \(g.d)", performerIds: who.map(\.id), image: g.p, workKey: g.key))
        } else if !g.d.isEmpty && g.d >= since && g.d <= today {
            out.append(NewsItem(kind: .released, date: g.d, title: g.t, detail: "\(names)\(g.s.isEmpty ? "" : " · " + g.s)", performerIds: who.map(\.id), image: g.p, workKey: g.key))
            seenKeys.insert(g.key)
        }
    }
    // ما اكتُشف حديثًا ولم يظهر أعلاه (تاريخ إصدار أقدم أو مجهول) — آخر 30 يومًا من الاكتشاف
    let foundSince = todayStr(gregorian.date(byAdding: .day, value: -30, to: now) ?? now)
    var byTS: [String: WorkGroup] = [:]
    for g in works { byTS["\(wkey(g.t))|\(wkey(g.s))"] = byTS["\(wkey(g.t))|\(wkey(g.s))"] ?? g }
    var foundDone = Set<String>()
    for e in log.reversed() {
        guard let pid = e["p"]?.string, ids.contains(pid), let at = e["at"]?.string, at >= foundSince else { continue }
        let k = e["k"]?.text ?? ""
        let g = byTS[k]
        if let g, seenKeys.contains(g.key) || g.isUpcoming(now: now) { continue }
        if !foundDone.insert("\(pid)#\(k)").inserted { continue }
        let name = following.first { $0.id == pid }?.name ?? ""
        let rel = (e["d"]?.text).flatMap { $0.isEmpty ? nil : $0 } ?? e["y"]?.text ?? ""
        out.append(NewsItem(kind: .found, date: at, title: e["t"]?.text ?? "", detail: "\(name) · أُضيف للمصادر\(rel.isEmpty ? "" : " (إصدار \(rel))")",
                            performerIds: [pid], image: e["img"]?.text ?? "", workKey: g?.key))
    }
    for (p, inDays, age) in upcomingBirthdays(following, days: 7, now: now) {
        let d = todayStr(gregorian.date(byAdding: .day, value: inDays, to: now) ?? now)
        out.append(NewsItem(kind: .birthday, date: d, title: p.name, detail: inDays == 0 ? "عيد ميلادها اليوم — تكمل \(age)" : "عيد ميلادها بعد \(inDays) يوم — تكمل \(age)",
                            performerIds: [p.id], image: p.cover, workKey: nil))
    }
    return out.sorted { a, b in
        // القادمة تُرتَّب تصاعديًا، والباقي الأحدث أولًا
        if a.kind == .upcoming && b.kind == .upcoming { return a.date < b.date }
        return a.date > b.date
    }
}

/// إبقاء آخر [max] إدخال في سجل الأخبار.
public func trimNewsLog(_ log: [JSONObject], max: Int = 400) -> [JSONObject] { log.count > max ? Array(log.suffix(max)) : log }
