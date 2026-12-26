import Foundation

// «كم مرة»: كل مرة شاف فيها الفيديو فعلًا (60٪ أو خلصه)، مشتركة مع التلفزيون (`plays` في tv/SYNC.md).
// المفتاح: مفتاح العمل في المكتبة، أو مفتاح عنصر الإضافة، أو `site:<الصفحة>`.

public struct Plays: Equatable, Sendable {
    /// مرتين خلال ست ساعات = نفس المرة.
    public static let gap: Int64 = 6 * 3_600_000
    public static let maxEach = 50, maxKeys = 3000

    /// الأقدم أول، وبين كل وحدة واللي بعدها ست ساعات على الأقل.
    public private(set) var times: [String: [Int64]] = [:]
    /// اللي شالها بنفسه: التلفزيون يرجّعها مع كل مزامنة (القائمة عنده اتحاد)، فنتذكر إنها غلط.
    public private(set) var wrong: [String: [Int64]] = [:]
    public init() {}

    /// المحفوظ على الجوال: `{"p": {…}, "x": {…}}`.
    public init(store: JSONValue?) {
        wrong = Self.lists(store?["x"])
        times = Self.lists(store?["p"]).compactMapValues { Self.thin($0).nonEmpty }
    }
    public var store: JSONValue { ["p": Self.json(times), "x": Self.json(wrong)] }

    public init(wire: JSONValue?) { times = Self.lists(wire).compactMapValues { Self.thin($0).nonEmpty }; cap() }
    public var wire: JSONValue { Self.json(times) }

    private static func lists(_ v: JSONValue?) -> [String: [Int64]] {
        (v?.object ?? [:]).filter { !$0.key.isEmpty && $0.key.count <= 900 }.compactMapValues { ($0.array ?? []).compactMap(\.int64).filter { $0 > 0 }.nonEmpty }
    }
    private static func json(_ m: [String: [Int64]]) -> JSONValue { .object(m.mapValues { .array($0.map { .int($0) }) }) }
    /// نفس النتيجة على الجهازين مهما كان ترتيب الوصول.
    static func thin(_ l: [Int64]) -> [Int64] {
        var out: [Int64] = []
        for t in l.sorted() where out.last.map({ t - $0 >= gap }) ?? true { out.append(t) }
        return Array(out.suffix(maxEach))
    }

    public func of(_ keys: [String]) -> [Int64] { keys.count == 1 ? times[keys[0]] ?? [] : Self.thin(keys.flatMap { times[$0] ?? [] }) }

    /// false = نفس المرة اللي قبلها.
    @discardableResult public mutating func add(_ key: String, at t: Int64) -> Bool {
        guard !key.isEmpty, t > 0, !(times[key] ?? []).contains(where: { abs($0 - t) < Self.gap }) else { return false }
        wrong[key]?.removeAll { abs($0 - t) < Self.gap }
        if wrong[key]?.isEmpty == true { wrong[key] = nil }
        times[key] = Self.thin((times[key] ?? []) + [t])
        cap()
        return true
    }
    @discardableResult public mutating func remove(_ key: String, at t: Int64) -> Bool {
        guard let l = times[key], l.contains(t) else { return false }
        times[key] = l.filter { $0 != t }.nonEmpty
        wrong[key] = Array(((wrong[key] ?? []) + [t]).suffix(Self.maxEach))
        return true
    }
    /// تراجع عن الحذف.
    public mutating func restore(_ key: String, at t: Int64) {
        wrong[key] = (wrong[key] ?? []).filter { $0 != t }.nonEmpty
        times[key] = Self.thin((times[key] ?? []) + [t])
    }

    @discardableResult public mutating func merge(_ o: Plays) -> Bool {
        let before = self
        for (k, l) in o.wrong { wrong[k] = Array(Set((wrong[k] ?? []) + l).sorted().suffix(Self.maxEach)) }
        for (k, l) in o.times { times[k] = (times[k] ?? []) + l }
        for (k, l) in times {
            let bad = wrong[k] ?? []
            times[k] = Self.thin(l.filter { t in !bad.contains { abs($0 - t) < Self.gap } }).nonEmpty
        }
        cap()
        return self != before
    }

    private mutating func cap() {
        guard times.count > Self.maxKeys else { return }
        let keep = times.sorted { ($0.value.last ?? 0) != ($1.value.last ?? 0) ? ($0.value.last ?? 0) > ($1.value.last ?? 0) : $0.key < $1.key }.prefix(Self.maxKeys)
        times = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }
}

private extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }

/// يعرف متى تنحسب المرة: وصل 60٪ (أو خلص) وهو يتفرج فعلًا، وما كان مكمّل من بعد 60٪ (هذيك انحسبت المرة الأولى).
public struct PlayMeter: Sendable {
    private var first: Double?
    /// آخر موضع.
    public private(set) var last = 0.0
    /// ثواني انشغلت فعلًا في هالجلسة.
    public private(set) var watched = 0.0
    private var done = false
    public init() {}
    /// ينادى مع كل موضع جديد. true مرة وحدة: سجّلها.
    public mutating func tick(pos: Double, len: Double) -> Bool {
        guard len > 60, pos.isFinite, pos >= 0 else { return false }
        if first == nil { first = pos } else if pos > last, pos - last <= 25 { watched += pos - last }
        last = pos
        guard !done, let first, first < len * 0.6, pos >= len * 0.6, watched >= min(120, len * 0.1) else { return false }
        done = true
        return true
    }
}

