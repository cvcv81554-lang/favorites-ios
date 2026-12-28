import Foundation

// الدفعة الثانية من المحتوى: العمر وقت العمل، «أول مرة لها»، السلاسل، سباق السنة، الذكريات، الخلطات الأسبوعية،
// لعبة «خمّن مين»، الثنائيات المتمنّاة، و«ابدأ من هنا». حسابات نقية على بيانات مكتبتك.

private func dnum(_ s: String) -> Int? {
    guard s.count >= 10, let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.dropFirst(8).prefix(2)),
          let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
    return Int(date.timeIntervalSince1970 / 86400)
}
private func tday(_ now: Date) -> Int { Int(now.timeIntervalSince1970 / 86400) }

// MARK: العمر وقت العمل

/// عمرها بالسنوات الكاملة يوم صدور العمل (nil إن نقص التاريخان أو كانت النتيجة غير منطقية).
public func ageAtWork(birth: String, workDate: String) -> Int? {
    guard birth.count >= 10, workDate.count >= 10, let by = Int(birth.prefix(4)), let bm = Int(birth.dropFirst(5).prefix(2)), let bd = Int(birth.dropFirst(8).prefix(2)),
          let wy = Int(workDate.prefix(4)), let wm = Int(workDate.dropFirst(5).prefix(2)), let wd = Int(workDate.dropFirst(8).prefix(2)) else { return nil }
    var a = wy - by; if (wm, wd) < (bm, bd) { a -= 1 }
    return (18...80).contains(a) ? a : nil
}

/// أعمار مشاركات العمل (من بيانات مكتبتك) — للعرض «كان عمرها 22».
public func agesInWork(_ g: WorkGroup) -> [(String, Int)] {
    g.who.compactMap { p in ageAtWork(birth: p.birth, workDate: g.d).map { (p.name, $0) } }
}

// MARK: «أول مرة لها»

/// لكل عمل: الوسوم التي تظهر لأول مرة في مسيرة ممثلة فيه. يُتجاوز أول 3 أعمال لها (أساس)، ويُشترط أن لها 5 أعمال على الأقل.
public func firstTimeTags(_ groups: [WorkGroup]) -> [String: [(performer: String, tag: String)]] {
    var byP: [String: [WorkGroup]] = [:], name: [String: String] = [:]
    for g in groups where !g.date.isEmpty { for p in g.who { byP[p.id, default: []].append(g); name[p.id] = p.name } }
    var out: [String: [(performer: String, tag: String)]] = [:]
    for (pid, ws) in byP where ws.count >= 5 {
        let sorted = ws.sorted { $0.date < $1.date }
        var seen = Set<String>()
        for (i, g) in sorted.enumerated() {
            let tags = g.tg.map(norm).filter { !$0.isEmpty }
            if i >= 3 {
                for (raw, t) in zip(g.tg, tags) where !seen.contains(t) { out[g.key, default: []].append((name[pid] ?? "", raw)) }
            }
            seen.formUnion(tags)
        }
    }
    return out
}

// MARK: السلاسل

public struct WorkSeries: Identifiable, Sendable {
    public let title: String, studio: String
    public var parts: [(n: Int, g: WorkGroup)]
    public var id: String { norm(title) + "|" + norm(studio) }
    /// أرقام أجزاء ناقصة بين 1 وأكبر رقم.
    public var missing: [Int] { let have = Set(parts.map(\.n)); return (1...(parts.map(\.n).max() ?? 1)).filter { !have.contains($0) } }
    public var seenCount: Int { parts.filter { $0.g.seen }.count }
}

private let romans: [String: Int] = ["i": 1, "ii": 2, "iii": 3, "iv": 4, "v": 5, "vi": 6, "vii": 7, "viii": 8, "ix": 9, "x": 10]

