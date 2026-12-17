import XCTest
@testable import FavCore

/// تصفّح الأعمال: الأقسام، البحث، الفلاتر، الترتيب، التجميع، والأعمال القريبة.
final class WorksBrowseTests: XCTestCase {
    /// الأربعاء 10 يونيو 2026 (ظهرًا UTC حتى ما تأثر المنطقة الزمنية).
    let now: Date = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12))!
    }()

    func library() -> [FavCore.WorkGroup] {
        let fav = Performer(["id": "fav", "name": "Anna Fav", "fav": true, "works": [
            ["t": "Beach Day", "s": "Studio X", "d": "2026-06-08", "du": 30, "tg": ["Outdoor"], "is": "1"],
            ["t": "Night Out", "s": "Studio Y", "d": "2026-06-01", "du": 50, "w": 1, "wd": "2026-06-02", "r": 5, "is": "2"],
            ["t": "Coming Soon", "s": "Studio X", "d": "2026-06-15", "du": 20, "is": "3"],
        ]])
        let other = Performer(["id": "other", "name": "Bella Other", "aliases": "B. O.", "works": [
            ["t": "Studio Tour", "s": "studio x", "d": "2026-05-20", "du": 40, "tg": ["outdoor", "Tour"], "w": 1, "wd": "2026-05-21", "is": "4"],
            ["t": "Old One", "y": "2019", "q": 1, "fav": 1, "is": "5"],
        ]])
        return groupWorks([fav, other])
    }

    func titles(_ l: [FavCore.WorkGroup]) -> [String] { l.map(\.t) }

    func testShelvesAndCounts() {
        let b = WorkBrowser(library(), now: now)
        var f = WorkFilter()
        f.shelf = .latest
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Night Out", "Studio Tour", "Old One"])
        f.shelf = .upcoming
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Coming Soon"])
        f.shelf = .unseen
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Old One"])
        f.shelf = .fromFavs   // ما شفتها من مفضلاتي فقط
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day"])
        f.shelf = .toRate
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Studio Tour"])
        f.shelf = .queue
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Old One"])
        XCTAssertEqual(b.counts[.latest], 4)
        XCTAssertEqual(b.counts[.upcoming], 1)
        XCTAssertEqual(b.counts[.seen], 2)
        XCTAssertEqual(b.counts[.favorites], 1)
    }

    func testSearchFacetsAndLength() {
        let b = WorkBrowser(library(), now: now)
        var f = WorkFilter()
        f.query = "bella tour"   // كل الكلمات لازم تنوجد (ممثلة + عنوان)
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Studio Tour"])
        f.query = "b. o."        // الاسم الآخر
        XCTAssertEqual(b.run(f, now: now).items.count, 2)
        f.query = "2026-06"      // بداية التاريخ
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Night Out"])
        f.query = ""
        f.studio = "STUDIO X"    // بلا حالة أحرف
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Studio Tour"])
        f.studio = ""; f.tag = "outdoor"
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Studio Tour"])
        f.tag = ""; f.performerId = "fav"
        XCTAssertEqual(b.run(f, now: now).items.count, 2)
        f.performerId = ""; f.length = .long
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Night Out"])
        f.length = .short
        XCTAssertTrue(b.run(f, now: now).items.isEmpty)   // بلا مدة ما يدخل القصير
        XCTAssertEqual(b.studios.first?.count, 3)          // Studio X + studio x مدموجة
        XCTAssertEqual(b.tags.first?.count, 2)
        XCTAssertEqual(b.performers.first { $0.id == "fav" }?.count, 3)
    }

    func testSortKeepsOldMeaningsAndStability() {
        XCTAssertEqual(WorkSort(rawValue: 0), .smart)
        XCTAssertEqual(WorkSort(rawValue: 1), .myRating)
        XCTAssertEqual(WorkSort(rawValue: 2), .shortest)
        XCTAssertEqual(WorkSort(rawValue: 3), .longest)
        let b = WorkBrowser(library(), now: now)
        var f = WorkFilter()
        f.sort = .shortest
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Beach Day", "Studio Tour", "Night Out", "Old One"])   // بلا مدة آخر شي
        f.sort = .oldest
        XCTAssertEqual(titles(b.run(f, now: now).items).first, "Old One")
        f.sort = .myRating
        XCTAssertEqual(titles(b.run(f, now: now).items).first, "Night Out")
        f.shelf = .seen; f.sort = .smart
        XCTAssertEqual(titles(b.run(f, now: now).items), ["Night Out", "Studio Tour"])
    }

    func testWeekAndMonthSections() {
        let b = WorkBrowser(library(), now: now)
        var f = WorkFilter()
        f.grouping = .week
        let w = b.run(f, now: now).sections
        XCTAssertEqual(w.map(\.title).prefix(2), ["هالأسبوع", "الأسبوع الماضي"])
        XCTAssertEqual(w.last?.title, "بدون تاريخ")
        f.grouping = .month
        let m = b.run(f, now: now).sections
        XCTAssertEqual(m.map(\.title), ["هالشهر", "الشهر الماضي", "2019"])
        f.shelf = .upcoming; f.grouping = .week
        XCTAssertEqual(b.run(f, now: now).sections.first?.title, "الأسبوع الجاي")
        f.sort = .myRating   // ترتيب غير زمني ⇒ بلا تجميع
        XCTAssertEqual(b.run(f, now: now).sections.count, 1)
        let clipped = clipSections(w, to: 2)
        XCTAssertEqual(clipped.reduce(0) { $0 + $1.items.count }, 2)
    }

    func testDatesAndCountdown() {
        XCTAssertEqual(workDateLabel("2026-11-26"), "26 نوفمبر 2026")
        XCTAssertEqual(workDateLabel("2019"), "2019")
        XCTAssertEqual(daysUntilDate("2026-06-15", now: now), 5)
        XCTAssertNil(daysUntilDate("2026", now: now))
        XCTAssertEqual(countdownLabel(0), "ينزل اليوم")
        XCTAssertEqual(countdownLabel(1), "ينزل بكرة")
        XCTAssertEqual(countdownLabel(5), "بعد 5 أيام")
        XCTAssertEqual(countdownLabel(30), "بعد 30 يوم")
    }

    func testSimilarStudioAndPerPerformer() {
        let all = library()
        let beach = all.first { $0.t == "Beach Day" }!
        let sim = similarWorks(beach, in: all, now: now)
        XCTAssertEqual(sim.first?.t, "Night Out")                 // نفس الممثلة
        XCTAssertFalse(sim.contains { $0.t == "Coming Soon" })     // القادم ما يدخل
        XCTAssertFalse(sim.contains { $0.key == beach.key })
        let st = studioWorks(beach, in: all, excluding: Set(sim.map(\.key)))
        XCTAssertTrue(st.allSatisfy { $0.s.lowercased() == "studio x" && $0.key != beach.key })
        let per = worksPerPerformer(all, now: now)
        let fav = per.first { $0.id == "fav" }!
        XCTAssertEqual(fav.total, 2); XCTAssertEqual(fav.seen, 1); XCTAssertEqual(fav.unseen, 1)
    }
}
