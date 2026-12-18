import XCTest
@testable import FavCore

/// نظام التقييم 2.0 — الثقة، المقارنات (Bradley-Terry والتناقض)، الفترات، تحليلات الأعمال، المراجعة، الجلسات، الإحصائيات، حمض الذوق.
final class RatingInsightsTests: XCTestCase {
    let now: Int64 = 1_800_000_000_000
    func p(_ id: String, _ r: Double, _ extra: JSONObject = [:]) -> Performer {
        var x: JSONObject = ["id": .string(id), "name": .string(id), "birth": "1995-05-05"]
        if r > 0 { x["rating"] = .double(r) }
        for (k, v) in extra { x[k] = v }
        return Performer(x)
    }
    func cmp(_ a: String, _ b: String, _ r: CompareResult, k: String = "all", i: Int) -> Comparison {
        Comparison(id: "c\(i)", a: a, b: b, k: k, r: r, t: Int64(i))
    }

    // MARK: الثقة
    func testConfidenceGrowsWithDataAndExplains() {
        let starsOnly = p("a", 4, ["ratingUpdated": .int(now - 86_400_000)])
        let c1 = ratingConfidenceScore(starsOnly, works: [], comparisons: 0, contradiction: false, now: now)
        XCTAssertLessThan(c1.score, 40)
        XCTAssertTrue(c1.reasons.contains { $0.contains("بالنجوم بس") })
        var full = starsOnly
        full = rate(full, RatingChange(criteria: Dictionary(uniqueKeysWithValues: Performer.criteria.map { ($0.0, 4.0) }),
                                      body: Dictionary(uniqueKeysWithValues: Performer.bodyDetails.map { ($0.0, 4.0) })), source: .detail, now: now)
        let c2 = ratingConfidenceScore(full, works: [], comparisons: 6, contradiction: false, now: now)
        XCTAssertGreaterThan(c2.score, c1.score)
        XCTAssertFalse(c2.reasons.contains { $0.contains("معايير ما قيّمتها") })
        let c3 = ratingConfidenceScore(full, works: [], comparisons: 6, contradiction: true, now: now)
        XCTAssertEqual(c3.score, c2.score - 15)
        XCTAssertEqual(ratingConfidenceScore(p("z", 0), works: [], comparisons: 0, contradiction: false).score, 0)
        XCTAssertEqual(RatingConfidence(score: 92, reasons: []).level, "عالية جدًا")
        XCTAssertEqual(RatingConfidence(score: 20, reasons: []).level, "تحتاج تقييم")
    }

    // MARK: المقارنات
    func testBradleyTerryOrderAndIndependence() {
        var l: [Comparison] = []
        var i = 0
        // a > b > c بوضوح
        for _ in 0..<4 { l.append(cmp("a", "b", .a, i: i)); i += 1; l.append(cmp("b", "c", .a, i: i)); i += 1; l.append(cmp("a", "c", .a, i: i)); i += 1 }
        l.append(cmp("a", "c", .unsure, i: 99))
        let s = bradleyTerry(l)
        XCTAssertGreaterThan(s["a"]!, s["b"]!)
        XCTAssertGreaterThan(s["b"]!, s["c"]!)
        // نفس السجل بترتيب مختلف ⇒ نفس النتيجة
        let s2 = bradleyTerry(l.reversed())
        for k in ["a", "b", "c"] { XCTAssertEqual(s[k]!, s2[k]!, accuracy: 1e-6) }
        // معيار ثاني مستقل
        XCTAssertTrue(bradleyTerry(l, criterion: "beauty").isEmpty)
        // التعادل
        let t = bradleyTerry([cmp("x", "y", .tie, i: 1)])
        XCTAssertEqual(t["x"]!, t["y"]!, accuracy: 1e-6)
    }
    func testContradiction() {
        // a بخمس نجوم تخسر 3 مرات قدام ممثلات بـ 3
        let ratings = ["a": 5.0, "b": 3.0, "c": 3.0, "d": 3.0]
        let l = [cmp("a", "b", .b, i: 1), cmp("c", "a", .a, i: 2), cmp("a", "d", .b, i: 3), cmp("a", "b", .a, i: 4)]
        let c = contradictions(l, ratings: ratings)
        XCTAssertEqual(c["a"]?.direction, 1)
        XCTAssertEqual(c["a"]?.count, 3)
        XCTAssertNil(contradictions(Array(l.prefix(2)), ratings: ratings)["a"])   // أقل من 3
    }
    func testPickPairAvoidsRepeatAndRespectsMode() {
        var rng = SystemRandomNumberGenerator()
        let pool = [p("a", 4, ["fav": true]), p("b", 4.5, ["fav": true]), p("c", 2), p("d", 0)]
        for _ in 0..<20 {
            guard let pair = pickComparePair(pool, mode: .favorites, history: [], using: &rng) else { return XCTFail() }
            XCTAssertTrue(pair.0.fav && pair.1.fav)
        }
        XCTAssertNil(pickComparePair(pool, mode: .favorites, history: [cmp("a", "b", .a, i: 1)], using: &rng))
        XCTAssertNil(pickComparePair([p("x", 3)], mode: .general, history: [], using: &rng))
    }
    func testComparisonJSON() {
        let c = cmp("a", "b", .tie, k: "face", i: 7)
        XCTAssertEqual(comparisons(.array([c.json])), [c])
    }

