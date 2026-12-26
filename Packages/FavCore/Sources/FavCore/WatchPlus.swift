import Foundation

// قواعد «على قد وقتك»، سؤال الخروج السريع، «كمّلها لي»، نسخة أحسن، «أعمالها بالترتيب» (docs/PLAN-V5.md، الجزء S).
// منطق صافي. نفسه على التلفزيون tv/.../watch/WatchPlus.kt وبنفس الاختبارات: غيّر الاثنين.

// MARK: «على قد وقتك»

/// يختار أعمال مجموعها قريب من الوقت اللي عنده: اللي تشتغل الحين أول، ثم الأقرب لذوقه.
public enum SessionPlan {
    public static let choices = [20, 40, 60, 90]
    public static let most = 8, pool = 60, perHer = 2

    public struct Item: Sendable {
        public let id: String, minutes: Int, score: Double, ready: Bool, who: [String]
        /// [score] 0…1.
        public init(id: String, minutes: Int, score: Double, ready: Bool, who: [String] = []) {
            self.id = id; self.minutes = minutes; self.score = score; self.ready = ready; self.who = who
        }
        var worth: Int { Int((min(1, max(0, score)) * 1000).rounded()) + (ready ? 2000 : 0) }
    }

    /// معرّفات الجلسة بترتيب التشغيل. [without]: الجلسة اللي قبلها («غيّرها»). ما تعدي الوقت بأكثر من العُشر.
    public static func build(_ items: [Item], minutes target: Int, without: Set<String> = []) -> [String] {
        let out = pick(items.filter { !without.contains($0.id) }, target)
        return out.isEmpty && !without.isEmpty ? pick(items, target) : out
    }

    private static func pick(_ items: [Item], _ target: Int) -> [String] {
        let top = target + target / 10
        var ids = Set<String>(), hers: [String: Int] = [:], l: [Item] = []
        let fits = items.filter { $0.minutes >= 3 && $0.minutes <= top }
        let ranked = fits.sorted { (a: Item, b: Item) -> Bool in a.worth != b.worth ? a.worth > b.worth : a.id < b.id }
        for x in ranked where l.count < pool {
            let her = x.who.first ?? ""
            if !her.isEmpty, (hers[her] ?? 0) >= perHer { continue }
            guard ids.insert(x.id).inserted else { continue }
            hers[her, default: 0] += 1
            l.append(x)
        }
        // أحسن مجموعة لكل مجموع دقايق
        var best = [(value: Int, picks: [Int])?](repeating: nil, count: top + 1)
        best[0] = (0, [])
        for (i, x) in l.enumerated() {
            for t in stride(from: top, through: x.minutes, by: -1) {
                guard let was = best[t - x.minutes], was.picks.count < most else { continue }
                let v = was.value + x.minutes * x.worth
                if v > (best[t]?.value ?? -1) { best[t] = (v, was.picks + [i]) }
            }
        }
        var top1: (score: Int, picks: [Int])?
        for (t, b) in best.enumerated() {
            guard let b, t > 0 else { continue }
            let s = b.value - abs(t - target) * 6000
            if s > (top1?.score ?? .min) { top1 = (s, b.picks) }
        }
        return (top1?.picks ?? []).map { l[$0].id }
    }
}

// MARK: الأسئلة الصغيرة

/// ميزانية وحدة لكل أسئلة التطبيق: سؤال في الزيارة، وثلاثة في اليوم بالكثير، من أي نوع.
public struct AskBudget: Codable, Equatable, Sendable {
    public static let perDay = 3
    static let day: Int64 = 86_400_000
    /// أوقات آخر الأسئلة، والزيارة اللي انسأل فيها.
    public private(set) var times: [Int64] = []
    public private(set) var visit: Int64 = 0
    public init() {}

    public func free(now: Int64, visit: Int64) -> Bool { visit != self.visit && times.filter { $0 <= now && now - $0 < Self.day }.count < Self.perDay }
    /// true = اسأل، وانحسبت.
    public mutating func take(now: Int64, visit: Int64) -> Bool {
        guard free(now: now, visit: visit) else { return false }
        times = times.filter { $0 <= now && now - $0 < Self.day } + [now]
        self.visit = visit
        return true
    }
}

