import XCTest
@testable import FavCore

final class PlayLineTests: XCTestCase {
    private func it(_ k: String, work: String = "") -> JSONValue { .object(["key": .string(k), "title": .string("T " + k), "workKey": work.isEmpty ? .null : .string(work)]) }
    private func keys(_ l: PlayLine) -> [String] { l.rows().map(\.key) }
    private func line(_ ks: String...) -> PlayLine { var l = PlayLine(); for (i, k) in ks.enumerated() { l.add(k, it(k), now: Int64(i + 1)) }; return l }

    func testAddNextGoesFirst() {
        var l = line("a", "b")
        l.addNext("c", it("c"), now: 10)
        XCTAssertEqual(keys(l), ["c", "a", "b"])
        l.addNext("b", it("b"), now: 11)
        XCTAssertEqual(keys(l), ["b", "c", "a"])
        XCTAssertEqual(l.next(after: "b")?.key, "c")
        XCTAssertEqual(l.next(after: "zz")?.key, "b")
        XCTAssertEqual(l.next(after: "b") { $0.key != "c" }?.key, "a")
    }
    func testMoveChangesOneEntry() {
        var l = line("a", "b", "c")
        l.move("c", to: 1, now: 20)
        XCTAssertEqual(keys(l), ["a", "c", "b"])
        XCTAssertEqual(l.entries["a"]?.ts, 1)
        l.move("a", to: 9, now: 21)
        XCTAssertEqual(keys(l), ["c", "b", "a"])
        for i in 0..<60 { l.move(i % 2 == 0 ? "a" : "b", to: 1, now: Int64(30 + i)) }
        XCTAssertEqual(keys(l).first, "c")
        XCTAssertEqual(Set(keys(l)).count, 3)
    }
    func testSameWorkOnce() {
        var l = PlayLine()
        l.add("work:w", it("work:w", work: "w"), now: 1)
        l.add("addon", it("addon", work: "w"), now: 2)
        XCTAssertEqual(keys(l), ["addon"])
    }
    func testBothSidesEditTogether() {
        let base = line("a", "b", "c")
        var phone = base, tv = base
        phone.move("c", to: 0, now: 50)
        tv.remove("a", now: 51); tv.add("d", it("d"), now: 52)
        var p2 = phone; p2.merge(PlayLine(wire: tv.wire))
        var t2 = tv; t2.merge(PlayLine(wire: phone.wire))
        XCTAssertEqual(keys(p2), ["c", "b", "d"])
        XCTAssertEqual(keys(p2), keys(t2))
        XCTAssertFalse(p2.merge(t2))
    }
    func testRemovedStaysRemoved() {
        let old = line("a")
        var l = old
        l.remove("a", now: 0)   // ساعة متأخرة
        l.merge(old)
        XCTAssertEqual(keys(l), [])
        XCTAssertNil(l.entries["a"]?.item)
    }
    func testFillReplacesTheOldSessionAndKeepsHis() {
        var l = line("mine")
        l.fill([("x", it("x")), ("y", it("y")), ("x", it("x"))], title: "جلسة", now: 10)
        XCTAssertEqual(keys(l), ["x", "y", "mine"])
        XCTAssertEqual(l.rows().first?.from, "جلسة")
        l.fill([("z", it("z"))], title: "ثانية", now: 11)
        XCTAssertEqual(keys(l), ["z", "mine"])
        l.clear(now: 12)
        XCTAssertEqual(keys(l), [])
    }
    func testCapsAndTonight() {
        var l = PlayLine()
        for i in 0..<100 { XCTAssertTrue(l.add("k\(i)", it("k\(i)"), now: Int64(i + 1))) }
        XCTAssertFalse(l.add("more", it("more"), now: 500))
        XCTAssertEqual(l.rows(since: 91).count, 10)
        XCTAssertEqual(PlayLine(wire: l.wire), l)
    }
    func testBadWireIsSkipped() {
        let w: JSONValue = ["": ["on": true], "a": ["on": true, "ts": 5], "b": ["on": false, "ts": 5], "c": "x"]
        XCTAssertEqual(Set(PlayLine(wire: w).entries.keys), ["b"])
    }
}
