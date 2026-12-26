import XCTest
@testable import FavCore

/// رأيه في العمل غير النجوم. نفس حالات tv/.../data/TakesTest.kt.
final class TakesTests: XCTestCase {
    let day: Int64 = 86_400_000, t0: Int64 = 1_780_000_000_000   // 28 مايو 2026
    func person(_ id: String, _ works: [JSONObject]) -> Performer {
        Performer(["id": .string(id), "name": .string("Alina \(id)"), "birth": "1996-03-04", "works": .array(works.map { .object($0) })])
    }
    func work(_ t: String, _ more: JSONObject = [:]) -> JSONObject {
        let o: JSONObject = ["t": .string(t), "w": 1]
        return o.merging(more) { _, x in x }
    }
    func rows(_ ps: [Performer]) -> [TakeRow] { groupWorks(ps).map { TakeRow($0, keys: [$0.key]) } }
    func key(_ t: String) -> String { wKeyOf(["t": .string(t)]) }

    func testFieldsMergeAlone() {
        var a = Takes(), b = Takes()
        a.set(["k"], Takes.Field.redo, "1", now: t0); b.set(["k"], Takes.Field.heat, "4.5", now: t0 + 1); b.set(["k"], Takes.Field.redo, "0", now: t0 + 5)
        var x = a, y = b
        x.merge(b); y.merge(a)
        XCTAssertEqual(x, y); XCTAssertEqual(x.redo(["k"]), false); XCTAssertEqual(x.heat(["k"]), 4.5); XCTAssertNil(x.redo(["z"]))
        XCTAssertEqual(Takes(x.json), x)
        XCTAssertEqual(x.open.heat(["k"]), 0); XCTAssertEqual(x.open.redo(["k"]), false)   // «كم يثيرك» خاص
        x.set(["k"], Takes.Field.heat, "", now: t0); XCTAssertEqual(x.heat(["k"]), 0)      // ساعة متأخرة: يبقى بعد القديم
    }

    func testAnotherKeyOfTheSameWork() {
        var t = Takes()
        t.set(["old"], Takes.Field.redo, "1", now: t0)
        XCTAssertEqual(t.redo(["new", "old"]), true)
        t.set(["new", "old"], Takes.Field.redo, "0", now: t0)
        XCTAssertEqual(t.redo(["new", "old"]), false)
        t.copy(["old"], to: "new"); XCTAssertEqual(t.redo(["new"]), false)
    }

    func testLikes() {
        var t = Takes()
        t.toggleLike(["k"], "her", now: t0); t.toggleLike(["k"], "#Beach", now: t0); XCTAssertEqual(t.likes(["k"]), ["her", "#Beach"])
        t.toggleLike(["k"], "her", now: t0); XCTAssertEqual(t.likes(["k"]), ["#Beach"])
        t.toggleLike(["k"], "#Beach", now: t0); XCTAssertEqual(t.likes(["k"]), [])
    }

    func testRatingHistory() {
        var t = Takes()
        t.rated(["k"], 4, was: 3, now: t0); t.rated(["k"], 4.5, was: 4, now: t0 + 60_000); t.rated(["k"], 2, was: 4.5, now: t0 + day)
        XCTAssertEqual(t.history(["k"]).map(\.stars), [3, 4.5, 2]); XCTAssertEqual(t.history(["k"]).map(\.at), [1, t0 + 60_000, t0 + day])
    }

    func testSpotAndMinutesFollowTheMark() {
        var t = Takes()
        t.set(["k"], Takes.Field.spot(t0), "1390|site:https://a.com/1", now: t0); t.set(["k"], Takes.Field.minutes(t0), "23", now: t0)
        XCTAssertEqual(t.spot(["k"], t0)?.sec, 1390); XCTAssertEqual(t.spot(["k"], t0)?.key, "site:https://a.com/1")
        t.move(["k"], from: t0, to: 2019, now: t0 + 1)
        XCTAssertNil(t.spot(["k"], t0)); XCTAssertEqual(t.spot(["k"], 2019)?.sec, 1390); XCTAssertEqual(t.minutes(["k"], 2019), 23); XCTAssertEqual(t.minutes(["k"], t0), 0)
        XCTAssertTrue(t.open.all.isEmpty)
    }

