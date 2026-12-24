import Foundation

// «ذكّرني»: عمل أو فيديو موقع أو ممثلة، بموعد. الإرسال في App/Reminders.swift.

public enum ReminderPreset: String, CaseIterable, Sendable {
    case tonight, tomorrow, weekend
    public var title: String {
        switch self {
        case .tonight: "الليلة"
        case .tomorrow: "بكرة"
        case .weekend: "نهاية الأسبوع"
        }
    }
    /// الليلة 9، بكرة 8 المسا، ونهاية الأسبوع الجمعة 8 المسا (أو السبت لو الجمعة راحت). الموعد دايم قدّام.
    public func date(now: Date = Date(), calendar: Calendar = .current) -> Date {
        func at(_ hour: Int, days: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        let soon: TimeInterval = 20 * 60
        switch self {
        case .tonight:
            let t = at(21, days: 0)
            return t.timeIntervalSince(now) >= soon ? t : now.addingTimeInterval(3600)
        case .tomorrow: return at(20, days: 1)
        case .weekend:
            // 1 = الأحد … 6 = الجمعة، 7 = السبت
            let w = calendar.component(.weekday, from: now)
            for d in [(6 - w + 7) % 7, (7 - w + 7) % 7].sorted() {
                let t = at(20, days: d)
                if t.timeIntervalSince(now) >= soon { return t }
            }
            return at(20, days: 7)
        }
    }
}

public struct Reminder: Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    /// نفس وجهات التنبيهات: `w:` عمل، `p:` ممثلة، `site:` صفحة فيديو.
    public var target: String
    public var title: String
    public var thumb: String
    /// ملي ثانية.
    public var at: Int64
    /// اختار الساعة بنفسه: وقت الهدوء ما يأجّلها.
    public var exact: Bool
    public init(id: String = UUID().uuidString, target: String, title: String, thumb: String = "", at: Int64, exact: Bool) {
        self.id = id; self.target = target; self.title = String(title.prefix(200)); self.thumb = thumb; self.at = at; self.exact = exact
    }
    public init?(id: String, json: JSONValue) {
        guard let to = json["to"]?.string, ["w:", "p:", "site:"].contains(where: to.hasPrefix), let at = json["at"]?.int64, at > 0 else { return nil }
        self.init(id: id, target: to, title: json["t"]?.string ?? "", thumb: json["p"]?.string ?? "", at: at, exact: json["x"]?.bool ?? true)
    }
    public var json: JSONValue { ["to": .string(target), "t": .string(title), "p": .string(thumb), "at": .int(at), "x": .bool(exact)] }
    public var date: Date { Date(timeIntervalSince1970: Double(at) / 1000) }
    /// متى يطلع فعلًا.
    public func fires(_ cfg: AlertSettings, calendar: Calendar = .current) -> Date { exact ? date : cfg.quietEnd(date, calendar: calendar) ?? date }
}

/// kv `reminders`: `{"<معرّف>": {…}}` (الدمج في النسخ الاحتياطية بالمعرّف).
public struct Reminders: Equatable, Sendable {
    public static let max = 100
    /// اللي نحجزه عند iOS من 64 موعد للتطبيق كله. الباقي ينحجز مع فتح التطبيق بعدها.
    public static let scheduled = 30
    static let keepPast: Int64 = 7 * 86_400_000
    public private(set) var all: [Reminder] = []
    public init(json: JSONValue?) { all = (json?.object ?? [:]).compactMap { Reminder(id: $0.key, json: $0.value) }.sorted(by: Self.order) }
    public var json: JSONValue { .object(Dictionary(all.map { ($0.id, $0.json) }, uniquingKeysWith: { a, _ in a })) }
    private static func order(_ a: Reminder, _ b: Reminder) -> Bool { a.at != b.at ? a.at < b.at : a.id < b.id }

    /// نفس الشي بنفس الدقيقة ما يتكرر. false = القائمة مليانة.
    @discardableResult public mutating func add(_ r: Reminder) -> Bool {
        all.removeAll { $0.target == r.target && abs($0.at - r.at) < 60_000 }
        guard all.count < Self.max else { return false }
        all.append(r); all.sort(by: Self.order)
        return true
    }
    public mutating func remove(_ id: String) { all.removeAll { $0.id == id } }
    /// اللي راحت من أسبوع تنمسح.
    public mutating func purge(now: Int64) { all.removeAll { now - $0.at > Self.keepPast } }
    public func coming(now: Int64) -> [Reminder] { all.filter { $0.at > now } }
    public func past(now: Int64) -> [Reminder] { all.filter { $0.at <= now }.reversed() }
    public func of(_ target: String, now: Int64) -> [Reminder] { coming(now: now).filter { $0.target == target } }
}