/// «ليش طلعت؟»: فيديو انقفل خلال دقيقتين وهو في أوله. مرة وحدة للفيديو، وخمس مرات تجاهل ورا بعض = ما عاد نسأل.
public struct QuickExit: Codable, Equatable, Sendable {
    public enum Answer: String, CaseIterable, Sendable {
        case quality, taste, later
        public var title: String { switch self { case .quality: "الجودة"
            case .taste: "مو ذوقي"
            case .later: "بعدين" } }
    }
    public static let limit = 5, keep = 500
    public private(set) var asked: [String: Int64] = [:]
    public private(set) var ignored = 0
    public init() {}
    public var off: Bool { ignored >= Self.limit }

    /// [open]: كم ثانية بقى المشغّل مفتوح والفيديو شغّال. أقل من ٥ ثواني = فتحه بالغلط أو ما اشتغل.
    public static func left(open: Double, pos: Double, len: Double) -> Bool { open >= 5 && open <= 120 && len >= 300 && pos < len * 0.1 }

    public func may(_ key: String) -> Bool { !key.isEmpty && !off && asked[key] == nil }
    public mutating func ask(_ key: String, now: Int64) {
        asked[key] = now
        if asked.count > Self.keep {
            let l = asked.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(Self.keep)
            asked = Dictionary(uniqueKeysWithValues: l.map { ($0.key, $0.value) })
        }
    }
    public mutating func answered() { ignored = 0 }
    public mutating func dismissed() { ignored += 1 }
}

// MARK: «كمّلها لي»

public enum StaleRules {
    static let day: Int64 = 86_400_000
    public static let after: Int64 = 21 * day, every: Int64 = 7 * day
    public struct Item: Sendable {
        public let key: String, pos: Double, len: Double, done: Bool, updated: Int64
        /// [updated] ملي ثانية.
        public init(key: String, pos: Double, len: Double, done: Bool, updated: Int64) { self.key = key; self.pos = pos; self.len = len; self.done = done; self.updated = updated }
    }
    /// اللي وقف فيها وما لمسها من ٢١ يوم، الأقدم أول. نفس شرط «كمّل»: فوق ٢٠ ثانية وباقي أكثر من دقيقة.
    public static func stale(_ l: [Item], now: Int64) -> [String] {
        l.filter { !$0.done && $0.pos >= 20 && $0.len - $0.pos > 60 && $0.updated > 0 && now - $0.updated >= after }
            .sorted { $0.updated != $1.updated ? $0.updated < $1.updated : $0.key < $1.key }.map(\.key)
    }
    /// بطاقة وحدة في الأسبوع.
    public static func due(last: Int64, now: Int64) -> Bool { last <= 0 || last > now || now - last >= every }
}

// MARK: نسخة أحسن

/// متى دوّرنا نسخة أحسن للفيديو وكم مرة.
public struct UpgradeMark: Codable, Hashable, Sendable {
    public var at: Int64
    public var tries: Int
    public init(at: Int64 = 0, tries: Int = 0) { self.at = at; self.tries = tries }
}

public enum UpgradeRules {
    static let day: Int64 = 86_400_000
    /// كل مرة تسأل كل المواقع: ثنتين في اليوم بس، والفيديو نفسه يتباعد (أسبوع، أسبوعين، شهر، شهرين).
    public static let perDay = 2, good = 1080
    static let gaps: [Int64] = [7, 14, 30, 60]
    /// «رجّع القديمة» تبقى يوم، و«صار 1080» على البطاقة أسبوعين.
    public static let undo: Int64 = day, note: Int64 = 14 * day

    public static func low(_ q: Int) -> Bool { q > 0 && q < good }
    static func due(_ m: UpgradeMark?, now: Int64) -> Bool {
        guard let m else { return true }
        let step = min(max(m.tries, 1), gaps.count) - 1
        return now - m.at >= gaps[step] * day
    }
    /// أول واحد جا دوره: اللي ما دوّرنا له، ثم الأقدم.
    public static func next(_ pages: [String], _ marks: [String: UpgradeMark], now: Int64) -> String? {
        if marks.values.filter({ $0.at / day == now / day }).count >= perDay { return nil }
        var best: (page: String, at: Int64)?
        for p in pages where due(marks[p], now: now) {
            let at = marks[p]?.at ?? 0
            if best == nil || at < best!.at { best = (p, at) }
        }
        return best?.page
    }

