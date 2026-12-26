import Foundation

// رأيه في عمل غير النجوم (docs/RATING-WORKS.md، القسم الثاني): يستاهل أعيده، كم يثيرك، وش عجبك، من اللي عجبتك فيه، ومتى قيّمه. مخزن واحد (kv `takes`)
// بنفس مفاتيح `fx`: كل حقل بختمه والأحدث يغلب. نفس القواعد في التلفزيون data/Takes.kt ونفس الاختبارات: غيّر الاثنين.

public struct Takes: Equatable, Sendable {
    public struct Val: Equatable, Sendable { public let v: String; public let ts: Int64 }
    public static let maxKeys = 5000, maxValue = 400

    /// الحقول. الخاصة (كم يثيرك، ثانية العلامة ودقايقها) تتبع `fx`: ما توصل التلفزيون إلا لو شغّلها هناك.
    public enum Field {
        public static let redo = "redo", heat = "heat", like = "like", her = "her", hist = "hist", keep = "keep", skip = "skip"
        /// «<ثانية>|<مفتاح اللي انشغل>»
        public static func spot(_ when: Int64) -> String { "at:\(when)" }
        public static func minutes(_ when: Int64) -> String { "min:\(when)" }
        public static func isPrivate(_ f: String) -> Bool { f == heat || f.hasPrefix("at:") || f.hasPrefix("min:") }
    }

    public private(set) var all: [String: [String: Val]] = [:]
    public init() {}
    public init(_ v: JSONValue?) {
        for (k, m) in v?.object ?? [:] where !k.isEmpty && k.count <= 900 {
            for (f, x) in m.object ?? [:] {
                guard let l = x.array, l.count == 2, let s = l[0].string, s.count <= Self.maxValue, let ts = l[1].int64, ts > 0, ts.magnitude < FxMarks.top else { continue }
                all[k, default: [:]][f] = Val(v: s, ts: ts)
            }
        }
        cap()
    }
    public var json: JSONValue { .object(all.mapValues { m in .object(m.mapValues { .array([.string($0.v), .int($0.ts)]) }) }) }

    private static func wins(_ a: Val, _ b: Val?) -> Bool { guard let b else { return true }; return a.ts != b.ts ? a.ts > b.ts : a.v > b.v }
    private func newest(_ keys: [String], _ f: String) -> Val? {
        var out: Val?
        for k in keys { if let x = all[k]?[f], Self.wins(x, out) { out = x } }
        return out
    }
    /// "" = ما قال.
    public func get(_ keys: [String], _ f: String) -> String { newest(keys, f)?.v ?? "" }
    public func at(_ keys: [String], _ f: String) -> Int64 { newest(keys, f)?.ts ?? 0 }
    /// [keys]: مفاتيح العمل، الأول ينكتب عليه.
    public mutating func set(_ keys: [String], _ f: String, _ v: String, now: Int64) {
        guard let k = keys.first, !k.isEmpty, v.count <= Self.maxValue, get(keys, f) != v else { return }
        all[k, default: [:]][f] = Val(v: v, ts: max(now, at(keys, f) + 1))
        cap()
    }
    @discardableResult public mutating func merge(_ o: Takes) -> Bool {
        let before = self
        for (k, m) in o.all { for (f, x) in m where Self.wins(x, all[k]?[f]) { all[k, default: [:]][f] = x } }
        cap()
        return self != before
    }
    /// للتلفزيون اللي ما شغّل الخاص.
    public var open: Takes {
        var o = Takes()
        o.all = all.mapValues { $0.filter { !Field.isPrivate($0.key) } }.filter { !$0.value.isEmpty }
        return o
    }
    /// العمل تغيّر مفتاحه أو اندمج: رأيه معه.
    public mutating func copy(_ keys: [String], to k: String) {
        for x in keys where x != k { for (f, v) in all[x] ?? [:] where Self.wins(v, all[k]?[f]) { all[k, default: [:]][f] = v } }
    }
    /// تراجع عن [copy]: اللي جا معها يرجع مثل ما كان، واللي غيّره بعدها يبقى.
    public mutating func putBack(_ k: String, before: [String: Val], after: [String: Val], now: Int64) {
        for (f, v) in after where before[f] != v && all[k]?[f] == v { set([k], f, before[f]?.v ?? "", now: now) }
    }
    /// العلامة تغيّر وقتها: ثانيتها ودقايقها معها.
    public mutating func move(_ keys: [String], from old: Int64, to new: Int64, now: Int64) {
        guard old != new else { return }
        for (a, b) in [(Field.spot(old), Field.spot(new)), (Field.minutes(old), Field.minutes(new))] {
            let v = get(keys, a)
            if !v.isEmpty { set(keys, b, v, now: now); set(keys, a, "", now: now) }
        }
    }
    private mutating func cap() {
        guard all.count > Self.maxKeys else { return }
        var last: [(k: String, ts: Int64)] = []
        for (k, m) in all { last.append((k: k, ts: m.values.map(\.ts).max() ?? 0)) }
        last.sort { a, b in a.ts != b.ts ? a.ts > b.ts : a.k < b.k }
        for x in last.dropFirst(Self.maxKeys) { all[x.k] = nil }
    }
}

