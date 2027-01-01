import Foundation

// التنبيهات: من وين تجي، وكيف تنجمع، ومتى تطلع. بلا شبكة وبلا واجهة (الإرسال في App/Alerts.swift).
// القواعد: تنبيه واحد لكل نوع بدل سيل، الشي ما يتكرر أبدًا، النوع المطفي ينحسب «وصل» فما ينهمر لو شغّلته،
// وقت الهدوء يأجّل لآخره، والنص عام افتراضيًا. أي شي عن ممثلة ما تعدّي بوابة +18 ما يدخل أصلًا.

public enum AlertKind: String, CaseIterable, Sendable {
    case work, site, found, watch, back, birthday, app, tv
    public var title: String {
        switch self {
        case .work: "عمل جديد لمن تتابعهم"
        case .site: "عمل جديد نزل في المواقع"
        case .found: "التلفزيون لقى عمل من مكتبتك"
        case .watch: "عمل صار متاح للمشاهدة"
        case .back: "رجعت بعد غياب"
        case .birthday: "أعياد الميلاد"
        case .app: "نسخة جديدة من تطبيق الجوال"
        case .tv: "نسخة جديدة من تطبيق التلفزيون"
        }
    }
    /// نصها ما يكشف شي عن المكتبة.
    public var neutral: Bool { self == .app || self == .tv }
    /// «3 أعمال جديدة».
    func counted(_ n: Int) -> String {
        func p(_ one: String, _ two: String, _ few: String, _ many: String) -> String { n == 1 ? one : n == 2 ? two : n <= 10 ? "\(n) \(few)" : "\(n) \(many)" }
        switch self {
        case .work: return p("عمل جديد", "عملين جديدين", "أعمال جديدة", "عمل جديد")
        case .site: return p("عمل جديد نزل في المواقع", "عملين جديدين نزلوا في المواقع", "أعمال جديدة نزلت في المواقع", "عمل جديد نزل في المواقع")
        case .found: return p("لقينا لك عمل على التلفزيون", "لقينا لك عملين على التلفزيون", "أعمال لقيناها لك على التلفزيون", "عمل لقيناها لك على التلفزيون")
        case .watch: return p("عمل صار متاح", "عملين صاروا متاحين", "أعمال صارت متاحة", "عمل صار متاح")
        case .back: return p("رجعت بعد غياب", "ثنتين رجعوا بعد غياب", "رجعوا بعد غياب", "رجعوا بعد غياب")
        case .birthday: return p("عيد ميلاد اليوم", "عيدين ميلاد اليوم", "أعياد ميلاد اليوم", "عيد ميلاد اليوم")
        case .app: return "نزلت نسخة جديدة من «المفضلة»"
        case .tv: return "نزلت نسخة جديدة من «المفضلة TV»"
        }
    }
}

/// وين يفتح التنبيه: «p:<معرّف>» ممثلة، «w:<مفتاح>» عمل، «st:<اسم>» استوديو، «site:<رابط>» فيديو موقع، «sec:<قسم>» قسم.
public struct AlertItem: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: AlertKind
    /// السطر الأول والثاني في وضع التفاصيل (اسمها، عنوان العمل).
    public var who: String
    public var text: String
    public var target: String
    /// ملي ثانية.
    public var at: Int64
    public init(id: String, kind: AlertKind, who: String = "", text: String = "", target: String, at: Int64) {
        self.id = id; self.kind = kind; self.who = who; self.text = text; self.target = target; self.at = at
    }
    init?(json: JSONValue) {
        guard let i = json["id"]?.string, let k = AlertKind(rawValue: json["k"]?.string ?? ""), let t = json["to"]?.string else { return nil }
        self.init(id: i, kind: k, who: json["w"]?.string ?? "", text: json["t"]?.string ?? "", target: t, at: json["at"]?.int64 ?? 0)
    }
    var json: JSONValue { ["id": .string(id), "k": .string(kind.rawValue), "w": .string(who), "t": .string(text), "to": .string(target), "at": .int(at)] }
}