    static func slack(_ sec: Int) -> Int { max(2, sec / 200) }

    /// نفس الفيديو أكيد وبجودة 1080 وفوق. أشد من [RescueRules.replacement]: القديم للحين يشتغل، فما نبدّله إلا بيقين.
    /// [work]: عمل المكتبة اللي هو، لو معروف: النسخة لازم تكون هو أكيد ([HitRules.certain]).
    public static func better(_ have: SiteHit, _ hits: [SiteHit], work: WorkGroup? = nil, hers: (SiteHit) -> Bool, dead: (String) -> Bool = { _ in false }) -> [SiteHit] {
        if have.durSec < 120 || HitRules.mix(have.title) { return [] }
        var seen = Set<String>()
        let all = hits.flatMap(\.copies).filter { seen.insert($0.page).inserted }
        let noise = HitRules.noise(all), key = HitRules.Key(have, noise: noise, picture: false)
        let round = have.durSec % 60 == 0 || have.durSec % 60 == 30
        let ok = all.filter { (h: SiteHit) -> Bool in
            let q = SiteChoice.quality(h)
            if h.page == have.page || q < good || q <= SiteChoice.quality(have) || dead(h.page) { return false }
            if h.durSec <= 0 || abs(h.durSec - have.durSec) > slack(have.durSec) || HitRules.mix(h.title) || !hers(h) { return false }
            let k = HitRules.Key(h, noise: noise, picture: false)
            // مدة مدوّرة تتكرر في فيديوهات كثيرة: تحتاج كلمات أكثر
            guard RescueRules.sameTitle(key, k), !round || key.words.intersection(k.words).count >= 3 else { return false }
            return work.map { HitRules.certain(h, $0) } ?? true
        }
        let best = ok.sorted { (a: SiteHit, b: SiteHit) -> Bool in
            let x = SiteChoice.quality(a), y = SiteChoice.quality(b)
            if x != y { return x > y }
            return a.score != b.score ? a.score > b.score : a.page < b.page
        }
        return best.prefix(3).map { (h: SiteHit) -> SiteHit in var x = h; x.others = []; return x }
    }
    /// اللي قالته صفحة النسخة نفسها: الشارة على البطاقة ما تكفي.
    public static func proven(_ have: SiteHit, _ f: SiteFact, hers: ([String]) -> Bool) -> Bool {
        guard f.h >= good, f.d >= 0 else { return false }
        if f.d > 0, abs(f.d - have.durSec) > slack(have.durSec) { return false }
        return f.cast.isEmpty || hers(f.cast)
    }
}

/// فيديو تبدّل بنسخة أحسن.
public struct SiteUpgrade: Equatable, Sendable {
    public let page: String, was: String, q: Int
    /// متى.
    public let at: Int64
}