// MARK: - القراءة

extension Takes {
    /// nil = ما قال.
    public func redo(_ keys: [String]) -> Bool? { switch get(keys, Field.redo) { case "1": true; case "0": false; default: nil } }
    /// 0 = ما قال.
    public func heat(_ keys: [String]) -> Double { halfStar(Double(get(keys, Field.heat)) ?? 0) }
    public func her(_ keys: [String]) -> String { get(keys, Field.her) }
    /// `her`، `perf`، `story`، `photo`، أو «#وسم».
    public func likes(_ keys: [String]) -> [String] { get(keys, Field.like).split(separator: "\n").map(String.init) }
    public mutating func toggleLike(_ keys: [String], _ x: String, now: Int64) {
        var l = likes(keys)
        if let i = l.firstIndex(of: x) { l.remove(at: i) } else { l.append(x) }
        set(keys, Field.like, l.suffix(8).joined(separator: "\n"), now: now)
    }
    /// تقييماته القديمة مع أوقاتها، الأقدم أول.
    public func history(_ keys: [String]) -> [(at: Int64, stars: Double)] {
        get(keys, Field.hist).split(separator: ",").compactMap { x in
            let p = x.split(separator: ":")
            guard p.count == 2, let t = Int64(p[0]), let s = Double(p[1]) else { return nil }
            return (at: t, stars: s)
        }
    }
    /// كل تقييم ينكتب بوقته. نجوم تنضغط ورا بعض خلال عشر دقايق = آخر وحدة.
    public mutating func rated(_ keys: [String], _ stars: Double, was: Double, now: Int64) {
        var l = history(keys)
        if l.isEmpty, was > 0, was != stars { l = [(at: 1, stars: was)] }   // قيّمه قبل ما نكتب الأوقات
        if let x = l.last, x.at > 1, now - x.at < 600_000 { l.removeLast() }
        l.append((at: now, stars: stars))
        set(keys, Field.hist, l.suffix(12).map { "\($0.at):\($0.stars)" }.joined(separator: ","), now: now)
    }
    /// ثانية العلامة، وعلى أي نسخة ("" = ما ندري).
    public func spot(_ keys: [String], _ when: Int64) -> (sec: Int, key: String)? {
        let p = get(keys, Field.spot(when)).split(separator: "|", maxSplits: 1).map(String.init)
        guard let s = p.first.flatMap({ Int($0) }), s > 0 else { return nil }
        return (sec: s, key: p.count > 1 ? p[1] : "")
    }
    public func minutes(_ keys: [String], _ when: Int64) -> Int { Int(get(keys, Field.minutes(when))) ?? 0 }
}

/// عمل ومفاتيحه، محسوبة مرة.
public struct TakeRow: Sendable {
    public let g: WorkGroup
    public let keys: [String]
    public init(_ g: WorkGroup, keys: [String]) { self.g = g; self.keys = keys }
}

/// أعمال قال فيها شي، بمفاتيحها. [all]: كل الأعمال (اللي ما قال فيه شي بمفتاحه).
public func takeRows(_ works: [WorkGroup], _ t: Takes, linked: [String: [String]] = [:], all: Bool = false) -> [TakeRow] {
    let own = ownersOf(Set(t.all.keys).subtracting(TakeRules.asked), works, linked: linked)
    return works.compactMap { g in
        guard let l = own[g.key] else { return all ? TakeRow(g, keys: [g.key]) : nil }
        return TakeRow(g, keys: [g.key] + l.filter { $0 != g.key })
    }
}

