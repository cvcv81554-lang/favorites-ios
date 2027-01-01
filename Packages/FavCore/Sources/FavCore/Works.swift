import Foundation

// الأعمال — منقولة من التطبيق السابق: «نفس العمل؟» (sameWork) وتوحيد الأعمال عبر الممثلات (groupWorks).

/// معرّفات العمل في المصادر الرسمية: is:<StashDB> ثم ip:<ThePornDB>.
public func sceneIdsOf(_ w: JSONObject) -> [String] {
    let s = w["is"]?.text ?? "", p = w["ip"]?.text ?? ""
    return (s.isEmpty ? [] : ["is:\(s)"]) + (p.isEmpty ? [] : ["ip:\(p)"])
}

/// تعارض: نفس المصدر بمعرّفين مختلفين ⇒ عملان مختلفان حتمًا.
public func idConflict(_ a: JSONObject, _ b: JSONObject) -> Bool {
    func diff(_ k: String) -> Bool { let x = a[k]?.text ?? "", y = b[k]?.text ?? ""; return !x.isEmpty && !y.isEmpty && x != y }
    return diff("is") || diff("ip")
}
public func sharesId(_ a: JSONObject, _ b: JSONObject) -> Bool { !Set(sceneIdsOf(a)).isDisjoint(with: sceneIdsOf(b)) }

/// 1970-01-01 (وقبل 1920) = المصدر ما عنده تاريخ: نشيله بدل ما نعرض سنة غلط.
func realWorkDate(_ w: JSONObject) -> JSONObject {
    guard let d = w["d"]?.string, d.hasPrefix("1970-01-01") || (d.count >= 4 && (Int(d.prefix(4)) ?? 0) < 1920) else { return w }
    var o = w
    o["d"] = nil
    if let y = o["y"]?.text, y == "1970" || (Int(y) ?? 0) < 1920 { o["y"] = nil }
    return o
}
func dayNumber(_ s: String) -> Int? {
    guard s.count >= 10, let y = Int(s.prefix(4)), let m = Int(s.dropFirst(5).prefix(2)), let d = Int(s.dropFirst(8).prefix(2)),
          let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)) else { return nil }
    return Int(date.timeIntervalSince1970 / 86400)
}
private func compact(_ s: String) -> String { normTitle(s).replacingOccurrences(of: " ", with: "") }

/// نفس العمل؟ معرّف مشترك ⇒ نعم؛ تعارض معرّف من نفس المصدر ⇒ لا؛
/// وإلا: العنوان نفسه بعد التطبيع + الاستوديو متقارب (أو غائب) + التاريخ متقارب (±3 أيام) إن وُجد في الاثنين.
public func sameWork(_ a: JSONObject, _ b: JSONObject) -> Bool {
    if sharesId(a, b) { return true }
    if idConflict(a, b) { return false }
    let ta = normTitle(a["t"]?.text ?? "")
    if ta.isEmpty || ta != normTitle(b["t"]?.text ?? "") { return false }
    var days: Int? = nil
    if let x = dayNumber(a["d"]?.text ?? ""), let y = dayNumber(b["d"]?.text ?? "") { days = abs(x - y) }
    if let d = days, d > 3 { return false }
    let sa = compact(a["s"]?.text ?? ""), sb = compact(b["s"]?.text ?? "")
    let studioOk = sa.isEmpty || sb.isEmpty || sa == sb || sa.contains(sb) || sb.contains(sa)
    return studioOk || days == 0
}

/// مرجع عمل داخل سجل ممثلة (للكتابة عليه).
public struct WorkRef: Hashable, Sendable { public let performerId: String; public let index: Int }

