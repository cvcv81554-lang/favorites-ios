import XCTest
@testable import FavCore

final class SimilarTests: XCTestCase {
    func testPairSimilarity() {
        let a: Features = ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "eye_color": .s("BLUE"), "height": .n(165), "age": .n(25)]
        let twin: Features = ["hair_color": .s("BLONDE"), "ethnicity": .s("CAUCASIAN"), "eye_color": .s("BLUE"), "height": .n(166), "age": .n(26)]
        let other: Features = ["hair_color": .s("BLACK"), "ethnicity": .s("ASIAN"), "eye_color": .s("BROWN"), "height": .n(150), "age": .n(40)]
        XCTAssertGreaterThan(pairSimilarity(a, twin).match, 0.9)
        XCTAssertLessThan(pairSimilarity(a, other).match, 0.2)
        // خاصية واحدة مشتركة لا تكفي لـ70٪
        XCTAssertLessThan(pairSimilarity(a, ["hair_color": .s("BLONDE")]).match, 0.7)
        let r = mostSimilar(to: a, among: [("t", twin), ("o", other)])
        XCTAssertEqual(r.map(\.0), ["t"])
        XCTAssertFalse(r[0].1.same.isEmpty)
    }

    func testRankMovement() {
        let m = rankMovement(current: ["b", "a", "c", "d"], before: ["a", "b", "c"])
        XCTAssertEqual(m["b"], .some(1)); XCTAssertEqual(m["a"], .some(-1)); XCTAssertEqual(m["c"], .some(0))
        XCTAssertEqual(m["d"], .some(nil))
    }
}