/// صفوف الصفحة الخاصة مع «كم يثيرك»، واللي قال فيه «كم يثيرك» بس.
public func fxHeat(_ rows: [FxRow], _ l: [TakeRow], _ t: Takes) -> [FxRow] {
    let heat = Dictionary(l.map { ($0.g.key, t.heat($0.keys)) }, uniquingKeysWith: { a, _ in a }).filter { $0.value > 0 }
    let had = Set(rows.map(\.id))
    var out = rows
    for i in out.indices { out[i].heat = heat[out[i].id] ?? 0 }
    for r in l where !had.contains(r.g.key) && !r.g.who.contains(where: \.isMinor) {
        guard let h = heat[r.g.key] else { continue }
        var x = FxRow(g: r.g, times: []); x.heat = h
        out.append(x)
    }
    return out
}

/// «كم أخذ منك»: من المشغّلات بس. متوسط، والأقصر والأطول، وكم مرة.
public func fxMinutes(_ rows: [FxRow], _ l: [TakeRow], _ t: Takes) -> (average: Int, least: Int, most: Int, count: Int)? {
    let keys = Dictionary(l.map { ($0.g.key, $0.keys) }, uniquingKeysWith: { a, _ in a })
    let m = rows.flatMap { r in r.times.map { t.minutes(keys[r.id] ?? [r.id], $0) } }.filter { $0 > 0 }
    guard let a = m.min(), let b = m.max() else { return nil }
    return (average: Int((Double(m.reduce(0, +)) / Double(m.count)).rounded()), least: a, most: b, count: m.count)
}

public enum TakeRules {
    static let day: Int64 = 86_400_000
    /// «يستاهل أعيده» يرجع يُقترح بعد هالمدة.
    public static let redoDays = 45
    /// «لسا على رأيك؟»: تقييم أقدم من كذا، ومرة في الأسبوع على الأكثر.
    public static let doubtAge: Int64 = 183 * day, doubtEvery: Int64 = 7 * day

    /// أعمال قال «يستاهل أعيده» وصار له فترة عنها (أو شافها من زمان): الأبعد أول. [last]: آخر مرة شافه، 0 = ما ندري.
    public static func redo(_ l: [TakeRow], _ t: Takes, last: (WorkGroup) -> Int64, now: Int64) -> [WorkGroup] {
        let wait = Int64(redoDays) * day
        var out: [(g: WorkGroup, at: Int64)] = []
        for r in l where t.redo(r.keys) == true && !r.g.who.contains(where: \.isMinor) {
            let at = last(r.g)
            if now - at >= wait { out.append((g: r.g, at: at)) }
        }
        out.sort { a, b in a.at != b.at ? a.at < b.at : a.g.key < b.g.key }
        return out.map(\.g)
    }

    /// ميل صغير لذوق الأعمال (نفس مفاتيح `buildWorkTaste`: pf، tg، st)، من «وش عجبك» و«من اللي عجبتك» و«الأقوى عليك». السبب المكتوب ما يقول من وين.
    public static func bonus(_ l: [TakeRow], _ t: Takes, strong: [FxStrong] = []) -> [String: Double] {
        var n: [String: Double] = [:]
        for r in l {
            let her = t.her(r.keys), likes = t.likes(r.keys)
            if !her.isEmpty, r.g.who.contains(where: { $0.id == her }) { n["pf:" + her, default: 0] += 1 }
            else if likes.contains("her"), r.g.who.count == 1 { n["pf:" + r.g.who[0].id, default: 0] += 1 }
            for x in likes where x.hasPrefix("#") { n["tg:" + norm(String(x.dropFirst())), default: 0] += 1 }
            if likes.contains("photo") || likes.contains("story"), !r.g.s.isEmpty { n["st:" + norm(r.g.s), default: 0] += 0.5 }
        }
        var out = n.mapValues { min(0.3, $0 * 0.1) }
        for s in strong { let k = s.kind.rawValue + ":" + (s.kind == .performer ? s.id : norm(s.id)); out[k] = min(0.4, (out[k] ?? 0) + s.lift * 0.3) }
        return out
    }