/// عمل موحّد عبر الممثلات: أول قيمة غير فارغة تفوز، التقييم = الأعلى، والحالات (شوهد، للمشاهدة…) = أي مرجع.
public struct WorkGroup: Identifiable, Sendable {
    public let key: String
    public var id: String { key }
    public var t = "", s = "", d = "", y = "", p = "", u = "", n = "", ds = "", wd = "", tr = "", dr = ""
    /// شافه من زمان: "old" أو السنة (OldWatch.swift). لو له يوم ([wd]) فاليوم يحكم.
    public var wo = ""
    public var r = 0, du = 0, a: Int64 = 0
    /// مدته بالثواني من صفحته الأصلية؛ 0 = ما نعرفها.
    public var od = 0
    private var hasOriginal = false
    /// التقييم بأنصاف النجوم (3.5 تبقى 3.5). `r` = نفسه مقرّب لأقرب رقم صحيح للمقارنات القديمة.
    public var rx = 0.0
    /// التقييم للعرض والحساب: بأنصاف النجوم لو موجود، وإلا `r`.
    public var stars: Double { rx > 0 ? rx : Double(r) }
    public var seen = false, q = false, upc = false, fav = false, rec = false
    public var tg: [String] = [], ls: [String] = []
    public var rc: [String: Int] = [:]
    public var who: [Performer] = []
    public var refs: [WorkRef] = []
    /// فيديو من موقع (SiteWorks.swift): بلا سجل رسمي، و[refs] فاضية.
    public var site: SiteOrigin?
    public var fromSite: Bool { site != nil }
    public init(key: String) { self.key = key }

    public var date: String { !d.isEmpty ? d : (!y.isEmpty ? "\(y)-01-01" : "") }
    public func isUpcoming(now: Date = Date()) -> Bool {
        if seen { return false }
        if upc { return true }
        if !d.isEmpty { return d > todayStr(now) }
        if let yy = Int(y) { return yy > ymd(now).0 }
        return false
    }

    mutating func absorb(_ w: JSONObject, _ it: Performer, _ idx: Int) {
        let w = realWorkDate(w)
        func s0(_ k: String) -> String { w[k]?.text ?? "" }
        // العنوان كما هو في موقعه الأصلي (OriginalPage)؛ المفتاح يبقى من عنوانه عندنا
        if t.isEmpty || (!hasOriginal && !s0("ot").isEmpty) { hasOriginal = !s0("ot").isEmpty; t = hasOriginal ? s0("ot") : s0("t") }
        if s.isEmpty { s = s0("s") }
        if d.isEmpty && !s0("d").isEmpty { d = s0("d"); y = String(d.prefix(4)) }
        if y.isEmpty { y = s0("y") }
        if p.isEmpty { p = s0("p") }
        if tr.isEmpty { tr = s0("tr") }
        if dr.isEmpty { dr = s0("dr") }
        if u.isEmpty { u = s0("u") }
        if n.isEmpty { n = s0("n") }
        if ds.isEmpty { ds = s0("ds") }
        let rr = workRating(w); if rr > rx { rx = rr; r = Int(rr.rounded()) }
        let dd = w["du"]?.int ?? 0; if du == 0 && dd > 0 { du = dd }
        if od == 0, let x = w["od"]?.int, x > 0 { od = x; du = (x + 30) / 60 }
        let aa = w["a"]?.int64 ?? 0; if aa > a { a = aa }
        if w["w"]?.isOn == true { seen = true; if s0("wd") > wd { wd = s0("wd") }; wo = OldWatch.better(wo, s0("wo")) }
        if w["q"]?.isOn == true { q = true }
        if w["upc"]?.isOn == true { upc = true }
        if w["fav"]?.isOn == true { fav = true }
        if w["rec"]?.isOn == true { rec = true }
        for (k, v) in w["rc"]?.object ?? [:] { if let x = v.int, x > 0, (rc[k] ?? 0) < x { rc[k] = x } }
        for x in w["tg"]?.array ?? [] { if let s = x.string, !tg.contains(s) { tg.append(s) } }
        for x in w["ls"]?.array ?? [] { if let s = x.string, !ls.contains(s) { ls.append(s) } }
        if !who.contains(where: { $0.id == it.id }) { who.append(it) }
        refs.append(WorkRef(performerId: it.id, index: idx))
    }
}