extension SiteData {
    /// [old] للحين يشتغل، و[h] نفسه بجودة أحسن: ياخذ مكانه ونجومه وعلاماته، والقديم يبقى من صفحاته (`also`) عشان الجهاز الثاني والتراجع.
    public mutating func upgrade(_ old: SiteHit, who: [String], with h: SiteHit, q: Int, now: Int64) -> Set<String> {
        var out = setWork(old, who: who, now: now)
        out.formUnion(replace(old.page, with: h, now: now))
        if var m = saved[h.page], m.on, m.was == old.page { m.up = q; m.q = q; saved[h.page] = m; out.insert("v:" + h.page) }
        if var m = works[h.page], m.on {
            m.up = q; m.was = old.page; works[h.page] = m
            // سجله كان على صفحة ثانية منه: التراجع يحتاج واحد للقديمة نفسها
            if works[old.page] == nil {
                var o = Mark(on: false, ts: now, title: old.title)
                o.site = old.siteId; o.thumb = old.thumb; o.dur = old.durSec
                works[old.page] = o
            }
            out.formUnion(["w:" + h.page, "w:" + old.page])
        }
        return out
    }
    /// هالصفحة نسخة أحسن حطها التطبيق؟
    public func upgraded(_ page: String) -> SiteUpgrade? {
        for m in [works[page], saved[page]] {
            guard let m, m.on, let q = m.up, q > 0, let was = m.was else { continue }
            let at = max(works[was].flatMap { $0.on ? nil : $0.ts } ?? 0, saved[was].flatMap { $0.on ? nil : $0.ts } ?? 0)
            if at > 0 { return SiteUpgrade(page: page, was: was, q: q, at: at) }
        }
        return nil
    }
    var upgrades: [String: SiteUpgrade] {
        let l = Set(works.filter { $0.value.on && ($0.value.up ?? 0) > 0 }.keys).union(saved.filter { $0.value.on && ($0.value.up ?? 0) > 0 }.keys)
        return Dictionary(uniqueKeysWithValues: l.compactMap { p in upgraded(p).map { (p, $0) } })
    }
    /// ما نبدّله: رجّع القديمة مرة.
    public func keepsOld(_ page: String) -> Bool { works[page]?.up == -1 || saved[page]?.up == -1 }

    /// «رجّع القديمة»: الصفحة القديمة ترجع مكانها، وما نبدّلها مرة ثانية. [old] nil = ما فيه شي يرجع.
    public mutating func undoUpgrade(_ page: String, now: Int64) -> (keys: Set<String>, old: SiteHit?) {
        guard let u = upgraded(page) else { return ([], nil) }
        var out = Set<String>()
        let src = works[u.was] ?? saved[u.was]
        let old = SiteHit(siteId: src?.site ?? "", title: src?.title ?? "", page: u.was, thumb: src?.thumb ?? "", durSec: src?.dur ?? 0, q: saved[u.was]?.q ?? 0)
        if var n = saved[page], n.on, var o = saved[u.was] {
            n.on = false; n.ts = max(now, n.ts + 1); n.up = nil
            o.on = true; o.ts = max(now, o.ts + 1); o.up = -1
            saved[page] = n; saved[u.was] = o
            out.formUnion(["v:" + page, "v:" + u.was])
        }
        if var n = works[page], n.on {
            var o = n
            o.title = src?.title ?? n.title; o.site = src?.site ?? n.site; o.thumb = src?.thumb ?? n.thumb; o.dur = src?.dur ?? n.dur
            o.was = nil; o.up = -1; o.also = family([page]).subtracting([u.was]).sorted()
            n.on = false; n.ts = max(now, n.ts + 1); n.up = nil
            o.ts = max(now, n.ts, (works[u.was]?.ts ?? 0) + 1)
            works[page] = n; works[u.was] = o
            out.formUnion(["w:" + page, "w:" + u.was])
        }
        if seen[page]?.on == true, seen[u.was]?.on != true { seen[u.was] = Mark(on: true, ts: max(now, (seen[u.was]?.ts ?? 0) + 1)); out.insert("s:" + u.was) }
        cap()
        return (out, old)
    }
}

// MARK: «أعمالها بالترتيب»

public enum Timeline {
    /// اللي نرتّب به: السنة بدون يوم آخر سنتها، والشهر بدون يوم آخر شهره، وبلا تاريخ آخر شي.
    public static func order(day: String, year: String) -> String {
        let d = day.prefix(10)
        if d.count == 10 { return String(d) }
        if d.count == 7 { return String(d) + "-99" }
        let y = d.count == 4 ? String(d) : year
        return y.count == 4 && y.allSatisfy(\.isNumber) ? y + "-99" : "9999"
    }
    /// أعمالها اللي نزلت، من أول عمل لآخر عمل.
    public static func line(_ works: [WorkGroup], pid: String, now: Date = Date()) -> [WorkGroup] {
        struct Placed { let g: WorkGroup, o: String }
        var l: [Placed] = []
        for g in works where g.who.contains(where: { $0.id == pid }) && !g.who.contains(where: \.isMinor) && !g.isUpcoming(now: now) {
            l.append(Placed(g: g, o: order(day: g.d, year: g.y)))
        }
        l.sort { a, b in
            if a.o != b.o { return a.o < b.o }
            return a.g.t != b.g.t ? a.g.t < b.g.t : a.g.key < b.g.key
        }
        return l.map(\.g)
    }
}