/// يفصل العنوان إلى (أساس، رقم الجزء) إن انتهى بـ Part/Pt/Vol/Chapter/Episode/Ep/# + رقم، أو رقم روماني، أو رقم مجرد.
public func seriesKey(_ title: String) -> (base: String, n: Int)? {
    let t = title.trimmingCharacters(in: .whitespaces)
    let pattern = #"^(.*?)[\s\-:,–]*(?:\(?\s*(?:part|pt\.?|vol\.?|volume|chapter|ch\.?|episode|ep\.?|#|no\.?)\s*(\d{1,3}|[ivx]{1,4})\s*\)?|\s(\d{1,2}|[ivx]{2,4}))\s*$"#
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
          let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
    func grp(_ i: Int) -> String? { let r = m.range(at: i); guard r.location != NSNotFound, let rr = Range(r, in: t) else { return nil }; return String(t[rr]) }
    guard let base = grp(1)?.trimmingCharacters(in: .whitespaces), base.count >= 4 else { return nil }
    let raw = (grp(2) ?? grp(3) ?? "").lowercased()
    guard let n = Int(raw) ?? romans[raw], n >= 1, n <= 300 else { return nil }
    return (base, n)
}

public func workSeries(_ groups: [WorkGroup]) -> [WorkSeries] {
    var by: [String: WorkSeries] = [:]
    for g in groups {
        guard let k = seriesKey(g.t) else { continue }
        let id = norm(k.base) + "|" + norm(g.s)
        var s = by[id] ?? WorkSeries(title: k.base, studio: g.s, parts: [])
        if !s.parts.contains(where: { $0.n == k.n }) { s.parts.append((k.n, g)) }
        by[id] = s
    }
    // الجزء 1 قد يأتي بلا رقم: عمل بعنوان الأساس نفسه
    let byTitle = Dictionary(groups.map { (norm($0.t) + "|" + norm($0.s), $0) }, uniquingKeysWith: { a, _ in a })
    for id in Array(by.keys) {
        guard var s = by[id], !s.parts.contains(where: { $0.n == 1 }) else { continue }
        if let g = byTitle[norm(s.title) + "|" + norm(s.studio)] { s.parts.append((1, g)); by[id] = s }
    }
    return by.values.filter { $0.parts.count >= 2 }.map { s in var x = s; x.parts.sort { $0.n < $1.n }; return x }
        .sorted { ($0.parts.last?.g.date ?? "") > ($1.parts.last?.g.date ?? "") }
}

// MARK: سباق السنة

public struct RaceRow: Identifiable, Sendable {
    public let p: Performer; public let now: Int; public let before: Int
    public var delta: Int { now - before }
    public var id: String { p.id }
}
/// مفضلاتك (ومن تقيّمها 4+) مرتبة بعدد أعمال [year]، مع المقارنة بالسنة التي قبلها.
public func yearRace(_ lib: [Performer], year: Int) -> [RaceRow] {
    lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) }.map { p in
        var a = 0, b = 0
        for w in p.works {
            let y = Int((w["d"]?.text ?? "").prefix(4)) ?? Int(w["y"]?.text ?? "") ?? 0
            if y == year { a += 1 } else if y == year - 1 { b += 1 }
        }
        return RaceRow(p: p, now: a, before: b)
    }.filter { $0.now > 0 || $0.before > 0 }.sorted { $0.now != $1.now ? $0.now > $1.now : $0.delta > $1.delta }
}

// MARK: الذكريات

