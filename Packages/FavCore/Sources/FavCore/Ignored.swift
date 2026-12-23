import Foundation

/// «لا تقترح لي هذا»: ما يطلع في الاقتراحات ولا «لك» ولا الأخبار، ويبقى في المكتبة والبحث.
/// نفس شكل `siteData.ignored` في docs/PLAN-NEXT.md: {"w:<workKey>"|"p:<performerId>"|"s:<suggestionId>": {"on", "ts"}}.
/// الاسم (`title`) زيادة محلية لقائمة التراجع. الأحدث يغلب، ولا شي ينمسح: التراجع = `on: false` بوقت أحدث.
public struct Ignored: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var on: Bool
        /// ملي ثانية.
        public var ts: Int64
        public var title: String
        public init(on: Bool, ts: Int64, title: String = "") { self.on = on; self.ts = ts; self.title = title }
    }
    public static let cap = 2000
    public private(set) var entries: [String: Entry] = [:]

    public init() {}
    public init(json: JSONValue?) {
        for (k, v) in json?.object ?? [:] where Self.valid(k) {
            guard let ts = v["ts"]?.int64, ts >= 0 else { continue }
            entries[k] = Entry(on: v["on"]?.bool ?? true, ts: ts, title: v["title"]?.string ?? "")
        }
        trim()
    }
    /// من بيانات المواقع المشتركة مع التلفزيون.
    public init(marks: [String: SiteData.Mark]) {
        for (k, m) in marks where Self.valid(k) && m.ts >= 0 { entries[k] = Entry(on: m.on, ts: m.ts, title: String((m.title ?? "").prefix(200))) }
        trim()
    }
    public var json: JSONValue {
        .object(entries.mapValues { e in
            var o: JSONObject = ["on": .bool(e.on), "ts": .int(e.ts)]
            if !e.title.isEmpty { o["title"] = .string(e.title) }
            return .object(o)
        })
    }

    public static func work(_ key: String) -> String { "w:" + key }
    public static func performer(_ id: String) -> String { "p:" + id }
    public static func suggestion(_ id: String) -> String { "s:" + id }
    /// مفتاح ما نعرفه (`w:site:<page>` أو نوع جديد من التلفزيون) يبقى كما هو.
    static func valid(_ k: String) -> Bool { k.count > 2 && k.contains(":") && k.utf8.count <= 4000 }

    public func has(_ key: String) -> Bool { entries[key]?.on == true }
    public mutating func set(_ key: String, on: Bool, title: String = "", now: Int64 = nowMs()) {
        guard Self.valid(key) else { return }
        let old = entries[key]
        entries[key] = Entry(on: on, ts: max(now, (old?.ts ?? 0) + 1), title: title.isEmpty ? (old?.title ?? "") : String(title.prefix(200)))
        trim()
    }
    /// الأحدث لكل مفتاح؛ التعادل للمخفي (`on`)، والاسم المعروف يبقى.
    public func merged(_ o: Ignored) -> Ignored {
        var out = self
        out.entries.merge(o.entries) { a, b in
            var n = b.ts > a.ts || (b.ts == a.ts && b.on) ? b : a
            if n.title.isEmpty { n.title = a.title.isEmpty ? b.title : a.title }
            return n
        }
        out.trim()
        return out
    }
    private mutating func trim() {
        guard entries.count > Self.cap else { return }
        let keep = entries.sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.prefix(Self.cap)
        entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
    }

    /// المخفي الحين، الأحدث أول.
    public var active: [(key: String, entry: Entry)] {
        entries.filter(\.value.on).sorted { $0.value.ts != $1.value.ts ? $0.value.ts > $1.value.ts : $0.key < $1.key }.map { ($0.key, $0.value) }
    }
    public var suggestionIds: Set<String> { Set(entries.compactMap { $0.value.on && $0.key.hasPrefix("s:") ? String($0.key.dropFirst(2)) : nil }) }

    public func hides(_ p: Performer) -> Bool { has(Self.performer(p.id)) }
    /// كرت في المشاهدة: عمله أو عنصره أو صفحته مخفية، أو كل ممثلاته مخفيات. نفس قاعدة التلفزيون (Ignored.entry).
    public func hides(_ e: BrowseEntry) -> Bool {
        if entries.isEmpty { return false }
        return Self.keys(e).contains(where: has) || (!e.performerIds.isEmpty && e.performerIds.allSatisfy { has(Self.performer($0)) })
    }
    static func keys(_ e: BrowseEntry) -> [String] { [e.workKey, e.link, e.itemKey, e.id].compactMap { $0 }.map(Self.work) }
    /// اللي ينحفظ لو قال «لا تقترح لي هذا» على كرت.
    public static func card(_ e: BrowseEntry) -> String { work(e.workKey ?? e.link ?? e.itemKey ?? e.id) }
    /// العمل نفسه مخفي، أو كل ممثلاته مخفيات.
    public func hides(_ g: WorkGroup) -> Bool {
        if entries.isEmpty { return false }
        return has(Self.work(g.key)) || (!g.who.isEmpty && g.who.allSatisfy { hides($0) })
    }
}