/// توحيد الأعمال عبر الممثلات (union-find):
/// 1) الأعمال ذات المعرّفات تُجمع بمعرّفاتها (StashDB وThePornDB في العمل نفسه يربطان المصدرين)، بلا دمج متعارض من نفس المصدر.
/// 2) أعمال المصدرين بنفس العنوان المطبّع تُربط إن كانت «نفس العمل».
/// 3) الأعمال بلا معرّف تنضم لمجموعة واحدة مطابقة إن وُجدت، وإلا مفتاح wkey(t)|wkey(s).
public func groupWorks(_ items: [Performer]) -> [WorkGroup] {
    var parent: [String: String] = [:]
    var kinds: [String: [String: String]] = [:]
    func find(_ x: String) -> String {
        var r = x
        while let p = parent[r], p != r { r = p }
        var c = x
        while let p = parent[c], p != r { parent[c] = r; c = p }
        return r
    }
    func add(_ x: String) { if parent[x] == nil { parent[x] = x; kinds[x] = [String(x.prefix(2)): x] } }
    @discardableResult func union(_ a: String, _ b: String) -> Bool {
        var ra = find(a), rb = find(b)
        if ra == rb { return true }
        let ka = kinds[ra]!, kb = kinds[rb]!
        for (k, v) in ka { if let o = kb[k], o != v { return false } }   // تعارض من نفس المصدر
        if ra.hasPrefix("ip:") && rb.hasPrefix("is:") { swap(&ra, &rb) }   // جذر StashDB مفضّل
        parent[rb] = ra
        kinds[ra] = kinds[rb]!.merging(kinds[ra]!) { _, x in x }
        kinds[rb] = nil
        return true
    }
    var withId: [(JSONObject, Performer, Int)] = [], noId: [(JSONObject, Performer, Int)] = []
    for it in items {
        let ws = it.works
        for (i, w) in ws.enumerated() {
            if wKeyOf(w) == "|" { continue }
            let ids = sceneIdsOf(w)
            if ids.isEmpty { noId.append((w, it, i)); continue }
            ids.forEach(add)
            for x in ids.dropFirst() { union(ids[0], x) }
            withId.append((w, it, i))
        }
    }
    var byT: [String: [JSONObject]] = [:], tOrder: [String] = []
    for (w, _, _) in withId { let k = normTitle(w["t"]?.text ?? ""); if byT[k] == nil { tOrder.append(k) }; byT[k, default: []].append(w) }
    for k in tOrder {
        let l = byT[k]!; if l.count < 2 { continue }
        for a in 0..<l.count { for b in (a + 1)..<l.count {
            if find(sceneIdsOf(l[a])[0]) != find(sceneIdsOf(l[b])[0]) && sameWork(l[a], l[b]) { union(sceneIdsOf(l[a])[0], sceneIdsOf(l[b])[0]) }
        } }
    }
    var map: [String: WorkGroup] = [:], order: [String] = []
    var reps: [String: [(String, JSONObject)]] = [:]
    func absorb(_ k: String, _ w: JSONObject, _ it: Performer, _ i: Int) {
        if map[k] == nil { map[k] = WorkGroup(key: k); order.append(k) }
        map[k]!.absorb(w, it, i)
    }
    for (w, it, i) in withId {
        let k = find(sceneIdsOf(w)[0])
        absorb(k, w, it, i)
        let t = normTitle(w["t"]?.text ?? "")
        if !(reps[t] ?? []).contains(where: { $0.0 == k }) { reps[t, default: []].append((k, w)) }
    }
    for (w, it, i) in noId {
        let m = Set((reps[normTitle(w["t"]?.text ?? "")] ?? []).filter { sameWork($0.1, w) }.map { $0.0 })
        absorb(m.count == 1 ? m.first! : wKeyOf(w), w, it, i)
    }
    return order.map { map[$0]! }
}

/// يطبّق تعديلًا على كل نسخ العمل عند كل الممثلات ويعيد السجلات المعدّلة (للحفظ).
public func applyToGroup(_ g: WorkGroup, in library: [String: Performer], _ fn: (inout JSONObject) -> Void) -> [Performer] {
    var byP: [String: [Int]] = [:]
    for r in g.refs { byP[r.performerId, default: []].append(r.index) }
    return byP.compactMap { pid, idxs in
        guard let p = library[pid] else { return nil }
        var ws = p.works
        for i in idxs where i < ws.count { fn(&ws[i]) }
        return p.with(["works": .array(ws.map { .object($0) })])
    }
}