public struct AlertSettings: Equatable, Sendable {
    public var on = true
    public var off: Set<AlertKind> = []
    /// الأسماء والعناوين في التنبيه (مطفي = «عندك جديد في التطبيق»).
    public var details = false
    public var quiet = true
    /// ساعات محلية: من [quietFrom] إلى [quietTo].
    public var quietFrom = 0, quietTo = 9
    public init() {}
    public init(json: JSONValue?) {
        guard let o = json?.object else { return }
        on = o["on"]?.bool ?? true
        off = Set((o["off"]?.array ?? []).compactMap { AlertKind(rawValue: $0.string ?? "") })
        details = o["det"]?.bool ?? false; quiet = o["q"]?.bool ?? true
        quietFrom = min(23, max(0, o["qf"]?.int ?? 0)); quietTo = min(23, max(0, o["qt"]?.int ?? 9))
    }
    public var json: JSONValue {
        ["on": .bool(on), "off": .array(off.map(\.rawValue).sorted().map { .string($0) }), "det": .bool(details), "q": .bool(quiet), "qf": .int(Int64(quietFrom)), "qt": .int(Int64(quietTo))]
    }
    public func wants(_ k: AlertKind) -> Bool { on && !off.contains(k) }

    /// نهاية الهدوء إذا [d] داخله، وإلا nil (= الآن).
    public func quietEnd(_ d: Date, calendar: Calendar = .current) -> Date? {
        guard quiet, quietFrom != quietTo else { return nil }
        let h = calendar.component(.hour, from: d)
        let inside = quietFrom < quietTo ? (quietFrom..<quietTo).contains(h) : (h >= quietFrom || h < quietTo)
        guard inside else { return nil }
        return calendar.nextDate(after: d, matching: DateComponents(hour: quietTo, minute: 0), matchingPolicy: .nextTime)
    }
}

/// اللي وصل قبل + آخر التنبيهات (للشاشة). محلي على الجهاز.
public struct AlertState: Equatable, Sendable {
    static let maxHandled = 6000, maxLog = 80
    /// الأقدم أول.
    public private(set) var handled: [String] = []
    private var set: Set<String> = []
    /// أنواع مرّت عليها أول مرة (أول مرة = تُحفظ بصمت، بلا تنبيه عن القديم).
    public private(set) var based: Set<AlertKind> = []
    /// الأحدث أول.
    public private(set) var log: [AlertItem] = []
    public init() {}
    public init(json: JSONValue?) {
        handled = (json?["h"]?.array ?? []).compactMap(\.string); set = Set(handled)
        based = Set((json?["b"]?.array ?? []).compactMap { AlertKind(rawValue: $0.string ?? "") })
        log = (json?["log"]?.array ?? []).compactMap(AlertItem.init(json:))
    }
    public var json: JSONValue {
        ["h": .array(handled.map { .string($0) }), "b": .array(based.map(\.rawValue).sorted().map { .string($0) }), "log": .array(log.map(\.json))]
    }
    public func knows(_ id: String) -> Bool { set.contains(id) }
    mutating func handle(_ ids: [String]) {
        for i in ids where set.insert(i).inserted { handled.append(i) }
        if handled.count > Self.maxHandled { let drop = handled.prefix(handled.count - Self.maxHandled); set.subtract(drop); handled.removeFirst(drop.count) }
    }
    mutating func base(_ k: AlertKind) { based.insert(k) }
    mutating func note(_ items: [AlertItem]) { log = Array((items.sorted { $0.at > $1.at } + log).prefix(Self.maxLog)) }
    public mutating func clearLog() { log = [] }
}

/// تنبيه واحد جاهز للإرسال.
public struct AlertDigest: Equatable, Sendable {
    public let id: String
    public let title: String
    public let body: String
    public let target: String
    /// nil = الآن.
    public let deliverAt: Date?
    public let count: Int
    public init(id: String, title: String, body: String, target: String, deliverAt: Date?, count: Int) {
        self.id = id; self.title = title; self.body = body; self.target = target; self.deliverAt = deliverAt; self.count = count
    }
}

/// أنواع الموجود منها أول مرة قديم، مو خبر.
private let baselineKinds: Set<AlertKind> = [.work, .back]
/// خبر من التلفزيون أقدم من كذا ما ينبّه (ينحسب وصل).
private let staleMs: Int64 = 7 * 86_400_000

