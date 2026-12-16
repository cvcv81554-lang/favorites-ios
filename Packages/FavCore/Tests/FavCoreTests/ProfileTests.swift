import XCTest
@testable import FavCore

final class ProfileTests: XCTestCase {
    func testOfficialLinksMergeAndFilter() {
        let stash: JSONObject = ["urls": [["url": "https://twitter.com/ana", "site": ["name": "Twitter"]], ["url": "http://insecure.example/x", "site": ["name": "Bad"]]]]
        let tpdb: JSONObject = ["extras": ["links": ["Twitter": "https://twitter.com/ana/", "Instagram": "https://instagram.com/ana"]]]
        let l = officialLinks(stash: stash, tpdb: tpdb)
        XCTAssertEqual(l.compactMap { $0["n"]?.text }, ["Twitter", "Instagram"])   // http مرفوض، والمكرر مرة واحدة
    }

    func testFactsAndStatus() {
        let d: JSONObject = ["hair_color": "BLONDE", "height": 168, "band_size": 34, "cup_size": "C", "waist_size": 24, "hip_size": 35,
                             "tattoos": [["location": "Back", "description": "Wings"]], "piercings": [], "career_start_year": 2018]
        let f = Dictionary(uniqueKeysWithValues: officialFacts(d))
        XCTAssertEqual(f["القياسات"], "34C-24-35"); XCTAssertEqual(f["الوشوم"], "Back: Wings"); XCTAssertEqual(f["الثقوب"], "لا")
        XCTAssertEqual(careerStatus(d, now: LegacyCompatTests.now), "بدأت 2018")
        XCTAssertEqual(careerStatus(["career_start_year": 2015, "career_end_year": 2022]), "معتزلة (2015–2022)")
        XCTAssertNil(careerStatus([:]))
    }

    func testCoStars() {
        let a = Performer(["birth": "1990-01-01", "id": "a", "name": "A", "works": [["t": "W1", "s": "S"], ["t": "W2", "s": "S"]]])
        let b = Performer(["birth": "1990-01-01", "id": "b", "name": "B", "works": [["t": "W1", "s": "S"], ["t": "W2", "s": "S"]]])
        let c = Performer(["birth": "1990-01-01", "id": "c", "name": "C", "works": [["t": "W2", "s": "S"]]])
        let r = coStarsInLibrary("a", works: groupWorks([a, b, c]))
        XCTAssertEqual(r.map(\.0.id), ["b", "c"]); XCTAssertEqual(r.map(\.1), [2, 1])
    }
}
