import Foundation

// «شكلها عبر السنين»: صورها وأغلفة أعمالها اللي تاريخها مؤكد، سنة سنة، وعمرها وقتها. اللي تاريخه ناقص أو ما يثبت 18+ ما يدخل.

public struct LookShot: Identifiable, Hashable, Sendable {
    public let url: String
    public let date: String
    public let age: Int
    /// مفتاح العمل لو كانت غلاف عمل (التاريخ وقتها تاريخ الصدور).
    public let work: String?
    public let title: String
    public var id: String { url }
}
public struct LookYear: Identifiable, Sendable {
    public let year: Int
    public let shots: [LookShot]
    public var id: Int { year }
    public var ages: String {
        let a = shots.map(\.age), lo = a.min() ?? 0, hi = a.max() ?? 0
        return lo == hi ? "\(lo)" : "\(lo)–\(hi)"
    }
}

public func lookYears(_ p: Performer, works: [WorkGroup], media: [MediaItem], perYear: Int = 24, now: Date = Date()) -> [LookYear] {
    guard !p.isMinor else { return [] }
    let feedback = p.mediaFeedback, today = todayStr(now)
    var seen = Set<String>(), photos: [LookShot] = [], covers: [(LookShot, Bool)] = []
    for m in media where m.kind == .photo && m.source != "work" && m.verified && !m.explicitByType && feedback.excluded[m.id] == nil && m.date <= today {
        guard adultAtCapture(birth: p.birth, date: m.releaseDate ? yearEarlier(m.date) : m.date), let a = exactAgeAtWork(birth: p.birth, workDate: m.date), seen.insert(m.url).inserted else { continue }
        photos.append(LookShot(url: m.url, date: m.date, age: a, work: nil, title: m.sourceLabel))
    }
    for g in works where !g.p.isEmpty && g.d <= today && !g.upc && g.who.contains(where: { $0.id == p.id }) {
        // التصوير ممكن يسبق الصدور: نفس حيطة معارض التقييم، لها وللي معها
        guard let a = exactAgeAtWork(birth: p.birth, workDate: g.d), g.who.allSatisfy({ !$0.isMinor && adultAtCapture(birth: $0.birth, date: yearEarlier(g.d)) }), seen.insert(g.p).inserted else { continue }
        covers.append((LookShot(url: g.p, date: g.d, age: a, work: g.key, title: g.t), g.who.count == 1))
    }
    // صورها أول، بعدها أغلفة ما معها فيها أحد من المكتبة، ثم الباقي
    let l = photos.sorted { $0.date < $1.date } + covers.sorted { $0.1 != $1.1 ? $0.1 : $0.0.date < $1.0.date }.map(\.0)
    return Dictionary(grouping: l) { Int($0.date.prefix(4)) ?? 0 }.filter { $0.key > 0 }
        .map { LookYear(year: $0.key, shots: Array($0.value.prefix(perYear))) }.sorted { $0.year < $1.year }
}
