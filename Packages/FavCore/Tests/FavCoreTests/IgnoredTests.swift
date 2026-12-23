import XCTest
@testable import FavCore

final class IgnoredTests: XCTestCase {
    func testSetUndoAndJSON() {
        var i = Ignored()
        i.set(Ignored.work("is:1"), on: true, title: "Title", now: 100)
        XCTAssertTrue(i.has("w:is:1"))
        i.set("w:is:1", on: false, now: 50)   // ساعة رجعت لورا: برضو أحدث من اللي قبله
        XCTAssertFalse(i.has("w:is:1")); XCTAssertEqual(i.entries["w:is:1"]?.ts, 101); XCTAssertEqual(i.entries["w:is:1"]?.title, "Title")
        i.set("bad", on: true); XCTAssertEqual(i.entries.count, 1)
        XCTAssertEqual(Ignored(json: i.json), i)
        XCTAssertEqual(i.json["w:is:1"]?["on"]?.bool, false)
    }

    func testMergeNewestWinsAndTieKeepsHidden() {
        let a = Ignored(json: ["w:1": ["on": true, "ts": 10], "p:2": ["on": false, "ts": 20], "s:3": ["on": false, "ts": 5]])
        let b = Ignored(json: ["w:1": ["on": false, "ts": 11], "p:2": ["on": true, "ts": 20], "x:9": ["on": true, "ts": 1]])
        for m in [a.merged(b), b.merged(a)] {
            XCTAssertFalse(m.has("w:1")); XCTAssertTrue(m.has("p:2")); XCTAssertFalse(m.has("s:3")); XCTAssertEqual(m.entries["x:9"]?.ts, 1)   // نوع ما نعرفه يبقى
        }
    }

    func testCapKeepsNewest() {
        var o: JSONObject = [:]
        for k in 0..<2100 { o["w:\(k)"] = ["on": true, "ts": .int(Int64(k))] }
        let i = Ignored(json: .object(o))
        XCTAssertEqual(i.entries.count, 2000); XCTAssertNil(i.entries["w:50"]); XCTAssertNotNil(i.entries["w:2099"])
    }

    func testHidesWorkAndHerOnlyWorks() {
        let a = Performer(["id": "a", "name": "A", "birth": "1990-01-01"]), b = Performer(["id": "b", "name": "B", "birth": "1990-01-01"])
        var solo = WorkGroup(key: "1"); solo.who = [a]
        var duo = WorkGroup(key: "2"); duo.who = [a, b]
        var i = Ignored(); i.set("p:a", on: true)
        XCTAssertTrue(i.hides(solo)); XCTAssertFalse(i.hides(duo))
        i.set("w:2", on: true); XCTAssertTrue(i.hides(duo))
    }
}
