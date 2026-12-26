import Foundation

/// كيف اشتغل موقع على هالجهاز: مجاميع بس، بلا عناوين ولا روابط.
public struct SiteStats: Codable, Equatable, Sendable {
    public var starts = 0, failures = 0, ms = 0, height = 0
    public init() {}
    public var attempts: Int { starts + failures }
    public var mean: Int { starts == 0 ? 0 : ms / starts }
    public func add(ok: Bool, ms t: Int, height h: Int) -> SiteStats {
        var s = self
        if ok { s.starts += 1; s.ms += min(180_000, max(1, t)); if (144...4320).contains(h) { s.height = h } } else { s.failures += 1 }
        return s
    }
}

/// نفس الفيديو من عدة مواقع = بطاقة وحدة بأحسن نسخة، وترتيب المواقع والنتايج.
/// نفس التلفزيون: tv/.../sites/SourceChoice.kt وترتيب SiteFeed في ui/sites/SiteRows.kt.
public enum SiteChoice {
    /// ترتيب ثابت بمفتاحين، الأعلى أول، والتعادل بمكانه.
    private struct Ranked {
        let i: Int
        let first: Int
        let then: Double
        var hit: SiteHit?
        static func before(_ a: Ranked, _ b: Ranked) -> Bool {
            if a.first != b.first { return a.first > b.first }
            if a.then != b.then { return a.then > b.then }
            return a.i < b.i
        }
    }

    public static func longForm(_ h: SiteHit) -> Bool {
        h.durSec >= 600 && !rxHas(#"(?i)\b(trailer|preview|sample|teaser|promo|excerpt|highlights?)\b"#, h.title)
    }
    static func readPixels(_ title: String) -> Int {
        switch (rx1(#"(?i)\b(4k|2160p|1080p|720p|480p|360p|uhd|hd)\b"#, title) ?? "").lowercased() {
        case "4k", "uhd", "2160p": return 2160
        case "1080p": return 1080
        case "720p", "hd": return 720
        case "480p": return 480
        case "360p": return 360
        default: return 0
        }
    }
    /// أحسن دقة معروفة للنتيجة.
    public static func quality(_ h: SiteHit) -> Int { max(h.q, HitRules.facts(h.title).pixels) }

    static func merit(_ h: SiteHit, _ s: SiteStats, _ preference: Int?) -> Double {
        let q = quality(h), resolution = min(1080, q > 0 ? q : s.height)
        let reliability = (Double(s.starts) + 2) / (Double(s.attempts) + 4)
        let speed = s.starts == 0 ? 0.5 : 1 / (1 + Double(s.mean) / 4000)
        return 4 * reliability + 2 * speed + Double(resolution) / 360 + h.score + (preference.map { 1.5 / Double(1 + $0) } ?? 0)
    }

    public static func group(_ hits: [SiteHit], fullOnly: Bool = false, order: [String] = [], stats: [String: SiteStats] = [:]) -> [SiteHit] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return HitRules.groups(fullOnly ? hits.filter(longForm) : hits).map { list in
            if list.count == 1 { return list[0] }
            // نسخة أقصر بكثير من الباقي تبقى احتياط
            let longest = list.map(\.durSec).max() ?? 0
            var rows: [Ranked] = []
            for (i, h) in list.enumerated() {
                rows.append(Ranked(i: i, first: h.durSec >= longest * 9 / 10 ? 1 : 0, then: merit(h, stats[h.siteId] ?? SiteStats(), rank[h.siteId]), hit: h))
            }
            rows.sort(by: Ranked.before)
            let sorted: [SiteHit] = rows.compactMap(\.hit)
            var first = sorted[0]
            // نسخة مؤكدة تثبت الباقي
            first.others = Array(sorted.dropFirst().prefix(9))
            first.sure = list.contains(where: \.sure)
            first.work = list.lazy.compactMap(\.work).first
            if first.names.isEmpty { first.names = list.first { !$0.names.isEmpty }?.names ?? [] }
            if first.thumb.isEmpty { first.thumb = list.first { !$0.thumb.isEmpty }?.thumb ?? "" }
            return first
        }
    }

    /// 0…1 كيف اشتغل الموقع هنا: ينجح، يبدأ بسرعة، جودته زينة. ما انجرّب كفاية = الوسط.
    public static func standing(_ s: SiteStats) -> Double {
        if s.attempts < 3 { return 0.55 }
        let reliability = Double(s.starts + 1) / Double(s.attempts + 2)
        let speed = s.starts == 0 ? 0 : 1 / (1 + Double(s.mean) / 6000)
        return 0.6 * reliability + 0.2 * speed + 0.2 * Double(min(1080, s.height)) / 1080
    }

    /// ترتيبه هو أول، بعده اللي اشتغلت أحسن هنا.
    public static func ordered(_ sites: [SiteDef], order: [String], stats: [String: SiteStats]) -> [SiteDef] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var rows: [Ranked] = []
        for (i, d) in sites.enumerated() {
            rows.append(Ranked(i: i, first: -(rank[d.id] ?? 1_000_000), then: standing(stats[d.id] ?? SiteStats())))
        }
        rows.sort(by: Ranked.before)
        return rows.map { sites[$0.i] }
    }