// MARK: - تصفّح الأعمال (قائمة «الأعمال» وصفحة العمل)
// كل الحساب هنا: يُبنى الفهرس مرة لكل نسخة من المكتبة (في الخلفية)، وبعدها البحث والتصفية والترتيب والتجميع سريعة.

/// أقسام قائمة الأعمال (القيمة الخام تنحفظ في الإعدادات — لا تغيّرها).
public enum WorkShelf: String, CaseIterable, Sendable {
    case latest, unseen, fromFavs, upcoming, queue, top, seen, favorites, toRate
    public var title: String {
        switch self {
        case .latest: return "الأحدث"
        case .unseen: return "ما شفتها"
        case .fromFavs: return "مفضلاتي"
        case .upcoming: return "القادمة"
        case .queue: return "للمشاهدة"
        case .top: return "الأعلى تقييمًا"
        case .seen: return "شفتها"
        case .favorites: return "أعمال مفضّلة"
        case .toRate: return "بانتظار تقييمي"
        }
    }
}

/// الترتيب. القيم 0…3 نفس معانيها القديمة في «works_order» (ترتيب القسم، الأعلى تقييم، الأقصر، الأطول).
public enum WorkSort: Int, CaseIterable, Sendable {
    case smart = 0, myRating = 1, shortest = 2, longest = 3, newest = 4, oldest = 5, title = 6, recentlySeen = 7
    public var title: String {
        switch self {
        case .smart: return "ترتيب القسم"
        case .myRating: return "الأعلى تقييمي"
        case .shortest: return "الأقصر أول"
        case .longest: return "الأطول أول"
        case .newest: return "الأحدث إصدارًا"
        case .oldest: return "الأقدم إصدارًا"
        case .title: return "حسب العنوان"
        case .recentlySeen: return "آخر ما شاهدت"
        }
    }
}

/// المدة بالدقائق (WorkGroup.du بالدقائق).
public enum WorkLength: Int, CaseIterable, Sendable {
    case any = 0, short = 1, medium = 2, long = 3
    public var title: String {
        switch self {
        case .any: return "أي مدة"
        case .short: return "أقل من 25 د"
        case .medium: return "25–45 د"
        case .long: return "أكثر من 45 د"
        }
    }
    public func fits(_ du: Int) -> Bool {
        switch self {
        case .any: return true
        case .short: return du > 0 && du < 25
        case .medium: return du >= 25 && du <= 45
        case .long: return du > 45
        }
    }
}

/// «المصدر»: أعمال ممثلاته الرسمية، أو اللي شافها من المواقع.
public enum WorkSource: Int, CaseIterable, Sendable {
    case all = 0, library = 1, sites = 2
    public var title: String {
        switch self { case .all: return "الكل"; case .library: return "مكتبتك"; case .sites: return "المواقع" }
    }
    func fits(_ g: WorkGroup) -> Bool { self == .all || (self == .sites) == g.fromSite }
}

/// تجميع القائمة حسب الأسبوع أو الشهر.
public enum WorkGrouping: Int, CaseIterable, Sendable {
    case none = 0, week = 1, month = 2
    public var title: String {
        switch self { case .none: return "بدون تجميع"; case .week: return "حسب الأسبوع"; case .month: return "حسب الشهر" }
    }
}

