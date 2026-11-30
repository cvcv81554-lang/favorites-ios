import XCTest
@testable import FavCore

/// الاكتشاف (حد 70٪ والتطابق الموزون بالدليل، و18–21) و«آخر الأخبار».
final class DiscoverNewsTests: XCTestCase {
    let now = LegacyCompatTests.now   // 2026-11-24

    func profile() -> TasteProfile {
        let f: [Features] = (0..<6).map { i in ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "eye_color": .s("BLUE"), "country": .s("US"), "height": .n(165 + Double(i % 3))] }
        return buildProfile(f)
    }

    func testMatchNeedsEvidenceToReach70() {
        let p = profile()
        // خاصية واحدة متطابقة فقط ⇒ لا يجوز أن تبلغ 70٪
        let thin = tasteMatch(similarity(p, ["country": .s("US")]))
        XCTAssertLessThan(thin, minTasteMatch)
        // خصائص كثيرة متطابقة ⇒ فوق 70٪
        let rich = tasteMatch(similarity(p, ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "eye_color": .s("BLUE"), "country": .s("US"), "height": .n(166)]))
        XCTAssertGreaterThanOrEqual(rich, minTasteMatch)
        // مخالفة في الأغلب ⇒ تحت
        let off = tasteMatch(similarity(p, ["hair_color": .s("BLACK"), "ethnicity": .s("ASIAN"), "eye_color": .s("BROWN"), "country": .s("JP"), "height": .n(150)]))
        XCTAssertLessThan(off, 0.4)
    }

    func testScoreCandidatesMarksUnanalyzed() {
        let p = profile()
        let a = RecCand(id: "a", name: "A", birth: "1998-01-01"), b = RecCand(id: "b", name: "B", birth: "1998-01-01")
        let s = scoreCandidates([a, b], feats: ["a": ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "eye_color": .s("BLUE"), "country": .s("US"), "height": .n(166)]], profile: p)
        XCTAssertEqual(s.first { $0.id == "b" }?.match, -1)
        XCTAssertGreaterThanOrEqual(s.first { $0.id == "a" }?.match ?? 0, minTasteMatch)
    }

    func testYoungLaneOnlyVerifiedFullDate() {
        XCTAssertTrue(RecCand(id: "1", name: "x", birth: "2005-06-01").young18to21 == (verifiedYoungAdult("2005-06-01") != nil))
        XCTAssertFalse(RecCand(id: "2", name: "y", birth: "2006").young18to21)            // سنة فقط ⇒ لا
        XCTAssertNil(verifiedYoungAdult("2009-01-01", now: now))                          // 17 ⇒ لا
        XCTAssertEqual(verifiedYoungAdult("2005-11-24", now: now), 21)
        XCTAssertNil(verifiedYoungAdult("2004-11-23", now: now))                          // 22 ⇒ خرجت
    }

    func testNewsFeed() {
        let fav = Performer(["id": "f", "name": "Fav", "fav": true, "birth": "1995-11-26",
                             "works": [["t": "Recent", "s": "S", "d": "2026-11-20"], ["t": "Soon", "s": "S", "d": "2026-12-05"], ["t": "Old", "s": "S", "d": "2019-01-01"], ["t": "OldFound", "s": "S", "d": "2018-05-05"]]])
        let other = Performer(["id": "o", "name": "Other", "works": [["t": "NotFollowed", "s": "S", "d": "2026-11-21"]]])
        let works = groupWorks([fav, other])
        let log = [newsLogEntry(performerId: "f", work: ["t": "OldFound", "s": "S", "d": "2018-05-05"], now: now)]
        let n = newsFeed(works: works, lib: [fav, other], log: log, now: now)
        XCTAssertTrue(n.contains { $0.kind == .released && $0.title == "Recent" })
        XCTAssertTrue(n.contains { $0.kind == .upcoming && $0.title == "Soon" })
        XCTAssertTrue(n.contains { $0.kind == .found && $0.title == "OldFound" })
        XCTAssertTrue(n.contains { $0.kind == .birthday && $0.title == "Fav" })
        XCTAssertFalse(n.contains { $0.title == "Old" || $0.title == "NotFollowed" })
    }
}
