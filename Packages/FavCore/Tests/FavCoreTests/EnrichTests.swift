import XCTest
@testable import FavCore

final class EnrichTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-22T12:00:00Z")!
    private func p(_ name: String = "Ana Lima", aliases: String = "", birth: String = "1994-08-08") -> Performer {
        Performer(["id": "p", "name": .string(name), "aliases": .string(aliases), "birth": .string(birth)])
    }
    private func rec(_ s: EnrichSource, link: Bool = true, _ raw: JSONObject) -> EnrichRecord { enrichRecord(s, url: "https://x", viaLink: link, raw: raw, now: now)! }

    func testDates() {
        XCTAssertEqual(enrichDate("August 8, 1994 (32 years old)"), "1994-08-08")
        XCTAssertEqual(enrichDate("9th of July 1991"), "1991-07-09")
        XCTAssertEqual(enrichDate("Tuesday 9th of July 1991"), "1991-07-09")
        XCTAssertEqual(enrichDate("09/07/1991"), "1991-07-09")
        XCTAssertEqual(enrichDate("+1991-07-09T00:00:00Z"), "1991-07-09")
        for bad in ["1991", "??/??/1997", "February 30, 1991", "+1991-00-00T00:00:00Z", ""] { XCTAssertEqual(enrichDate(bad), "", bad) }
    }

    func testRecordIsCleaned() {
        let r = rec(.iafd, ["name": "Ana Lima", "aliases": ["Anna L (site.com)", "Ana Lima", "No known aliases", "X or Y Name"], "birth": "August 8, 1994 (32 years old)", "ethnicity": "Caucasian",
                            "height": "5 feet, 6 inches (168 cm)", "measurements": "34C-24-35", "hair": "Brown/Blonde", "eyes": "Hazel", "years": "2014-2026 (Started around 20 years old)",
                            "tattoos": "None", "piercings": "Navel", "titles": [["t": "Some Movie (2019)", "y": "2019", "s": "Studio"], ["t": "Bad", "y": ""]]])
        XCTAssertEqual(r.aliases, ["Anna L"])
        XCTAssertEqual(r.birth, "1994-08-08")
        XCTAssertEqual(r.facts["height"]?.int, 168); XCTAssertEqual(r.facts["cup_size"]?.string, "C"); XCTAssertEqual(r.facts["waist_size"]?.int, 24); XCTAssertEqual(r.facts["hip_size"]?.int, 35)
        XCTAssertNil(r.facts["hair_color"]); XCTAssertEqual(r.facts["eye_color"]?.string, "HAZEL")
        XCTAssertEqual(r.facts["career_start_year"]?.int, 2014); XCTAssertNil(r.facts["career_end_year"])
        XCTAssertNil(r.facts["tattoos"]); XCTAssertEqual(r.facts["piercings"]?.array?.first?["location"]?.string, "Navel")
        XCTAssertEqual(r.titles.count, 1); XCTAssertEqual(r.titles[0]["t"]?.string, "Some Movie")
        XCTAssertEqual(rec(.iafd, ["name": "A B", "years": "2001-2010"]).facts["career_end_year"]?.int, 2010)
        XCTAssertNil(rec(.iafd, ["name": "A B", "years": "2019-2025"]).facts["career_end_year"], "نهاية قريبة ما تعني اعتزال")
        XCTAssertEqual(rec(.freeones, ["name": "A B", "country": "United States"]).facts["country"]?.string, "US")
        XCTAssertNil(enrichRecord(.iafd, url: "", viaLink: true, raw: ["name": ""]))
    }

    /// شكل Babepedia الفعلي (ديسمبر 2026).
    func testBabepediaShape() {
        let r = rec(.babepedia, ["name": "Ana Lima", "aliases": ["Also known as: Ana Maria Lima", "Akari Lee"], "birth": "4th of March 1985", "country": "au", "height": "5'3\" (or 160 cm)",
                                 "measurements": "40–28–38 in (B–W–H) · WHR 0.74", "cup": "32J show conversions - UK: 32GG, EU: 70J", "breast": "Real/Natural", "years": "2003-present (started around 18 years old; 23 years active)"])
        XCTAssertEqual(r.aliases, ["Ana Maria Lima", "Akari Lee"]); XCTAssertEqual(r.birth, "1985-03-04"); XCTAssertEqual(r.facts["country"]?.string, "AU")
        XCTAssertEqual(r.facts["height"]?.int, 160); XCTAssertEqual(r.facts["cup_size"]?.string, "J"); XCTAssertEqual(r.facts["waist_size"]?.int, 28)
        XCTAssertEqual(r.facts["breast_type"]?.string, "NATURAL"); XCTAssertNil(r.facts["career_end_year"])
    }

    func testOnlyTheSamePersonIsAccepted() {
        let me = p()
        XCTAssertTrue(enrichAccepts(me, rec(.iafd, link: false, ["name": "Ana Lima", "birth": "August 8, 1994"]), now: now))
        XCTAssertFalse(enrichAccepts(me, rec(.iafd, link: true, ["name": "Ana Lima", "birth": "August 9, 1994"]), now: now), "ميلاد مختلف")
        XCTAssertFalse(enrichAccepts(me, rec(.iafd, link: false, ["name": "Ana Lima"]), now: now), "بحث بالاسم بلا ميلاد = شك")
        XCTAssertTrue(enrichAccepts(me, rec(.iafd, link: true, ["name": "Ana Lima"]), now: now))
        XCTAssertFalse(enrichAccepts(me, rec(.iafd, link: true, ["name": "Someone Else"]), now: now))
        XCTAssertFalse(enrichAccepts(me, rec(.iafd, link: false, ["name": "Other Name", "birth": "August 8, 1994"]), now: now))
        XCTAssertFalse(enrichAccepts(p(birth: ""), rec(.iafd, ["name": "Ana Lima", "birth": "August 8, 1994"]), now: now), "بلا ميلاد تبقى محجوبة")
        XCTAssertFalse(enrichAccepts(p(birth: "1994"), rec(.iafd, ["name": "Ana Lima", "birth": "August 8, 2010"]), now: now), "قاصر حسب المصدر")
    }

    func testMergeFillsOnlyMissingByMajorityThenTrust() {
        let a = rec(.iafd, ["name": "A B", "height": "170 cm", "hair": "Black", "measurements": "34C-24-35"])
        let b = rec(.freeones, ["name": "A B", "height": "165 cm", "hair": "Blonde", "eyes": "Blue", "cup": "36D"])
        let c = rec(.babepedia, ["name": "A B", "height": "166 cm", "ethnicity": "Latina"])
        let m = enrichMerge([c, b, a], have: ["eye_color": "GREEN", "ethnicity": .null])
        XCTAssertEqual(m.facts["height"]?.int, 165); XCTAssertEqual(m.src["height"], "FreeOnes")
        XCTAssertEqual(m.facts["hair_color"]?.string, "BLACK"); XCTAssertEqual(m.src["hair_color"], "IAFD")
        XCTAssertNil(m.facts["eye_color"]); XCTAssertEqual(m.facts["ethnicity"]?.string, "LATIN")
        XCTAssertEqual(m.facts["cup_size"]?.string, "C"); XCTAssertEqual(m.facts["band_size"]?.int, 34, "القياسات كلها من مصدر واحد")
        XCTAssertNil(enrichMerge([a], have: [:], off: ["height"]).facts["height"])
        XCTAssertNil(enrichMerge([b], have: ["cup_size": "B"]).facts["band_size"])
    }

    func testAliases() {
        let r = rec(.iafd, ["name": "Ana Lima", "aliases": ["Anna Lyma", "Ana", "Bea Moon", "Old One"]])
        XCTAssertEqual(enrichAliases(p(aliases: "Old One"), [r], taken: [norm("Bea Moon")]), ["Anna Lyma"])
        XCTAssertEqual(enrichAliases(p(), [r], taken: [], removed: [norm("Anna Lyma")]), ["Bea Moon", "Old One"])
    }

    func testLinksAndPicking() {
        let l = enrichLinks(["urls": [["url": "https://www.iafd.com/person.rme/id=abc-1"], ["url": "https://www.freeones.com/ana-lima/feed"], ["url": "https://www.babepedia.com/babe/Ana_Lima"],
                                      ["url": "https://www.wikidata.org/wiki/Q123"], ["url": "https://iafd.com.evil.test/person.rme/id=2"]]])
        XCTAssertEqual(l[.iafd], "https://www.iafd.com/person.rme/id=abc-1"); XCTAssertEqual(l[.freeones], "https://www.freeones.com/ana-lima/bio")
        XCTAssertEqual(l[.babepedia], "https://www.babepedia.com/babe/Ana_Lima"); XCTAssertEqual(l[.wikidata], "https://www.wikidata.org/wiki/Q123")
        let list: [JSONValue] = [["n": "Ana Lima", "u": "https://www.iafd.com/person.rme/id=1"], ["n": "Ana Lima Jr", "u": "https://www.iafd.com/person.rme/id=2"], ["n": "Ana Lima", "u": "https://evil.test/x"]]
        XCTAssertEqual(enrichPick(p(), list, source: .iafd), ["https://www.iafd.com/person.rme/id=1"])
        XCTAssertEqual(enrichSearchURL(.babepedia, "Ana Lima"), "https://www.babepedia.com/babe/Ana_Lima")
    }

    func testDue() {
        XCTAssertTrue(enrichDue(nil, now: 0))
        XCTAssertFalse(enrichDue(["st": "ok", "at": 0], now: 59 * 86_400)); XCTAssertTrue(enrichDue(["st": "ok", "at": 0], now: 61 * 86_400))
        XCTAssertTrue(enrichDue(["st": "fail", "at": 0], now: 2 * 86_400)); XCTAssertFalse(enrichDue(["st": "wall", "at": 0], now: 2 * 86_400))
    }

    func testWikidataNeedsTheProfession() {
        func e(_ job: String) -> JSONValue {
            ["labels": ["en": ["value": "Ana Lima"]], "claims": [
                "P106": [["mainsnak": ["datavalue": ["value": ["id": .string(job)]]]]],
                "P569": [["mainsnak": ["datavalue": ["value": ["time": "+1994-08-08T00:00:00Z", "precision": 11]]]]],
                "P2048": [["mainsnak": ["datavalue": ["value": ["amount": "+1.68", "unit": "http://www.wikidata.org/entity/Q11573"]]]]],
                "P27": [["mainsnak": ["datavalue": ["value": ["id": "Q155"]]]]]]]
        }
        XCTAssertNil(wikidataRecord(e("Q33999"), id: "Q1", viaLink: false))
        let r = wikidataRecord(e("Q488111"), id: "Q1", viaLink: false)
        XCTAssertEqual(r?.birth, "1994-08-08"); XCTAssertEqual(r?.facts["height"]?.int, 168); XCTAssertEqual(r?.facts["country"]?.string, "BR")
    }
}