/// ما يطلبه المستخدم من القائمة.
public struct WorkFilter: Hashable, Sendable {
    public var shelf: WorkShelf = .latest
    public var query = ""
    /// الاستوديو والوسم بنصّهما الأصلي (المقارنة بلا حالة أحرف)، والممثلة بمعرّفها.
    public var studio = ""
    public var performerId = ""
    public var tag = ""
    public var length: WorkLength = .any
    /// عمرها وقت العمل (18 وفوق، وبتواريخ كاملة فقط).
    public var ageThen: AgeThen = .any
    public var source: WorkSource = .all
    /// هالأعمال بس (مفاتيحها).
    public var only: Set<String>?
    public var sort: WorkSort = .smart
    public var grouping: WorkGrouping = .none
    public init() {}
    public var hasFacets: Bool { !studio.isEmpty || !performerId.isEmpty || !tag.isEmpty || length != .any || ageThen != .any || source != .all || only != nil }
    /// التجميع بالتاريخ له معنى فقط مع ترتيب زمني.
    public var canGroup: Bool {
        switch sort {
        case .smart: return shelf != .top
        case .newest, .oldest, .recentlySeen: return true
        default: return false
        }
    }
    /// التجميع بتاريخ المشاهدة بدل تاريخ الإصدار.
    var groupsBySeenDate: Bool { sort == .recentlySeen || (sort == .smart && (shelf == .seen || shelf == .toRate)) }
}

/// عنصر فلترة (استوديو / ممثلة / وسم) مع عدد أعماله.
public struct WorkFacet: Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let count: Int
}

/// قسم من القائمة (أسبوع / شهر)؛ العنوان فارغ بلا تجميع.
public struct WorkSection: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let items: [WorkGroup]
    /// عدد أعمال القسم كامل (حتى لو انقصّت items للتحميل على دفعات).
    public let total: Int
    init(id: String, title: String, items: [WorkGroup], total: Int? = nil) {
        self.id = id; self.title = title; self.items = items; self.total = total ?? items.count
    }
}

/// نتيجة تصفّح واحدة.
public struct WorkBrowseResult: Sendable {
    public let items: [WorkGroup]
    public let sections: [WorkSection]
    public let minutes: Int
    public static let empty = WorkBrowseResult(items: [], sections: [], minutes: 0)
    /// نفس النتيجة والأعمال اللي شافها في [old] بأماكنها، والجديد بعدها (تحديث وصل وهو نازل في القائمة).
    public func steady(_ old: WorkBrowseResult) -> WorkBrowseResult {
        let was = Dictionary(old.sections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let secs = sections.map { s in WorkSection(id: s.id, title: s.title, items: Steady.order(was[s.id]?.items ?? [], s.items) { $0.key }, total: s.total) }
        return WorkBrowseResult(items: Steady.order(old.items, items) { $0.key }, sections: Steady.order(old.sections, secs) { $0.id }, minutes: minutes)
    }
}

private func fold(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }

/// ممثلة «من مفضلاتي»: مفضلة أو تقييمها 4 وفوق.
public func isMyPerformer(_ p: Performer) -> Bool { p.fav || p.rating >= 4 }

public struct WorkBrowser: Sendable {
    public let works: [WorkGroup]
    public let today: String
    public let counts: [WorkShelf: Int]
    public let studios: [WorkFacet]
    public let performers: [WorkFacet]
    public let tags: [WorkFacet]
    private let hay: [String]
    private let studioF: [String]
    private let tagsF: [[String]]
    private let upcoming: [Bool]
    private let mine: [Bool]

    public init(_ works: [WorkGroup], now: Date = Date()) {
        self.works = works
        today = todayStr(now)
        var hay: [String] = [], st: [String] = [], tg: [[String]] = [], up: [Bool] = [], mine: [Bool] = []
        hay.reserveCapacity(works.count); st.reserveCapacity(works.count); tg.reserveCapacity(works.count)
        var sN: [String: (String, Int)] = [:], pN: [String: (String, Int)] = [:], tN: [String: (String, Int)] = [:]
        for g in works {
            let s = fold(g.s), tags = g.tg.map(fold)
            var h = fold(g.t) + "\n" + s + "\n" + g.date
            for p in g.who { h += "\n" + fold(p.name); if !p.aliases.isEmpty { h += "\n" + fold(p.aliases) } }
            for t in tags { h += "\n" + t }
            hay.append(h); st.append(s); tg.append(tags)
            up.append(g.isUpcoming(now: now))
            mine.append(g.who.contains(where: isMyPerformer))
            if !s.isEmpty { sN[s] = (sN[s]?.0 ?? g.s, (sN[s]?.1 ?? 0) + 1) }
            for p in g.who where !p.id.isEmpty { pN[p.id] = (pN[p.id]?.0 ?? p.name, (pN[p.id]?.1 ?? 0) + 1) }
            for (i, t) in tags.enumerated() where !t.isEmpty { tN[t] = (tN[t]?.0 ?? g.tg[i], (tN[t]?.1 ?? 0) + 1) }
        }
        self.hay = hay; studioF = st; tagsF = tg; upcoming = up; self.mine = mine
        func facets(_ m: [String: (String, Int)]) -> [WorkFacet] {
            m.map { WorkFacet(id: $0.key, label: $0.value.0, count: $0.value.1) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label < $1.label }
        }
        studios = facets(sN); performers = facets(pN); tags = facets(tN)
        var c: [WorkShelf: Int] = [:]
        for s in WorkShelf.allCases { c[s] = 0 }
        for i in works.indices { for s in WorkShelf.allCases where Self.inShelf(works[i], s, upcoming: up[i], mine: mine[i]) { c[s, default: 0] += 1 } }
        counts = c
    }

