import XCTest
@testable import FavCore

/// نظام التقييم 2.0 — المرحلة الأولى: الحساب، الطريقة الوحدة، السجل، التراجع، التلفزيون، الأعمال بأنصاف، العمر وقت التصوير.
final class RatingTests: XCTestCase {
    let t0: Int64 = 1_700_000_000_000
    func perf(_ extra: JSONObject = [:]) -> Performer {
        var r: JSONObject = ["id": "p1", "name": "Ana", "birth": "1995-04-10"]
        for (k, v) in extra { r[k] = v }
        return Performer(r)
    }

    // MARK: الحساب
    func testMeanIgnoresUnratedAndHalfStars() {
        let r = applyRatings(criteria: ["beauty": 5, "charisma": 4, "perf": 0], body: [:])
        XCTAssertEqual(r.criteria.count, 2)
        XCTAssertEqual(r.rating, 4.5)
    }
    func testBodyIsMeanOfDetailsAndCountedOnce() {
        // تفاصيل الجسم 4 و5 ⇒ الجسم 4.5، والتقييم = متوسط (5، 4.5) = 4.75 ⇒ 5 (نص نجمة)
        let r = applyRatings(criteria: ["beauty": 5, "body": 1], body: ["face": 4, "legs": 5])
        XCTAssertEqual(r.criteria["body"], 4.5)
        XCTAssertEqual(r.criteria.count, 2)
        XCTAssertEqual(r.rating, 5)
    }
    func testZeroBodyDetailIsNotCounted() {
        let r = applyRatings(criteria: ["beauty": 4], body: ["face": 4, "hair": 0])
        XCTAssertEqual(r.criteria["body"], 4)
    }

    // MARK: الطريقة الوحدة
    func testQuickKeepsCriteriaAndMarksManual() {
        let p = perf(["rating": 4, "criteria": ["beauty": 4, "perf": 4]])
        let n = rate(p, RatingChange(rating: 5), source: .quick, now: t0)
        XCTAssertEqual(n.rating, 5)
        XCTAssertEqual(n.criteriaValues, ["beauty": 4, "perf": 4])
        XCTAssertTrue(n.ratingIsManual)
        XCTAssertEqual(n.ratingUpdated, t0)
        // تفصيلي يرجعه للحساب
        let d = rate(n, RatingChange(criteria: ["beauty": 5, "perf": 4]), source: .detail, now: t0 + 1)
        XCTAssertEqual(d.rating, 4.5)
        XCTAssertFalse(d.ratingIsManual)
    }
    func testLegacyRatingIsNeverRecomputed() {
        // سجل قديم: تقييمه 4.5 ومتوسط معاييره 4 — ما يتغير شي لين يتغير معيار
        let p = perf(["rating": 4.5, "criteria": ["beauty": 4, "perf": 4]])
        XCTAssertEqual(rate(p, RatingChange(rating: 4.5), source: .quick, now: t0), p)
        XCTAssertEqual(p.criteriaMean, 4)
        XCTAssertEqual(p.rating, 4.5)
    }
    func testClearingAllCriteriaKeepsEarlierQuickRating() {
        let p = perf(["rating": 4, "updated": .int(t0 - 1000)])
        let a = rate(p, RatingChange(criteria: ["beauty": 3]), source: .detail, now: t0)
        XCTAssertEqual(a.rating, 3)
        let b = rate(a, RatingChange(criteria: [:]), source: .detail, now: t0 + 1000)
        XCTAssertEqual(b.rating, 4)   // رجع التقييم السريع اللي كان، مو «بدون تقييم»
        XCTAssertTrue(b.criteriaValues.isEmpty)
    }
    func testQuickRatingsAreSeparateUndoSteps() {
        let p = perf(["rating": 4, "updated": .int(t0 - 1000)])
        let a = rate(p, RatingChange(rating: 3), source: .quick, now: t0)
        let b = rate(a, RatingChange(rating: 2), source: .quick, now: t0 + 60_000)
        XCTAssertEqual(undoRating(b, now: t0 + 70_000)?.rating, 3)
    }
    func testNoChangeReturnsSameRecord() {
        let p = perf(["rating": 4])
        XCTAssertEqual(rate(p, RatingChange(rating: 4), source: .quick, now: t0), p)
    }
    func testHalfStarAndClamp() {
        let p = perf()
        XCTAssertEqual(rate(p, RatingChange(rating: 3.3), source: .quick, now: t0).rating, 3.5)
        XCTAssertEqual(rate(p, RatingChange(rating: 9), source: .quick, now: t0).rating, 5)
        XCTAssertEqual(rate(p, RatingChange(criteria: ["beauty": 7]), source: .detail, now: t0).criteriaValues["beauty"], 5)
    }
    func testTierOnlySetWhenEmpty() {
        XCTAssertEqual(rate(perf(), RatingChange(rating: 5), source: .quick, now: t0).tier, "S")
        XCTAssertEqual(rate(perf(["tier": "B"]), RatingChange(rating: 5), source: .quick, now: t0).tier, "B")
    }
    func testNotesPerCriterion() {
        let n = rate(perf(), RatingChange(criteria: ["beauty": 4], notes: ["beauty": " حلوة ", "perf": ""]), source: .detail, now: t0)
        XCTAssertEqual(n.criterionNotes, ["beauty": "حلوة"])
    }
    func testRatedCriteriaCountDoesNotDoubleCountBody() {
        let n = rate(perf(), RatingChange(criteria: ["beauty": 4], body: ["face": 4, "legs": 3]), source: .detail, now: t0)
        XCTAssertEqual(n.ratedCriteriaCount, 4)   // الجمال + الجسم (متوسط التفاصيل) + تفصيلين — والتقييم العام يحسبها مرة وحدة
        XCTAssertEqual(n.rating, 4)               // متوسط (4، 3.5) = 3.75 ⇒ 4
    }

