import Foundation

// المكرر بذكاء: ممثلة لها سجلين، وعمل مكتوب مرتين. اقتراحات فقط: هو يأكد الدمج، أو يقول «مو نفسها» فما ترجع (kv `rep_no`).
// ميلادين كاملين مختلفين، أو رقمين مختلفين من نفس المصدر = شخصين / عملين. بلا استثناء.

public struct RepeatPair: Identifiable, Equatable, Sendable {
    /// الأغنى بيانات أول.
    public let a: String, b: String
    /// 0…1.
    public let score: Double
    public let why: [String]
    public var id: String { repeatKey(a, b) }
}
public func repeatKey(_ a: String, _ b: String) -> String { a < b ? a + "|" + b : b + "|" + a }

/// عدد التعديلات بين نصين (مع تبديل حرفين جنب بعض)، أو أكثر من [max] ⇒ max + 1.
func editDistance(_ a: String, _ b: String, max limit: Int) -> Int {
    let x = Array(a), y = Array(b)
    if abs(x.count - y.count) > limit { return limit + 1 }
    var pp = [Int](), p = Array(0...y.count)
    for i in stride(from: 1, through: x.count, by: 1) {
        var c = [i] + [Int](repeating: 0, count: y.count)
        for j in stride(from: 1, through: y.count, by: 1) {
            c[j] = min(p[j] + 1, c[j - 1] + 1, p[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] { c[j] = min(c[j], pp[j - 2] + 1) }
        }
        if c.min()! > limit { return limit + 1 }
        pp = p; p = c
    }
    return p[y.count]
}

/// 1 = نفس الاسم (أو من أسمائها)، 0.6 = قريب جدًا، 0 = مختلف.
func nameLikeness(_ a: Performer, _ b: Performer) -> Double {
    let na = namesOf(a.name, a.aliases), nb = namesOf(b.name, b.aliases)
    let shared = na.intersection(nb)
    if shared.contains(where: { $0.contains(" ") }) || norm(a.name) == norm(b.name) { return 1 }
    func words(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }
    for x in na where x.count >= 6 { for y in nb where y.count >= 6 {
        if words(x).count >= 2, Set(words(x)) == Set(words(y)) { return 0.6 }
        if editDistance(x, y, max: x.count >= 10 ? 2 : 1) <= (x.count >= 10 ? 2 : 1) { return 0.6 }
    } }
    return shared.isEmpty ? 0 : 0.3   // اسم كلمة وحدة مشترك: ضعيف
}

/// أزواج ممثلات غالبًا نفس الشخص. [faces]: بصمات الوجه الجاهزة (إن وُجدت) — تطابق محتمل يقوّي الاقتراح ولا يكفي وحده.
public func repeatedPerformers(_ lib: [Performer], works: [WorkGroup], faces: [String: [Float]] = [:], notSame: Set<String> = [], limit: Int = 60) -> [RepeatPair] {
    let ps = lib.filter { !$0.isMinor }
    let byId = Dictionary(ps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var together: [String: Int] = [:], total: [String: Int] = [:]
    for g in works {
        let ids = g.who.map(\.id).filter { byId[$0] != nil }.sorted()
        for i in ids { total[i, default: 0] += 1 }
        guard ids.count >= 2, ids.count <= 6 else { continue }
        for i in ids.indices { for j in ids.indices where j > i { together[ids[i] + "|" + ids[j], default: 0] += 1 } }
    }
    // من نقارنه بمن: نفس الميلاد، نفس الاسم أو كلماته، أو أعمال مشتركة كثيرة
    var buckets: [String: Set<String>] = [:]
    for p in ps {
        if !fullDate(p.birth).isEmpty { buckets["b:" + fullDate(p.birth), default: []].insert(p.id) }
        for n in namesOf(p.name, p.aliases) { buckets["n:" + n.split(separator: " ").sorted().joined(separator: " "), default: []].insert(p.id) }
        buckets["y:" + p.birth.prefix(4) + norm(p.name).prefix(3), default: []].insert(p.id)
    }
    var pairs = Set(together.filter { $0.value >= 3 }.keys)
    for ids in buckets.values where ids.count > 1 && ids.count <= 40 {
        let l = ids.sorted()
        for i in l.indices { for j in l.indices where j > i { pairs.insert(l[i] + "|" + l[j]) } }
    }
    var out: [RepeatPair] = []
    for k in pairs where !notSame.contains(k) {
        let ab = k.split(separator: "|").map(String.init)
        guard ab.count == 2, let a = byId[ab[0]], let b = byId[ab[1]] else { continue }
        var s = 0.0, why: [String] = []
        let fa = fullDate(a.birth), fb = fullDate(b.birth)
        if !fa.isEmpty, !fb.isEmpty {
            guard fa == fb else { continue }
            s += 0.4; why.append("نفس تاريخ الميلاد")
        } else {
            guard a.birth.prefix(4) == b.birth.prefix(4) else { continue }
            s += 0.1; why.append("نفس سنة الميلاد")
        }
        let n = nameLikeness(a, b)
        if n >= 1 { s += 0.5; why.append("نفس الاسم أو من أسمائها") } else if n >= 0.6 { s += 0.3; why.append("الاسم قريب جدًا") } else if n > 0 { s += 0.1 }
        let sharedIds = !Set(a.stashIds).isDisjoint(with: b.stashIds) || !Set(a.pdbIds).isDisjoint(with: b.pdbIds)
        if sharedIds { s += 0.5; why.append("نفس السجل في المصدر") }
        let t = together[k] ?? 0, least = min(total[a.id] ?? 0, total[b.id] ?? 0)
        if t >= 3, Double(t) >= 0.6 * Double(least) { s += 0.4; why.append("\(t) من أعمالهم نفسها") }
        if let x = faces[a.id], let y = faces[b.id], x.count == y.count, !x.isEmpty {
            let c = Double(zip(x, y).reduce(Float(0)) { $0 + $1.0 * $1.1 })
            if c >= 0.55 { s += 0.4; why.append("الوجه متشابه (محتمل)") } else if c >= 0.45 { s += 0.3; why.append("الوجه قريب (محتمل)") } else if c < 0.2 { s -= 0.3 }
        }
        guard s >= 0.6 - 1e-9 else { continue }
        let (x, y) = richness(a) >= richness(b) ? (a, b) : (b, a)
        out.append(RepeatPair(a: x.id, b: y.id, score: min(1, s), why: why))
    }
    return Array(out.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }.prefix(limit))
}

// MARK: الأعمال

/// معرّفات كل نسخ العمل عند ممثلاته.
public func groupIds(_ g: WorkGroup, in lib: [String: Performer]) -> Set<String> {
    Set(g.refs.flatMap { r -> [String] in
        guard let ws = lib[r.performerId]?.works, r.index < ws.count else { return [] }
        return sceneIdsOf(ws[r.index])
    })
}
private func conflict(_ a: Set<String>, _ b: Set<String>) -> Bool {
    ["is:", "ip:"].contains { k in let x = a.filter { $0.hasPrefix(k) }, y = b.filter { $0.hasPrefix(k) }; return !x.isEmpty && !y.isEmpty && x != y }
}
private func titleWords(_ s: String) -> Set<String> { Set(normTitle(s).split(separator: " ").map(String.init)).subtracting(["the", "a", "an", "of", "and", "in", "with", "s"]) }
private func digits(_ s: String) -> [String] { normTitle(s).split(separator: " ").filter { Int($0) != nil }.map(String.init).sorted() }

/// أزواج أعمال غالبًا نفس العمل (المعرّفات = مفاتيح المجموعات).
public func repeatedWorks(_ works: [WorkGroup], library: [Performer], notSame: Set<String> = [], limit: Int = 80) -> [RepeatPair] {
    let lib = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var byP: [String: [(day: Int?, g: WorkGroup)]] = [:]
    for g in works where !g.who.isEmpty && !g.who.contains(where: \.isMinor) { for p in g.who { byP[p.id, default: []].append((dayNumber(g.d), g)) } }
    var done = Set<String>(), out: [RepeatPair] = []
    var ids: [String: Set<String>] = [:]
    func idsOf(_ g: WorkGroup) -> Set<String> { if let i = ids[g.key] { return i }; let i = groupIds(g, in: lib); ids[g.key] = i; return i }
    func check(_ a: WorkGroup, _ b: WorkGroup) {
        guard a.key != b.key else { return }
        let k = repeatKey(a.key, b.key)
        guard done.insert(k).inserted, !notSame.contains(k), digits(a.t) == digits(b.t) else { return }   // «Part 2» و«Part 3» مو نفسه
        var s = 0.0, why: [String] = []
        if let x = dayNumber(a.d), let y = dayNumber(b.d) {
            if x == y { s += 0.3; why.append("نفس التاريخ") } else if abs(x - y) <= 3 { s += 0.2; why.append("التاريخ قريب") } else { s -= 0.15 }
        }
        if a.du > 0, b.du > 0 {
            if abs(a.du - b.du) <= 1 { s += 0.25; why.append("نفس المدة") } else if Double(abs(a.du - b.du)) > 0.2 * Double(max(a.du, b.du)) { s -= 0.3 }
        }
        let ta = titleWords(a.t), tb = titleWords(b.t)
        let common = ta.intersection(tb).count, all = ta.union(tb).count
        let j = all == 0 ? 0 : Double(common) / Double(all)
        if j == 1 { s += 0.45; why.append("نفس العنوان") } else if j >= 0.6 || (common >= 2 && (ta.isSubset(of: tb) || tb.isSubset(of: ta))) { s += 0.3; why.append("العنوان قريب") } else { s -= 0.1 }
        let sa = normTitle(a.s).replacingOccurrences(of: " ", with: ""), sb = normTitle(b.s).replacingOccurrences(of: " ", with: "")
        if !sa.isEmpty, !sb.isEmpty { if sa.contains(sb) || sb.contains(sa) { s += 0.15; why.append("نفس الاستديو") } else { s -= 0.1 } }
        if Set(a.who.map(\.id)) == Set(b.who.map(\.id)) { s += 0.15; why.append("نفس الممثلات") }
        guard s >= 0.65 - 1e-9, !conflict(idsOf(a), idsOf(b)) else { return }
        let (x, y) = weight(a) >= weight(b) ? (a, b) : (b, a)
        out.append(RepeatPair(a: x.key, b: y.key, score: min(1, s), why: why))
    }
    for l in byP.values {
        let dated = l.filter { $0.day != nil }.sorted { $0.day! < $1.day! }
        for i in dated.indices { var j = i + 1; while j < dated.count, dated[j].day! - dated[i].day! <= 3 { check(dated[i].g, dated[j].g); j += 1 } }
        // نفس الكلمات بتاريخ بعيد أو بلا تاريخ
        for same in Dictionary(grouping: l, by: { titleWords($0.g.t).sorted().joined(separator: " ") }) where !same.key.isEmpty && same.value.count > 1 && same.value.count <= 12 {
            for i in same.value.indices { for j in same.value.indices where j > i { check(same.value[i].g, same.value[j].g) } }
        }
    }
    // عمل يشبه اثنين المصدر يقول إنهم مختلفين: يبقى الأقرب له بس
    var partners: [String: [String]] = [:], best: [RepeatPair] = []
    for r in out.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }) {
        func clash(_ x: String, _ y: String) -> Bool { (partners[x] ?? []).contains { conflict(ids[$0] ?? [], ids[y] ?? []) } }
        if clash(r.a, r.b) || clash(r.b, r.a) { continue }
        partners[r.a, default: []].append(r.b); partners[r.b, default: []].append(r.a)
        best.append(r)
        if best.count == limit { break }
    }
    return best
}
private func weight(_ g: WorkGroup) -> Int { (g.seen ? 8 : 0) + (g.r > 0 ? 8 : 0) + g.refs.count * 2 + (g.p.isEmpty ? 0 : 3) + (g.d.isEmpty ? 0 : 1) + (g.key.hasPrefix("is:") ? 2 : 0) }