    static func inShelf(_ g: WorkGroup, _ s: WorkShelf, upcoming up: Bool, mine: Bool) -> Bool {
        switch s {
        case .latest: return !up
        case .unseen: return !up && !g.seen
        case .fromFavs: return !up && !g.seen && mine
        case .upcoming: return up
        case .queue: return g.q && !g.seen
        case .top: return g.r > 0
        case .seen: return g.seen
        case .favorites: return g.fav
        case .toRate: return g.seen && g.r == 0
        }
    }

    /// تصفية + بحث (كل كلمة لازم تنوجد) + ترتيب + تجميع.
    public func run(_ f: WorkFilter, now: Date = Date()) -> WorkBrowseResult {
        let words = fold(f.query).split(whereSeparator: { $0 == " " }).map(String.init)
        let st = fold(f.studio), tg = fold(f.tag)
        var out: [WorkGroup] = []
        for i in works.indices {
            let g = works[i]
            if !Self.inShelf(g, f.shelf, upcoming: upcoming[i], mine: mine[i]) { continue }
            if !f.source.fits(g) { continue }
            if let only = f.only, !only.contains(g.key) { continue }
            if !st.isEmpty && studioF[i] != st { continue }
            if !tg.isEmpty && !tagsF[i].contains(tg) { continue }
            if !f.performerId.isEmpty && !g.who.contains(where: { $0.id == f.performerId }) { continue }
            if !f.length.fits(g.du) { continue }
            if !f.ageThen.fits(g, performerId: f.performerId) { continue }
            if !words.isEmpty && !words.allSatisfy({ hay[i].contains($0) }) { continue }
            out.append(g)
        }
        out = sortWorks(out, f.sort, shelf: f.shelf)
        let secs = f.grouping != .none && f.canGroup
            ? workSections(out, f.grouping, seenDate: f.groupsBySeenDate, now: now)
            : [WorkSection(id: "all", title: "", items: out)]
        return WorkBrowseResult(items: out, sections: secs, minutes: out.reduce(0) { $0 + max(0, $1.du) })
    }
}

/// ترتيب ثابت (تعادل ⇒ المفتاح) حتى ما تقفز الصفوف بين تحديث وتحديث.
public func sortWorks(_ l: [WorkGroup], _ s: WorkSort, shelf: WorkShelf) -> [WorkGroup] {
    func newer(_ a: WorkGroup, _ b: WorkGroup) -> Bool { a.date != b.date ? a.date > b.date : a.key < b.key }
    func older(_ a: WorkGroup, _ b: WorkGroup) -> Bool {
        if a.date.isEmpty != b.date.isEmpty { return !a.date.isEmpty }   // بلا تاريخ آخر شي
        return a.date != b.date ? a.date < b.date : a.key < b.key
    }
    func seenLater(_ a: WorkGroup, _ b: WorkGroup) -> Bool { a.seenOrder != b.seenOrder ? a.seenOrder > b.seenOrder : newer(a, b) }
    func rated(_ a: WorkGroup, _ b: WorkGroup) -> Bool { a.r != b.r ? a.r > b.r : newer(a, b) }
    switch s {
    case .smart:
        switch shelf {
        case .upcoming: return l.sorted(by: older)
        case .seen, .toRate: return l.sorted(by: seenLater)
        case .top: return l.sorted(by: rated)
        default: return l.sorted(by: newer)
        }
    case .myRating: return l.sorted(by: rated)
    case .shortest: return l.sorted { a, b in
        let x = a.du > 0 ? a.du : Int.max, y = b.du > 0 ? b.du : Int.max
        return x != y ? x < y : newer(a, b)
    }
    case .longest: return l.sorted { $0.du != $1.du ? $0.du > $1.du : newer($0, $1) }
    case .newest: return l.sorted(by: newer)
    case .oldest: return l.sorted(by: older)
    case .title: return l.sorted { a, b in
        let x = fold(a.t), y = fold(b.t)
        return x != y ? x < y : a.key < b.key
    }
    case .recentlySeen: return l.sorted(by: seenLater)
    }
}

private let workMonthNames = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]

