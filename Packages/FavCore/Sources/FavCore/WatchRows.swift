import Foundation

// رفوف «لك» فوق شبكة المشاهدة: «سهرة الليلة»، «نسيتها»، «ارجع لها» — مع سبب قصير لكل عمل.
// نفس قواعد التلفزيون tv/.../watch/HomeRows.kt (نفس اليوم = نفس السهرة على الجهازين).

/// سطر من سجل المشاهدة، بالمختصر اللي تحتاجه الرفوف.
public struct WatchPast: Sendable {
    public var workKey: String?
    public var performerIds: [String]
    public var studio: String
    public var pos: Double
    public var len: Double
    public var done: Bool
    /// ثواني يونكس.
    public var updated: Double
    public init(workKey: String?, performerIds: [String] = [], studio: String = "", pos: Double = 0, len: Double = 0, done: Bool = false, updated: Double = 0) {
        self.workKey = workKey; self.performerIds = performerIds; self.studio = studio; self.pos = pos; self.len = len; self.done = done; self.updated = updated
    }
}

public struct WatchShelfPlan: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let sub: String
    /// مفاتيح الأعمال بالترتيب، و«ليش طلع لك» لكل واحد.
    public let works: [String]
    public let why: [String: String]
}

public enum WatchRows {
    static let minItems = 3, perRow = 20, eveningCount = 5, eveningMinutes = 150
    static let againDays = 45, leftDays = 21, forgotDays = 60

    static func rlm(_ s: String) -> String { s.isEmpty ? s : "\u{200F}\(s)\u{200F}" }

