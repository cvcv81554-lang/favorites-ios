import XCTest
@testable import FavCore

/// اللي يربط قسم المشاهدة ببقية التطبيق والتلفزيون.
final class JoinTests: XCTestCase {
    func testDontSuggestTravelsBothWays() {
        var mine = Ignored(); mine.set("w:a", on: true, title: "A", now: 100)
        var d = SiteData()
        d.ignored = ["w:a": .init(on: false, ts: 200), "w:site:https://x/1": .init(on: true, ts: 50, title: "V")]
        let both = mine.merged(Ignored(marks: d.ignored))
        XCTAssertFalse(both.has("w:a"), "الأحدث من التلفزيون")
        XCTAssertEqual(both.entries["w:a"]?.title, "A")
        XCTAssertTrue(both.has("w:site:https://x/1"))
        XCTAssertEqual(both.merged(Ignored(marks: d.ignored)), both, "ما يدور")
    }

    func testIgnoredCardIsHiddenByAnyOfItsKeys() {
        var e = BrowseEntry(id: "item:1", title: "T"); e.itemKey = "1"; e.workKey = "w1"; e.performerIds = ["p1", "p2"]
        var i = Ignored(); XCTAssertFalse(i.hides(e))
        i.set("w:1", on: true); XCTAssertTrue(i.hides(e))
        i.set("w:1", on: false); i.set("p:p1", on: true); XCTAssertFalse(i.hides(e), "الثانية يبغاها")
        i.set("p:p2", on: true); XCTAssertTrue(i.hides(e))
        XCTAssertEqual(Ignored.card(e), "w:w1")
    }
}