/// يدمج [b] في [a] عند كل الممثلات بلا فقد (حالتك وتقييمك وملاحظتك تبقى). nil لو المصدر يقول إنهم عملين.
public func mergeWorkGroups(_ a: WorkGroup, _ b: WorkGroup, in lib: [String: Performer]) -> [Performer]? {
    guard a.key != b.key, !conflict(groupIds(a, in: lib), groupIds(b, in: lib)) else { return nil }
    func copies(_ g: WorkGroup) -> [JSONObject] { g.refs.compactMap { r in lib[r.performerId].flatMap { r.index < $0.works.count ? $0.works[r.index] : nil } } }
    var base: JSONObject = [:]
    for w in copies(a) + copies(b) {
        for (k, v) in w where !v.isNull && v.string != "" {
            guard let cur = base[k] else { base[k] = v; continue }
            switch k {
            case "r": if (v.number ?? 0) > (cur.number ?? 0) { base[k] = v }
            case "w", "q", "fav", "rec", "upc": if v.isOn { base[k] = v }
            case "wd": if v.text > cur.text { base[k] = v }
            case "wo": base[k] = .string(OldWatch.better(cur.text, v.text))
            case "tg", "ls": var l = cur.array ?? []; for x in v.array ?? [] where !l.contains(x) { l.append(x) }; base[k] = .array(l)
            case "n": if !cur.text.contains(v.text) { base[k] = .string(cur.text + "\n—\n" + v.text) }
            case "rc": base[k] = .object((cur.object ?? [:]).merging(v.object ?? [:]) { x, y in (x.number ?? 0) >= (y.number ?? 0) ? x : y })
            default: break
            }
        }
    }
    if base["w"]?.isOn == true { base["q"] = nil }
    let ra = Dictionary(grouping: a.refs, by: \.performerId), rb = Dictionary(grouping: b.refs, by: \.performerId)
    return Set(ra.keys).union(rb.keys).sorted().compactMap { pid in
        guard let p = lib[pid] else { return nil }
        var ws = p.works
        let at = ((ra[pid] ?? []) + (rb[pid] ?? [])).map(\.index).filter { $0 < ws.count }
        guard let first = at.first else { return nil }
        ws[first] = base
        let drop = Set(at.dropFirst())
        return p.with(["works": .array(ws.enumerated().filter { !drop.contains($0.offset) }.map { .object($0.element) })])
    }
}