public struct Memory: Identifiable, Sendable {
    public let p: Performer; public let text: String; public let inDays: Int; public let kind: String
    public var id: String { p.id + kind }
}
/// «سنة»، «سنتين»، «3 سنوات»، «12 سنة».
func yearsWord(_ n: Int) -> String { n == 1 ? "سنة" : n == 2 ? "سنتين" : n <= 10 ? "\(n) سنوات" : "\(n) سنة" }
/// ذكريات اليوم والأيام القادمة: سنوات على أول عمل لها، وسنوات على إضافتها لمكتبتك.
public func memories(_ lib: [Performer], days: Int = 7, now: Date = Date()) -> [Memory] {
    let t = tday(now)
    var out: [Memory] = []
    func anniversary(_ start: Int, _ make: (Int) -> String, _ p: Performer, _ kind: String) {
        let sd = Date(timeIntervalSince1970: Double(start) * 86400)
        let comps = gregorian.dateComponents([.year, .month, .day], from: sd)
        let ny = gregorian.component(.year, from: now)
        for y in [ny, ny + 1] {
            guard let d = gregorian.date(from: DateComponents(year: y, month: comps.month, day: comps.day)) else { continue }
            let dn = Int(d.timeIntervalSince1970 / 86400), years = y - (comps.year ?? y)
            if dn >= t, dn - t <= days, years >= 1 { out.append(Memory(p: p, text: make(years), inDays: dn - t, kind: kind)); break }
        }
    }
    for p in lib where !p.isMinor && (p.fav || p.rating >= 3.5) {
        // أول عمل بيوم معروف، وبعد ما صار عمرها 18: غيره تاريخ غلط أو عمل مو لها
        let adult = (Int(p.birth.prefix(4)) ?? 1900) + 18
        let dates = p.works.compactMap { $0["d"]?.text }.filter { (Int($0.prefix(4)) ?? 0) >= adult }
        if let d = dates.filter({ $0.count >= 4 }).min(), !d.dropFirst(4).hasPrefix("-01-01"), let first = dnum(d), first <= t {
            anniversary(first, { "\(yearsWord($0)) على أول عمل لها" }, p, "debut")
        }
        if p.added > 0 {
            anniversary(Int(p.added / 1000 / 86400), { "\(yearsWord($0)) في مكتبتك" }, p, "added")
        }
    }
    return out.sorted { $0.inDays != $1.inDays ? $0.inDays < $1.inDays : ($0.p.fav ? 1 : 0) > ($1.p.fav ? 1 : 0) }
}

// MARK: الخلطات الأسبوعية

public struct WorkMix: Identifiable, Sendable {
    public let id: String, title: String, subtitle: String, icon: String
    public let works: [WorkGroup]
}
/// خلطات تتغير كل أسبوع ([seed] = رقم الأسبوع): ثابتة خلال الأسبوع، جديدة في الأسبوع التالي.
public func weeklyMixes(_ groups: [WorkGroup], seed: Int, size: Int = 25, now: Date = Date()) -> [WorkMix] {
    var rng = SplitMix(UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ 1)
    let past = groups.filter { !$0.isUpcoming(now: now) && !$0.date.isEmpty }
    func pick(_ l: [WorkGroup]) -> [WorkGroup] {
        // نصف غير مشاهد ونصف أحببته، مخلوطة
        let un = l.filter { !$0.seen }.shuffled(using: &rng), loved = l.filter { $0.seen && $0.r >= 4 }.shuffled(using: &rng)
        var out: [WorkGroup] = [], i = 0, j = 0
        while out.count < size && (i < un.count || j < loved.count) {
            if i < un.count { out.append(un[i]); i += 1 }
            if out.count < size && j < loved.count && out.count % 3 == 2 { out.append(loved[j]); j += 1 }
            if i >= un.count && j < loved.count { out.append(loved[j]); j += 1 }
        }
        return out
    }
    let liked = past.filter { ($0.seen && $0.r >= 4) || $0.fav }
    var tagC: [String: (String, Int)] = [:], studioC: [String: (String, Int)] = [:], yearC: [String: Int] = [:]
    for g in liked {
        for x in g.tg { tagC[norm(x)] = (tagC[norm(x)]?.0 ?? x, (tagC[norm(x)]?.1 ?? 0) + 1) }
        if !g.s.isEmpty { studioC[norm(g.s)] = (studioC[norm(g.s)]?.0 ?? g.s, (studioC[norm(g.s)]?.1 ?? 0) + 1) }
        yearC[String(g.date.prefix(4)), default: 0] += 1
    }
    let favWork: (WorkGroup) -> Bool = { $0.who.contains { $0.fav || $0.rating >= 4 } }
    var mixes: [WorkMix] = []
    let topStudios = Set(studioC.sorted { $0.value.1 > $1.value.1 }.prefix(5).map(\.key))
    let a = pick(past.filter { favWork($0) && topStudios.contains(norm($0.s)) })
    if a.count >= 5 { mixes.append(WorkMix(id: "fs", title: "مفضلاتك × استديوهاتك", subtitle: "أكثر استديوهات تحبها مع أكثر من تحب", icon: "building.2.crop.circle", works: a)) }
    let tags = tagC.values.filter { $0.1 >= 3 }.sorted { $0.1 > $1.1 }.prefix(6).shuffled(using: &rng).prefix(2)
    for t in tags {
        let l = pick(past.filter { g in favWork(g) && g.tg.contains { norm($0) == norm(t.0) } })
        if l.count >= 5 { mixes.append(WorkMix(id: "t" + norm(t.0), title: "خلطة #\(t.0)", subtitle: "من أكثر ما يتكرر فيما أحببته", icon: "tag", works: l)) }
    }
    if let y = yearC.filter({ $0.value >= 3 && $0.key.count == 4 }).keys.sorted().shuffled(using: &rng).first {
        let l = pick(past.filter { $0.date.hasPrefix(y) && favWork($0) })
        if l.count >= 5 { mixes.append(WorkMix(id: "y" + y, title: "رجوع لسنة \(y)", subtitle: "سنة أحببت أعمالها", icon: "clock.arrow.circlepath", works: l)) }
    }
    // اكتشافات: ممثلات شاهدت لهن عملًا أو عملين فقط وقيّمتهن جيدًا
    let fewSeen = Set(groups.flatMap(\.who).filter { p in p.rating >= 3.5 && (1...2).contains(p.watchedCount) }.map(\.id))
    let d = pick(past.filter { g in g.who.contains { fewSeen.contains($0.id) } })
    if d.count >= 5 { mixes.append(WorkMix(id: "disc", title: "تعمّق فيهن", subtitle: "ممثلات أعجبنك ولم تشاهد لهن إلا قليلًا", icon: "sparkle.magnifyingglass", works: d)) }
    return mixes
}

