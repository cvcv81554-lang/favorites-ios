import Foundation

/// وش يحب، من اللي سواه بفيديوهات المواقع: شافها طويل، حفظها، سكّرها بسرعة، أخفاها، ومن تقييماته للأعمال والممثلات.
/// يرتب بس، ما يخفي شي. نفس التلفزيون tv/.../sites/Taste.kt.
public struct SiteTaste: Sendable {
    private var words: [String: Double] = [:]
    private var people: [String: Double] = [:]
    private var sites: [String: Double] = [:]
    private var lengths = [Double](repeating: 0, count: 5)
    private var own: Set<String> = []
    public var known: Bool { !words.isEmpty || !people.isEmpty }

    static let stop = Set(("video videos full scene hot sexy sex porn xxx part with gets fuck fucks fucked fucking hard big her his for and the from you your she him new "
        + "girl girls babe woman man guy after before into over this that when while onlyfans official hd 4k").split(separator: " ").map(String.init))

    static func tokens(_ s: String, _ own: Set<String>) -> [String] {
        var seen = Set<String>()
        return SiteMatch.words(s).filter { $0.count >= 3 && !stop.contains($0) && !own.contains($0) && !$0.allSatisfy(\.isNumber) && seen.insert($0).inserted }
    }
    static func bucket(_ sec: Int) -> Int { sec < 600 ? 0 : sec < 1200 ? 1 : sec < 2100 ? 2 : sec < 3600 ? 3 : 4 }

    /// كيف راح التشغيل: شافه طويل = زين، سكّره خلال دقيقة ونص = لا.
    public static func outcome(watched: Int, dur: Int) -> Double {
        if watched >= 900 || (dur > 0 && Double(watched) >= Double(dur) * 0.5) { return 1 }
        if watched >= 300 { return 0.5 }
        return watched < 90 && dur > 300 ? -0.7 : 0.1
    }

    /// [clips]: ميله من المقاطع (``OneTaste/clips(_:)``).
    public init(performers: [Performer], works: [WorkGroup], marks: SiteMarks, clips: [String: Double] = [:]) {
        let own = Set(performers.flatMap { SiteMatch.words($0.name) })
        self.own = own
        typealias Sum = (v: Double, n: Int)
        var word: [String: Sum] = [:], site: [String: Sum] = [:], person: [String: Sum] = [:]
        var len = [Sum](repeating: (0, 0), count: 5)
        func add(_ d: inout [String: Sum], _ k: String, _ v: Double) { let o = d[k] ?? (0, 0); d[k] = (o.v + v, o.n + 1) }
        func learn(_ title: String, _ tags: [String], _ v: Double) {
            for w in Self.tokens(title, own) + tags.flatMap({ Self.tokens($0, own) }) { add(&word, w, v) }
        }
        for p in marks.played {
            let v = Self.outcome(watched: p.watched, dur: p.dur)
            learn(p.title, [], v)
            add(&site, p.site, v)
            if p.dur > 0 { let b = Self.bucket(p.dur); len[b] = (len[b].v + v, len[b].n + 1) }
            for id in p.who { add(&person, id, v) }
        }
        for s in marks.saved { learn(s.title, [], 1) }
        for t in marks.hiddenTitles { learn(t, [], -0.8) }
        for t in marks.refused { learn(t, [], -0.5) }
        for x in marks.rated { learn(x.title, [], (x.stars - 3) / 2.5); for id in x.who { add(&person, id, (x.stars - 3) / 2.5) } }
        for w in works { if w.r > 0 { learn(w.s, w.tg, Double(w.r - 3) / 2.5) } else if w.fav { learn(w.s, w.tg, 0.8) } }
        // كلمة مرة وحدة ما تقول كثير: تنسحب للصفر لين تتكرر
        func shrink(_ s: Sum?, _ by: Double) -> Double { s.map { $0.v / (Double($0.n) + by) } ?? 0 }
        words = word.mapValues { shrink($0, 3) * 1.2 }.filter { abs($0.value) >= 0.08 }
        for p in performers {
            let v = (p.rating > 0 ? (p.rating - 3) * 0.25 : 0) + (p.fav ? 0.25 : 0) + OneTaste.joined(shrink(person[p.id], 3) * 0.6, clips[p.id] ?? 0)
            if abs(v) > 0.01 { people[p.id] = v }
        }
        sites = site.mapValues { shrink($0, 5) * 0.5 }
        lengths = len.map { shrink($0, 5) * 0.6 }
    }

    /// ‎−1…1 والكلمة اللي رفعته أكثر.
    public func of(_ h: SiteHit, who: [String], tags: [String] = []) -> (score: Double, why: String) {
        var s = 0.0, top = 0.0, why = ""
        let ws = Self.tokens(h.title, own) + tags.flatMap { Self.tokens($0, own) }
        for w in ws { if let v = words[w] { s += v; if v > top { top = v; why = w } } }
        if !ws.isEmpty { s /= 1 + log(1 + Double(ws.count) / 4) }
        s += who.compactMap { people[$0] }.max() ?? 0
        s += sites[h.siteId] ?? 0
        if h.durSec > 0 { s += lengths[Self.bucket(h.durSec)] }
        return (2 / (1 + exp(-s)) - 1, top >= 0.35 ? why : "")
    }

    /// يتعلم من «مو فلانة»: هالعنوان مثل اللي قال إنها مو لها؟ أغلب كلمات واحد مرفوض، أو كلمة في اثنين مرفوضة ومو في ولا واحد أعجبه لها.
    public static func rejected(_ title: String, wrong: [String], good: [String], own: Set<String>) -> Bool {
        if wrong.isEmpty { return false }
        let t = Set(tokens(title, own))
        if t.isEmpty { return false }
        let bad = wrong.map { Set(tokens($0, own)) }
        if bad.contains(where: { b in b.count >= 3 && b.intersection(t).count * 10 >= b.count * 7 }) { return true }
        let fine = Set(good.flatMap { tokens($0, own) })
        return t.contains { w in w.count >= 4 && !fine.contains(w) && bad.filter { $0.contains(w) }.count >= 2 }
    }
}
