import XCTest
@testable import FavCore

final class SectionsTests: XCTestCase {
    func testPairings() {
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "A", "fav": true, "works": [["t": "W1", "s": "S", "r": 5, "w": 1], ["t": "W2", "s": "S", "r": 3]]])
        let b = Performer(["birth": "1990-01-01", "id": "b", "name": "B", "works": [["t": "W1", "s": "S"], ["t": "W2", "s": "S"]]])
        let c = Performer(["birth": "1990-01-01", "id": "c", "name": "C", "works": [["t": "W2", "s": "S"]]])
        let p = pairings(groupWorks([a, b, c]))
        XCTAssertEqual(p.first?.count, 2)
        XCTAssertEqual(Set([p.first!.a.id, p.first!.b.id]), ["a", "b"])
        XCTAssertEqual(p.first?.avgRating, 4)
        XCTAssertEqual(p.count, 3)   // a-b، a-c، b-c
    }

    func testCalendar() {
        let f = Performer(["id": "f", "name": "Fav", "fav": true, "birth": "1995-12-07", "works": [["t": "Soon", "s": "S", "d": "2026-12-10"], ["t": "Other", "s": "S", "d": "2026-11-02"]]])
        let o = Performer(["id": "o", "name": "Not followed", "birth": "1994-12-01", "works": [["t": "X", "s": "S", "d": "2026-12-11"]]])
        let ev = calendarEvents(year: 2026, month: 12, works: groupWorks([f, o]), lib: [f, o])
        XCTAssertEqual(ev["2026-12-10"]?.first?.title, "Soon")
        XCTAssertEqual(ev["2026-12-07"]?.first?.kind, .birthday)
        XCTAssertTrue(ev["2026-12-07"]?.first?.title.contains("31") == true)
        XCTAssertNil(ev["2026-12-11"]); XCTAssertNil(ev["2026-12-01"])
    }

    func testCountriesAndCohorts() {
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "A", "country": "us", "cs": "2019"])
        let b = Performer(["birth": "1990-01-01", "id": "b", "name": "B", "country": "US"])
        let c = Performer(["birth": "1990-01-01", "id": "c", "name": "C", "country": "BR"])
        XCTAssertEqual(byCountry([a, b, c]).first?.code, "US")
        let co = cohorts([a, b, c], feats: ["b": ["career_start_year": .n(2021)]])
        XCTAssertEqual(co.map { $0.year }, [2021, 2019])
    }
}