/// مولّد عشوائي ثابت البذرة (لخلطات تتكرر طوال الأسبوع).
public struct SplitMix: RandomNumberGenerator {
    var s: UInt64
    public init(_ seed: UInt64) { s = seed }
    public mutating func next() -> UInt64 { s &+= 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return z ^ (z >> 31) }
}
public func weekSeed(_ now: Date = Date()) -> Int { let c = gregorian.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now); return (c.yearForWeekOfYear ?? 0) * 100 + (c.weekOfYear ?? 0) }

// MARK: خمّن مين

public struct GuessRound: Sendable {
    public let answer: Performer; public let options: [Performer]; public let photo: String
}
/// جولة: صورة من صورها + 4 أسماء (الخيارات الخاطئة من مكتبتك، ويُفضَّل من نفس البلد ليصعب).
public func guessRound(_ lib: [Performer], seed: UInt64) -> GuessRound? {
    var rng = SplitMix(seed)
    let pool = lib.filter { !$0.isMinor && !$0.photos.isEmpty }
    guard pool.count >= 4, let ans = pool.randomElement(using: &rng) else { return nil }
    let same = pool.filter { $0.id != ans.id && !ans.country.isEmpty && $0.country == ans.country }.shuffled(using: &rng)
    let samePick = Array(same.prefix(2)), pickedIds = Set(samePick.map(\.id))
    let rest = pool.filter { $0.id != ans.id && !pickedIds.contains($0.id) }.shuffled(using: &rng)
    let wrong = Array((samePick + rest).prefix(3))
    guard wrong.count == 3 else { return nil }
    let photo = ans.photos.randomElement(using: &rng) ?? ans.cover
    return GuessRound(answer: ans, options: (wrong + [ans]).shuffled(using: &rng), photo: photo)
}

// MARK: ثنائيات تتمناها

