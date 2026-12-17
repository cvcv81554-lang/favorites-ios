import XCTest
@testable import FavCore

/// «مراجعة البيانات»: صور من سجل مو لها، صور مشتركة، سجلات بالغلط، والمسيرة من المصدر واختيارك اليدوي.
final class DataReviewTests: XCTestCase {
    let now = ISO8601DateFormatter().date(from: "2026-12-17T12:00:00Z")!
    let good = "https://cdn.example.test/good.jpg"
    let bad = "https://cdn.example.test/bad.jpg"

    func stash(_ id: String, name: String, birth: String, images: [String], end: Int? = nil, start: Int? = nil) -> JSONObject {
        var o: JSONObject = ["id": .string(id), "name": .string(name), "birth_date": .string(birth),
                             "images": .array(images.map { .object(["url": .string($0), "width": 100, "height": 100]) })]
        if let end { o["career_end_year"] = .int(Int64(end)) }
        if let start { o["career_start_year"] = .int(Int64(start)) }
        return o
    }

    func checked(_ p: Performer, _ recs: [(tag: String, rec: JSONObject)]) -> Performer {
        p.with(reviewCheckChanges(p, records: recs, now: now), touch: false)
    }

    func testWrongRecordPhotosAreFlaggedAndSafelyFixed() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S1", "S2"], "stashId": "S1", "photos": [.string(bad), .string(good)], "thumb": .string(bad)])
        let c = checked(p, [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1995-03-04", images: [good])),
                            (tag: "s:S2", rec: stash("S2", name: "Demo One", birth: "1999-01-01", images: [bad]))])
        let issues = reviewIssues([c], now: now)
        XCTAssertTrue(issues.contains { $0.kind == .wrongRecord && $0.record == "s:S2" && $0.safe })
        XCTAssertTrue(issues.contains { $0.kind == .foreignPhoto && $0.photo == bad && $0.safe })
        let fixed = applyReviewFixes(c, issues.filter(\.safe))!
        XCTAssertEqual(fixed.photos, [good])
        XCTAssertEqual(fixed.thumb, good)
        XCTAssertEqual(fixed.stashIds, ["S1"])
        XCTAssertEqual(fixed.raw["notHer"], ["s:S2"])
        XCTAssertTrue(reviewIssues([fixed], now: now).isEmpty)
    }

    func testOwnerLinkedRecordIsNeverAutoUnlinked() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S1", "S2"], "herIds": ["s:S2"], "photos": [.string(bad)]])
        let c = checked(p, [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1995-03-04", images: [good])),
                            (tag: "s:S2", rec: stash("S2", name: "Demo One", birth: "1999-01-01", images: [bad]))])
        XCTAssertFalse(reviewIssues([c], now: now).contains { $0.safe })
    }

    func testPrimaryRecordIsNeverAutoUnlinked() {
        // ميلادها عندك ممكن يكون هو الغلط: سجلها الأساسي يطلع للمراجعة بس ما يدخل «صلّح الكل»
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashId": "S2", "stashIds": ["S1"], "photos": [.string(bad), .string(good)]])
        let c = checked(p, [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1995-03-04", images: [good])),
                            (tag: "s:S2", rec: stash("S2", name: "Demo One", birth: "1999-01-01", images: [bad]))])
        let i = reviewIssues([c], now: now)
        XCTAssertTrue(i.contains { $0.kind == .wrongRecord && $0.record == "s:S2" })
        XCTAssertFalse(i.contains { $0.safe })
    }

    func testNoAutoFixWhenEveryRecordDisagrees() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S2"], "photos": [.string(bad)]])
        let c = checked(p, [(tag: "s:S2", rec: stash("S2", name: "Demo One", birth: "1999-01-01", images: [bad]))])
        let i = reviewIssues([c], now: now)
        XCTAssertTrue(i.contains { $0.kind == .wrongRecord && !$0.safe })
    }

    func testFixNeverLeavesHerWithoutPhotos() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S1", "S2"], "photos": [.string(bad)]])
        let c = checked(p, [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1995-03-04", images: [good])),
                            (tag: "s:S2", rec: stash("S2", name: "Demo One", birth: "1999-01-01", images: [bad]))])
        let fixed = applyReviewFixes(c, reviewIssues([c], now: now).filter(\.safe))!
        XCTAssertEqual(fixed.photos, [good])
    }

    func testSharedPhotoGoesToTheVerifiedOwner() {
        let a = checked(Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S1"], "photos": [.string(good)]]),
                        [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1995-03-04", images: [good]))])
        let b = Performer(["id": "b", "name": "Other Two", "birth": "1990-01-01", "photos": [.string(good), "file:mine.jpg"]])
        let issues = reviewIssues([a, b], now: now)
        XCTAssertEqual(issues.filter { $0.kind == .sharedPhoto }.map(\.performerId), ["b"])
        XCTAssertTrue(issues.first { $0.kind == .sharedPhoto }!.safe)
        XCTAssertEqual(applyReviewFixes(b, issues)?.photos, ["file:mine.jpg"])
    }

    func testKeepHidesIssue() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "source": "StashDB (اقتراح ذكي)", "stashId": "S1"])
        let i = reviewIssues([p], now: now)
        XCTAssertEqual(i.map(\.kind), [.autoAdded])
        XCTAssertTrue(reviewIssues([keepReview(p, i)], now: now).isEmpty)
        // تقييمها = تعرفها
        XCTAssertTrue(reviewIssues([p.with(["rating": 4])], now: now).isEmpty)
    }

    func testNameClashFlagsTheWeakerRecord() {
        let a = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "rating": 5, "stashId": "S1"])
        let b = Performer(["id": "b", "name": "demo one", "birth": "2001-07-07"])
        let i = reviewIssues([a, b], now: now).filter { $0.kind == .nameClash }
        XCTAssertEqual(i.map(\.performerId), ["b"])
        XCTAssertFalse(i[0].safe)
    }

    func testProviderRetirementBeatsReReleasedWorks() {
        let works: [JSONValue] = [["t": "New A", "d": "2026-10-01"], ["t": "New B", "d": "2026-11-05"], ["t": "Old", "d": "2018-05-01"]]
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1990-03-04", "stashId": "S1", "works": .array(works)])
        XCTAssertTrue(["active", "returned"].contains(careerStatus(p, now: now).key))   // recent works → not retired by dates alone
        let c = checked(p, [(tag: "s:S1", rec: stash("S1", name: "Demo One", birth: "1990-03-04", images: [], end: 2019, start: 2012))])
        XCTAssertEqual(c.providerCareerFact?["st"], "retired")
        XCTAssertEqual(careerStatus(c, now: now).key, "stopped")
        XCTAssertEqual(careerSourceText(c), "معتزلة حسب StashDB (2019)")
        XCTAssertTrue(reviewIssues([c], now: now).contains { $0.kind == .careerSource })
        // اختيارك يغلب المصدر
        let manual = c.with(["careerManual": "active"])
        XCTAssertEqual(careerStatus(manual, now: now), .active)
        XCTAssertFalse(reviewIssues([manual], now: now).contains { $0.kind == .careerSource })
    }

    func testProviderCareerParsing() {
        XCTAssertEqual(providerCareer(stash: ["career_start_year": 2015], tpdb: nil, now: now)?["st"], "active")
        XCTAssertNil(providerCareer(stash: ["career_end_year": 3020], tpdb: nil, now: now)?["end"])
        XCTAssertEqual(providerCareer(stash: nil, tpdb: ["extras": ["career_end_year": "2020"]], now: now)?["src"], "ThePornDB")
        XCTAssertNil(providerCareer(stash: nil, tpdb: nil, now: now))
        // سجل بلا سنة نهاية لا يقول «معتزلة»
        let p = Performer(["id": "a", "name": "X", "birth": "1990-01-01", "career": ["st": "active", "src": "StashDB", "start": 2015]])
        XCTAssertNil(careerOverride(p, now: now))
    }

    func testMinorRecordNeverContributesPhotos() {
        let p = Performer(["id": "a", "name": "Demo One", "birth": "1995-03-04", "stashIds": ["S9"]])
        let c = checked(p, [(tag: "s:S9", rec: stash("S9", name: "Demo One", birth: "2015-01-01", images: [bad]))])
        XCTAssertTrue(verifiedPhotos(c).isEmpty)
        XCTAssertNil(refetchVerified(c))
    }

    func testMergeKeepsReviewFields() {
        let a = Performer(["id": "a", "name": "Ana", "birth": "1990-01-01", "notHer": ["s:X"], "photoSrc": ["u1": "s:A"]])
        let b = Performer(["id": "b", "name": "Ana", "birth": "1990-01-01", "notHer": ["t:Y"], "photoSrc": ["u1": "s:B", "u2": "t:B"]])
        let m = mergePerformers(a, b)!
        XCTAssertEqual(Set(m.strings("notHer")), ["s:X", "t:Y"])
        XCTAssertEqual(m.photoSources, ["u1": "s:A", "u2": "t:B"])
    }
}