    // MARK: الفترات
    func testErasNeedAdultYears() {
        let x = p("a", 4)   // مواليد 1995-05-05 ⇒ أول سنة كاملة 2014
        XCTAssertEqual(x.firstAdultYear, 2014)
        XCTAssertNil(setEra(x, EraRating(from: 2013, to: 2015, rating: 4, t: now)))
        let y = setEra(x, EraRating(from: 2018, to: 2020, rating: 4.2, t: now))!
        let z = setEra(y, EraRating(from: 2021, to: 2023, rating: 5, t: now))!
        XCTAssertEqual(z.eras.map(\.rating), [4, 5])
        XCTAssertEqual(bestEra(z.eras)?.label, "2021–2023")
        XCTAssertEqual(setEra(z, EraRating(from: 2021, to: 2023, rating: 0, t: now))!.eras.count, 1)   // صفر = حذف
        XCTAssertNil(p("b", 4, ["birth": "1995"]).firstAdultYear)
    }

    // MARK: تحليلات الأعمال والمراجعة
    func works(_ pid: String, _ rs: [Double], studio: String = "S") -> [FavCore.WorkGroup] {
        let who = p(pid, 4)
        return rs.enumerated().map { i, r in var g = FavCore.WorkGroup(key: "w\(i)"); g.rx = r; g.r = Int(r.rounded()); g.seen = true; g.s = studio; g.d = "20\(10 + i)-01-01"; g.who = [who]; return g }
    }
    func testWorksAnalytics() {
        let a = worksAnalytics("a", works("a", [5, 4.5, 2, 4]))
        XCTAssertEqual(a.rated, 4)
        XCTAssertEqual(a.average, 3.875, accuracy: 1e-9)
        XCTAssertEqual(a.likedShare, 0.75, accuracy: 1e-9)
        XCTAssertEqual(a.best.first?.stars, 5)
        XCTAssertEqual(a.worst.first?.stars, 2)
        XCTAssertEqual(a.studios.first?.name, "S")
        XCTAssertEqual(worksAnalytics("a", []).consistency, "بيانات قليلة")
    }
    func testReviewSuggestions() {
        let old = p("a", 5, ["ratingUpdated": .int(now - 400 * 86_400_000), "stashIds": ["s1"], "criteria": ["beauty": 5]])
        let ws = works("a", [2, 2.5, 3])
        let conf = ratingConfidenceScore(old, works: ws, comparisons: 0, contradiction: false, now: now)
        let r = reviewSuggestions(old, works: ws, confidence: conf, contradiction: nil, now: now).map(\.key)
        XCTAssertTrue(r.contains("incomplete"))
        XCTAssertTrue(r.contains("old"))
        XCTAssertTrue(r.contains("worksgap"))
        XCTAssertTrue(reviewSuggestions(p("b", 0), works: [], confidence: conf, contradiction: nil).isEmpty)
    }

    // MARK: الجلسات
    func testSessions() {
        var rng = SystemRandomNumberGenerator()
        let lib = [p("a", 0), p("b", 4), p("c", 4, ["criteria": ["beauty": 4]]), p("d", 0, ["fav": true])]
        XCTAssertEqual(Set(buildSession(.unrated, lib: lib, count: 10, using: &rng)), ["a", "d"])
        XCTAssertEqual(buildSession(.unrated, lib: lib, count: 1, using: &rng).count, 1)
        XCTAssertEqual(buildSession(.incomplete, lib: lib, count: 10, using: &rng), ["c"])
        XCTAssertEqual(buildSession(.favorites, lib: lib, count: 10, using: &rng), ["d"])
        XCTAssertEqual(buildSession(.criterion, lib: lib, count: 10, criterion: "beauty", using: &rng).first, "b")   // اللي ما قيّمت معيارها أول
        var s = RatingSession(id: "s", kind: .criterion, ids: ["a", "b"], criterion: "face", started: now); s.index = 1; s.done = ["a"]
        XCTAssertEqual(RatingSession(json: s.json), s)
        XCTAssertEqual(s.title, "معيار: الوجه")
    }

    // MARK: الإحصائيات وحمض الذوق
    func testStatsAndInfluence() {
        var lib: [Performer] = []
        for i in 0..<8 {
            let v = Double(1 + i % 5)
            lib.append(rate(p("p\(i)", 0), RatingChange(criteria: ["beauty": v, "perf": 3]), source: .detail, now: now))
        }
        let s = ratingStats(lib)
        XCTAssertEqual(s.rated, 8)
        XCTAssertEqual(s.criterionCount["beauty"], 8)
        XCTAssertEqual(s.distribution.values.reduce(0, +), 8)
        let inf = criteriaInfluence(lib)
        XCTAssertEqual(inf.first?.key, "beauty")   // الجمال يحرّك التقييم، الأداء ثابت
        XCTAssertFalse(inf.contains { $0.key == "perf" })   // بدون تباين ما ينحسب
        let sim = similarByRatings(rate(p("x", 0), RatingChange(criteria: ["beauty": 3, "perf": 3, "charisma": 3, "body": 3]), source: .detail, now: now),
                                   lib.map { rate($0, RatingChange(criteria: ["beauty": criterionValue($0, "beauty"), "perf": 3, "charisma": 3, "body": 3]), source: .detail, now: now) })
        XCTAssertEqual(sim.first?.distance, 0)
    }
}
