import XCTest
@testable import FavCore

/// «اكتشف» v2: ملف الذوق الصريح (يحب / يقيّم أقل)، الترتيب بالأسباب، بوابة العمر، وقسم 18–21.
final class DiscoverTasteTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15

    func perf(_ id: String, rating: Double = 0, fav: Bool = false, birth: String = "1995-04-02", works: [JSONValue] = []) -> Performer {
        Performer(["id": .string(id), "name": .string("P \(id)"), "birth": .string(birth), "rating": .double(rating), "fav": .bool(fav), "works": .array(works)])
    }
    func blonde() -> Features { ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "height": .n(165)] }
    func brunette() -> Features { ["hair_color": .s("BRUNETTE"), "ethnicity": .s("LATIN"), "height": .n(176)] }

    func model() -> TasteModel {
        let lib = [perf("a", rating: 5), perf("b", rating: 5, fav: true), perf("c", rating: 4.5), perf("d", rating: 1.5), perf("e", rating: 2)]
        let feats: [String: Features] = ["a": blonde(), "b": blonde(), "c": blonde(), "d": brunette(), "e": brunette()]
        return buildTasteModel(TasteInputs(performers: lib, works: [], feats: feats, now: now))
    }

    func testLikesAndDislikesFromHighVsLowRatings() {
        let m = model()
        XCTAssertTrue(m.sufficient)
        XCTAssertGreaterThan(m.traits["hair_color=BLONDE"]?.weight ?? 0, 0.25)
        XCTAssertLessThan(m.traits["hair_color=BRUNETTE"]?.weight ?? 0, -0.15)
        XCTAssertTrue(m.likes.contains { $0.key == "hair_color=BLONDE" })
        XCTAssertTrue(m.dislikes.contains { $0.key == "hair_color=BRUNETTE" })
        XCTAssertEqual(m.topByField["hair_color"]?.key, "hair_color=BLONDE")
    }

    func testScoringPrefersTasteAndExplainsInGulfArabic() {
        let m = model()
        let a = RecCand(id: "x1", name: "Blonde One", birth: "1999-01-01")
        let b = RecCand(id: "x2", name: "Brunette One", birth: "1999-01-01")
        let feats: [String: Features] = ["x1": blonde(), "x2": brunette()]
        let out = discoverRank(pool: [b, a], lib: [], model: m, feats: feats, extra: [:], now: now)
        XCTAssertEqual(out.first?.id, "x1")
        let top = out.first!
        XCTAssertGreaterThan(top.match, out.last!.match)
        XCTAssertTrue(top.why.first?.hasPrefix("لأنك تحب") == true, "\(top.why)")
        XCTAssertTrue(top.why.joined().contains("الشقراوات"))
        XCTAssertTrue(out.last!.diff.contains { $0.contains("تقيّمها أقل") })
    }

    func testStudioReasonFromRatedWorks() {
        let w: [JSONValue] = (0..<4).map { i in .object(["t": .string("Scene \(i)"), "s": "Studio X", "r": .int(5), "w": .int(1), "d": .string("2024-01-0\(i + 1)")]) }
        let lib = [perf("a", rating: 4, works: w)]
        let m = buildTasteModel(TasteInputs(performers: lib, works: groupWorks(lib), feats: [:], now: now))
        XCTAssertGreaterThan(m.traits["st:studio x"]?.weight ?? 0, 0.3)
        let c = RecCand(id: "s1", name: "Studio Girl", birth: "1998-02-02")
        let s = discoverScore(c, feats: [:], extra: CandExtra(studios: ["Studio X"]), model: m, seeds: [:], now: now)
        XCTAssertTrue(s.why.first?.contains("تقيّم أعمال Studio X عالي") == true, "\(s.why)")
    }

    func testMinorsNeverCountOrAppear() {
        // ممثلة قاصر في المكتبة لا تدخل الذوق؛ مرشحة قاصر أو بلا تاريخ لا تظهر
        let lib = [perf("kid", rating: 5, birth: "2015-01-01")]
        let m = buildTasteModel(TasteInputs(performers: lib, works: [], feats: ["kid": blonde()], now: now))
        XCTAssertNil(m.signals["kid"])
        XCTAssertTrue(m.traits.isEmpty)
        let pool = [RecCand(id: "m", name: "Minor", birth: "2015-01-01"), RecCand(id: "u", name: "Unknown"), RecCand(id: "ok", name: "Adult", birth: "1996-06-06")]
        XCTAssertEqual(discoverRank(pool: pool, lib: [], model: model(), feats: [:], extra: [:], now: now).map(\.id), ["ok"])
    }

    func testYoungSectionNeedsFullDateAndAge18To21() {
        func scored(_ id: String, _ birth: String) -> Scored { Scored(c: RecCand(id: id, name: id, birth: birth), score: 0.5, confidence: 0.5, why: [], diff: []) }
        let l = [scored("20", "2006-06-01"), scored("18today", "2009-01-15"), scored("17", "2009-01-16"), scored("22", "2004-12-01"),
                 scored("yearOnly", "2006"), scored("month", "2006-05"), scored("none", ""), scored("bad", "2006-02-30")]
        XCTAssertEqual(discoverYoung(l, now: now).map(\.id), ["20", "18today"])
    }

    func testSkippedWatchesLowerAPerformer() {
        let lib = [perf("a", rating: 4)]
        let skip = (0..<3).map { i in TasteWatch(performerIds: ["a"], workKey: "k\(i)", pos: 30, len: 1800, done: false, updated: now.timeIntervalSince1970 - 86400) }
        let base = buildTasteModel(TasteInputs(performers: lib, works: [], feats: [:], now: now)).signals["a"] ?? 0
        let lowered = buildTasteModel(TasteInputs(performers: lib, works: [], feats: [:], history: skip, now: now)).signals["a"] ?? 0
        XCTAssertLessThan(lowered, base)
        XCTAssertFalse(TasteWatch(performerIds: [], workKey: nil, pos: 30, len: 1800, done: false, updated: now.timeIntervalSince1970).skipped(now: now.timeIntervalSince1970))
    }

    func testStashCandidateGate() {
        XCTAssertNil(discoverCandidate(["id": "1", "name": "A", "gender": "MALE", "birth_date": "1990-01-01"], lane: "x", now: now))
        XCTAssertNil(discoverCandidate(["id": "2", "name": "B", "gender": "FEMALE", "birth_date": "2012-01-01"], lane: "x", now: now))
        XCTAssertNil(discoverCandidate(["id": "3", "name": "C", "gender": "FEMALE"], lane: "x", now: now))
        XCTAssertNil(discoverCandidate(["id": "4", "name": "D", "gender": "FEMALE", "birth_date": "1995-01-01", "country": "JP"], lane: "x", now: now))
        XCTAssertNil(discoverCandidate(["id": "5", "name": "さくら", "gender": "FEMALE", "birth_date": "1995-01-01"], lane: "x", now: now))
        let ok = discoverCandidate(["id": "6", "name": "E", "gender": "FEMALE", "birth_date": "1995-01-01", "country": "CZ"], lane: "taste", now: now)
        XCTAssertEqual(ok?.lanes, ["taste"])
    }

    func testLanesUseWhitelistedFilters() {
        XCTAssertEqual(StashDB.youngCutoff(now), "2005-01-15")
        let lanes = StashDB.discoverLanes(model(), studioIds: ["st:bad": "x\"}){evil"], now: now)
        XCTAssertTrue(lanes.contains { $0.lane == "young" && $0.filter.contains("2005-01-15") })
        XCTAssertTrue(lanes.contains { $0.lane == "taste" && $0.filter.contains("hair_color:{value:BLONDE,modifier:EQUALS}") })
        XCTAssertFalse(lanes.contains { $0.filter.contains("evil") })
    }

    func testCandExtraReadsStudiosAndTags() {
        let a: JSONObject = ["studios": [["scene_count": 2, "studio": ["name": "Small"]], ["scene_count": 9, "studio": ["name": "Big"]]], "_tg": ["solo", "outdoor"], "career_end_year": 2020]
        let x = candExtraOf(a)
        XCTAssertEqual(x.studios, ["Big", "Small"])
        XCTAssertEqual(x.tags, ["solo", "outdoor"])
        XCTAssertEqual(x.careerEnd, 2020)
    }
}