public struct DreamPair: Identifiable, Sendable {
    public let a: Performer, b: Performer
    public let score: Double
    public let why: [String]
    public var id: String { [a.id, b.id].sorted().joined(separator: "+") }
    public init(a: Performer, b: Performer, score: Double, why: [String]) { self.a = a; self.b = b; self.score = score; self.why = why }
}
/// اثنتان من مفضلاتك لم تجتمعا في أي عمل، لكن بينهما استوديوهات مشتركة وفترة نشاط متداخلة.
public func dreamPairs(_ lib: [Performer], groups: [WorkGroup], limit: Int = 30, now: Date = Date()) -> [DreamPair] {
    let favs = lib.filter { !$0.isMinor && ($0.fav || $0.rating >= 4) }.prefix(120)
    var together = Set<String>()
    for g in groups where g.who.count >= 2 { let ids = g.who.map(\.id).sorted(); for i in 0..<ids.count { for j in (i + 1)..<ids.count { together.insert(ids[i] + "+" + ids[j]) } } }
    struct Info { var studios: [String: String] = [:]; var lo = 9999, hi = 0 }
    var info: [String: Info] = [:]
    let cy = gregorian.component(.year, from: now)
    for p in favs {
        var x = Info()
        for w in p.works {
            let s = (w["s"]?.text ?? "").trimmingCharacters(in: .whitespaces); if !s.isEmpty { x.studios[norm(s)] = s }
            if let y = Int((w["d"]?.text ?? "").prefix(4)) ?? Int(w["y"]?.text ?? ""), y >= 1970, y <= cy + 1 { x.lo = min(x.lo, y); x.hi = max(x.hi, y) }
        }
        info[p.id] = x
    }
    var out: [DreamPair] = []
    let arr = Array(favs)
    for i in 0..<arr.count { for j in (i + 1)..<arr.count {
        let a = arr[i], b = arr[j]
        if together.contains([a.id, b.id].sorted().joined(separator: "+")) { continue }
        guard let ia = info[a.id], let ib = info[b.id], ia.hi > 0, ib.hi > 0 else { continue }
        let shared = Set(ia.studios.keys).intersection(ib.studios.keys)
        let overlap = min(ia.hi, ib.hi) - max(ia.lo, ib.lo) + 1
        guard !shared.isEmpty, overlap >= 1 else { continue }
        let bothActive = ia.hi >= cy - 1 && ib.hi >= cy - 1
        var why = ["\(shared.count) استديو مشترك: " + shared.prefix(2).compactMap { ia.studios[$0] }.joined(separator: "، ")]
        if bothActive { why.append("الاثنتان نشطتان الآن") } else { why.append("نشطتا معًا \(max(1, overlap)) سنوات") }
        let score = Double(min(shared.count, 5)) + Double(min(overlap, 6)) * 0.3 + (bothActive ? 2 : 0) + (a.fav ? 0.5 : 0) + (b.fav ? 0.5 : 0) + (a.rating + b.rating) / 5
        out.append(DreamPair(a: a, b: b, score: score, why: why))
    } }
    return Array(out.sorted { $0.score > $1.score }.prefix(limit))
}

// MARK: ابدأ من هنا

public struct StartPick: Identifiable, Sendable { public let label: String; public let g: WorkGroup; public var id: String { label + g.key } }
/// خمسة أعمال تبدأ بها مع ممثلة: الأقرب لذوقك، مع إحدى مفضلاتك، أول عمل، أحدث عمل، والأطول.
public func startHere(_ pid: String, _ groups: [WorkGroup], now: Date = Date()) -> [StartPick] {
    let mine = groups.filter { g in g.who.contains { $0.id == pid } && !g.isUpcoming(now: now) && !g.date.isEmpty }
    guard mine.count >= 2 else { return [] }
    var tagW: [String: Double] = [:]
    for g in groups where g.seen && (g.r >= 4 || g.fav) { for x in g.tg { tagW[norm(x), default: 0] += 1 } }
    var out: [StartPick] = [], used = Set<String>()
    func add(_ l: String, _ g: WorkGroup?) { if let g, used.insert(g.key).inserted { out.append(StartPick(label: l, g: g)) } }
    let byTaste = mine.max { a, b in a.tg.map { tagW[norm($0)] ?? 0 }.reduce(0, +) < b.tg.map { tagW[norm($0)] ?? 0 }.reduce(0, +) }
    if let t = byTaste, t.tg.contains(where: { (tagW[norm($0)] ?? 0) > 0 }) { add("الأقرب لذوقك", t) }
    add("مع إحدى مفضلاتك", mine.filter { $0.who.contains { $0.id != pid && $0.fav } }.max { $0.who.filter(\.fav).count < $1.who.filter(\.fav).count })
    add("أول عمل لها", mine.min { $0.date < $1.date })
    add("أحدث عمل", mine.max { $0.date < $1.date })
    add("الأطول", mine.filter { $0.du > 0 }.max { $0.du < $1.du })
    return out
}
