import Foundation

/// من وين جا مرشّح «مثل هذا».
public enum SimilarFrom: Sendable { case hers, channel, related, search }

/// اللي ندوّر مثله: فيديو موقع أو عمل من المكتبة.
public struct SimilarSeed: Sendable {
    public var title: String
    public var page = ""
    public var who: [String] = []
    public var names: [String] = []
    public var tags: [String] = []
    public var channelName = ""
    public var studio = ""
    public var hit: SiteHit?
    public init(title: String, page: String = "", who: [String] = [], names: [String] = [], tags: [String] = [], channelName: String = "", studio: String = "", hit: SiteHit? = nil) {
        self.title = title; self.page = page; self.who = who; self.names = names; self.tags = tags; self.channelName = channelName; self.studio = studio; self.hit = hit
    }
}

public struct SimilarHit: Hashable, Sendable, Identifiable {
    public var hit: SiteHit
    public var who: [String]
    public var why: String
    public var id: String { hit.page }
    public init(hit: SiteHit, who: [String], why: String = "") { self.hit = hit; self.who = who; self.why = why }
}

/// ترتيب «مثل هذا» وأسبابه. نفس tv/.../sites/Similar.kt (SimilarRules).
public enum SimilarRules {
    public struct Cand: Sendable {
        public let hit: SiteHit, who: [String], from: SimilarFrom
        public init(_ hit: SiteHit, _ who: [String], _ from: SimilarFrom) { self.hit = hit; self.who = who; self.from = from }
    }

    /// بحث حر عن مثله: أهم وسومه مع بعض، ثم الكلمات اللي تميّز عنوانه، ثم الاستديو.
    public static func queries(_ s: SimilarSeed) -> [String] {
        let own = Set(s.names.flatMap { SiteMatch.words($0) })
        let tags = s.tags.prefix(2).map { SiteTags.query($0) }.filter { !$0.isEmpty }.joined(separator: " ")
        let words = Array(SiteTaste.tokens(HitRules.display(s.title), own).filter { $0.count >= 4 }.prefix(3))
        var out: [String] = []
        for q in [tags, words.count >= 2 ? words.joined(separator: " ") : "", s.studio.trimmingCharacters(in: .whitespaces)] where !q.isEmpty && !out.contains(q) { out.append(q) }
        return out
    }

    /// الأحسن أول: نفس الممثلة، نفس القناة أو الاستديو، وسوم وكلمات مشتركة، اقتراح الموقع، ذوقه، وكامل بجودة زينة. الفيديو نفسه ونسخه
    /// ما يطلعون أبدًا، ونفس الممثلة تاخذ اثنين من كل ثلاثة بالكثير ما دام فيه غيرها.
    public static func rank(_ s: SimilarSeed, _ cands: [Cand], max limit: Int = 60, taste: (SiteHit, [String]) -> Double = { _, _ in 0 }) -> [SimilarHit] {
        let own = Set(s.names.flatMap { SiteMatch.words($0) })
        let words = Set(SiteTaste.tokens(s.title, own))
        let studio = SiteMatch.words(s.studio).joined()
        var from: [String: Set<SimilarFrom>] = [:]
        for c in cands { from[c.hit.page, default: []].insert(c.from) }
        let me = s.hit.map { HitRules.Key($0, noise: own, picture: !$0.thumb.isEmpty) }
        var scored: [(p: Double, x: SimilarHit, hers: Bool)] = [], seen = Set<String>()
        for c in cands where seen.insert(c.hit.page).inserted {
            let h = c.hit
            if h.page == s.page || HitRules.mix(h.title) || (h.durSec > 0 && h.durSec < 300) { continue }
            if let me, HitRules.sameVideo(me, HitRules.Key(h, noise: own, picture: !h.thumb.isEmpty)) { continue }
            let tags = SiteTags.of(h), shared = s.tags.filter(tags.contains)
            let same = c.who.filter(s.who.contains), place = from[h.page] ?? []
            let sameWords = SiteTaste.tokens(h.title, own).filter(words.contains).count
            let sameStudio = studio.count >= 4 && SiteMatch.words(h.title).joined().contains(studio)
            let q = SiteChoice.quality(h)
            var p = 0.0
            if !same.isEmpty { p += 2.2 + 0.6 * Double(same.count - 1) }
            if place.contains(.channel) || sameStudio { p += 1.6 }
            if place.contains(.related) { p += 1 }
            if !s.tags.isEmpty { let of = Swift.max(2, Swift.min(4, s.tags.count)), part = Double(shared.count) / Double(of); p += part * 2.4 }
            let shown = Double(Swift.min(3, sameWords))
            p += shown * 0.45
            p += taste(h, c.who) * 1.2
            if HitRules.full(h.durSec, 0) { p += 0.8 }
            if q >= 1080 { p += 0.5 } else if q >= 720 { p += 0.35 } else if q > 0 { p -= 0.4 }
            scored.append((p, SimilarHit(hit: h, who: c.who, why: why(s, shared, same, place, sameStudio)), !same.isEmpty))
        }
        let order = scored.enumerated().sorted { a, b in a.element.p != b.element.p ? a.element.p > b.element.p : a.offset < b.offset }.map(\.element)
        let by = Dictionary(order.map { ($0.x.hit.page, $0) }, uniquingKeysWith: { a, _ in a })
        var hers: [SimilarHit] = [], rest: [SimilarHit] = []
        for g in HitRules.groups(order.map(\.x.hit)) {
            guard let first = g.first, let t = by[first.page] else { continue }
            var x = t.x
            x.hit.others = Array(g.dropFirst().prefix(6))
            if t.hers { hers.append(x) } else { rest.append(x) }
        }
        return Array(mix(hers, rest).prefix(limit))
    }

