import XCTest
@testable import FavCore

final class BracketTests: XCTestCase {
    func testBracketRunsToChampion() {
        var b = Bracket(seeded: (1...10).map { "p\($0)" }, size: 8)
        XCTAssertEqual(b.size, 8)
        XCTAssertEqual(b.round, ["p1", "p8", "p2", "p7", "p3", "p6", "p4", "p5"])
        XCTAssertEqual(b.roundName, "ربع النهائي")
        while let m = b.match { b.pick(m.0) }          // المصنفة الأعلى تفوز دائمًا
        XCTAssertEqual(b.champion, "p1")
        XCTAssertTrue(b.isOver)
        XCTAssertEqual(b.history.count, 4)            // 3 جولات + البطلة
        // الحفظ والاسترجاع
        XCTAssertEqual(Bracket(json: b.json), b)
        // اختيار ليس في المواجهة يُتجاهل
        var c = Bracket(seeded: ["a", "b", "c", "d"], size: 4)
        c.pick("z"); XCTAssertEqual(c.winners, [])
        c.pick("d"); XCTAssertEqual(c.winners, ["d"])
    }

    func testTagNarrowing() {
        var a = WorkGroup(key: "a"); a.tg = ["Blonde", "POV"]
        var b = WorkGroup(key: "b"); b.tg = ["blonde"]
        var c = WorkGroup(key: "c"); c.tg = ["POV"]
        XCTAssertEqual(tagCounts([a, b, c]).first?.count, 2)
        XCTAssertEqual(worksWithTags([a, b, c], ["blonde", "pov"]).map(\.key), ["a"])
        XCTAssertEqual(tagCounts(worksWithTags([a, b, c], ["blonde"]), excluding: ["blonde"]).map(\.tag), ["POV"])
    }
}