    func testRedoWaits() {
        let l = rows([person("a", [work("A"), work("B"), work("C"), work("D")])])
        var t = Takes()
        for x in ["A", "B", "C"] { t.set([key(x)], Takes.Field.redo, "1", now: t0) }
        t.set([key("D")], Takes.Field.redo, "0", now: t0)
        let days: [String: Int64] = ["A": t0 - 10 * day, "B": t0 - 50 * day]
        let last: (FavCore.WorkGroup) -> Int64 = { g in days[g.t] ?? 0 }
        XCTAssertEqual(TakeRules.redo(l, t, last: last, now: t0).map(\.t), ["C", "B"])
    }

    func testBonusIsSmall() {
        let l = rows([person("a", [work("A", ["tg": ["Beach"], "s": "North"]), work("B", ["tg": ["Beach"]])]), person("b", [work("A", ["tg": ["Beach"], "s": "North"])])])
        var t = Takes()
        let k = l.first { $0.g.t == "A" }!.keys, b = l.first { $0.g.t == "B" }!.keys
        t.set(k, Takes.Field.her, "b", now: t0); t.toggleLike(k, "her", now: t0); t.toggleLike(k, "photo", now: t0); t.toggleLike(b, "her", now: t0); t.toggleLike(b, "#Beach", now: t0)
        let o = TakeRules.bonus(l, t)
        XCTAssertEqual(o["pf:b"] ?? 0, 0.1, accuracy: 1e-9); XCTAssertEqual(o["pf:a"] ?? 0, 0.1, accuracy: 1e-9); XCTAssertEqual(o["tg:beach"] ?? 0, 0.1, accuracy: 1e-9)
        XCTAssertEqual(o["st:north"] ?? 0, 0.05, accuracy: 1e-9)
        let plain = buildWorkTaste(l.map(\.g)), with = buildWorkTaste(l.map(\.g), extra: o)
        XCTAssertEqual((with.keys["pf:b"]?.score ?? 0) - (plain.keys["pf:b"]?.score ?? 0), 0.1, accuracy: 1e-9)
        XCTAssertNil(with.keys["pf:zzz"])
    }

    func testDoubtOnceAWeek() {
        let l = rows([person("a", [work("Loved", ["r": 5, "wd": "2025-01-02"]), work("Fine", ["r": 3, "wd": "2025-01-02"]), work("Fresh", ["r": 5, "wd": "2026-05-20"]), work("Bad", ["r": 1, "wo": "old"])])])
        var t = Takes()
        let first = TakeRules.doubt(l, t, now: t0)!
        XCTAssertEqual(first.g.t, "Bad")
        t.set(first.keys, Takes.Field.keep, "1", now: t0); t.set(TakeRules.asked, Takes.Field.keep, "1", now: t0)
        XCTAssertNil(TakeRules.doubt(l, t, now: t0 + 6 * day))
        XCTAssertEqual(TakeRules.doubt(l, t, now: t0 + 8 * day)?.g.t, "Loved")
        t.rated([key("Loved")], 5, was: 5, now: t0 + 8 * day)   // قيّمه من جديد: ما نسأله
        XCTAssertNil(TakeRules.doubt(l, t, now: t0 + 9 * day))
    }

    func testUnratedKeepsThePlace() {
        let l = rows([person("a", [work("A", ["wd": "2026-05-01"]), work("B", ["wo": "old"]), work("C", ["wd": "2026-04-01"]), work("D", ["wd": "2026-05-02", "r": 4])])])
        var t = Takes()
        XCTAssertEqual(TakeRules.unrated(l, t).map(\.g.t), ["A", "C", "B"])
        t.set([key("A")], Takes.Field.skip, "1", now: t0)
        XCTAssertEqual(TakeRules.unrated(l, t).map(\.g.t), ["C", "B", "A"])
    }