/// الجديد من [found] ⇒ تنبيهات + الحالة بعدها. [scanned]: الأنواع اللي انفحصت هالمرة (حتى لو ما لقينا شي، عشان الأساس).
public func planAlerts(_ found: [AlertItem], scanned: Set<AlertKind>, state old: AlertState, cfg: AlertSettings, now: Date = Date(), calendar: Calendar = .current) -> (digests: [AlertDigest], state: AlertState) {
    var state = old
    let nowMs = Int64(now.timeIntervalSince1970 * 1000)
    var fresh: [AlertItem] = [], seen = Set<String>()
    for i in found where !state.knows(i.id) && seen.insert(i.id).inserted {
        let first = baselineKinds.contains(i.kind) && !state.based.contains(i.kind)
        if first || !cfg.wants(i.kind) || nowMs - i.at > staleMs * (baselineKinds.contains(i.kind) ? 5 : 1) { continue }
        fresh.append(i)
    }
    state.handle(found.map(\.id))
    for k in scanned { state.base(k) }
    guard !fresh.isEmpty else { return ([], state) }
    state.note(fresh)
    let at = cfg.quietEnd(now, calendar: calendar)
    var out: [AlertDigest] = []
    func digest(_ kind: String, _ items: [AlertItem], _ title: String, _ body: String) {
        let one = items.count == 1 ? items[0].target : "sec:notify"
        out.append(AlertDigest(id: "alert.\(kind).\(nowMs)", title: title, body: body, target: one, deliverAt: at, count: items.count))
    }
    if cfg.details {
        for k in AlertKind.allCases where !k.neutral {
            let l = fresh.filter { $0.kind == k }
            guard let f = l.first else { continue }
            if l.count == 1 { digest(k.rawValue, l, f.who.isEmpty ? k.counted(1) : "\(k.counted(1)): \(f.who)", f.text) }
            else { digest(k.rawValue, l, k.counted(l.count), namesLine(l)) }
        }
    } else {
        let l = fresh.filter { !$0.kind.neutral }
        if !l.isEmpty { digest("new", l, "المفضلة", "عندك جديد في التطبيق") }
    }
    for k in AlertKind.allCases where k.neutral {
        let l = fresh.filter { $0.kind == k }
        if let f = l.max(by: { $0.at < $1.at }) { digest(k.rawValue, [f], k.counted(1), f.text) }
    }
    return (out, state)
}

func namesLine(_ l: [AlertItem]) -> String {
    var seen = Set<String>()
    let names = l.map { $0.who.isEmpty ? $0.text : $0.who }.filter { !$0.isEmpty && seen.insert($0).inserted }
    let rest = names.count - 3
    return names.prefix(3).joined(separator: "، ") + (rest > 0 ? " و\(rest) غيرهم" : "")
}

// MARK: من المكتبة

/// ممثلة يتابعها: مفضلة أو تقييمها 3.5 وفوق، وبالغة.
public func isFollowed(_ p: Performer) -> Bool { !p.isMinor && (p.fav || p.rating >= 3.5) }

/// معرّف العمل للتنبيه: ثابت لو تغيّر مفتاحه بين المصدرين أو فرق تاريخه يوم.
public func alertWorkId(title: String, date: String, key: String) -> String {
    let t = normTitle(title)
    return "w|" + (t.isEmpty ? key : t + "|" + String(date.prefix(4)))
}

/// أعمال صدرت آخر [days] يوم لممثلة أو استوديو يتابعه. عمل فيه قاصر أو بلا ممثلة ما يدخل، ولا المخفي ولا اللي شافه.
public func workAlerts(_ works: [WorkGroup], studios: Set<String>, ignored: Ignored = Ignored(), days: Int = 21, now: Date = Date()) -> [AlertItem] {
    works.compactMap { g in
        guard !g.seen, !g.who.isEmpty, !g.who.contains(where: \.isMinor), let ago = daysUntilDate(g.d, now: now).map({ -$0 }), ago >= 0, ago <= days, !ignored.hides(g) else { return nil }
        let her = g.who.filter { isFollowed($0) && !ignored.hides($0) }.max { ($0.fav ? 10 : 0) + $0.rating < ($1.fav ? 10 : 0) + $1.rating }
        guard her != nil || (!g.s.isEmpty && studios.contains(norm(g.s))) else { return nil }
        return AlertItem(id: alertWorkId(title: g.t, date: g.d, key: g.key), kind: .work, who: her?.name ?? g.s, text: g.t, target: "w:" + g.key, at: dayMs(g.d))
    }
}

