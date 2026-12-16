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

    /// ذوق متنوع (لا صفة تتجاوز النصف): من تطابق الصفات الغالبة يجب أن تبلغ 70٪، والمخالفة لا.
    func testDiverseTasteCanStillReach70() {
        let hair = ["BLONDE", "BLONDE", "BRUNETTE", "BRUNETTE", "BLACK", "RED"], eth = ["CAUCASIAN", "CAUCASIAN", "CAUCASIAN", "LATIN", "LATIN", "ASIAN"]
        let f: [Features] = (0..<6).map { i in ["hair_color": .s(hair[i]), "ethnicity": .s(eth[i]), "country": .s(i % 2 == 0 ? "US" : "CZ"), "height": .n(160 + Double(i))] }
        let p = buildProfile(f)
        let top = tasteMatch(similarity(p, ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "country": .s("US"), "height": .n(162)]))
        XCTAssertGreaterThanOrEqual(top, minTasteMatch)
        let off = tasteMatch(similarity(p, ["hair_color": .s("GRAY"), "ethnicity": .s("INDIAN"), "country": .s("JP"), "height": .n(185)]))
        XCTAssertLessThan(off, 0.5)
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

    func testProfileChangesMakeNews() {
        let old = profileSnapshot(["name": "Ana", "aliases": ["Ana B"], "hair_color": "BROWN", "career_start_year": 2018, "tattoos": [], "piercings": [["location": "ear"]]], images: 4)
        let new = profileSnapshot(["name": "Ana", "aliases": ["Ana B", "Annie"], "hair_color": "BLONDE", "career_start_year": 2018, "career_end_year": 2025,
                                   "tattoos": [["location": "arm"]], "piercings": [["location": "ear"]]], images: 7)
        let ch = profileChanges(old: old, new: new).map(\.1)
        XCTAssertTrue(ch.contains { $0.contains("اعتزال") })
        XCTAssertTrue(ch.contains { $0.contains("Annie") })
        XCTAssertTrue(ch.contains { $0.contains("شعر") })
        XCTAssertTrue(ch.contains { $0.contains("وشم") })
        XCTAssertTrue(ch.contains { $0.contains("3 صورة") })
        // بيانات ناقصة في الجديدة ليست خبرًا
        XCTAssertTrue(profileChanges(old: old, new: profileSnapshot(["name": "Ana"], images: 0)).isEmpty)
        XCTAssertEqual(worksMilestone(before: 95, after: 103), 100)
        XCTAssertNil(worksMilestone(before: 101, after: 120))
    }

    func testNewsFeedIsInfoOnly() {
        let fav = Performer(["id": "f", "name": "Fav", "fav": true, "birth": "1995-11-26", "works": [["t": "Recent", "s": "S", "d": "2026-11-20"]]])
        let other = Performer(["id": "o", "name": "Other"])
        let log = [newsLogEntry(performerId: "f", kind: .career, text: "أعلنت اعتزالها (2026)", now: now),
                   newsLogEntry(performerId: "o", kind: .look, text: "وشم جديد", now: now)]
        let release = newsLogEntry(performerId: "f", kind: .press, text: "Recent new scene", now: now)
        let interview = newsLogEntry(performerId: "f", kind: .press, text: "Recent interview", now: now, category: "interview")
        let n = newsFeed(lib: [fav, other], log: log + [release], now: now)
        XCTAssertEqual(newsFeed(lib: [fav], log: [interview, interview], now: now).filter { $0.kind == .press }.count, 1)
        XCTAssertTrue(n.contains { $0.kind == .career && $0.performerId == "f" })
        XCTAssertTrue(n.contains { $0.kind == .birthday && $0.performerId == "f" })
        XCTAssertFalse(n.contains { $0.performerId == "o" })          // لا تتابعها
        XCTAssertFalse(n.contains { $0.text.contains("Recent") })     // لا أعمال
    }
}