    func testHeatAndMinutes() {
        let ws = groupWorks([person("a", [work("A", ["is": "a"]), work("B", ["is": "b"])])])
        var m = FxMarks(), t = Takes()
        m.add("is:a", t0, now: t0); m.add("is:a", t0 + day, now: t0 + day)
        t.set(["is:a"], Takes.Field.minutes(t0), "10", now: t0); t.set(["is:a"], Takes.Field.minutes(t0 + day), "25", now: t0)
        t.set(["is:b"], Takes.Field.heat, "4.5", now: t0); t.set(["is:a"], Takes.Field.heat, "3", now: t0)
        let l = takeRows(ws, t), rows = fxRows(ws, m), all = fxHeat(rows, l, t)
        XCTAssertEqual(all.count, 2); XCTAssertEqual(fxSorted(all, .heat).map(\.g.t), ["B", "A"]); XCTAssertEqual(fxStats(all, seen: 2).total, 2)
        let x = fxMinutes(rows, l, t)
        XCTAssertEqual(x?.average, 18); XCTAssertEqual(x?.least, 10); XCTAssertEqual(x?.most, 25); XCTAssertEqual(x?.count, 2)
        XCTAssertNil(fxMinutes(rows, [], Takes()))
        XCTAssertEqual(takeRows(ws, Takes(), all: true).count, 2); XCTAssertTrue(takeRows(ws, Takes()).isEmpty)
    }

    func testStrongest() {
        var a: [JSONObject] = [], b: [JSONObject] = []
        for i in 0..<4 { a.append(work("A\(i)", ["is": .string("a\(i)")])) }
        for i in 0..<6 { b.append(work("B\(i)", ["is": .string("b\(i)")])) }
        let ws = groupWorks([person("a", a), person("b", b), person("c", [work("C", ["is": "c"])])])
        var m = FxMarks()
        for k in ["is:a0", "is:a1", "is:a2", "is:b0", "is:c"] { m.add(k, t0, now: t0) }
        let s = fxStrongest(ws, fxRows(ws, m))
        XCTAssertEqual(s.map(\.id), ["a"]); XCTAssertEqual(s[0].hits, 3); XCTAssertEqual(s[0].seen, 4)
        XCTAssertGreaterThan(s[0].lift, 0.1); XCTAssertLessThanOrEqual(TakeRules.bonus([], Takes(), strong: s)["pf:a"] ?? 1, 0.4)
        XCTAssertTrue(fxStrongest(Array(ws.prefix(3)), fxRows(ws, m)).isEmpty)
    }

    func testUndoOfAMergeGivesTheOpinionsBack() {
        let t: Int64 = 1_780_000_000_000
        var d = Takes()
        d.set(["a"], Takes.Field.redo, "1", now: t); d.set(["b"], Takes.Field.redo, "0", now: t + 10); d.set(["b"], Takes.Field.her, "p", now: t); d.set(["b"], Takes.Field.like, "perf", now: t)
        let before = d.all["a"]!
        d.copy(["b"], to: "a")
        let after = d.all["a"]!
        XCTAssertEqual(d.redo(["a"]), false); XCTAssertEqual(d.her(["a"]), "p")
        d.set(["a"], Takes.Field.like, "story", now: t + 20)   // غيّره بعد الدمج: يبقى
        d.putBack("a", before: before, after: after, now: t + 30)
        XCTAssertEqual(d.redo(["a"]), true); XCTAssertEqual(d.her(["a"]), ""); XCTAssertEqual(d.likes(["a"]), ["story"])
        XCTAssertEqual(d.redo(["b"]), false); XCTAssertEqual(d.her(["b"]), "p")
    }
}
