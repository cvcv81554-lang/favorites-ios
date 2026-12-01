import Foundation

/// بطولة إقصائية (8 أو 16 أو 32): كل مواجهة تختار منها واحدة حتى تبقى البطلة. تُحفظ كـ JSON (kv: bracket).
public struct Bracket: Sendable, Equatable {
    /// مشاركات الجولة الحالية بالترتيب: (0 ضد 1)، (2 ضد 3)…
    public var round: [String]
    /// الفائزات في الجولة الحالية حتى الآن.
    public var winners: [String] = []
    /// الجولات السابقة كاملة (للعرض).
    public var history: [[String]] = []
    public var champion: String?
    public let size: Int

    /// يبني البطولة من أعلى [size] (مرتبة بالأفضلية): المصنفة 1 تواجه الأخيرة، 2 تواجه قبل الأخيرة…
    public init(seeded ids: [String], size: Int) {
        let n = [32, 16, 8, 4, 2].first { $0 <= min(size, ids.count) } ?? 0
        self.size = n
        let top = Array(ids.prefix(n))
        var r: [String] = []
        for i in 0..<(n / 2) { r.append(top[i]); r.append(top[n - 1 - i]) }
        round = r
    }

    public var isOver: Bool { champion != nil || size < 2 }
    /// المواجهة الحالية.
    public var match: (String, String)? {
        let i = winners.count * 2
        guard !isOver, i + 1 < round.count else { return nil }
        return (round[i], round[i + 1])
    }
    public var roundName: String {
        switch round.count { case 2: return "النهائي"; case 4: return "نصف النهائي"; case 8: return "ربع النهائي"; default: return "دور الـ\(round.count)" }
    }
    public var progress: (done: Int, total: Int) { (winners.count, round.count / 2) }

    /// اختيار الفائزة في المواجهة الحالية.
    public mutating func pick(_ id: String) {
        guard let m = match, id == m.0 || id == m.1 else { return }
        winners.append(id)
        if winners.count * 2 == round.count {
            history.append(round)
            if winners.count == 1 { champion = winners[0]; history.append(winners) }
            else { round = winners }
            winners = []
        }
    }

    public var json: JSONValue {
        ["round": .array(round.map { .string($0) }), "winners": .array(winners.map { .string($0) }),
         "history": .array(history.map { .array($0.map { .string($0) }) }), "champion": champion.map { .string($0) } ?? .null, "size": .int(Int64(size))]
    }
    public init?(json j: JSONValue?) {
        guard let j, let r = j["round"]?.array else { return nil }
        round = r.compactMap { $0.string }
        winners = (j["winners"]?.array ?? []).compactMap { $0.string }
        history = (j["history"]?.array ?? []).map { ($0.array ?? []).compactMap { $0.string } }
        champion = j["champion"]?.string
        size = j["size"]?.int ?? round.count
    }
}

/// الوسوم مع عددها في الأعمال (الأكثر أولًا) — بعد استبعاد [chosen].
public func tagCounts(_ works: [WorkGroup], excluding chosen: Set<String> = []) -> [(tag: String, count: Int)] {
    var c: [String: Int] = [:], label: [String: String] = [:]
    for g in works { for t in Set(g.tg.map { norm($0) }) where !t.isEmpty && !chosen.contains(t) { c[t, default: 0] += 1 } ; for t in g.tg { label[norm(t)] = label[norm(t)] ?? t } }
    return c.map { (label[$0.key] ?? $0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
}

/// الأعمال التي تحمل كل الوسوم المختارة (تضييق تدريجي).
public func worksWithTags(_ works: [WorkGroup], _ chosen: Set<String>) -> [WorkGroup] {
    chosen.isEmpty ? works : works.filter { g in let s = Set(g.tg.map { norm($0) }); return chosen.isSubset(of: s) }
}