private func ymdOf(day n: Int) -> (Int, Int, Int) {
    let c = gregorian.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(n) * 86400))
    return (c.year ?? 1970, c.month ?? 1, c.day ?? 1)
}
/// بداية الأسبوع (الأحد) لرقم يوم منذ 1970 (اللي كان خميس).
private func weekStart(_ n: Int) -> Int { n - ((n + 4) % 7 + 7) % 7 }

/// «26 نوفمبر 2026»، أو السنة وحدها، أو "" بلا تاريخ.
public func workDateLabel(_ iso: String) -> String {
    guard let n = dayNumber(iso) else { return iso.count == 4 ? iso : "" }
    let (y, m, d) = ymdOf(day: n)
    return "\(d) \(workMonthNames[m - 1]) \(y)"
}

/// تاريخ العمل للعرض: اليوم كامل إن وُجد، وإلا السنة.
public func workDateLabel(_ g: WorkGroup) -> String { g.d.isEmpty ? g.y : workDateLabel(g.d) }

/// كم يوم باقي على تاريخ (سالب = مضى)؛ nil بلا تاريخ يوم كامل.
public func daysUntilDate(_ iso: String, now: Date = Date()) -> Int? {
    guard let a = dayNumber(iso), let t = dayNumber(todayStr(now)) else { return nil }
    return a - t
}

/// عدّاد تنازلي بلهجة الخليج: «ينزل اليوم»، «بكرة»، «بعد 3 أيام»…
public func countdownLabel(_ days: Int) -> String {
    switch days {
    case ..<0: return "نزل"
    case 0: return "ينزل اليوم"
    case 1: return "ينزل بكرة"
    case 2: return "بعد يومين"
    case 3...10: return "بعد \(days) أيام"
    default: return "بعد \(days) يوم"
    }
}

/// يقسّم قائمة مرتبة إلى أسابيع أو شهور بترتيب ظهورها (العناوين نسبية لليوم: «هالأسبوع»، «الشهر الجاي»…).
public func workSections(_ l: [WorkGroup], _ by: WorkGrouping, seenDate: Bool = false, now: Date = Date()) -> [WorkSection] {
    if by == .none { return [WorkSection(id: "all", title: "", items: l)] }
    let today = dayNumber(todayStr(now)) ?? 0
    let (ty, tm, _) = ymdOf(day: today)
    var order: [String] = [], items: [String: [WorkGroup]] = [:], titles: [String: String] = [:]
    for g in l {
        let iso = seenDate ? g.wd : (g.d.isEmpty ? g.y : g.d)
        var key = "none", title = seenDate ? "بدون تاريخ مشاهدة" : "بدون تاريخ"
        if seenDate, g.isOldWatch { key = "old"; title = "من زمان" }
        else if let n = dayNumber(iso) {
            if by == .week {
                let ws = weekStart(n), diff = (ws - weekStart(today)) / 7
                let (y, m, d) = ymdOf(day: ws)
                key = "w\(ws)"
                switch diff {
                case 0: title = "هالأسبوع"
                case -1: title = "الأسبوع الماضي"
                case 1: title = "الأسبوع الجاي"
                default: title = "أسبوع \(d) \(workMonthNames[m - 1])" + (y == ty ? "" : " \(y)")
                }
            } else {
                let (y, m, _) = ymdOf(day: n)
                key = "m\(y)-\(m)"
                let diff = (y - ty) * 12 + (m - tm)
                switch diff {
                case 0: title = "هالشهر"
                case -1: title = "الشهر الماضي"
                case 1: title = "الشهر الجاي"
                default: title = "\(workMonthNames[m - 1]) \(y)"
                }
            }
        } else if iso.count == 4, by == .month {
            key = "y\(iso)"; title = iso
        }
        if items[key] == nil { order.append(key); titles[key] = title }
        items[key, default: []].append(g)
    }
    return order.map { WorkSection(id: $0, title: titles[$0] ?? "", items: items[$0] ?? []) }
}

