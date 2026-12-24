import Foundation

// «لحظاتي»: ثواني حفظها من أي فيديو (إضافة أو موقع)، بوقت كل تعديل عشان تتزامن مع التلفزيون (`moments` في tv/SYNC.md).
// تنحفظ في نفس المخزن القديم `watch_moments`: القائمة `m` تبقى كما كانت (تقراها النسخ القديمة)، والأوقات والأسماء في `x` جنبها.

public struct Moments: Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        public var on: Bool
        /// ملي ثانية آخر تعديل. لحظة من قبل التوقيت = 1.
        public var ts: Int64
        public var label: String
        public init(on: Bool, ts: Int64, label: String = "") { self.on = on; self.ts = ts; self.label = label }
        /// الأحدث يفوز، والتعادل يبقى محفوظ.
        func beats(_ o: Mark) -> Bool { ts != o.ts ? ts > o.ts : on && !o.on }
        public init(json: JSONValue?) {
            self.init(on: json?["on"]?.bool ?? true, ts: max(0, json?["ts"]?.int64 ?? 0), label: String((json?["t"]?.string ?? "").prefix(80)))
        }
        public var json: JSONValue {
            var o: JSONObject = ["on": .bool(on), "ts": .int(ts)]
            if !label.isEmpty { o["t"] = .string(label) }
            return .object(o)
        }
    }
    public struct Entry: Equatable, Sendable {
        /// الفيديو نفسه (شكل WatchItem) عشان ينعرض وينشغل بعدين.
        public var item: JSONValue
        public var marks: [Int: Mark]
        /// المحفوظة الحين، بترتيب الوقت.
        public var seconds: [Int] { marks.filter(\.value.on).map(\.key).sorted() }
        public var last: Int64 { marks.values.map(\.ts).max() ?? 0 }
    }
    public static let maxItems = 400, maxEach = 60
    /// لحظتين أقرب من كذا = نفس اللحظة.
    static let near = 3

    public private(set) var entries: [String: Entry] = [:]
    public init() {}

    private static func second(_ s: String) -> Int? { Int(s).flatMap { (0...360_000).contains($0) ? $0 : nil } }
    private static func second(_ d: Double) -> Int? { d.isFinite && d >= 0 && d <= 360_000 ? Int(d.rounded()) : nil }

    /// المخزن على الجوال (القديم والجديد).
    public init(store: JSONValue?) {
        for (key, v) in store?.object ?? [:] {
            guard let item = v["i"], item.object != nil else { continue }
            var marks: [Int: Mark] = [:]
            for (s, m) in v["x"]?.object ?? [:] { if let s = Self.second(s) { marks[s] = Mark(json: m) } }
            for s in (v["m"]?.array ?? []).compactMap({ $0.number.flatMap(Self.second) }) where marks[s] == nil { marks[s] = Mark(on: true, ts: 1) }
            if !marks.isEmpty { entries[key] = Entry(item: item, marks: marks) }
        }
    }
    public var store: JSONValue {
        .object(entries.mapValues { e in
            ["i": e.item, "m": .array(e.seconds.map { .double(Double($0)) }), "x": .object(Dictionary(uniqueKeysWithValues: e.marks.map { (String($0.key), $0.value.json) }))]
        })
    }

    /// شكل المزامنة: `{"<مفتاح>": {"i": WatchItem, "m": {"<ثانية>": {"on","ts","t"}}}}`.
    public init(wire: JSONValue?) {
        for (key, v) in wire?.object ?? [:] where !key.isEmpty && key.count <= 900 {
            guard let item = v["i"], item.object != nil else { continue }
            var marks: [Int: Mark] = [:]
            for (s, m) in v["m"]?.object ?? [:] { if let s = Self.second(s) { marks[s] = Mark(json: m) } }
            if !marks.isEmpty { entries[key] = Entry(item: item, marks: marks) }
        }
        cap()
    }
    public var wire: JSONValue {
        .object(entries.mapValues { e in ["i": e.item, "m": .object(Dictionary(uniqueKeysWithValues: e.marks.map { (String($0.key), $0.value.json) }))] })
    }

    public func seconds(_ key: String) -> [Int] { entries[key]?.seconds ?? [] }
    public func label(_ key: String, _ s: Int) -> String { entries[key]?.marks[s]?.label ?? "" }
    public var count: Int { entries.values.reduce(0) { $0 + $1.seconds.count } }
    /// اللي فيها لحظات محفوظة، آخر إضافة أول.
    public var shown: [(key: String, entry: Entry)] {
        entries.filter { !$0.value.seconds.isEmpty }.map { (key: $0.key, entry: $0.value) }
            .sorted { $0.entry.last != $1.entry.last ? $0.entry.last > $1.entry.last : $0.key < $1.key }
    }

    /// false = فيه لحظة محفوظة جنبها.
    @discardableResult public mutating func add(_ key: String, item: JSONValue, at t: Double, label: String = "", now: Int64) -> Bool {
        guard !key.isEmpty, let s = Self.second(t) else { return false }
        var e = entries[key] ?? Entry(item: item, marks: [:])
        if e.marks.contains(where: { $0.value.on && abs($0.key - s) < Self.near }) { return false }
        e.marks[s] = Mark(on: true, ts: max(now, (e.marks[s]?.ts ?? 0) + 1), label: label)
        entries[key] = e
        cap()
        return true
    }
    @discardableResult public mutating func remove(_ key: String, at t: Double, now: Int64) -> Bool {
        guard var e = entries[key], let s = Self.second(t), let m = e.marks[s], m.on else { return false }
        e.marks[s] = Mark(on: false, ts: max(now, m.ts + 1), label: m.label)
        entries[key] = e
        return true
    }
    public mutating func rename(_ key: String, at s: Int, _ label: String, now: Int64) {
        guard var m = entries[key]?.marks[s] else { return }
        m.label = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)); m.ts = max(now, m.ts + 1)
        entries[key]?.marks[s] = m
    }

    /// لكل ثانية: الأحدث يفوز. true = تغيّر شي عندنا.
    @discardableResult public mutating func merge(_ o: Moments) -> Bool {
        let before = self
        for (key, theirs) in o.entries {
            guard var mine = entries[key] else { entries[key] = theirs; continue }
            for (s, m) in theirs.marks where mine.marks[s].map({ m.beats($0) }) ?? true { mine.marks[s] = m }
            entries[key] = mine
        }
        cap()
        return self != before
    }

    private mutating func cap() {
        for (k, e) in entries where e.marks.count > Self.maxEach {
            let keep = e.marks.sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.prefix(Self.maxEach)
            entries[k]?.marks = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        if entries.count > Self.maxItems {
            let keep = entries.sorted { $0.value.last != $1.value.last ? $0.value.last > $1.value.last : $0.key < $1.key }.prefix(Self.maxItems)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
    }
}
