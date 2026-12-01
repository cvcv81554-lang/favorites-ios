import Foundation

// MARK: - الثنائيات

/// ثنائي من مكتبتك ظهرتا معًا: عدد الأعمال المشتركة، ومتوسط تقييمك لها (إن قيّمت)، وما شاهدته منها.
public struct Pairing: Identifiable, Sendable {
    public let a: Performer, b: Performer
    public let count: Int, seen: Int
    public let avgRating: Double?
    public let works: [String]
    public var id: String { a.id < b.id ? "\(a.id)|\(b.id)" : "\(b.id)|\(a.id)" }
}

/// كل الثنائيات (اثنتان أو أكثر من مكتبتك في العمل نفسه)، الأكثر أعمالًا أولًا. [minCount] حد أدنى.
public func pairings(_ works: [WorkGroup], minCount: Int = 1) -> [Pairing] {
    var acc: [String: (Performer, Performer, Int, Int, [Int], [String])] = [:]
    for g in works where g.who.count >= 2 {
        let ps = g.who.filter { !$0.isMinor }.sorted { $0.id < $1.id }
        for i in 0..<ps.count { for j in (i + 1)..<ps.count {
            let k = "\(ps[i].id)|\(ps[j].id)"
            var e = acc[k] ?? (ps[i], ps[j], 0, 0, [], [])
            e.2 += 1; if g.seen { e.3 += 1 }; if g.r > 0 { e.4.append(g.r) }; e.5.append(g.key)
            acc[k] = e
        } }
    }
    return acc.values.filter { $0.2 >= minCount }.map { e in
        Pairing(a: e.0, b: e.1, count: e.2, seen: e.3, avgRating: e.4.isEmpty ? nil : Double(e.4.reduce(0, +)) / Double(e.4.count), works: e.5)
    }.sorted { $0.count != $1.count ? $0.count > $1.count : ($0.avgRating ?? 0) > ($1.avgRating ?? 0) }
}

// MARK: - التقويم

public struct CalendarEvent: Identifiable, Sendable {
    public enum Kind: String, Sendable { case release, birthday }
    public let kind: Kind
    public let day: String          // yyyy-mm-dd
    public let title: String
    public let performerIds: [String]
    public let workKey: String?
    public var id: String { "\(kind.rawValue)|\(day)|\(workKey ?? performerIds.joined())" }
}

/// أحداث شهر: إصدارات أعمال من تتابعهن (مفضلة أو 3.5+) وأعياد ميلادهن. القاصر لا تظهر.
public func calendarEvents(year: Int, month: Int, works: [WorkGroup], lib: [Performer]) -> [String: [CalendarEvent]] {
    let prefix = String(format: "%04d-%02d-", year, month)
    let follow = Set(lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 3.5) }.map(\.id))
    var out: [String: [CalendarEvent]] = [:]
    for g in works where g.d.hasPrefix(prefix) {
        let who = g.who.filter { follow.contains($0.id) }
        guard !who.isEmpty else { continue }
        out[g.d, default: []].append(CalendarEvent(kind: .release, day: g.d, title: g.t, performerIds: who.map(\.id), workKey: g.key))
    }
    for p in lib where follow.contains(p.id) {
        let b = p.birth
        guard b.count == 10, Int(b.dropFirst(5).prefix(2)) == month, let d = Int(b.suffix(2)) else { continue }
        let day = String(format: "%04d-%02d-%02d", year, month, d)
        let age = year - (Int(b.prefix(4)) ?? year)
        out[day, default: []].append(CalendarEvent(kind: .birthday, day: day, title: "\(p.name) — تكمل \(age)", performerIds: [p.id], workKey: nil))
    }
    return out
}

// MARK: - البلدان والدفعات

/// مكتبتك حسب البلد (رمز البلد بحروف كبيرة)، الأكثر أولًا.
public func byCountry(_ lib: [Performer]) -> [(code: String, performers: [Performer])] {
    var m: [String: [Performer]] = [:]
    for p in lib where !p.isMinor { let c = p.country.trimmingCharacters(in: .whitespaces).uppercased(); m[c.isEmpty ? "?" : c, default: []].append(p) }
    return m.map { ($0.key, $0.value.sorted { $0.rating > $1.rating }) }.sorted { $0.1.count != $1.1.count ? $0.1.count > $1.1.count : $0.0 < $1.0 }
}

/// سنة بداية مسيرتها: من سجلها (cs) أو من بياناتها الموثّقة.
public func careerStart(_ p: Performer, feats: Features?) -> Int? {
    if let s = Int(p.raw["cs"]?.text ?? ""), s > 1950 { return s }
    if let v = feats?["career_start_year"]?.num, v > 1950 { return Int(v) }
    return nil
}

/// «الدفعات»: مكتبتك حسب سنة البداية، الأحدث أولًا.
public func cohorts(_ lib: [Performer], feats: [String: Features]) -> [(year: Int, performers: [Performer])] {
    var m: [Int: [Performer]] = [:]
    for p in lib where !p.isMinor { if let y = careerStart(p, feats: feats[p.id]) { m[y, default: []].append(p) } }
    return m.map { ($0.key, $0.value.sorted { $0.rating > $1.rating }) }.sorted { $0.0 > $1.0 }
}