/// أول n عمل من الأقسام (للتحميل على دفعات).
public func clipSections(_ s: [WorkSection], to n: Int) -> [WorkSection] {
    var left = n, out: [WorkSection] = []
    for x in s {
        if left <= 0 { break }
        if x.items.count <= left { out.append(x); left -= x.items.count }
        else { out.append(WorkSection(id: x.id, title: x.title, items: Array(x.items.prefix(left)), total: x.total)); left = 0 }
    }
    return out
}

/// أعمال قريبة: نفس الممثلات أولًا، ثم نفس الاستوديو والوسوم المشتركة؛ ما شفته ينزل شوي، والقادم ما يدخل.
public func similarWorks(_ g: WorkGroup, in all: [WorkGroup], limit: Int = 12, now: Date = Date()) -> [WorkGroup] {
    let ids = Set(g.who.map(\.id)), tags = Set(g.tg.map(fold)), st = fold(g.s)
    var scored: [(WorkGroup, Double)] = []
    for o in all where o.key != g.key && !o.isUpcoming(now: now) {
        let p = Double(o.who.filter { ids.contains($0.id) }.count) * 3
        let t = Double(o.tg.filter { tags.contains(fold($0)) }.count) * 0.6
        let s = !st.isEmpty && fold(o.s) == st ? 1.2 : 0
        let score = p + t + s + (o.seen ? -0.5 : 0) + (o.r >= 4 ? 0.3 : 0)
        if score >= 2 { scored.append((o, score)) }
    }
    return scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.date > $1.0.date }.prefix(limit).map(\.0)
}

/// آخر أعمال نفس الاستوديو (بدون العمل نفسه وبدون المستثنى).
public func studioWorks(_ g: WorkGroup, in all: [WorkGroup], excluding: Set<String> = [], limit: Int = 12) -> [WorkGroup] {
    let st = fold(g.s)
    if st.isEmpty { return [] }
    return all.filter { $0.key != g.key && !excluding.contains($0.key) && fold($0.s) == st }
        .sorted { $0.date != $1.date ? $0.date > $1.date : $0.key < $1.key }.prefix(limit).map { $0 }
}

/// عدّاد أعمال كل ممثلة (اللي صدرت): الكل / شاهدت / ما شاهدت. [sites]: اللي شافها لها من المواقع، برا العدد الرسمي.
public struct PerformerWorkCount: Sendable, Identifiable {
    public let id: String
    public let total: Int
    public let seen: Int
    public var sites = 0
    public var unseen: Int { total - seen }
}
public func worksPerPerformer(_ all: [WorkGroup], now: Date = Date()) -> [PerformerWorkCount] {
    var t: [String: Int] = [:], s: [String: Int] = [:], web: [String: Int] = [:]
    for g in all where !g.isUpcoming(now: now) {
        if g.fromSite { if g.seen { for p in g.who { web[p.id, default: 0] += 1 } }; continue }
        for p in g.who { t[p.id, default: 0] += 1; if g.seen { s[p.id, default: 0] += 1 } }
    }
    return t.map { PerformerWorkCount(id: $0.key, total: $0.value, seen: s[$0.key] ?? 0, sites: web[$0.key] ?? 0) }
        .sorted { $0.total != $1.total ? $0.total > $1.total : $0.id < $1.id }
}