/// أحدث أعمال استوديو يتابعه من المصدر (المصدر نفسه استبعد أي عمل ممثلاته مو مؤكد إنهن بالغات).
public func studioAlerts(_ feed: [String: [JSONObject]], studios: Set<String>, days: Int = 21, now: Date = Date()) -> [AlertItem] {
    feed.flatMap { name, works -> [AlertItem] in
        guard studios.contains(norm(name)) else { return [] }
        return works.compactMap { w in
            let d = w["d"]?.text ?? "", t = w["t"]?.text ?? ""
            guard !t.isEmpty, !(w["who"]?.array ?? []).isEmpty, let ago = daysUntilDate(d, now: now).map({ -$0 }), ago >= 0, ago <= days else { return nil }
            return AlertItem(id: alertWorkId(title: t, date: d, key: w["is"]?.text ?? t), kind: .work, who: name, text: t, target: "st:" + name, at: dayMs(d))
        }
    }
}

/// رجعت تشتغل بعد غياب (آخر 30 يوم).
public func returnAlerts(_ lib: [Performer], now: Date = Date()) -> [AlertItem] {
    let today = Int(now.timeIntervalSince1970 / 86400)
    return lib.filter(isFollowed).compactMap { p in
        guard case .returned(_, let back) = careerStatus(p, now: now), today - back >= 0, today - back <= 30 else { return nil }
        return AlertItem(id: "back|\(p.id)|\(dayString(back).prefix(7))", kind: .back, who: p.name, text: "نزل لها عمل جديد بعد انقطاع", target: "p:" + p.id, at: Int64(back) * 86_400_000)
    }
}

/// من التلفزيون: لازم ممثلة في المكتبة وبالغة، أو عمل كل ممثلاته بالغات.
public func tvAlertItems(_ alerts: [TVAlert], performer: (String) -> Performer?, work: (String) -> WorkGroup?, ignored: Ignored = Ignored()) -> [AlertItem] {
    alerts.compactMap { a in
        let g = a.workKey.isEmpty ? nil : work(a.workKey)
        if let g, g.who.contains(where: \.isMinor) || ignored.hides(g) { return nil }
        let p = a.pid.isEmpty ? nil : performer(a.pid)
        if !a.pid.isEmpty { guard let p, !p.isMinor, !ignored.hides(p) else { return nil } }
        // قناة يتابعها وفيديوها ما يسمي أحد من المكتبة: اللي أرسلها فحصها بقاعدة العمر، وهنا مرة ثانية من عنوانها
        let channel = a.kind == "siteNew" && a.pid.isEmpty && a.page.hasPrefix("https://") && !SiteStranger.young(a.title)
        guard p != nil || !(g?.who.isEmpty ?? true) || channel else { return nil }
        let target = a.kind == "found" && g != nil ? "w:" + a.workKey : a.page.hasPrefix("https://") ? "site:" + a.page : g != nil ? "w:" + a.workKey : "p:" + a.pid
        return AlertItem(id: "tv|" + a.id, kind: a.kind == "found" ? .found : .site, who: p?.name ?? g?.who.first?.name ?? "", text: a.title.isEmpty ? (g?.t ?? "") : a.title, target: target, at: a.at)
    }
}

func dayMs(_ d: String) -> Int64 { Int64(dayNumber(d) ?? 0) * 86_400_000 }

// MARK: النسخ

/// رقم البناء من اسم الإصدار في GitHub («Favorites native · 3.0.256» ⇒ 3.0.256 و256).
public func releaseVersion(_ json: JSONValue) -> (version: String, build: Int)? {
    for s in [json["name"]?.string, json["body"]?.string] {
        guard let s, let r = s.range(of: #"\d+\.\d+\.\d+"#, options: .regularExpression) else { continue }
        let v = String(s[r])
        if let b = Int(v.split(separator: ".").last ?? "") { return (v, b) }
    }
    return nil
}

/// الإصدار أحدث من [current] (نفس الشكل x.y.n)؟ بلا نسخة حالية معروفة = لا.
public func isNewer(_ v: String, than current: String) -> Bool {
    func n(_ s: String) -> [Int]? { let p = s.split(separator: ".").map { Int($0) }; return p.count == 3 && !p.contains(where: { $0 == nil }) ? p.compactMap { $0 } : nil }
    guard let a = n(v), let b = n(current) else { return false }
    return b.lexicographicallyPrecedes(a)
}
