import XCTest
@testable import FavCore

final class SectionMapTests: XCTestCase {
    /// معرّفات محفوظة عند المستخدم (تثبيت في «المزيد»، تبويبات مخصّصة «sec:<id>») — لا يختفي ولا يتغيّر منها شيء.
    static let shipped = ["news", "calendar", "young", "countries", "cohorts", "tags", "studios", "fresh", "career", "records", "studioMonth", "debuts", "worldmap", "race", "guess", "dreams", "directors", "journey",
                          "gallery", "missed", "series", "movies", "top", "rating", "compare", "pairs", "bracket", "missing", "journal",
                          "watch", "tvsync", "reels", "social", "network", "stash", "sources", "faces", "taste", "intel", "stats", "recap",
                          "autobackup", "import", "export", "keys", "privacy", "appearance", "notify", "find", "tools", "review", "health", "srchealth", "diag", "rollback"]
    /// اللي انضافت بعدها لين نسخة 3.
    static let added = ["duel", "tiers", "quickrate", "lists", "smartlists", "wishlist", "random", "worklists", "evening", "achievements", "onthisday", "duplicates", "completeness", "care", "tabbar",
                        "starmap", "photosearch", "covers", "looks", "moments", "mostplayed", "reminders", "ignored", "addlink", "tvremote", "yearstory", "liststats", "changes", "history", "fx"]

    func testEverySectionHasExactlyOnePlace() {
        XCTAssertEqual(SectionMap.ids.count, Set(SectionMap.ids).count, "قسم مكرر في مكانين")
        XCTAssertEqual(Set(Self.shipped + Self.added).subtracting(SectionMap.ids), [], "قسم قديم بلا مكان")
        for id in SectionMap.ids { XCTAssertNotNil(SectionMap.shelf(id)) }
        XCTAssertEqual(SectionHome.allCases.flatMap { SectionMap.shelves($0) }.flatMap(\.ids).sorted(), SectionMap.ids.sorted())
    }

    func testMoreIsShortAndGroupsAreSmall() {
        XCTAssertLessThanOrEqual(SectionHub.allCases.count, 8)
        XCTAssertEqual(SectionHub.allCases.flatMap { SectionMap.shelves($0) }.map(\.id), SectionMap.shelves(.more).map(\.id), "صف في «المزيد» بلا صفحة")
        for h in SectionHub.allCases { XCTAssertFalse(SectionMap.shelves(h).isEmpty, h.title) }
        for s in SectionMap.shelves {
            XCTAssertFalse(s.rows.isEmpty, s.title)
            XCTAssertLessThanOrEqual(s.rows.count, SectionMap.maxRows, s.title)
        }
        XCTAssertEqual(Set(SectionMap.shelves.map(\.id)).count, SectionMap.shelves.count)
    }

    func testFamiliesAreWholeAndShownOnce() {
        let members = SectionMap.families.flatMap(\.ids)
        XCTAssertEqual(members.count, Set(members).count, "قسم في صفحتين")
        for f in SectionMap.families {
            XCTAssertTrue((2...SectionMap.maxRows).contains(f.tabs.count), f.title)
            XCTAssertEqual(Set(f.tabs.map(\.title)).count, f.tabs.count, f.title)
            XCTAssertEqual(SectionMap.shelves.filter { $0.rows.contains(f.id) }.count, 1, f.title)
            for id in f.ids.dropFirst() { XCTAssertFalse(SectionMap.shelves.contains { $0.rows.contains(id) }, "\(id) صف لحاله وهو تبويب") }
            for id in f.ids { XCTAssertEqual(SectionMap.family(id)?.id, f.id) }
        }
    }

    func testOldNamesStillFindTheirSections() {
        for (group, ids) in Array(SectionMap.formerGroups) + Array(SectionMap.formerShelves) {
            for id in ids { XCTAssertTrue(norm(SectionMap.searchWords(id)).contains(norm(group)), "\(group) لا يجد \(id)") }
        }
        XCTAssertEqual(Set(SectionMap.formerGroups.values.flatMap { $0 }), Set(Self.shipped))
        XCTAssertEqual(Set(SectionMap.formerTitles.keys).subtracting(SectionMap.ids), [])
        for (id, old) in SectionMap.formerTitles { XCTAssertTrue(norm(SectionMap.searchWords(id)).contains(norm(old)), old) }
    }

    func testCardMenuOrder() {
        XCTAssertEqual(CardAction.groups.flatMap { $0 }.count, CardAction.allCases.count)
        XCTAssertEqual(Set(CardAction.groups.flatMap { $0 }), Set(CardAction.allCases))
        for g in CardAction.groups { XCTAssertLessThanOrEqual(g.count, SectionMap.maxRows) }
        XCTAssertEqual(CardAction.layout([.hide, .seen, .play, .queue]), [[.play], [.queue, .seen], [.hide]])
        XCTAssertEqual(CardAction.layout(Set(CardAction.allCases)).last?.last, .hide)
    }

    /// سطور التقييم. نفسها في التلفزيون (MenusTest.ratingLines).
    func testRatingLines() {
        XCTAssertEqual(RateRow.shown(.sheet, seen: false, rated: false, hasWork: true), [.stars, .when, .fx, .redo])
        XCTAssertEqual(RateRow.shown(.sheet, seen: true, rated: true, hasWork: true), [.stars, .fx, .redo])
        XCTAssertEqual(RateRow.shown(.sheet, seen: true, rated: true, hasWork: true, cast: 2, more: true), RateRow.allCases)
        XCTAssertEqual(RateRow.shown(.sheet, seen: true, rated: true, hasWork: false, more: true), [.stars, .when, .fx, .redo, .heat, .like])
        XCTAssertEqual(RateRow.shown(.player, seen: true, rated: false, hasWork: true), [.stars, .fx, .redo])   // المشغّل علّمه اليوم
        XCTAssertEqual(RateRow.shown(.player, seen: true, rated: false, hasWork: true, cast: 3, more: true), [.stars, .fx, .redo, .heat, .like, .her])
        XCTAssertEqual(RateRow.shown(.page, seen: false, rated: true, hasWork: true), [.stars, .when, .fx, .redo])
        XCTAssertEqual(RateRow.shown(.session, seen: true, rated: false, hasWork: true), [.stars, .fx, .redo])
        XCTAssertEqual(LikeChoice.all(tags: ["A", "B", "C", "D"], had: ["#D", "her"]).map(\.id), ["her", "perf", "story", "photo", "#A", "#B", "#C", "#D"])
    }

    func testReorderShownKeepsHiddenPlaces() {
        XCTAssertEqual(reorderShown(["a", "b", "c", "d", "e"], shown: ["e", "a", "c"]), ["e", "b", "a", "d", "c"])
        XCTAssertEqual(reorderShown([1, 2, 3], shown: []), [1, 2, 3])
    }
}