    // MARK: السجل
    func testHistoryKeepsBaseAndCoalesces() {
        let p = perf(["rating": 3, "updated": .int(t0 - 1000)])
        var n = rate(p, RatingChange(criteria: ["beauty": 4]), source: .detail, now: t0)
        XCTAssertEqual(n.ratingHistory.map(\.source), [.base, .detail])
        XCTAssertEqual(n.ratingHistory.first?.rating, 3)
        n = rate(n, RatingChange(criteria: ["beauty": 5]), source: .detail, now: t0 + 60_000)   // نفس الجلسة ⇒ نفس السطر
        XCTAssertEqual(n.ratingHistory.count, 2)
        XCTAssertEqual(n.ratingHistory.last?.criteria["beauty"], 5)
        n = rate(n, RatingChange(criteria: ["beauty": 3]), source: .detail, now: t0 + ratingCoalesceMs + 120_000)
        XCTAssertEqual(n.ratingHistory.count, 3)
    }
    func testHistoryCap() {
        var p = perf()
        for i in 0..<80 { p = rate(p, RatingChange(rating: Double(i % 2 == 0 ? 3 : 4)), source: .quick, now: t0 + Int64(i) * ratingCoalesceMs * 2) }
        XCTAssertEqual(p.ratingHistory.count, ratingHistoryCap)
    }
    func testUndoAndRestore() {
        let p = perf(["rating": 3, "updated": .int(t0 - 1000)])
        let n = rate(p, RatingChange(rating: 5), source: .quick, now: t0)
        let u = undoRating(n, now: t0 + 1)!
        XCTAssertEqual(u.rating, 3)
        XCTAssertEqual(u.ratingHistory.count, 1)
        // من بدون تقييم: التراجع يمسحه
        let fresh = rate(perf(), RatingChange(rating: 4), source: .quick, now: t0)
        XCTAssertEqual(undoRating(fresh, now: t0 + 1)?.rating, 0)
        XCTAssertNil(undoRating(perf()))
        // الاستعادة ترجع القيم بالضبط (حتى التقييم اليدوي)
        let base = n.ratingHistory.first!
        let r = restoreRating(n, base, now: t0 + 2)
        XCTAssertEqual(r.rating, 3)
        XCTAssertEqual(r.ratingHistory.last?.source, .restore)
        XCTAssertEqual(r.ratingHistory.count, 3)
    }
    func testMostChangedCriteria() {
        var p = perf()
        p = rate(p, RatingChange(criteria: ["beauty": 3, "perf": 4]), source: .detail, now: t0)
        p = rate(p, RatingChange(criteria: ["beauty": 4, "perf": 4]), source: .detail, now: t0 + ratingCoalesceMs * 2)
        p = rate(p, RatingChange(criteria: ["beauty": 5, "perf": 4]), source: .detail, now: t0 + ratingCoalesceMs * 4)
        XCTAssertEqual(mostChangedCriteria(p.ratingHistory).first?.key, "beauty")
    }