    /// رقم اليوم من ‎yyyy-mm-dd‎.
    static func day(_ s: String) -> Int? {
        let p = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]), (1...31).contains(p[2]) else { return nil }
        return epochDay(p[0], p[1], p[2])
    }
    static func epochDay(_ year: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400, yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        return era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
    }
    static func day(_ sec: Double) -> Int? {
        guard sec >= 1_000_000_000 else { return nil }
        let t = ymd(Date(timeIntervalSince1970: sec))
        return epochDay(t.0, t.1, t.2)
    }

    static func ago(_ d: Int, _ today: Int) -> String {
        let days = max(0, today - d)
        func n(_ v: Int, _ one: String, _ two: String, _ few: String, _ many: String) -> String { v <= 1 ? one : v == 2 ? two : v <= 10 ? "\(v) \(few)" : "\(v) \(many)" }
        if days < 30 { return "قبل " + n(days, "يوم", "يومين", "أيام", "يوم") }
        if days < 365 { return "قبل " + n(days / 30, "شهر", "شهرين", "شهور", "شهر") }
        return "قبل " + n(days / 365, "سنة", "سنتين", "سنوات", "سنة")
    }
    static func hours(_ min: Int) -> String { [min >= 60 ? "\(min / 60) س" : "", min % 60 > 0 ? "\(min % 60) د" : ""].filter { !$0.isEmpty }.joined(separator: " ") }

    /// مولّد جافا نفسه: السهرة تطلع نفسها على التلفزيون.
    struct JavaRandom {
        private var seed: Int64
        init(_ s: Int64) { seed = (s ^ 0x5DEECE66D) & ((1 << 48) - 1) }
        mutating func next(_ bound: Int32) -> Int {
            while true {
                seed = (seed &* 0x5DEECE66D &+ 0xB) & ((1 << 48) - 1)
                let bits = Int32(truncatingIfNeeded: seed >> 17), v = bits % bound
                if bits &- v &+ (bound - 1) >= 0 { return Int(v) }
            }
        }
    }

    /// لين ٥ أعمال من الأقرب لذوقه، كل واحد بممثلات غير، مع بعض حول ساعتين ونص. ثابتة طول اليوم.
    static func evening(_ ranked: [WorkGroup], today: Int) -> [WorkGroup] {
        if ranked.count < minItems { return [] }
        var r = JavaRandom(Int64(today) * 7919)
        // خلط خفيف: القريب لذوقه يبقى قدّام
        var slots: [(at: Int, i: Int)] = []
        for i in ranked.indices { slots.append((i + r.next(25), i)) }
        slots.sort { $0.at != $1.at ? $0.at < $1.at : $0.i < $1.i }
        let order = slots.map { ranked[$0.i] }
        var out: [WorkGroup] = [], who = Set<String>(), min = 0
        for w in order where out.count < eveningCount {
            let m = workSeconds(w.du) / 60
            if w.who.contains(where: { who.contains($0.id) }) || (out.count >= minItems && min + m > eveningMinutes) { continue }
            out.append(w); who.formUnion(w.who.map(\.id)); min += m
        }
        return out.count >= minItems ? out : []
    }

    static func rotate<T>(_ l: [T], _ visit: Int, _ n: Int) -> [T] {
        if l.count <= n { return l }
        let s = (visit * n) % l.count
        return (0..<n).map { l[(s + $0) % l.count] }
    }

    /// [works]: بدون اللي فيها ممثلة مو مؤكد عمرها. [redo]: «يستاهل أعيده» وجا وقته (TakeRules.redo)، [never]: قال ما يستاهل، [lean]: ميل صغير (TakeRules.bonus).
    public static func plan(performers: [Performer], works all: [WorkGroup], past: [WatchPast], studios: [String], redo: [String] = [], never: Set<String> = [], lean: [String: Double] = [:], now: Date = Date()) -> [WatchShelfPlan] {
        let t = ymd(now), today = epochDay(t.0, t.1, t.2), todayS = todayStr(now)
        let minors = Set(performers.filter(\.isMinor).map(\.id))
        let works = all.filter { g in !g.who.contains { $0.isMinor || minors.contains($0.id) } }
        let perf = Dictionary(performers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let byKey = Dictionary(works.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let done = Set(past.filter(\.done).compactMap(\.workKey))
        func seen(_ w: WorkGroup) -> Bool { w.seen || done.contains(w.key) }
        let pool = works.filter { w in !seen(w) && !w.upc && (w.date.isEmpty || w.date <= todayS) }
        let favs = Set(performers.filter { $0.fav && !minors.contains($0.id) }.map(\.id))

        // آخر مرة شاف كل عمل وكل ممثلة
        var lastWork: [String: Int] = [:], lastPerf: [String: Int] = [:]
        for w in works where w.seen { if let d = day(w.wd) { lastWork[w.key] = max(lastWork[w.key] ?? d, d); for p in w.who { lastPerf[p.id] = max(lastPerf[p.id] ?? d, d) } } }
        for h in past {
            guard let d = day(h.updated) else { continue }
            if let k = h.workKey { lastWork[k] = max(lastWork[k] ?? d, d) }
            for p in h.performerIds { lastPerf[p] = max(lastPerf[p] ?? d, d) }
        }

        // ذوقه: ممثلات واستديوهات وطوابع
        var pw: [String: Double] = [:], sw: [String: Double] = [:], tw: [String: Double] = [:]
        for p in performers where !minors.contains(p.id) { let v = p.rating * 0.8 + (p.fav ? 3 : 0); if v > 0 { pw[p.id] = v } }
        for w in works {
            let weight = w.r >= 4 ? 1.0 : seen(w) ? 0.3 : 0
            if weight == 0 { continue }
            for p in w.who { pw[p.id, default: 0] += weight }
            if !w.s.isEmpty { sw[norm(w.s), default: 0] += weight * 1.5 }
            for g in w.tg { tw[norm(g), default: 0] += weight }
        }
        for h in past where h.done {
            for id in h.performerIds where !minors.contains(id) { pw[id, default: 0] += 1.5 }
            if !h.studio.isEmpty { sw[norm(h.studio), default: 0] += 1 }
        }
        for (k, v) in lean {
            let id = String(k.dropFirst(3)), b = v * 2.5
            switch k.prefix(3) { case "pf:": if !minors.contains(id) { pw[id, default: 0] += b }; case "st:": sw[id, default: 0] += b; case "tg:": tw[id, default: 0] += b; default: break }
        }
        let followed = Set(studios.map(norm).filter { !$0.isEmpty })
        for s in followed { sw[s, default: 0] += 1 }
        let maxTag = max(1, tw.values.max() ?? 1)
        let recent = epochDay(t.0 - 1, t.1, min(t.2, 28))
        func score(_ w: WorkGroup) -> Double {
            let people = w.who.prefix(3).reduce(0.0) { $0 + (pw[$1.id] ?? 0) }
            let studio = w.s.isEmpty ? 0 : sw[norm(w.s)] ?? 0
            let tags = min(2, w.tg.reduce(0.0) { $0 + (tw[norm($1)] ?? 0) / maxTag })
            let fresh = (day(w.date) ?? 0) >= recent ? 0.5 : 0
            return people + studio + tags + fresh
        }
        func why(_ w: WorkGroup) -> String {
            var parts: [String] = []
            if let p = w.who.filter({ (pw[$0.id] ?? 0) > 0 }).max(by: { (pw[$0.id] ?? 0) < (pw[$1.id] ?? 0) }) {
                parts.append(p.fav ? "من مفضلتك " + rlm(p.name) : p.rating >= 4 ? "مقيّم " + rlm(p.name) + " عالي" : "شفت لـ" + rlm(p.name) + " قبل")
            }
            let k = norm(w.s)
            if !k.isEmpty, (sw[k] ?? 0) > 0 { parts.append((followed.contains(k) ? "تتابع " : "تشوف لـ") + rlm(w.s)) }
            if let g = w.tg.filter({ (tw[norm($0)] ?? 0) >= maxTag * 0.4 }).max(by: { (tw[norm($0)] ?? 0) < (tw[norm($1)] ?? 0) }) { parts.append("تحب " + rlm(g)) }
            return parts.prefix(3).joined(separator: "، ")
        }

        var scored: [(w: WorkGroup, s: Double)] = []
        for w in pool { let s = score(w); if s >= 2 { scored.append((w, s)) } }
        scored.sort { $0.s != $1.s ? $0.s > $1.s : $0.w.date > $1.w.date }
        let ranked = scored.map(\.w)
        let tonight = evening(Array(ranked.prefix(60)), today: today)

        // «ارجع لها»: عجبته وشافها، وصار له فترة
        let mineAgain = Set(redo)
        let liked = works.filter { w in seen(w) && !never.contains(w.key) && !mineAgain.contains(w.key) && (w.r >= 4 || w.fav) && (lastWork[w.key].map { $0 <= today - againDays } ?? true) }
            .sorted { a, b in
                if a.r != b.r { return a.r > b.r }
                if a.fav != b.fav { return a.fav }
                let x = lastWork[a.key] ?? .min, y = lastWork[b.key] ?? .min
                return x != y ? x < y : a.key < b.key
            }
        let again = rotate(Array(liked.prefix(60)), today % 1000, perRow)
        var againWhy: [String: String] = [:]
        for w in again {
            let last = lastWork[w.key].map { "آخر مرة " + ago($0, today) }
            againWhy[w.key] = [last, w.r > 0 ? "قيّمته \(w.r) من 5" : "من أعمالك المفضلة"].compactMap { $0 }.joined(separator: "، ")
        }

        // «نسيتها»: وقف في نصها، ثم أعمال ما شافها لمفضلات ما شاف لهن من فترة
        var forgotten: [WorkGroup] = [], forgotWhy: [String: String] = [:]
        let half = past.filter { !$0.done && $0.pos >= 60 && $0.len - $0.pos > 60 }.sorted { $0.pos / max(1, $0.len) > $1.pos / max(1, $1.len) }
        for h in half where forgotten.count < perRow / 2 {
            guard let k = h.workKey, let w = byKey[k], let d = day(h.updated), !seen(w), d <= today - leftDays, forgotWhy[k] == nil else { continue }
            forgotWhy[k] = "وقفت عند الدقيقة \(Int(h.pos / 60))، " + ago(d, today)
            forgotten.append(w)
        }
        let away = favs.filter { id in lastPerf[id].map { $0 <= today - forgotDays } ?? false }
            .sorted { a, b in
                let x = perf[a]?.rating ?? 0, y = perf[b]?.rating ?? 0
                return x != y ? x > y : (lastPerf[a] ?? 0, a) < (lastPerf[b] ?? 0, b)
            }
        var mine: [String: [WorkGroup]] = [:]
        for w in pool { for p in w.who where favs.contains(p.id) { mine[p.id, default: []].append(w) } }
        for k in mine.keys { mine[k]!.sort { ($0.r, $0.date) > ($1.r, $1.date) } }
        for _ in 0..<3 { for id in away where forgotten.count < perRow {
            guard let w = mine[id]?.first(where: { forgotWhy[$0.key] == nil }) else { continue }
            forgotWhy[w.key] = "شفت لها " + ago(lastPerf[id] ?? today, today) + "، من مفضلتك " + rlm(perf[id]?.name ?? "")
            forgotten.append(w)
        } }

        var out: [WatchShelfPlan] = []
        if !tonight.isEmpty {
            let mins = tonight.map { workSeconds($0.du) / 60 }
            let sub = mins.allSatisfy { $0 > 0 } ? "\(tonight.count) أعمال، \(hours(mins.reduce(0, +))) — تتغيّر كل يوم" : "\(tonight.count) أعمال — تتغيّر كل يوم"
            out.append(WatchShelfPlan(id: "tonight", title: "سهرة الليلة", sub: sub, works: tonight.map(\.key), why: Dictionary(tonight.map { ($0.key, why($0)) }, uniquingKeysWith: { a, _ in a })))
        }
        if forgotten.count >= minItems {
            out.append(WatchShelfPlan(id: "forgotten", title: "نسيتها", sub: "بديتها وما كملتها، أو من مفضلاتك اللي ما شفت لهن من فترة", works: forgotten.map(\.key), why: forgotWhy))
        }
        let worth = redo.compactMap { byKey[$0] }.prefix(perRow)
        if !worth.isEmpty {
            out.append(WatchShelfPlan(id: "redo", title: "يستاهل تعيدها", sub: "قلت إنها تستاهل، وصار لك فترة عنها", works: worth.map(\.key),
                                      why: Dictionary(worth.map { w in (w.key, lastWork[w.key].map { "آخر مرة " + ago($0, today) } ?? (w.isOldWatch ? w.seenLabel : "قلت إنه يستاهل")) }, uniquingKeysWith: { a, _ in a })))
        }
        if again.count >= minItems {
            out.append(WatchShelfPlan(id: "again", title: "ارجع لها", sub: "أعمال عجبتك وصار لك فترة عنها", works: again.map(\.key), why: againWhy))
        }
        return out
    }
}