    /// عمل عجبه كثير أو ما عجبه، وتقييمه قديم: نسأله مرة. nil = ما فيه سؤال هالأسبوع.
    public static func doubt(_ l: [TakeRow], _ t: Takes, now: Int64) -> TakeRow? {
        if now - t.at(asked, Takes.Field.keep) < doubtEvery { return nil }
        return l.filter { r in
            guard r.g.stars >= 4.5 || (r.g.stars > 0 && r.g.stars <= 2), !r.g.who.contains(where: \.isMinor) else { return false }
            if now - t.at(r.keys, Takes.Field.keep) < 2 * doubtAge { return false }
            if let last = t.history(r.keys).last(where: { $0.at > 1 }) { return now - last.at >= doubtAge }
            // قيّمه قبل ما نكتب الأوقات: يوم المشاهدة يكفي
            return r.g.isOldWatch || (r.g.wd.count == 10 && r.g.wd <= todayStr(Date(timeIntervalSince1970: Double(now - doubtAge) / 1000)))
        }.min { a, b in
            let x = t.at(a.keys, Takes.Field.keep), y = t.at(b.keys, Takes.Field.keep)
            if x != y { return x < y }
            return a.g.seenOrder != b.g.seenOrder ? a.g.seenOrder < b.g.seenOrder : a.g.key < b.g.key
        }
    }
    /// متى سألناه آخر مرة، بأي جهاز.
    public static let asked = ["ask"]

    /// «قيّم القديم»: شافها وما قيّمها. اللي تخطّاها آخر شي. الأقرب مشاهدة أول.
    public static func unrated(_ l: [TakeRow], _ t: Takes) -> [TakeRow] {
        var left: [(r: TakeRow, skip: Int64)] = []
        for r in l where r.g.seen && r.g.stars == 0 && !r.g.who.contains(where: \.isMinor) { left.append((r: r, skip: t.at(r.keys, Takes.Field.skip))) }
        left.sort { a, b in
            if a.skip != b.skip { return a.skip < b.skip }
            let x = a.r.g, y = b.r.g
            return x.seenOrder != y.seenOrder ? x.seenOrder > y.seenOrder : x.key < y.key
        }
        return left.map(\.r)
    }
}

// MARK: - «الأقوى عليك»

public struct FxStrong: Identifiable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case performer = "pf", tag = "tg", studio = "st" }
    public let kind: Kind
    public let id: String, name: String
    /// أعمال عليها علامة، من اللي شافه.
    public let hits: Int, seen: Int
    /// نسبتها فوق نسبته العامة (0…1)، مشدودة للعامة لمن البيانات قليلة.
    public let lift: Double
}

/// أقل من ثلاثة أعمال شافها أو علامتين: ما نقول شي.
public func fxStrongest(_ works: [WorkGroup], _ rows: [FxRow], her: [String: String] = [:], top: Int = 10) -> [FxStrong] {
    let hit = Set(rows.map(\.g.key)), seen = works.filter { ($0.seen || hit.contains($0.key)) && !$0.who.contains(where: \.isMinor) }
    guard seen.count >= 5, !hit.isEmpty else { return [] }
    let base = Double(hit.count) / Double(seen.count)
    var n: [String: (kind: FxStrong.Kind, id: String, name: String, hits: Int, seen: Int, plus: Double)] = [:]
    for g in seen {
        let on = hit.contains(g.key)
        func add(_ k: FxStrong.Kind, _ id: String, _ name: String, plus: Double = 0) {
            var x = n[k.rawValue + id] ?? (k, id, name, 0, 0, 0)
            x.seen += 1; if on { x.hits += 1; x.plus += plus }
            n[k.rawValue + id] = x
        }
        for p in g.who { add(.performer, p.id, p.name, plus: her[g.key] == p.id && g.who.count > 1 ? 0.5 : 0) }
        for t in Set(g.tg) { add(.tag, t, t) }
        if !g.s.isEmpty { add(.studio, g.s, g.s) }
    }
    var l: [FxStrong] = []
    for x in n.values where x.seen >= 3 && x.hits >= 2 {
        let up = Double(x.hits) + x.plus + 4 * base, of = Double(x.seen + 4)
        let lift = max(0, min(1, up / of - base))
        if lift > 0 { l.append(FxStrong(kind: x.kind, id: x.id, name: x.name, hits: x.hits, seen: x.seen, lift: lift)) }
    }
    l.sort { a, b in
        if a.lift != b.lift { return a.lift > b.lift }
        return a.hits != b.hits ? a.hits > b.hits : a.id < b.id
    }
    var out: [FxStrong] = []
    for k in FxStrong.Kind.allCases { out += l.filter { $0.kind == k }.prefix(top) }
    return out
}
