import Foundation

// «يبدأ من مكانك المعتاد»: وين يوصل لمن يقدّم أول الفيديو، لكل موقع ولكل استديو. نفس tv/.../player/UsualStart.kt ونفس الاختبارات.

/// الأماكن اللي بدا منها فعلًا في كل موقع واستديو. 0 = تفرج من أول الفيديو.
public struct UsualStart: Equatable, Sendable {
    public static let keep = 8, need = 4, near = 12
    /// ما نبدأ من النص في فيديو أقصر من كذا.
    public static let minLength = 600.0
    public private(set) var seen: [String: [Int]] = [:]
    public init() {}
    public init(json: JSONValue?) {
        for (k, v) in json?.object ?? [:] {
            let l = (v.array ?? []).compactMap(\.int).filter { (0...600).contains($0) }
            if !k.isEmpty, !l.isEmpty { seen[k] = Array(l.suffix(Self.keep)) }
        }
    }
    public var json: JSONValue { .object(seen.mapValues { .array($0.map { .int(Int64($0)) }) }) }

    public static func site(_ id: String) -> String? { id.isEmpty ? nil : "s:" + id }
    public static func studio(_ name: String) -> String? { let n = norm(name); return n.isEmpty ? nil : "t:" + n }

    public mutating func note(_ keys: [String], _ sec: Int) {
        for k in keys { seen[k] = Array(((seen[k] ?? []) + [max(0, min(600, sec))]).suffix(Self.keep)) }
        if seen.count > 300, let k = seen.keys.sorted().first(where: { !keys.contains($0) }) { seen[k] = nil }
    }
    /// أربع مرات على الأقل من آخر ست في مكان متقارب.
    public static func place(_ l: [Int]) -> Int? {
        let last = l.suffix(6), hit = last.filter { $0 > 0 }.sorted()
        guard hit.count >= need else { return nil }
        let mid = hit[hit.count / 2]
        return hit.filter { abs($0 - mid) <= near }.count >= need ? mid : nil
    }
    /// المكان لأول مفتاح له عادة، إذا طول الفيديو يسمح ([length] = 0: ما نعرفه للحين).
    public func start(_ keys: [String], length: Double = 0) -> Int? {
        keys.lazy.compactMap { k in Self.place(self.seen[k] ?? []) }.first.flatMap { Self.fits(Double($0), length) ? $0 : nil }
    }
    public static func fits(_ at: Double, _ length: Double) -> Bool { length <= 0 || (length >= minLength && at < length / 4) }
}

/// يراقب أول الفيديو: وين استقر بعد ما قدّم. نداء كل ثانية تقريبًا وهو شغّال.
public struct StartWatch: Equatable, Sendable {
    private var last: Double
    private var calm = 0
    private var landed: Double?
    private let usual: Bool
    public private(set) var done = false
    /// [at]: من وين بدا. [usual]: بديناه إحنا من مكانه المعتاد.
    public init(at: Double, usual: Bool) { last = at; self.usual = usual }

    /// يرجع المكان مرة وحدة لمن يستقر (0 = من الأول)، أو nil.
    public mutating func tick(_ t: Double) -> Int? {
        guard !done, t.isFinite else { return nil }
        let d = t - last
        defer { last = t }
        if d > 5 || d < -2 {   // قفز
            landed = t; calm = 0
            return nil
        }
        calm += 1
        guard calm >= 20 else { return nil }
        done = true
        guard let l = landed else { return usual ? nil : 0 }   // بدا من المعتاد وما لمسه: ما نتعلم منه شي جديد
        return finish(l)
    }
    private func finish(_ l: Double) -> Int { l < 8 || l > 300 ? 0 : Int(l.rounded()) }
}
