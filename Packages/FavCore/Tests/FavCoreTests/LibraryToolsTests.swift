import XCTest
@testable import FavCore

/// دمج المكرر بلا فقد، واكتشاف التكرار.
final class LibraryToolsTests: XCTestCase {
    func testDuplicateGroupsByNameAliasAndId() {
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "Ana Bell", "stashIds": ["S1"]])
        let b = Performer(["birth": "1990-01-01", "id": "b", "name": "ana bell"])
        let c = Performer(["birth": "1990-01-01", "id": "c", "name": "Other", "stashIds": ["S1"]])
        let d = Performer(["birth": "1990-01-01", "id": "d", "name": "Lena", "aliases": "Ana Bell"])
        let e = Performer(["birth": "1990-01-01", "id": "e", "name": "Solo"])
        let g = duplicateGroups([a, b, c, d, e])
        XCTAssertEqual(g.count, 1)
        XCTAssertEqual(Set(g[0].map(\.id)), ["a", "b", "c", "d"])
    }

    func testMergeKeepsEverything() {
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "Ana", "rating": 4, "photos": ["file:1"], "stashIds": ["S1"], "works": [["t": "W1", "s": "S"]], "notes": "mine", "lists": ["L1"]])
        let b = Performer(["id": "b", "name": "Ana B", "rating": 4.5, "fav": true, "country": "US", "photos": ["file:2", "file:1"], "pdbIds": ["T1"],
                           "works": [["t": "W2", "s": "S"], ["t": "w1", "s": "S"]], "notes": "other", "lists": ["L2"], "birth": "1995-01-01"])
        let m = mergePerformers(a, b)!
        XCTAssertEqual(m.id, "a"); XCTAssertEqual(m.rating, 4.5); XCTAssertTrue(m.fav); XCTAssertEqual(m.country, "US")
        XCTAssertEqual(m.photos, ["file:1", "file:2"]); XCTAssertEqual(m.stashIds, ["S1"]); XCTAssertEqual(m.pdbIds, ["T1"])
        XCTAssertEqual(m.works.count, 2); XCTAssertTrue(m.notes.contains("mine") && m.notes.contains("other"))
        XCTAssertEqual(Set(m.lists), ["L1", "L2"]); XCTAssertTrue(m.aliases.contains("Ana B"))
    }

    func testMergeRefusesMinor() {
        let a = Performer(["id": "a", "name": "X", "birth": "1995-01-01"])
        let b = Performer(["id": "b", "name": "X", "birth": "2015-01-01"])
        XCTAssertNil(mergePerformers(a, b))
    }
}
