import Foundation

/// اللي يلقاه التطبيق لحاله في المواقع: «جديد مفضلاتك في المواقع» و«لقيت لك». على هالجوال بس.
/// نفس التلفزيون: tv/.../sites/SiteNews.kt و SitePrep.kt.
public struct SiteNews: Codable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var hit: KeptHit
        public var fresh: Bool
        /// مفتاح القناة اللي جا منها ([Follow])؛ nil = لمفضلة.
        public var from: String?
        public init(hit: KeptHit, fresh: Bool, from: String? = nil) { self.hit = hit; self.fresh = fresh; self.from = from }
    }
    public var items: [Item] = []
    /// الممثلة ← آخر نظرة سريعة، وآخر تجهيز كامل (ملي ثانية).
    public var at: [String: Int64] = [:]
    public var prep: [String: Int64] = [:]
    /// الممثلة ← بصمات الصفحات اللي مرت علينا.
    public var known: [String: [UInt32]] = [:]
    /// عمل المكتبة ← النسخة الكاملة اللي لقيناها، وآخر مرة دورنا له.
    public var found: [String: KeptHit] = [:]
    public var tried: [String: Int64] = [:]
    public init() {}

    /// الجديد كأخبار بنفس معرّفات التلفزيون (Alerts.kt)، فما يجي عن نفس الفيديو تنبيهين.
    public func alerts(marks: SiteMarks) -> [TVAlert] {
        let follows = Set(marks.follows.map(\.key))
        return items.compactMap { i in
            // قناة يتابعها يمكن ما يكون في فيديوها أحد من المكتبة: ‎pid‎ فاضي
            let pid = i.hit.who.first ?? ""
            guard i.fresh, i.from.map(follows.contains) ?? !pid.isEmpty, !marks.hidden.contains(i.hit.page), !marks.seen.contains(i.hit.page),
                  pid.isEmpty || !marks.notHer.contains(pid + "|" + i.hit.page) else { return nil }
            return TVAlert(json: .object(["id": .string("siteNew:" + i.hit.page), "kind": .string("siteNew"), "pid": .string(pid), "page": .string(i.hit.page), "title": .string(i.hit.title), "at": .int(i.hit.at)]))
        }
    }

    public static let day: Int64 = 22 * 3_600_000
    static let dayMs: Int64 = 24 * 3_600_000

    /// بصمة ثابتة بين التشغيلات (hashValue تتغيّر كل مرة).
    static func mark(_ page: String) -> UInt32 { page.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }

    /// نظرة على نتايج ممثلة: الأولى تعبّي الصف بس (ما نقدر نقول عن شي إنه جديد).
    public mutating func step(_ pid: String, _ hits: [SiteHit], now: Int64, full: Bool = false) {
        let old = Set(known[pid] ?? [])
        let good = hits.filter { h in
            let q = SiteChoice.quality(h)
            return h.sure && h.durSec >= HitRules.fullSec && !HitRules.mix(h.title) && (q == 0 || q >= 720)
        }
        // أول بحث كامل يلقى كل اللي ما وصلته النظرات السريعة: مو جديد
        let first = known[pid] == nil || (full && prep[pid] == nil)
        let add = (first ? good.prefix(2) : good.filter { h in !h.copies.contains { old.contains(Self.mark($0.page)) } }.prefix(4))
            .map { Item(hit: KeptHit($0, who: [pid], at: now), fresh: !first) }
        join(Array(add), now)
        remember(pid, hits, now)
    }

    private mutating func join(_ add: [Item], _ now: Int64) {
        let kept = items.filter { now - $0.hit.at < ($0.fresh ? 10 : 3) * Self.dayMs }
        var pages = Set<String>()
        let all = (add + kept).filter { pages.insert($0.hit.page).inserted }
        let l = all.filter(\.fresh) + all.filter { !$0.fresh }
        items = Array(l.filter { $0.from == nil }.prefix(60)) + Array(l.filter { $0.from != nil }.prefix(60))
    }
    private mutating func remember(_ key: String, _ hits: [SiteHit], _ now: Int64) {
        var met = known[key] ?? [], seen = Set(met)
        for h in hits { for c in h.copies { let m = Self.mark(c.page); if seen.insert(m).inserted { met.append(m) } } }
        known[key] = Array(met.suffix(1500))
        at[key] = now
    }

    /// نظرة على قناة يتابعها: اللي ما كان موجود جديد، وأول نظرة تعرض ثلاثة بس. [who]: ممثلات المكتبة في الفيديو، nil = ما ينعرض ([SiteStranger]).
    public mutating func channelStep(_ key: String, _ hits: [SiteHit], now: Int64, who: (SiteHit) -> [String]?) {
        let k = "c:" + key, old = Set(known[k] ?? []), first = known[k] == nil
        var add: [Item] = []
        for h in hits where add.count < (first ? 3 : 8) && (h.durSec == 0 || h.durSec >= 300) && !HitRules.mix(h.title) && (first || !old.contains(Self.mark(h.page))) {
            guard let w = who(h) else { continue }
            add.append(Item(hit: KeptHit(h, who: w, at: now), fresh: !first, from: key))
        }
        join(add, now)
        remember(k, hits, now)
    }
    /// ما ردت القناة: بعد ثلاث ساعات.
    public mutating func channelNothing(_ key: String, now: Int64) { at["c:" + key] = now - Self.day + 3 * 3_600_000 }
    /// قنوات ما عاد يتابعها: فيديوهاتها تطلع من الصف.
    public mutating func forget(except follows: Set<String>) {
        func gone(_ k: String) -> Bool { k.hasPrefix("c:") && !follows.contains(String(k.dropFirst(2))) }
        items = items.filter { $0.from.map(follows.contains) ?? true }
        at = at.filter { !gone($0.key) }; known = known.filter { !gone($0.key) }
    }
    /// القنوات اللي جا دورها، الأقدم أول.
    public func dueChannels(_ l: [Follow], now: Int64) -> [Follow] {
        func last(_ f: Follow) -> Int64 { at["c:\(f.key)"] ?? 0 }
        let due: [Follow] = l.filter { f in now - last(f) > Self.day }
        return due.sorted { a, b in last(a) < last(b) }
    }

    /// ما طلع شي: الشبكة طاحت أو ما لها شي. ينعاد بعد ساعتين.
    public mutating func nothing(_ pid: String, now: Int64) { at[pid] = now - Self.day + 2 * 3_600_000 }

    public mutating func prepared(_ pid: String, _ hits: [SiteHit], now: Int64) {
        if hits.isEmpty { prep[pid] = now - 18 * 3_600_000; return }
        step(pid, hits, now: now, full: true)
        prep[pid] = now
    }

    public mutating func triedWork(_ key: String, _ hit: SiteHit?, who: [String], now: Int64) {
        tried = tried.filter { now - $0.value < 30 * Self.dayMs }
        tried[key] = now
        if let hit { found[key] = KeptHit(hit, who: who, at: now) }
    }

    /// نسخ كاملة لأعمال المكتبة طلعت في أي بحث عنها.
    public mutating func met(_ hits: [SiteHit], pid: String, works: [String: WorkGroup], now: Int64) -> Bool {
        var add: [String: (h: SiteHit, g: Int)] = [:]
        for h in hits {
            guard let k = h.work, let w = works[k], h.sure, found[k] == nil, HitRules.full(h.durSec, workSeconds(w.du)),
                  !(1...719).contains(SiteChoice.quality(h)) else { continue }
            let g = SiteChoice.grade(h)
            if g > (add[k]?.g ?? -1) { add[k] = (h, g) }
        }
        if add.isEmpty { return false }
        for (k, v) in add { found[k] = KeptHit(v.h, who: [pid], at: now) }
        if found.count > 400 { found = Dictionary(uniqueKeysWithValues: found.sorted { $0.value.at > $1.value.at }.prefix(400).map { ($0.key, $0.value) }) }
        return true
    }

    /// اللي جا دورهن للنظرة اليومية، الأقدم أول.
    public func due(_ favs: [Performer], now: Int64) -> [Performer] {
        Array(favs.filter { now - (at[$0.id] ?? 0) > Self.day }.sorted { (at[$0.id] ?? 0) < (at[$1.id] ?? 0) }.prefix(12))
    }

    public enum Next { case performer(Performer), work(WorkGroup) }

    /// شي واحد يتجهز، اللي انتظر أكثر أول: عمل بعد كل ممثلة. nil = كل شي جديد.
    /// [ready]: أعمال لها رابط شغّال من قبل.
    public func next(favs: [Performer], works: [WorkGroup], ready: Set<String>, now: Int64) -> Next? {
        func age(_ x: Performer) -> Int64 { now - (prep[x.id] ?? 0) }
        let waiting = favs.filter { !$0.isMinor && !$0.name.isEmpty && age($0) > 20 * 3_600_000 }
        let p = waiting.max { age($0) < age($1) }
        let w = wanted(works, ready: ready, now: now).first
        if let p, w == nil || (prep.values.max() ?? 0) <= (tried.values.max() ?? 0) { return .performer(p) }
        return w.map { .work($0) }
    }

    /// أعمال ندوّر لها: ما شافها، بلا رابط، ما لقيناها؛ اللي حطها للمشاهدة أول، بعدها الأعلى تقييمًا والأجدد.
    public func wanted(_ works: [WorkGroup], ready: Set<String>, now: Int64) -> [WorkGroup] {
        let today = todayStr()
        return Array(works.filter { w in
            if w.seen || w.upc || w.t.isEmpty || w.who.isEmpty || w.who.contains(where: \.isMinor) { return false }
            if !w.date.isEmpty && w.date > today { return false }
            if ready.contains(w.key) || found[w.key] != nil { return false }
            return now - (tried[w.key] ?? 0) > 7 * Self.dayMs
        }.sorted { a, b in
            if a.q != b.q { return a.q }
            if a.fav != b.fav { return a.fav }
            return (a.stars, a.date) > (b.stars, b.date)
        }.prefix(20))
    }

    /// أحسن نتيجة لعمل ندوّره: قريبة، كاملة، وواضحة.
    public static func pick(_ hits: [SiteHit], work: WorkGroup, stats: [String: SiteStats] = [:]) -> SiteHit? {
        var best: (h: SiteHit, m: Double)?
        for h in hits {
            let q = SiteChoice.quality(h)
            guard h.score >= 0.62, HitRules.full(h.durSec, workSeconds(work.du)), q == 0 || q >= 720 else { continue }
            let m = Double(SiteChoice.grade(h, stats: stats)) + h.score * 20
            if m > (best?.m ?? -1) { best = (h, m) }
        }
        var out = best?.h
        out?.work = work.key
        return out
    }
}