// MARK: مع تواريخ المشاهدة

/// مرات عمل واحد: أوقات مسجلة، ويوم «شاهدته» لو ما يغطيه وقت منها.
public struct PlayHistory: Equatable, Sendable {
    /// الأحدث أول. [at] = 0: يوم مكتوب في المكتبة بدون ساعة.
    public struct Time: Equatable, Sendable, Identifiable {
        public let day: String
        public let at: Int64
        public var id: String { "\(day)|\(at)" }
    }
    public var times: [Time]
    /// علّمه «شاهدته» بدون تاريخ، وما فيه غيرها.
    public var undated: Bool
    /// «شفته من زمان» (`wo`): مو مرة من المرات.
    public var old = ""
    public var count: Int { times.count + (undated ? 1 : 0) }

    public init(_ stamps: [Int64], seen: Bool, day: String, old: String = "", calendar: Calendar = .current) {
        var l = stamps.map { Time(day: Self.day($0, calendar), at: $0) }
        let full = seen && day.count == 10
        if full, !l.contains(where: { $0.day == day }) { l.append(Time(day: day, at: 0)) }
        times = l.sorted { $0.day != $1.day ? $0.day > $1.day : $0.at > $1.at }
        self.old = seen && !full ? OldWatch.clean(old) : ""
        undated = seen && !full && l.isEmpty && self.old.isEmpty
    }
    static func day(_ ms: Int64, _ c: Calendar) -> String {
        var g = Calendar(identifier: .gregorian); g.timeZone = c.timeZone
        let x = g.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(ms) / 1000))
        return String(format: "%04d-%02d-%02d", x.year ?? 0, x.month ?? 0, x.day ?? 0)
    }
    public var label: String {
        switch count {
        case 0: return old.isEmpty ? "ما شفته للحين" : OldWatch.label(old)
        case 1: return "شفته مرة"
        case 2: return "شفته مرتين"
        case 3...10: return "شفته \(count) مرات"
        default: return "شفته \(count) مرة"
        }
    }
}

/// كل المفاتيح اللي ممكن ينكتب بها عمل: مفتاحه، ومعرّفاته في المصدرين (المفتاح يتغيّر لو انربط بمصدر ثاني)، وشكلها كعنصر مشاهدة.
public func playKeys(_ g: WorkGroup) -> [String] {
    if let s = g.site { return s.pages.map(SiteWorks.key) }
    var ids = [g.key], seen: Set<String> = [g.key]
    for r in g.refs {
        guard let p = g.who.first(where: { $0.id == r.performerId }), let w = p.raw["works"]?.array, r.index < w.count, let o = w[r.index].object else { continue }
        for i in sceneIdsOf(o) where seen.insert(i).inserted { ids.append(i) }
    }
    return ids + ids.map { "w:" + $0 }
}

/// صف في «أكثر شي تعيده».
public struct Repeated: Identifiable, Sendable {
    public enum Kind: Sendable { case work(WorkGroup), other(key: String) }
    public let kind: Kind
    public let history: PlayHistory
    public var id: String { switch kind { case .work(let g): "w|" + g.key; case .other(let k): k } }
}

/// اللي شافه مرتين وأكثر، الأكثر أول. كل مفاتيح العمل الواحد صف واحد.
/// [linked]: صفحات مواقع هي أعمال في المكتبة (SiteWorkOutput.linked).
public func mostRepeated(_ works: [WorkGroup], _ plays: Plays, year: Int? = nil, min: Int = 2, linked: [String: [String]] = [:], calendar: Calendar = .current) -> [Repeated] {
    let prefix = year.map { "\($0)-" } ?? ""
    func inYear(_ h: PlayHistory) -> PlayHistory {
        guard year != nil else { return h }
        var x = h; x.times = h.times.filter { $0.day.hasPrefix(prefix) }; x.undated = false; return x
    }
    var used = Set<String>(), out: [Repeated] = []
    for g in works where !g.who.contains(where: \.isMinor) {
        // أغلب المكتبة ما لها أوقات: ما نفتح أعمالها إلا للي ممكن يكون له
        let keys = plays.times.isEmpty ? [] : (playKeys(g) + (linked[g.key] ?? []).map(SiteWorks.key)).filter { plays.times[$0] != nil }
        guard !keys.isEmpty else { continue }
        used.formUnion(keys)
        let h = inYear(PlayHistory(plays.of(keys), seen: g.seen, day: g.wd, old: g.wo, calendar: calendar))
        if h.count >= min { out.append(Repeated(kind: .work(g), history: h)) }
    }
    for (k, l) in plays.times where !used.contains(k) {
        let h = inYear(PlayHistory(l, seen: false, day: "", calendar: calendar))
        if h.count >= min { out.append(Repeated(kind: .other(key: k), history: h)) }
    }
    return out.sorted {
        if $0.history.count != $1.history.count { return $0.history.count > $1.history.count }
        let a = $0.history.times.first?.at ?? 0, b = $1.history.times.first?.at ?? 0
        return a != b ? a > b : $0.id < $1.id
    }
}
