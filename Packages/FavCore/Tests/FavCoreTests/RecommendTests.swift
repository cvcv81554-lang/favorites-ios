import XCTest
@testable import FavCore

/// التوصيات الهجينة (الشبكة + الصفات)، تبريد التكرار، تحقق 18–21 من مصدرين، وانتهاء علامة «محجوب».
final class RecommendTests: XCTestCase {

    func testRepeatedCandidatesAndHiddenAliases() {
        let a = RecCand(id: "a", name: "Sample Person", birth: "1992-05-02")
        let b = RecCand(id: "tp:second", name: "Sample Person", birth: "1992-05-02")
        let other = RecCand(id: "other", name: "Sample Person", birth: "1994-02-04")
        XCTAssertEqual(rankRecs([a,b,other], []).count, 2)
        XCTAssertEqual(rankRecs([a,b,other], [], hidden: ["a"]).map(\.id), ["other"])
        XCTAssertTrue(rankRecs([RecCand(id: "missing", name: "Missing Date")], []).isEmpty)
    }

    func testPersonalizedPageRankDecaysWithDistance() {
        let adj: [String: [String: Double]] = ["a": ["b": 1], "b": ["a": 1, "c": 1], "c": ["b": 1]]
        let r = personalizedPageRank(adj, seeds: ["a": 1])
        // b عقدة وسطى (درجتها 2) فقد تفوق البذرة نفسها — المهم أن البعيد أقل من القريب
        XCTAssertGreaterThan(r["a"] ?? 0, r["c"] ?? 0)
        XCTAssertGreaterThan(r["b"] ?? 0, r["c"] ?? 0)
        XCTAssertGreaterThan(r["c"] ?? 0, 0)
        XCTAssertNil(r["d"])
        XCTAssertEqual(r.values.reduce(0, +), 1, accuracy: 0.01)   // لا تضيع الكتلة
    }

    func testGraphGivesSuggestionsWithoutAttributes() {
        // بلا أي بيانات صفات (ملف ذوق غير كافٍ) — قبل هذا كانت النتيجة صفرًا
        let fav = Performer(["birth": "1990-01-01", "id": .string("me1"), "name": .string("مفضلة"), "fav": .bool(true), "rating": .double(5), "stashIds": .array([.string("s1")])])
        var linked = RecCand(id: "c1", name: "مرتبطة", birth: "1995-01-01")
        linked.withSeeds = ["s1"]
        let loose = RecCand(id: "c2", name: "بعيدة", birth: "1995-01-01")
        let out = hybridRecommend(pool: [loose, linked], lib: [fav], works: [], feats: [:], profile: buildProfile([]))
        XCTAssertEqual(out.first?.id, "c1")
        XCTAssertGreaterThanOrEqual(out.first?.match ?? 0, minTasteMatch)
        XCTAssertLessThan(out.first { $0.id == "c2" }?.match ?? 0, 0)
    }

    func testHybridNeverIncludesMinorsOrLibrary() {
        let fav = Performer(["birth": "1990-01-01", "id": .string("me1"), "name": .string("مفضلة"), "fav": .bool(true), "stashIds": .array([.string("s1")])])
        var minor = RecCand(id: "m", name: "قاصر", birth: "2015-01-01"); minor.withSeeds = ["s1"]
        var dup = RecCand(id: "s1", name: "مفضلة", birth: "1995-01-01"); dup.withSeeds = ["s1"]
        let out = hybridRecommend(pool: [minor, dup], lib: [fav], works: [], feats: [:], profile: buildProfile([]))
        XCTAssertTrue(out.isEmpty)
    }

    func testCooldownSkipsIgnoredRepeats() {
        let now = 1_800_000_000.0
        let seen: [String: [String: Double]] = ["x": ["n": 3, "t": now - 3600], "y": ["n": 1, "t": now], "z": ["n": 5, "t": now - 20 * 86400], "w": ["n": 4, "t": now]]
        let c = cooledDown(seen, interacted: ["w"], now: now)
        XCTAssertEqual(c, ["x"])
    }

    func testBirthAgreement() {
        XCTAssertEqual(birthAgreement("2005-03-04", "2005-03-04T00:00:00"), true)
        XCTAssertEqual(birthAgreement("2005-03-04", "2004-03-04"), false)
        XCTAssertNil(birthAgreement("2005", "2005-03-04"))
        XCTAssertNil(birthAgreement("", "2005-03-04"))
    }

    func testBlockedHostIsRetriedLater() {
        let now = 1_800_000_000_000.0
        let fresh: [String: JSONValue] = ["cdn.example.com": .object(["ok": .bool(false), "t": .double(now - 60_000)])]
        let old: [String: JSONValue] = ["cdn.example.com": .object(["ok": .bool(false), "t": .double(now - 7 * 3_600_000)])]
        XCTAssertFalse(hostUsable(fresh, "https://cdn.example.com/a.mp4", now: now))
        XCTAssertTrue(hostUsable(old, "https://cdn.example.com/a.mp4", now: now))
        XCTAssertTrue(hostUsable([:], "https://cdn.example.com/a.mp4", now: now))
        let r = clearBlocked(fresh.merging(["ok.example.com": .object(["ok": .bool(true)])]) { a, _ in a })
        XCTAssertEqual(r.cleared, 1)
        XCTAssertEqual(Array(r.hosts.keys), ["ok.example.com"])
    }
}