/// وين وصل في أعمال كل وحدة، مشترك مع التلفزيون (`runs` في tv/SYNC.md).
public struct SeriesRuns: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public var on: Bool
        public var ts: Int64
        /// آخر عمل خلصه وترتيبه ([Timeline.order])؛ فاضي = من أولها.
        public var key: String
        public var order: String
        public init(on: Bool = true, ts: Int64, key: String = "", order: String = "") { self.on = on; self.ts = ts; self.key = key; self.order = order }
        func beats(_ o: Run) -> Bool { ts != o.ts ? ts > o.ts : on != o.on ? on : key > o.key }
    }
    public static let most = 100
    public private(set) var runs: [String: Run] = [:]
    public init() {}

    public init(wire: JSONValue?) {
        for (id, v) in wire?.object ?? [:] where !id.isEmpty {
            guard let ts = v["ts"]?.int64, ts > 0 else { continue }
            runs[id] = Run(on: v["on"]?.bool ?? true, ts: ts, key: v["k"]?.string ?? "", order: v["o"]?.string ?? "")
        }
        cap()
    }
    public var wire: JSONValue {
        .object(runs.mapValues { r in
            var o: JSONObject = ["on": .bool(r.on), "ts": .int(r.ts)]
            if !r.key.isEmpty { o["k"] = .string(r.key); o["o"] = .string(r.order) }
            return .object(o)
        })
    }
    /// الأحدث أول.
    public var running: [(pid: String, run: Run)] {
        runs.filter { $0.value.on }.sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.map { (pid: $0.key, run: $0.value) }
    }
    /// يبدأ أو يغيّر مكانه. [after]: آخر عمل قبل اللي بيشغّله، nil = من أولها.
    public mutating func start(_ pid: String, after: WorkGroup?, now: Int64) {
        runs[pid] = Run(ts: max(now, (runs[pid]?.ts ?? 0) + 1), key: after?.key ?? "", order: after.map { Timeline.order(day: $0.d, year: $0.y) } ?? "")
        cap()
    }
    public mutating func stop(_ pid: String, now: Int64) {
        guard var r = runs[pid], r.on else { return }
        r.on = false; r.ts = max(now, r.ts + 1); runs[pid] = r
    }
    @discardableResult public mutating func merge(_ o: SeriesRuns) -> Bool {
        let before = self
        for (k, r) in o.runs { if let mine = runs[k], !r.beats(mine) { continue }; runs[k] = r }
        cap()
        return self != before
    }
    private mutating func cap() {
        guard runs.count > Self.most else { return }
        let l = runs.sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.prefix(Self.most)
        runs = Dictionary(uniqueKeysWithValues: l.map { ($0.key, $0.value) })
    }

    /// مكان العمل الجاي في [line] (= عددها لو خلصت). [played]: آخر مرة شاف كل واحد: اللي شافه بعد ما بدأ يتقدّم به، بدون ما ينكتب شي.
    public static func next(_ line: [WorkGroup], _ r: Run, played: (WorkGroup) -> Int64) -> Int {
        var i = 0
        if !r.key.isEmpty {
            if let at = line.firstIndex(where: { $0.key == r.key }) { i = at + 1 }
            else { i = line.firstIndex { Timeline.order(day: $0.d, year: $0.y) > r.order } ?? line.count }   // راح من المكتبة أو تغيّر مفتاحه
        }
        while i < line.count, played(line[i]) > r.ts { i += 1 }
        return i
    }
    /// علّم الجاي «من زمان» (ما له وقت، فـ[next] ما يحس فيه): آخر واحد يعدّيه. nil = المكان نفسه.
    public static func passed(_ line: [WorkGroup], _ r: Run, marked: Set<String>, played: (WorkGroup) -> Int64) -> WorkGroup? {
        let from = next(line, r, played: played)
        var i = from
        while i < line.count, marked.contains(line[i].key) { i += 1 }
        return i > from ? line[i - 1] : nil
    }
}
