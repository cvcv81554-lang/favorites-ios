import XCTest
@testable import FavCore

/// المحتوى الجديد: حالة المسيرة، الخط الزمني، أعمال فاتتك، المخرجون، الجديد، الاستوديو، الذوق، الأفلام.
final class ContentTests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-09T12:00:00Z")!

    func perf(_ id: String, fav: Bool = false, rating: Double = 0, birth: String = "1995-03-01", works: [[String: JSONValue]]) -> Performer {
        Performer(["id": .string(id), "name": .string("P\(id)"), "fav": .bool(fav), "rating": .double(rating), "birth": .string(birth),
                   "works": .array(works.map { .object($0) })])
    }
    func w(_ t: String, _ d: String, s: String = "StudioA", seen: Bool = false, r: Int = 0, tg: [String] = [], dr: String = "") -> [String: JSONValue] {
        var o: [String: JSONValue] = ["t": .string(t), "d": .string(d), "s": .string(s), "tg": .array(tg.map { .string($0) })]
        if seen { o["w"] = 1 }; if r > 0 { o["r"] = .int(Int64(r)) }; if !dr.isEmpty { o["dr"] = .string(dr) }
        return o
    }

    func testCareerStatus() {
        let active = perf("1", works: [w("a", "2026-10-01"), w("b", "2025-01-01")])
        XCTAssertEqual(careerStatus(active, now: now), .active)
        let quiet = perf("2", works: [w("a", "2025-06-01")])
        XCTAssertEqual(careerStatus(quiet, now: now).key, "quiet")
        let stopped = perf("3", works: [w("a", "2021-06-01"), w("b", "2020-01-01")])
        XCTAssertEqual(careerStatus(stopped, now: now).key, "stopped")
        XCTAssertEqual(careerStatus(quiet, activeFlag: "no", now: now).key, "stopped")
        let back = perf("4", works: [w("a", "2019-01-01"), w("b", "2020-02-01"), w("c", "2026-08-01"), w("d", "2026-11-01")])
        guard case .returned(let gap, _) = careerStatus(back, now: now) else { return XCTFail("expected returned") }
        XCTAssertGreaterThan(gap, 2000)
        XCTAssertEqual(careerStatus(perf("5", works: []), now: now), .unknown)
    }

    func testTimeline() {
        var ws: [[String: JSONValue]] = []
        for i in 0..<12 { ws.append(w("w\(i)", String(format: "2022-%02d-10", i + 1), s: i < 6 ? "StudioA" : "StudioB")) }
        ws.append(w("future", "2027-02-01"))
        let p = perf("1", works: ws)
        let log: [JSONObject] = [["p": .string("1"), "at": .string("2022-05-01"), "kind": .string("look"), "txt": .string("شعر أحمر")]]
        let tl = performerTimeline(p, newsLog: log, now: now)
        XCTAssertEqual(tl.first?.kind, .first)
        XCTAssertTrue(tl.contains { $0.kind == .studio && $0.title.contains("StudioB") })
        XCTAssertTrue(tl.contains { $0.kind == .milestone && $0.title.contains("10") })
        XCTAssertTrue(tl.contains { $0.kind == .look })
        XCTAssertEqual(tl.last?.kind, .upcoming)
        XCTAssertEqual(tl.map(\.day), tl.map(\.day).sorted())
    }

    func testNumbers() {
        let p = perf("1", works: [w("a", "2024-01-01", seen: true, r: 4, tg: ["x", "y"]), w("b", "2025-01-01", tg: ["x"]), w("c", "2027-01-01")])
        let n = performerNumbers(p, now: now)
        XCTAssertEqual(n.total, 3); XCTAssertEqual(n.seen, 1); XCTAssertEqual(n.upcoming, 1)
        XCTAssertEqual(n.topTags.first?.0, "x")
    }

    func testMissedWorks() {
        let fav = perf("1", fav: true, rating: 5, works: [w("seen", "2026-01-01", seen: true, r: 5, tg: ["t1"]), w("missed", "2026-11-20", tg: ["t1"]), w("future", "2027-05-01")])
        let meh = perf("2", rating: 2, works: [w("meh", "2026-11-25")])
        let groups = groupWorks([fav, meh])
        let m = missedWorks(groups, now: now)
        XCTAssertEqual(m.map(\.g.t), ["missed"])
        XCTAssertFalse(m[0].why.isEmpty)
    }

    func testDirectorsAndStudio() {
        let p = perf("1", fav: true, works: [w("a", "2025-01-01", seen: true, r: 5, dr: "Dir One, Dir Two"), w("b", "2025-02-01", s: "StudioB", dr: "Dir One")])
        let groups = groupWorks([p])
        let ds = directorStats(groups)
        XCTAssertEqual(ds.first?.name, "Dir One"); XCTAssertEqual(ds.first?.works.count, 2)
        XCTAssertGreaterThan(ds.first!.affinity, 0)
        let st = studioStats("studioa", groups, now: now)
        XCTAssertEqual(st.works.count, 1); XCTAssertEqual(st.directors.count, 2)
    }

    func testFreshAndTaste() {
        let p = perf("1", fav: true, works: [w("new", "2026-12-05", s: "Fol"), w("old", "2026-01-01", seen: true, r: 5, tg: ["t"])])
        let groups = groupWorks([p])
        let f = freshInLibrary(groups, followedStudios: ["fol"], now: now)
        XCTAssertEqual(f.map(\.g.t), ["new"]); XCTAssertTrue(f[0].why.contains("استوديو"))
        let te = tasteExtras(groups)
        XCTAssertEqual(te.basis, 1); XCTAssertEqual(te.ageBuckets.first?.0, "27–30")
    }

    func testMovieParsingAndAdultGate() throws {
        let ok: JSONObject = try JSONValue.parse("""
        {"id":"m1","title":"Big Movie","date":"2025-04-01","site":{"name":"Studio"},"posters":{"large":"https://x/p.jpg"},
         "duration":7200,"performers":[{"id":"a","name":"Jane","parent":{"id":"pa"},"extras":{"birthday":"1990-01-01"}}],"directors":[{"name":"Dir"}]}
        """).object!
        let m = try XCTUnwrap(MovieItem(tpdb: ok))
        XCTAssertEqual(m.duration, 120); XCTAssertEqual(m.performerIds, ["pa"]); XCTAssertEqual(m.directors, ["Dir"])
        XCTAssertEqual(MovieItem(m.json), m)
        let minor: JSONObject = try JSONValue.parse("""
        {"id":"m2","title":"X","performers":[{"name":"Kid","extras":{"birthday":"2015-01-01"}}]}
        """).object!
        XCTAssertNil(MovieItem(tpdb: minor))
    }
}
