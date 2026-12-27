import XCTest
@testable import FavCore

/// نفس الأرقام في التلفزيون CaptionsTest.kt.
final class CaptionsTests: XCTestCase {
    func testTrack() {
        var t = CaptionTrack(key: "k", len: 100, lang: "en-US")
        XCTAssertEqual(t.gap(from: 10)?.from, 10)
        t.add([CaptionCue(12, 14, "b"), CaptionCue(10, 11, "a")], from: 10, to: 30)
        XCTAssertEqual(t.line(10.5), "a"); XCTAssertNil(t.line(11.5)); XCTAssertEqual(t.line(12), "b"); XCTAssertNil(t.line(5))
        XCTAssertEqual(t.gap(from: 10)?.from, 30); XCTAssertEqual(t.gap(from: 0)?.to, 10)
        t.add([CaptionCue(31, 32, "c")], from: 30, to: 98.5)
        XCTAssertEqual(t.heard, [[10, 98.5]]); XCTAssertNil(t.gap(from: 10))
        t.add([CaptionCue(12, 13, "new")], from: 11.5, to: 20)
        XCTAssertEqual(t.line(12.5), "new"); XCTAssertEqual(t.cues.count, 3)
        XCTAssertTrue(t.fits("k", 102)); XCTAssertFalse(t.fits("k", 110))
        t.add([], from: 0, to: 10)
        XCTAssertNil(t.gap(from: 0)); XCTAssertEqual(t.share, 0.985, accuracy: 0.001)
    }
    func testCut() {
        let w = [CaptionWord("Come", 1, 1.2), CaptionWord(" here.", 1.2, 1.5), CaptionWord(" Oh,", 2, 2.2), CaptionWord(" ah.", 2.3, 2.5), CaptionWord(" Are", 5, 5.2), CaptionWord(" you", 5.2, 5.4), CaptionWord(" ready", 7, 7.4)]
        let c = CaptionCut.cues(w)
        XCTAssertEqual(c.map(\.t), ["Come here.", "Are you", "ready"])
        XCTAssertEqual(c[0].e, 2.5, accuracy: 0.001); XCTAssertEqual(c[1].e, 6.5, accuracy: 0.001)
        XCTAssertTrue(CaptionCut.cues([]).isEmpty)
    }
}
