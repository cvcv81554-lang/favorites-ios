import Foundation

// «التالي»: قائمة تشغيل وحدة يرتبها هو، مشتركة مع التلفزيون (`playQueue` في tv/SYNC.md)، ونفس الشكل لـ«موعد الليلة» (`tonight`).
// كل عنصر له وقت آخر تعديل لحاله: الجوال والتلفزيون يعدلون مع بعض وما يضيع شي. نفس tv/.../data/PlayLine.kt ونفس الاختبارات.

public struct PlayLine: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var on: Bool
        public var ts: Int64
        /// مكانه: الأصغر أول.
        public var pos: Double
        /// شكل WatchItem؛ فاضي للي انشال.
        public var item: JSONValue?
        /// اسم الجلسة اللي جابته («على قد وقتك»)، فاضي = أضافه بيده.
        public var from: String
        public init(on: Bool, ts: Int64, pos: Double, item: JSONValue?, from: String = "") { self.on = on; self.ts = ts; self.pos = pos; self.item = item; self.from = from }
        /// الأحدث يفوز، والتعادل يبقى الموجود، ثم الأقرب.
        func beats(_ o: Entry) -> Bool { ts != o.ts ? ts > o.ts : on != o.on ? on : on && pos < o.pos }
        var work: String { item?["workKey"]?.string ?? "" }
    }
    public struct Row: Equatable, Sendable {
        public let key: String, item: JSONValue, from: String, ts: Int64
        public init(key: String, item: JSONValue, from: String = "", ts: Int64 = 0) { self.key = key; self.item = item; self.from = from; self.ts = ts }
    }
    public static let maxOn = 100, maxOff = 200
    /// «موعد الليلة» يروح بعد كذا.
    public static let tonightMs: Int64 = 12 * 3_600_000

    public private(set) var entries: [String: Entry] = [:]
    public init() {}

    /// [since]: بس اللي تعدّل بعده.
    public func rows(since: Int64 = 0) -> [Row] {
        entries.filter { $0.value.on && $0.value.item != nil && $0.value.ts >= since }
            .sorted { $0.value.pos != $1.value.pos ? $0.value.pos < $1.value.pos : $0.key < $1.key }
            .map { Row(key: $0.key, item: $0.value.item!, from: $0.value.from, ts: $0.value.ts) }
    }
    public func contains(_ key: String) -> Bool { entries[key]?.on == true }
    /// أول واحد غير اللي يشتغل الحين ومسموح.
    public func next(after key: String, _ ok: (Row) -> Bool = { _ in true }) -> Row? {
        let w = entries[key]?.work ?? ""
        return rows().first { $0.key != key && (w.isEmpty || $0.item["workKey"]?.string != w) && ok($0) }
    }

    // MARK: التعديل

    private mutating func set(_ key: String, _ now: Int64, on: Bool, pos: Double? = nil, item: JSONValue? = nil, from: String = "") {
        let old = entries[key]
        entries[key] = Entry(on: on, ts: max(now, (old?.ts ?? 0) + 1), pos: pos ?? old?.pos ?? 0, item: on ? item ?? old?.item : nil, from: on ? from : "")
    }
    /// نفس العمل من مكان ثاني (إضافة ومكتبة): واحد بس.
    private mutating func dropTwins(_ key: String, _ item: JSONValue, _ now: Int64) {
        guard let w = item["workKey"]?.string, !w.isEmpty else { return }
        for (k, e) in entries where k != key && e.on && e.work == w { set(k, now, on: false) }
    }
    private mutating func put(_ key: String, _ item: JSONValue, first: Bool, _ now: Int64) -> Bool {
        guard !key.isEmpty, item.object != nil else { return false }
        dropTwins(key, item, now)
        let others = entries.filter { $0.value.on && $0.key != key }.map(\.value.pos)
        guard others.count < Self.maxOn else { return false }
        set(key, now, on: true, pos: first ? (others.min() ?? 1) - 1 : (others.max() ?? 0) + 1, item: item)
        cap()
        return true
    }
    /// آخر القائمة. false = مليانة.
    @discardableResult public mutating func add(_ key: String, _ item: JSONValue, now: Int64) -> Bool { put(key, item, first: false, now) }
    /// أول القائمة: «شغّله بعده».
    @discardableResult public mutating func addNext(_ key: String, _ item: JSONValue, now: Int64) -> Bool { put(key, item, first: true, now) }
    public mutating func remove(_ key: String, now: Int64) {
        guard entries[key]?.on == true else { return }
        set(key, now, on: false); cap()
    }
    /// [index]: مكانه الجديد بين الباقي.
    public mutating func move(_ key: String, to index: Int, now: Int64) {
        guard let e = entries[key], e.on else { return }
        let rest = rows().filter { $0.key != key }, i = max(0, min(index, rest.count))
        let before = i > 0 ? entries[rest[i - 1].key]?.pos : nil, after = i < rest.count ? entries[rest[i].key]?.pos : nil
        let pos: Double
        switch (before, after) {
        case let (b?, a?):
            if a - b < 1e-6 {   // ضاق المكان بين اثنين: ترقيم جديد للكل
                var l = rest.map(\.key); l.insert(key, at: i)
                for (n, k) in l.enumerated() { set(k, now, on: true, pos: Double(n), from: entries[k]?.from ?? "") }
                return
            }
            pos = (a + b) / 2
        case let (b?, nil): pos = b + 1
        case let (nil, a?): pos = a - 1
        default: return
        }
        set(key, now, on: true, pos: pos, from: e.from)
    }
    /// جلسة جديدة تبدأ الحين: قبل اللي أضافه بيده، وبدل الجلسة اللي قبلها.
    public mutating func fill(_ items: [(key: String, item: JSONValue)], title: String, now: Int64) {
        var seen = Set<String>()
        let l = items.filter { !$0.key.isEmpty && $0.item.object != nil && seen.insert($0.key).inserted }
        for (k, e) in entries where e.on && !e.from.isEmpty && !seen.contains(k) { set(k, now, on: false) }
        let mine = entries.filter { $0.value.on && !seen.contains($0.key) }
        let take = Array(l.prefix(max(0, Self.maxOn - mine.count)))
        let first = (mine.values.map(\.pos).min() ?? 0) - Double(take.count)
        for (n, x) in take.enumerated() {
            dropTwins(x.key, x.item, now)
            set(x.key, now, on: true, pos: first + Double(n), item: x.item, from: title)
        }
        for x in l.dropFirst(take.count) where contains(x.key) { set(x.key, now, on: false) }
        cap()
    }
    public mutating func clear(now: Int64) { for (k, e) in entries where e.on { set(k, now, on: false) }; cap() }

    // MARK: المزامنة

    /// `{"<مفتاح>": {"on","ts","pos","i","from"}}`، واللي انشال بلا `i`.
    public init(wire: JSONValue?) {
        for (key, v) in wire?.object ?? [:] where !key.isEmpty && key.count <= 900 {
            let item = v["i"].flatMap { $0.object == nil ? nil : $0 }, p = v["pos"]?.number ?? 0
            let on = v["on"]?.bool ?? true
            guard !on || item != nil else { continue }
            entries[key] = Entry(on: on, ts: max(0, v["ts"]?.int64 ?? 0), pos: p.isFinite ? p : 0, item: on ? item : nil, from: on ? String((v["from"]?.string ?? "").prefix(60)) : "")
        }
        cap()
    }
    public var wire: JSONValue {
        .object(entries.mapValues { e in
            var o: JSONObject = ["on": .bool(e.on), "ts": .int(e.ts), "pos": .double(e.pos)]
            if let i = e.item { o["i"] = i }
            if !e.from.isEmpty { o["from"] = .string(e.from) }
            return .object(o)
        })
    }
    /// true = تغيّر شي عندنا.
    @discardableResult public mutating func merge(_ o: PlayLine) -> Bool {
        let was = self
        for (k, e) in o.entries where entries[k].map({ e.beats($0) }) ?? true { entries[k] = e }
        cap()
        return self != was
    }
    private mutating func cap() {
        let on = entries.filter(\.value.on), off = entries.filter { !$0.value.on }
        func newest(_ m: [String: Entry], _ n: Int) -> [String: Entry] {
            m.count <= n ? m : Dictionary(uniqueKeysWithValues: m.sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.prefix(n).map { ($0.key, $0.value) })
        }
        guard on.count > Self.maxOn || off.count > Self.maxOff else { return }
        entries = newest(on, Self.maxOn).merging(newest(off, Self.maxOff)) { a, _ in a }
    }
}
