import XCTest
@testable import FavCore

/// تواريخ «ما نعرف»: 1 يناير للميلاد، و1970-01-01 للأعمال.
final class RealDatesTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-28T06:00:00Z")!
    func testPlaceholderDates() {
        func p(_ id: String, _ birth: String, _ works: [JSONValue]) -> Performer { Performer(["id": .string(id), "name": .string(id), "birth": .string(birth), "fav": true, "works": .array(works)]) }
        let year = p("y", "1999-01-01", [["t": "A", "d": "1970-01-01", "y": "1970"], ["t": "B", "d": "2020-12-30"]])
        let real = p("r", "1998-12-31", [["t": "C", "d": "2010-12-30"], ["t": "D", "d": "2021-06-01"]])
        XCTAssertEqual(upcomingBirthdays([year, real], days: 14, now: now).map(\.0.id), ["r"])
        let m = memories([year, real], now: now)
        XCTAssertEqual(m.map(\.p.id), ["y"], "1970 ما تنحسب، وعمل قبل 18 ما ينحسب")
        XCTAssertEqual(m.first?.text, "6 سنوات على أول عمل لها")
        XCTAssertNil(year.works[0]["d"]); XCTAssertNil(year.works[0]["y"])
        XCTAssertEqual(yearsWord(57), "57 سنة")
    }
    func testAboutText() {
        XCTAssertEqual(CaptionPrompt.goodAbout("<think>x</think> زوجان يستقبلان  صديقة قديمة في بيتهما."), "زوجان يستقبلان صديقة قديمة في بيتهما.")
        XCTAssertEqual(CaptionPrompt.goodAbout("I can't help with that request, sorry."), "")
        XCTAssertLessThan(CaptionPrompt.dialogue(Array(repeating: String(repeating: "ا", count: 40), count: 1000)).count, 9000)
        XCTAssertEqual(CaptionPrompt.dialogue(["أ", "ب"]), "أ\nب")
    }
    func testJanuaryFirstIsTheYearOnly() {
        XCTAssertTrue(minorRec(["birth": "2008-01-01"], now: now)); XCTAssertFalse(adultOk(["birth": "2008-01-01"], now: now))
        XCTAssertFalse(minorRec(["birth": "2007-01-01"], now: now)); XCTAssertFalse(minorRec(["birth": "2008-01-02"], now: now))
        let p = Performer(["id": "a", "name": "Ana Vale", "birth": "1999-01-01"])
        XCTAssertTrue(recordVerdict(p, name: "Ana Vale", aliases: "", birth: "1999-05-06", now: now).ok)
        XCTAssertFalse(recordVerdict(p, name: "Ana Vale", aliases: "", birth: "1998-05-06", now: now).ok)
    }
}