    /// نسخ فيديو واحد: الأوضح أول، والمتساوية بترتيبها.
    public static func byPicture(_ l: [SiteHit]) -> [SiteHit] {
        l.enumerated().sorted { quality($0.element) != quality($1.element) ? quality($0.element) > quality($1.element) : $0.offset < $1.offset }.map(\.element)
    }

    // MARK: ترتيب نتايج ممثلة

    /// المؤكدة والكاملة أول، بعدها الجودة: 1080 وفوق، 720 أو مجهولة، أقل.
    public static func grade(_ h: SiteHit, stats: [String: SiteStats] = [:]) -> Int {
        let q = quality(h)
        let picture: Int
        if q >= 1080 { picture = 9 } else if q >= 720 { picture = 6 } else if q > 0 { picture = 0 }
        else { picture = (1...719).contains(stats[h.siteId]?.height ?? 0) ? 3 : 5 }
        let length = h.durSec >= HitRules.fullSec && !HitRules.mix(h.title) ? 40 : h.durSec >= 300 ? 20 : 0
        return (h.sure ? 100 : 0) + length + picture
    }

    /// [wide]: داخل نفس الدرجة تتناوب المواقع، عشان ما يغطي موقع واحد الشاشة.
    public static func order(_ hits: [SiteHit], wide: Bool, limit: Int = .max, stats: [String: SiteStats] = [:]) -> [SiteHit] {
        var by: [Int: [SiteHit]] = [:]
        for h in hits { by[grade(h, stats: stats), default: []].append(h) }
        return Array(by.keys.sorted(by: >).flatMap { wide ? takeTurns(by[$0]!, by: \.siteId) : by[$0]! }.prefix(limit))
    }

    /// واحد من كل مجموعة بالدور (المجموعات بترتيب ظهورها).
    public static func takeTurns<T, K: Hashable>(_ l: [T], by key: (T) -> K) -> [T] {
        var order: [K] = [], by: [K: [T]] = [:]
        for x in l { let k = key(x); if by[k] == nil { order.append(k) }; by[k, default: []].append(x) }
        if order.count < 2 { return l }
        var out: [T] = [], i = 0
        out.reserveCapacity(l.count)
        while out.count < l.count { for k in order { if let g = by[k], i < g.count { out.append(g[i]) } }; i += 1 }
        return out
    }

    /// قائمة تكبر وهو يشوف: ما يختفي شي لين يخلص البحث.
    public static func neverShrink(_ had: [SiteHit], _ now: [SiteHit]) -> [SiteHit] {
        let pages = Set(now.flatMap { $0.copies.map(\.page) })
        return now + had.filter { !pages.contains($0.page) }
    }

    /// أحسن نتيجة لعمل بين المتقاربات: الكاملة والأوضح.
    public static func best(_ hits: [SiteHit], stats: [String: SiteStats] = [:]) -> SiteHit? {
        guard let top = hits.first?.score else { return nil }
        var out: (h: SiteHit, g: Int)?
        for h in hits where h.score >= top - 0.06 { let g = grade(h, stats: stats); if g > (out?.g ?? -1) { out = (h, g) } }
        return out?.h
    }
}
