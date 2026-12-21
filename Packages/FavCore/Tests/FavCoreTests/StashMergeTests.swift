import XCTest
@testable import FavCore

/// سجلات StashDB المدموجة: نتبع الجديد ونحافظ على كل ما هو لك، ولا شيء تلقائي عند أي شك.
final class StashMergeTests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
    let a = "aaaaaaaa-0001", b = "bbbbbbbb-0002", c = "cccccccc-0003"

    func rec(_ id: String, into: String? = nil, deleted: Bool = false, name: String = "Demo One", birth: String = "1995-03-04") -> JSONObject {
        var o: JSONObject = ["id": .string(id), "name": .string(name), "birth_date": .string(birth), "deleted": .bool(deleted || into != nil)]
        if let into { o["merged_into_id"] = .string(into) }
        return o
    }
    func mine(_ extra: JSONObject = [:]) -> Performer {
        let base: JSONObject = ["id": "p", "name": "Demo One", "birth": "1995-03-04", "stashId": .string(a), "stashIds": [.string(a)], "rating": 4.5, "notes": "ملاحظتي",
                   "criteria": ["beauty": 5], "lists": ["l1"], "accounts": [["p": "x", "v": "demo"]], "works": [["t": "W", "w": 1]], "updated": 77,
                   "photoSrc": ["https://x.test/1.jpg": .string("s:" + a)], "herIds": [.string("s:" + a)]]
        return Performer(base.merging(extra) { _, x in x })
    }
    func look(_ target: JSONObject) -> StashLookup { StashLookup(id: a, record: rec(a, into: b), target: target) }

    func testLookupFollowsAChainAndStopsOnLoops() async throws {
        let db = [a: rec(a, into: b), b: rec(b, into: c), c: rec(c)]
        let l = try await StashDB.lookup(a) { db[$0] }
        XCTAssertEqual(l?.targetId, c)
        let loop = [a: rec(a, into: b), b: rec(b, into: a)]
        let x = try await StashDB.lookup(a) { loop[$0] }
        XCTAssertNil(x?.target); XCTAssertEqual(x?.gone, true)
        let plain = try await StashDB.lookup(c) { db[$0] }
        XCTAssertNil(plain?.target); XCTAssertEqual(plain?.gone, false)
        struct Down: Error {}
        do { _ = try await StashDB.lookup(a) { id in if id == self.b { throw Down() }; return db[id] }; XCTFail() } catch {}
    }

    func testFollowKeepsEverythingOfYours() throws {
        let p = mine()
        let n = try XCTUnwrap(followStashMerge(p, look(rec(b)), library: [p], now: now).performer)
        XCTAssertEqual(n.stashIds, [b]); XCTAssertEqual(n.stashId, b)
        XCTAssertEqual(n.raw["stashMerged"], [a: .string(b)])
        XCTAssertEqual(n.photoSources, ["https://x.test/1.jpg": "s:" + b])
        XCTAssertEqual(n.strings("herIds"), ["s:" + a, "s:" + b])
        for k in p.raw.keys where !["stashId", "stashIds", "photoSrc", "herIds"].contains(k) { XCTAssertEqual(n.raw[k], p.raw[k], k) }
        // كان الجديد مربوطًا فيها أصلًا ⇒ يبقى مرة وحدة
        let both = mine(["stashIds": [.string(a), .string(b)]])
        XCTAssertEqual(followStashMerge(both, look(rec(b)), library: [both], now: now).performer?.stashIds, [b])
    }

    func testCollisionIsReportedNotApplied() {
        let p = mine(), other = Performer(["id": "q", "name": "Demo Uno", "birth": "1995-03-04", "stashId": .string(b)])
        let r = followStashMerge(p, look(rec(b)), library: [p, other], now: now)
        XCTAssertNil(r.performer); XCTAssertEqual(r.blocked?.to, b)
        let checked = p.with(reviewCheckChanges(p, records: [(tag: "s:" + a, rec: rec(a, into: b))], now: now, moves: [r.blocked!]), touch: false)
        let i = reviewIssues([checked, other], now: now).filter { $0.kind == .mergedRecord }
        XCTAssertEqual(i.map(\.otherId), ["q"]); XCTAssertFalse(i.contains(where: \.safe))
        XCTAssertNil(applyReviewFixes(checked, i))
        XCTAssertEqual(duplicateGroups([checked, other]).count, 1)
        XCTAssertTrue(reviewIssues([keepReview(checked, i), other], now: now).filter { $0.kind == .mergedRecord }.isEmpty)
        // انحلّ التعارض (انحذفت الثانية) ⇒ ما تبقى ملاحظة قديمة
        XCTAssertTrue(reviewIssues([checked], now: now).filter { $0.kind == .mergedRecord }.isEmpty)
    }

    func testDoubtMeansNoAutomaticFollow() {
        let p = mine()
        for t in [rec(b, birth: "1990-01-01"), rec(b, birth: "2015-01-01"), rec(b, birth: "")] {
            let r = followStashMerge(p, look(t), library: [p], now: now)
            XCTAssertNil(r.performer); XCTAssertFalse(r.blocked?.why.isEmpty ?? true)
        }
        let unlinked = mine(["notHer": [.string("s:" + b)]])
        XCTAssertNil(followStashMerge(unlinked, look(rec(b)), library: [unlinked], now: now).performer)
        let gone = followStashMerge(p, StashLookup(id: a, record: rec(a, deleted: true)), library: [p], now: now)
        XCTAssertNil(gone.performer); XCTAssertEqual(gone.blocked?.to, "")
        // سجل سليم ⇒ لا شيء
        let fine = followStashMerge(p, StashLookup(id: a, record: rec(a)), library: [p], now: now)
        XCTAssertNil(fine.performer); XCTAssertNil(fine.blocked)
    }

    func testFailedRecordKeepsItsLastCheck() {
        let img = "https://cdn.example.test/1.jpg"
        var r = rec(a); r["images"] = [["url": .string(img), "width": 10, "height": 10]]
        let p = mine(["photos": [.string(img)], "pdbIds": ["9"]])
        let first = p.with(reviewCheckChanges(p, records: [(tag: "s:" + a, rec: r)], now: now), touch: false)
        let tp: JSONObject = ["id": 9, "name": "Demo One", "extras": ["birthday": "1995-03-04"]]
        let second = first.with(reviewCheckChanges(first, records: [(tag: "t:9", rec: tp)], now: now, failed: ["s:" + a]), touch: false)
        XCTAssertFalse(reviewIssues([second], now: now).contains { $0.photo == img })
    }
}
