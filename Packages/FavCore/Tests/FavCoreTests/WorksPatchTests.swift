import XCTest
@testable import FavCore

final class WorksPatchTests: XCTestCase {
    private func lib() -> [Performer] {
        [
            Performer(["id": "a", "name": "Ana", "works": [
                ["is": "1", "t": "Shared", "s": "Studio", "d": "2024-01-01", "r": 3],
                ["t": "Solo", "s": "Studio", "d": "2024-02-01"],
            ]]),
            Performer(["id": "b", "name": "Bea", "works": [
                ["is": "1", "t": "Shared", "s": "Studio", "d": "2024-01-01", "q": 1],
                ["ip": "9", "t": "Other", "s": "Two", "d": "2024-03-01"],
            ]]),
        ]
    }
    private func dict(_ l: [Performer]) -> [String: Performer] { Dictionary(uniqueKeysWithValues: l.map { ($0.id, $0) }) }
    private func edit(_ p: Performer, _ i: Int, _ fn: (inout JSONObject) -> Void) -> Performer {
        var ws = p.works; fn(&ws[i])
        return p.with(["works": .array(ws.map { .object($0) })], touch: false)
    }
    private func check(_ x: [FavCore.WorkGroup]?, _ y: [FavCore.WorkGroup], line: UInt = #line) {
        guard let x else { return XCTFail("nil", line: line) }
        XCTAssertEqual(x.map(\.key), y.map(\.key), line: line)
        for (a, b) in zip(x, y) {
            XCTAssertEqual(a.who, b.who, line: line); XCTAssertEqual(a.refs, b.refs, line: line)
            XCTAssertEqual(a.stars, b.stars, line: line); XCTAssertEqual(a.r, b.r, line: line)
            XCTAssertEqual(a.seen, b.seen, line: line); XCTAssertEqual(a.q, b.q, line: line); XCTAssertEqual(a.fav, b.fav, line: line)
            XCTAssertEqual(a.wd, b.wd, line: line); XCTAssertEqual(a.n, b.n, line: line); XCTAssertEqual(a.t, b.t, line: line); XCTAssertEqual(a.d, b.d, line: line)
        }
    }

    func testFieldEditsMatchFullRegroup() {
        let l = lib(), g = groupWorks(l)
        let edits: [Performer] = [
            l[0].with(["fav": true, "rating": 5], touch: false),
            edit(l[0], 0) { $0["w"] = 1; $0["wd"] = "2024-05-05"; $0["r"] = nil },
            edit(l[1], 0) { $0["q"] = nil; $0["n"] = "note" },
            edit(l[1], 1) { $0["r"] = 4; $0["fav"] = 1 },
        ]
        for n in edits {
            let l2 = l.map { $0.id == n.id ? n : $0 }
            check(patchWorks(g, old: dict(l), changed: [n], library: l2), groupWorks(l2))
        }
    }

    func testSeveralPerformersAtOnce() {
        let l = lib(), g = groupWorks(l)
        let l2 = [edit(l[0], 0) { $0["w"] = 1 }, edit(l[1], 0) { $0["w"] = 1; $0["q"] = nil }]
        check(patchWorks(g, old: dict(l), changed: l2, library: l2), groupWorks(l2))
    }

    func testStructuralChangesNeedFullRegroup() {
        let l = lib(), g = groupWorks(l)
        for n in [edit(l[0], 1) { $0["t"] = "Renamed" }, edit(l[0], 1) { $0["is"] = "7" }, edit(l[1], 1) { $0["d"] = "2025-01-01" },
                  l[0].with(["works": .array([.object(l[0].works[0])])], touch: false), Performer(["id": "c", "name": "Cia"])] {
            XCTAssertNil(patchWorks(g, old: dict(l), changed: [n], library: l))
        }
    }
}