    // MARK: التلفزيون
    func testTVEditOlderThanPhoneIsIgnored() {
        let phone = rate(perf(), RatingChange(rating: 5), source: .quick, now: t0)
        XCTAssertNil(rateFromTV(phone, rating: 2, ts: t0 - 10, now: t0 + 5))
        let tv = rateFromTV(phone, rating: 3, ts: t0 + 10, now: t0 + 5)
        XCTAssertEqual(tv?.rating, 3)
        XCTAssertEqual(tv?.ratingHistory.last?.source, .tv)
        // سجل قديم بدون وقت تقييم: تعديل التلفزيون ينطبق
        XCTAssertEqual(rateFromTV(perf(["rating": 4]), rating: 4.5, ts: t0)?.rating, 4.5)
    }

    // MARK: دمج المكرر
    func testMergeTakesRatingAndCriteriaFromSameRecord() {
        let a = rate(perf(["id": "a"]), RatingChange(criteria: ["beauty": 4]), source: .detail, now: t0)
        let b = Performer(["id": "b", "name": "Ana", "birth": "1995-04-10", "rating": 5])
        let m = mergePerformers(a, b)!
        XCTAssertEqual(m.rating, 4)
        XCTAssertEqual(m.criteriaValues, ["beauty": 4])
    }

    // MARK: الأعمال بأنصاف النجوم
    func testWorkHalfStars() {
        XCTAssertEqual(workRating(["r": 3.5]), 3.5)
        XCTAssertEqual(workRating(["r": 4]), 4)
        XCTAssertEqual(workRatingJSON(4), .int(4))
        XCTAssertEqual(workRatingJSON(3.5), .double(3.5))
        XCTAssertNil(workRatingJSON(0))
        let p = Performer(["id": "p", "name": "A", "birth": "1990-01-01", "works": [["t": "W", "s": "S", "r": 3.5, "w": 1]]])
        let g = groupWorks([p]).first!
        XCTAssertEqual(g.stars, 3.5)
        XCTAssertEqual(g.r, 4)   // للمقارنات القديمة
        var old = FavCore.WorkGroup(key: "x"); old.r = 5
        XCTAssertEqual(old.stars, 5)
    }

    // MARK: العمر وقت التصوير
    func testAdultAtCapture() {
        let b = "2000-06-15"
        XCTAssertTrue(adultAtCapture(birth: b, date: "2018-06-15"))
        XCTAssertFalse(adultAtCapture(birth: b, date: "2018-06-14"))
        XCTAssertFalse(adultAtCapture(birth: b, date: "2018"))        // أسوأ حالة: 1 يناير
        XCTAssertTrue(adultAtCapture(birth: b, date: "2019"))
        XCTAssertFalse(adultAtCapture(birth: b, date: "2018-05"))
        XCTAssertTrue(adultAtCapture(birth: b, date: "2018-07"))
        XCTAssertFalse(adultAtCapture(birth: "2000", date: "2025-01-01"))   // بدون ميلاد كامل
        XCTAssertFalse(adultAtCapture(birth: b, date: ""))
        XCTAssertTrue(adultAtCapture(birth: b, date: "", careerStart: 2019))
        XCTAssertFalse(adultAtCapture(birth: b, date: "", careerStart: 2018))
    }

    // MARK: النسخ الاحتياطي
    func testBackupKVRoundTripAndMerge() throws {
        let p = rate(perf(), RatingChange(criteria: ["beauty": 4], notes: ["beauty": "x"]), source: .detail, now: t0)
        let text = try Backup.export([p], lists: [], wlists: [], prefs: [:], kv: ["my_rank": ["p1"], "rt_cmp": [["id": "c1"]], "secret": "no"]) { _ in nil }
        let f = try Backup.parse(text)
        XCTAssertEqual(f.kv["my_rank"], ["p1"])
        XCTAssertNil(f.kv["secret"])
        let back = Performer(f.items[0])
        XCTAssertEqual(back.ratingHistory.count, 1)
        XCTAssertEqual(back.criterionNotes, ["beauty": "x"])
        let m = Backup.mergeKV(["my_rank": ["a"], "rt_cmp": [["id": "c0"]]], f.kv)
        XCTAssertNil(m["my_rank"])                       // الموجود ما يتغطى
        XCTAssertEqual(m["rt_cmp"]?.array?.count, 2)     // المقارنات تتجمع
    }
}