    private static func why(_ s: SimilarSeed, _ shared: [String], _ same: [String], _ place: Set<SimilarFrom>, _ sameStudio: Bool) -> String {
        if !same.isEmpty { return shared.first.map { "نفس الممثلة · " + SiteTags.title($0) } ?? "نفس الممثلة" }
        if place.contains(.channel) { return s.channelName.isEmpty ? "نفس القناة" : "من «\(s.channelName)»" }
        if sameStudio { return "من «\(s.studio)»" }
        if !shared.isEmpty { return shared.prefix(2).map { SiteTags.title($0) }.joined(separator: " · ") }
        return place.contains(.related) ? "الموقع يقترحه معه" : "قريب منه"
    }

    private static func mix(_ hers: [SimilarHit], _ rest: [SimilarHit]) -> [SimilarHit] {
        var out: [SimilarHit] = [], i = 0, j = 0
        while i < hers.count || j < rest.count {
            if i < hers.count, out.count % 3 != 2 || j >= rest.count { out.append(hers[i]); i += 1 }
            else if j < rest.count { out.append(rest[j]); j += 1 }
        }
        return out
    }
}

/// وش تعرض «لمحات» وبأي ترتيب. نفس tv/.../sites/Glimpse.kt (GlimpseRules).
public enum GlimpseRules {
    public struct Item: Hashable, Sendable, Identifiable {
        public var hit: SiteHit
        public var who: [String]
        public var why: String
        public var id: String { hit.page }
        public init(_ hit: SiteHit, _ who: [String], _ why: String = "") { self.hit = hit; self.who = who; self.why = why }
    }

    /// كامل، واضح، مؤكد، وعنده شي ينعرض قبل ما ينفتح.
    public static func fits(_ h: SiteHit) -> Bool {
        let q = SiteChoice.quality(h)
        return h.sure && HitRules.full(h.durSec, 0) && !HitRules.mix(h.title) && (q == 0 || q >= 720) && SitePeek.has(h)
    }

    /// بذوقه، واللي جودته معروفة وله مقطع حقيقي أول. اللي مر عليه هنا ما يرجع، وما تجي نفس الممثلة مرتين ورا بعض، وكل خامس واحد من
    /// برا المعتاد عشان يبقى يتعلم.
    public static func order(_ items: [Item], shown: Set<UInt32>, last: [String] = [], taste: (Item) -> Double) -> [Item] {
        var pages = Set<String>()
        var scored: [(n: Int, i: Item, p: Double)] = []
        for i in items where fits(i.hit) && !shown.contains(key(i.hit.page)) && pages.insert(i.hit.page).inserted {
            var p = taste(i)
            if !i.hit.clip.isEmpty { p += 0.35 }
            if SiteChoice.quality(i.hit) >= 1080 { p += 0.15 }
            scored.append((scored.count, i, p))
        }
        scored.sort { a, b in a.p != b.p ? a.p > b.p : a.n < b.n }
        var l: [Item] = scored.map { $0.i }
        var out: [Item] = [], before = Set(last)
        while !l.isEmpty {
            let from = out.count % 5 == 4 && l.count >= 6 ? l.count / 2 : 0
            var at = 0
            for i in Array(from..<l.count) + Array(0..<from) where before.isDisjoint(with: l[i].who) { at = i; break }
            let x = l.remove(at: at)
            out.append(x); before = Set(x.who)
        }
        return out
    }
    public static func key(_ page: String) -> UInt32 { SiteNews.mark(page) }

    /// [shown] ومعه هالفيديو ونسخه، الأحدث أول.
    public static func met(_ shown: [UInt32], _ h: SiteHit, max limit: Int = 4000) -> [UInt32] {
        var seen = Set<UInt32>()
        return Array((h.copies.map { key($0.page) } + shown).filter { seen.insert($0).inserted }.prefix(limit))
    }
}
