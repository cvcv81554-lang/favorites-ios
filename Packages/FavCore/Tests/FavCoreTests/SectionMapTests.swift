import XCTest
@testable import FavCore

final class SectionMapTests: XCTestCase {
    /// معرّفات محفوظة عند المستخدم (تثبيت في «المزيد»، تبويبات مخصّصة «sec:<id>») — لا يختفي ولا يتغيّر منها شيء.
    static let shipped = ["news", "calendar", "young", "countries", "cohorts", "tags", "studios", "fresh", "career", "records", "studioMonth", "debuts", "worldmap", "race", "guess", "dreams", "directors", "journey",
                          "gallery", "missed", "series", "movies", "top", "rating", "compare", "pairs", "bracket", "missing", "journal",
                          "watch", "tvsync", "reels", "social", "network", "stash", "sources", "faces", "taste", "intel", "stats", "recap",
                          "autobackup", "import", "export", "keys", "privacy", "appearance", "notify", "find", "tools", "review", "health", "srchealth", "diag", "rollback"]

    func testEverySectionHasExactlyOneHome() {
        XCTAssertEqual(SectionMap.ids.count, Set(SectionMap.ids).count, "قسم مكرر في مكانين")
        XCTAssertEqual(Set(Self.shipped).subtracting(SectionMap.ids), [], "قسم قديم بلا مكان")
        for id in SectionMap.ids { XCTAssertNotNil(SectionMap.shelf(id)) }
        XCTAssertEqual(SectionHome.allCases.flatMap { SectionMap.shelves($0) }.flatMap(\.ids).sorted(), SectionMap.ids.sorted())
    }

    func testToolsAreInTheCatalogue() {
        let added = ["duel", "tiers", "quickrate", "lists", "smartlists", "wishlist", "random", "worklists", "evening", "achievements", "onthisday", "duplicates", "completeness", "care", "tabbar"]
        XCTAssertEqual(Set(added).subtracting(SectionMap.ids), [])
    }

    func testOldGroupNamesStillFindTheirSections() {
        for (group, ids) in SectionMap.formerGroups {
            for id in ids { XCTAssertTrue(norm(SectionMap.searchWords(id)).contains(norm(group)), "\(group) لا يجد \(id)") }
        }
        XCTAssertEqual(Set(SectionMap.formerGroups.values.flatMap { $0 }), Set(Self.shipped))
    }
}
